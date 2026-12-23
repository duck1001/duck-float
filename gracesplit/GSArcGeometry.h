#ifndef GS_ARC_GEOMETRY_H
#define GS_ARC_GEOMETRY_H

/* UIKit-independent geometry. Coordinates are in points, with +y downward.
 * Ring zero is innermost; tools precede apps. Slots run from the bottom edge
 * toward the vertical edge, mirrored for the right-hand launcher. */
#include <math.h>
#include <stddef.h>

#define GS_ARC_MAX_RINGS 7
#define GS_ARC_HALF_PI 1.57079632679489661923

typedef struct {
    double width, height, originX, originY;
    double triggerSize, deadRadius, ringWidth, outerRadius, iconSize;
    int right, appLayers, toolLayers, ringCount;
} GSArcGeometry;

typedef struct { double x, y; } GSArcPoint;
typedef struct { int ring, slot; } GSArcHit;

static inline double GSArcClamp(double value, double low, double high) {
    return isfinite(value) ? fmin(high, fmax(low, value)) : low;
}

static inline GSArcGeometry GSArcMakeGeometry(double width, double height,
        double safeLeft, double safeRight, double safeTop, double safeBottom,
        double margin, double triggerSize, double sensitivity,
        int appLayers, int toolLayers, int right) {
    GSArcGeometry g = {0};
    g.width = fmax(1.0, width); g.height = fmax(1.0, height);
    safeLeft = GSArcClamp(safeLeft, 0, g.width * .4);
    safeRight = GSArcClamp(safeRight, 0, g.width * .4);
    safeTop = GSArcClamp(safeTop, 0, g.height * .4);
    safeBottom = GSArcClamp(safeBottom, 0, g.height * .4);
    margin = GSArcClamp(margin, 0, 40);
    g.right = !!right;
    g.originX = right ? g.width - safeRight - margin : safeLeft + margin;
    g.originY = g.height - safeBottom - margin;
    g.triggerSize = GSArcClamp(triggerSize, 16, 80);
    g.appLayers = (int)GSArcClamp(appLayers, 0, 4);
    g.toolLayers = (int)GSArcClamp(toolLayers, 0, 3);
    g.ringCount = g.appLayers + g.toolLayers;
    if (!g.ringCount) return g;
    double inwardWidth = right ? g.originX - safeLeft : g.width - safeRight - g.originX;
    double inwardHeight = g.originY - safeTop;
    double available = fmax(12, fmin(inwardWidth, inwardHeight) - 12);
    double scale = sqrt(GSArcClamp(sensitivity, .5, 2));
    double desired = (44.0 + 48.0 * g.ringCount) / scale;
    g.outerRadius = fmin(available, fmin(390.0, desired));
    g.deadRadius = fmin(44.0 / scale, g.outerRadius * .24);
    g.ringWidth = (g.outerRadius - g.deadRadius) / g.ringCount;
    g.iconSize = fmax(12, fmin(42, g.ringWidth * .70));
    return g;
}

static inline int GSArcContainsTrigger(GSArcGeometry g, double x, double y) {
    double dx = g.right ? g.originX - x : x - g.originX;
    double dy = g.originY - y;
    /* No full-screen hit target: only the inward quarter-circle is reserved. */
    return dx >= 0 && dy >= 0 && dx * dx + dy * dy <= g.triggerSize * g.triggerSize;
}

static inline int GSArcRingCapacity(GSArcGeometry g, int ring) {
    if (ring < 0 || ring >= g.ringCount || g.ringWidth <= 0) return 0;
    double radius = g.deadRadius + (ring + .5) * g.ringWidth;
    int n = (int)floor(GS_ARC_HALF_PI * radius / (g.iconSize + 10.0));
    /* Six supported tools must remain reachable even with a single tool ring.
     * Runtime icon drawing shrinks to the actual angular slot width. */
    int minimum = ring < g.toolLayers ? 6 : 3;
    return n < minimum ? minimum : (n > 12 ? 12 : n);
}

static inline GSArcPoint GSArcSlotCenter(GSArcGeometry g, int ring, int slot, int count) {
    double angle = GS_ARC_HALF_PI * (slot + .5) / (count > 0 ? count : 1);
    double radius = g.deadRadius + (ring + .5) * g.ringWidth;
    GSArcPoint p = { g.originX + (g.right ? -1 : 1) * cos(angle) * radius,
                     g.originY - sin(angle) * radius };
    return p;
}

static inline GSArcHit GSArcHitTest(GSArcGeometry g, const int *counts, double x, double y) {
    GSArcHit hit = {-1, -1};
    if (!counts || !g.ringCount || g.ringWidth <= 0 || !isfinite(x) || !isfinite(y)) return hit;
    double dx = g.right ? g.originX - x : x - g.originX;
    double dy = g.originY - y;
    if (dx < 0 || dy < 0) return hit;
    double radius = hypot(dx, dy);
    if (radius < g.deadRadius || radius >= g.outerRadius) return hit;
    int ring = (int)floor((radius - g.deadRadius) / g.ringWidth);
    if (ring < 0 || ring >= g.ringCount || counts[ring] < 1) return hit;
    double angle = atan2(dy, dx);
    int slot = (int)floor(angle / GS_ARC_HALF_PI * counts[ring]);
    if (slot == counts[ring]) slot--; /* Include the vertical boundary. */
    if (slot < 0 || slot >= counts[ring]) return hit;
    hit.ring = ring; hit.slot = slot;
    return hit;
}

#endif
