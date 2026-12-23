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
#endif
