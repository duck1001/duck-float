#ifndef GS_GEOMETRY_CORE_H
#define GS_GEOMETRY_CORE_H
#include <math.h>

// UIKit-free geometry primitives; no screen dimensions or keyboard heights are cached here.
static inline double GSFiniteClamp(double value, double fallback, double minimum, double maximum) {
    if (!isfinite(value)) value = fallback;
    if (!isfinite(minimum) || !isfinite(maximum) || maximum < minimum) return fallback;
    return fmin(fmax(value, minimum), maximum);
}
static inline double GSShadowExpandedRadius(double radius, double spread, double width, double height) {
    return fmin(fmax(0.0, radius + spread), fmax(0.0, fmin(width, height) * 0.5));
}
static inline double GSNormalizedCoordinate(double value, double extent) {
    return extent > 0.0 && isfinite(value) ? GSFiniteClamp(value / extent, 0.5, 0.0, 1.0) : 0.5;
}
// Project motion on the corner diagonal; the opposing sides move equally.
static inline double GSDuckZoom(double start, double w, double h, double dx, double dy, unsigned corner) {
    if (w <= 0 || h <= 0 || corner > 3) return start;
    double x = (corner & 1) ? -dx : dx, y = (corner & 2) ? -dy : dy;
    return GSFiniteClamp(start + 2.0 * (x*w + y*h) / (w*w + h*h), start, .25, .7);
}
static inline int GSDuckAtBottom(double height, double half, double initialCenter, double dx, double dy) {
    // The window manager keeps 12 pt below content. Use unclamped intent,
    // so an already bottom-aligned window needs a fresh downward gesture.
    return height > 0 && half > 0 && isfinite(initialCenter) && isfinite(dy) &&
           dy >= 36 && dy > fabs(dx) && initialCenter + dy + half >= height - 12;
}
#endif
