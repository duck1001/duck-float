#ifndef GS_ARC_INTERACTION_H
#define GS_ARC_INTERACTION_H
#include "GSArcGeometry.h"

/* One direct touch owns a session. Generations guard deferred hover work;
 * finishing or cancelling invalidates both that work and stale completions. */
typedef enum { GSArcIdle, GSArcArmed, GSArcTracking, GSArcAdjusting } GSArcPhase;
typedef enum { GSArcNoHold, GSArcFlipPage, GSArcAdjustTool } GSArcHold;
typedef struct {
    GSArcPhase phase;
    GSArcPoint anchor;
    GSArcHit hit;
    GSArcHold hold;
    double deadline;
    unsigned long generation, hover;
    int requireMove;
} GSArcInteraction;

static inline void GSArcCancel(GSArcInteraction *s) {
    *s = (GSArcInteraction){.hit = {-1,-1}, .generation = s->generation + 1, .hover = s->hover + 1};
}
static inline int GSArcBegin(GSArcInteraction *s, GSArcGeometry g, GSArcPoint p) {
    if (s->phase != GSArcIdle || !g.ringCount || !GSArcContainsTrigger(g, p.x, p.y)) return 0;
    GSArcCancel(s);
    s->anchor = p; s->phase = GSArcArmed;
    return 1;
}
static inline GSArcPhase GSArcMove(GSArcInteraction *s, GSArcGeometry g, GSArcPoint p) {
    double dx = (p.x - s->anchor.x) * (g.right ? -1 : 1), dy = s->anchor.y - p.y;
    if (!isfinite(dx) || !isfinite(dy)) GSArcCancel(s);
    else if (s->phase == GSArcArmed && hypot(dx, dy) > 20 / g.sensitivity) {
        if (dx < -6 || dy < -6) GSArcCancel(s);
        else s->phase = GSArcTracking;
    } else if (s->requireMove && hypot(dx, dy) >= (s->phase == GSArcAdjusting ? 4 : 8)) {
        s->requireMove = 0;
    }
    return s->phase;
}
static inline double GSArcDelay(GSArcHold hold) {
    return hold == GSArcAdjustTool ? 1 : .7;
}
static inline int GSArcSelect(GSArcInteraction *s, GSArcHit hit, GSArcHold hold, double now) {
    if (s->phase != GSArcTracking || s->requireMove ||
        (s->hit.ring == hit.ring && s->hit.slot == hit.slot)) return 0;
    s->hover++; s->hit = hit;
    s->hold = hit.ring >= 0 ? hold : GSArcNoHold;
    s->deadline = now + GSArcDelay(hold);
    return 1;
}
static inline GSArcHold GSArcFireHold(GSArcInteraction *s, unsigned long token, double now, GSArcPoint p) {
    if (s->phase != GSArcTracking || s->hover != token || s->hold == GSArcNoHold ||
        now < s->deadline) return GSArcNoHold;
    GSArcHold action = s->hold;
    s->hover++; s->hold = GSArcNoHold; s->anchor = p; s->requireMove = 1;
    if (action == GSArcFlipPage) s->hit = (GSArcHit){-1, -1};
    else s->phase = GSArcAdjusting;
    return action;
}
static inline int GSArcFinish(GSArcInteraction *s) {
    int commit = s->phase == GSArcTracking && !s->requireMove && s->hit.ring >= 0;
    GSArcCancel(s);
    return commit;
}
#endif
