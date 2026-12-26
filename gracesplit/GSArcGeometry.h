#ifndef GS_ARC_GEOMETRY_H
#define GS_ARC_GEOMETRY_H

/* UIKit-independent. All points are in the full-screen surface's local space.
 * The physical corner is the input anchor; only drawing uses safe insets. */
#include <math.h>
#include <stddef.h>

#define GS_ARC_MAX_RINGS 7
#define GS_ARC_MAX_SLOTS 19
#define GS_ARC_HALF_PI 1.57079632679489661923

typedef struct { double x, y; } GSArcPoint;
typedef struct { int ring, slot; } GSArcHit;
typedef struct {
    double width, height, originX, originY, available, triggerSize;
    double diameter, spacing, sensitivity;
    int right, rectangular, firstRow, appLayers, toolLayers, ringCount;
} GSArcGeometry;
typedef struct {
    GSArcGeometry geometry;
    int counts[GS_ARC_MAX_RINGS];
    GSArcPoint centers[GS_ARC_MAX_RINGS][GS_ARC_MAX_SLOTS];
    double radii[GS_ARC_MAX_RINGS];
    double diameter, outerRadius, deadRadius;
} GSArcLayout;

static inline double GSArcClamp(double x, double low, double high) {
    return isfinite(x) ? fmin(high, fmax(low, x)) : low;
}
static inline GSArcGeometry GSArcMakeGeometry(double width, double height,
        double left, double rightInset, double top, double bottom, double margin,
        double trigger, double sensitivity, int appLayers, int toolLayers,
        int right, int rectangular, int firstRow, double iconSize, double spacing) {
    GSArcGeometry g = {0};
    g.width = GSArcClamp(width, 1, 32768); g.height = GSArcClamp(height, 1, 32768);
    left = GSArcClamp(left, 0, g.width * .4); rightInset = GSArcClamp(rightInset, 0, g.width * .4);
    top = GSArcClamp(top, 0, g.height * .4); bottom = GSArcClamp(bottom, 0, g.height * .4);
    double span = fmin(g.width - left - rightInset, g.height - top - bottom);
    margin = GSArcClamp(margin, 0, fmin(40, span * .2));
    g.right = !!right; g.rectangular = !!rectangular;
    g.originX = right ? g.width - rightInset - margin : left + margin;
    g.originY = g.height - bottom - margin;
    g.available = span - margin;
    g.triggerSize = fmin(GSArcClamp(trigger, 16, 80), fmin(g.width * .5, g.height));
    g.sensitivity = GSArcClamp(sensitivity, .5, 2);
    g.appLayers = (int)GSArcClamp(appLayers, 0, 4);
    g.toolLayers = (int)GSArcClamp(toolLayers, 0, 3);
    g.ringCount = g.appLayers + g.toolLayers;
    g.firstRow = (int)GSArcClamp(firstRow, 4, 7);
    g.diameter = isfinite(iconSize) && iconSize > 0 ? GSArcClamp(iconSize, 20, 40) + 8 : 36;
    g.spacing = GSArcClamp(spacing, 0, 12);
    return g;
}
static inline int GSArcContainsTrigger(GSArcGeometry g, double x, double y) {
    double dx = g.right ? g.width - x : x, dy = g.height - y, size = g.triggerSize;
    if (!(dx >= 0 && dy >= 0 && dx <= size && dy <= size)) return 0;
    if (!g.rectangular) return hypot(dx, dy) <= size;
    /* Round the free corner; flush edges extend to the physical screen. */
    double r = size * .25;
    return hypot(fmax(0, dx - size + r), fmax(0, dy - size + r)) <= r;
}
static inline int GSArcRingCapacity(GSArcGeometry g, int ring) {
    return ring < 0 || ring >= g.ringCount ? 0 : g.firstRow + ring * 2;
}
/* Apps and tools have independent pages. Keep the last two slots for arrows
 * only when necessary; a small first row must not strand configured tools. */
typedef struct { size_t start, count, pages; } GSArcPage;
static inline GSArcPage GSArcSlice(GSArcGeometry g, int tools, size_t total, size_t page) {
    size_t cap = 0;
    for (int i = 0; i < g.ringCount; i++) if ((i < g.toolLayers) == !!tools)
        cap += (size_t)GSArcRingCapacity(g, i);
    GSArcPage s = {0, 0, 1};
    if (!cap || !total) return s;
    if (total > cap) cap -= 2;
    s.pages = 1 + (total - 1) / cap;
    s.start = (page % s.pages) * cap;
    s.count = total - s.start < cap ? total - s.start : cap;
    return s;
}
static inline double GSArcHalfMargin(double d, double r) {
    return asin(fmin(d / (2 * r), .7071067811865475));
}
static inline double GSArcChord(int n, double d, double r) {
    if (n < 2) return INFINITY;
    return 2 * r * sin((GS_ARC_HALF_PI - 2 * GSArcHalfMargin(d, r)) / (2 * (n - 1)));
}
static inline GSArcPoint GSArcPolar(GSArcGeometry g, double radius, double angle) {
    GSArcPoint p = {g.originX + (g.right ? -1 : 1) * radius * cos(angle),
                    g.originY - radius * sin(angle)};
    return p;
}
/* Solve each radius before fitting the complete dial uniformly into the safe
 * area. Never recompute positions during drawing or touch tracking. */
static inline void GSArcBuildLayout(GSArcLayout *out, GSArcGeometry g, const int *counts) {
    *out = (GSArcLayout){.geometry = g};
    if (!counts || !g.ringCount) return;
    double d = g.diameter, step = d + g.spacing;
    double r = fmax(2 * d + g.spacing, 104);
    double chord = fmax(step, GSArcChord(g.firstRow, d, r));
    for (int i = 0; i < g.ringCount; i++) {
        int n = (int)GSArcClamp(counts[i], 0, GSArcRingCapacity(g, i));
        out->counts[i] = n;
        if (i) r += step;
        if (GSArcChord(n, d, r) < chord) {
            double low = r;
            for (int k = 0; k < 12 && GSArcChord(n, d, r) < chord; k++) r *= 2;
            for (int k = 0; k < 22; k++) {
                double mid = (low + r) * .5;
                if (GSArcChord(n, d, mid) < chord) low = mid; else r = mid;
            }
        }
        out->radii[i] = r;
    }
    double scale = fmin(1 / sqrt(g.sensitivity), g.available / (r + d * .75));
    out->diameter = d * scale;
    out->outerRadius = (r + d * .75) * scale;
    out->deadRadius = (out->radii[0] - d * .75) * scale;
    for (int i = 0; i < g.ringCount; i++) {
        double margin = GSArcHalfMargin(d, out->radii[i]);
        out->radii[i] *= scale;
        int n = out->counts[i];
        for (int j = 0; j < n; j++) {
            double t = n == 1 ? .5 : (double)j / (n - 1);
            double angle = margin + (GS_ARC_HALF_PI - 2 * margin) * t;
            if (!g.right) angle = GS_ARC_HALF_PI - angle;
            out->centers[i][j] = GSArcPolar(g, out->radii[i], angle);
        }
    }
}
static inline GSArcHit GSArcHitTest(const GSArcLayout *layout, double x, double y) {
    GSArcHit hit = {-1, -1};
    if (!layout || !isfinite(x) || !isfinite(y)) return hit;
    GSArcGeometry g = layout->geometry;
    double dx = (x - g.originX) * (g.right ? -1 : 1), dy = g.originY - y;
    double r = hypot(dx, dy);
    if (dx < 0 || dy < 0 || r < layout->deadRadius || r > layout->outerRadius) return hit;
    double nearest = layout->diameter * .75;
    for (int i = 0; i < g.ringCount; i++) {
        if (fabs(layout->radii[i] - r) > nearest) continue;
        for (int j = 0; j < layout->counts[i]; j++) {
            GSArcPoint p = layout->centers[i][j];
            double dist = hypot(p.x - x, p.y - y);
            if (dist <= nearest) { nearest = dist; hit = (GSArcHit){i, j}; }
        }
    }
    return hit;
}
#define GS_ARC_EDGE_ANGLE .10
/* Upward on either side increases the value. Discard the undefined angle
 * near the hub instead of abruptly jumping to the maximum or minimum. */
static inline double GSArcFraction(GSArcGeometry g, double x, double y, double fallback) {
    double dx = (x - g.originX) * (g.right ? -1 : 1), dy = g.originY - y;
    if (!isfinite(dx) || !isfinite(dy) || hypot(fmax(dx, 0), fmax(dy, 0)) < 20) return fallback;
    return GSArcClamp((atan2(dy, dx) - GS_ARC_EDGE_ANGLE) /
                      (GS_ARC_HALF_PI - 2 * GS_ARC_EDGE_ANGLE), 0, 1);
}
#endif
