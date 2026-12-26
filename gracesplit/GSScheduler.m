#import "GSScheduler.h"
#import "GSFloatFeatures.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>

// One main-queue transaction: multiple demotions, one cell diff, one layout.
static NSMutableArray<_G573996df *> *pending;
static BOOL usingRail, previousRight;
static CGFloat previousY;

typedef struct {
    CGFloat edge, top, width, height, gap;
    NSInteger count;
} GSRail;

static GSRail GSMetrics(CGSize size) {
    UIEdgeInsets safe = UIEdgeInsetsZero, periphery = UIEdgeInsetsZero;
    double status = 0;
    gsScreenInsets(&safe, &status, &periphery);
    BOOL wide = size.width > size.height;
    CGFloat cutout = wide && safe.top > 28 ? safe.top : 0;
    CGFloat requested = MIN(80, MAX(0, gsDuckNotch));
    CGFloat top = wide ? (cutout ? 8 : MAX(8, safe.top + 4))
                       : MAX(MAX(40, safe.top + 6), requested);
    CGFloat bottom = wide ? (safe.bottom > 0 ? 22 : 8) : MAX(16, safe.bottom + 4);
    NSInteger n = gsDuckCount ? MIN(8, MAX(2, gsDuckCount)) : 4;
    CGFloat available = size.height - top - bottom;
    CGFloat gap = available / n < 70 ? 4 : 8;
    CGFloat width = MIN(100, MAX(56, floor(size.width * .215)));
    CGFloat height = MAX(30, MIN(2 * width, floor((available - gap * (n - 1)) / n)));
    width = MIN(width, MAX(56, round(height * .68)));
    CGFloat edge = cutout + 6;
    if (wide) edge = MAX(edge, requested);
    return (GSRail){edge, top, width, height, gap, n};
}

void GSScheduleInsets(GSWindowLayout host, CGFloat *left, CGFloat *right) {
    if (!left || !right) return;
    UIEdgeInsets safe = UIEdgeInsetsZero, periphery = UIEdgeInsetsZero;
    double status = 0;
    gsScreenInsets(&safe, &status, &periphery);
    CGFloat requested = gsDuckSchedule ? MIN(80, MAX(0, gsDuckNotch)) : 4;
    CGFloat l = 4, r = 4;
    if (host.orientation == 3) r = MAX(r, requested);
    else if (host.orientation == 4) l = MAX(l, requested);
    *left = l;
    *right = r;
}

CGFloat GSScheduleTopInset(GSWindowLayout host) {
    UIEdgeInsets safe = UIEdgeInsetsZero, periphery = UIEdgeInsetsZero;
    double status = 0;
    gsScreenInsets(&safe, &status, &periphery);
    if (!gsDuckSchedule || host.orientation == 3 || host.orientation == 4) return 30;
    return MAX(30, MIN(80, MAX(0, gsDuckNotch)));
}

void GSScheduleSwitchSide(void) {
    if (!gsDuckSchedule || !GSCanPresentFloatingUI()) return;
    gsDuckRight = !gsDuckRight;
    CFStringRef domain = CFSTR("com.duck.splitview");
    CFPreferencesSetAppValue(CFSTR("duckRight"), gsDuckRight ? kCFBooleanTrue : kCFBooleanFalse, domain);
    CFPreferencesAppSynchronize(domain);
    if (gsPanel) {
        gsPanel.right = gsDuckRight;
        GSScheduleLayout(gsPanel);
    }
    _G573996df *main = nil;
    for (_G573996df *item in gsItemsByBundle.allValues)
        if (GSVisibleFloat(item) && (!main || item.raisedAt > main.raisedAt)) main = item;
    if (main) {
        GSSchedulePlaceMain(main);
        gsLayoutFloatWindow(main);
    }
}
static BOOL GSVisibleFloat(_G573996df *item) {
    return item.window && item.sceneView && item.scene && !item.window.hidden && item.window.alpha > .01 &&
           !item.minimized && !item.splitRole && !item.splitAway && !item.duckOpenCallbacks &&
           gsItemsByBundle[item.bundleId] == item && ![gsSplitLaunching containsObject:item.bundleId] &&
           ![gsSplitCardBundleId isEqualToString:item.bundleId];
}

void GSSchedulePlaceMain(_G573996df *item) {
    if (!gsDuckSchedule || !GSVisibleFloat(item)) return;
    CGSize host = gsWindowGeom(item.window).size;
    CGSize scene = gsScaledScreenSize(1, item);
    if (host.width <= 0 || host.height <= 0 || scene.width <= 0 || scene.height <= 0) return;
    GSRail rail = GSMetrics(host);
    CGFloat inset = rail.edge;
    CGFloat reserved = gsPanel.cells.count ? rail.width + 12 : 0;
    if (!reserved || !gsDuckCenter) return;
    // Use the free area only when a rail is visible. Respect manual zoom.
    CGFloat base = MIN(.7, MAX(.25, item.wantScale));
    CGFloat room = MAX(0, host.width - 2 * inset - base * scene.width);
    CGFloat shift = MIN(reserved, room);
    item.spot = CGPointMake(.5 + (gsDuckRight ? -.5 : .5) * shift / host.width, .5);
}

static _Ga28eeb66 *GSCell(_G573996df *item) {
    for (_Ga28eeb66 *cell in gsPanel.cells) if (cell.item == item) return cell;
    return nil;
}

// Transfer the existing hosted view, never request activation or a new scene.
static void GSAttach(_Ga28eeb66 *cell) {
    _G573996df *item = cell.item;
    UIView *view = item.sceneView;
    if (!view || !item.minimized || !item.window.hidden || item.splitAway || item.splitRole ||
        gsItemsByBundle[item.bundleId] != item) return;
    CGSize scene = gsScaledScreenSize(1, item);
    if (scene.width <= 0 || scene.height <= 0) return;
    CGSize slot = cell.bounds.size;
    CGFloat scale = MIN(slot.width / scene.width, slot.height / scene.height);
    if (view.superview != cell.clip) [cell.clip insertSubview:view atIndex:0];
    view.bounds = (CGRect){CGPointZero, scene};
    view.center = CGPointMake(slot.width / 2, slot.height / 2);
    view.transform = CGAffineTransformMakeScale(scale, scale);
}

CGPoint GSScheduleAnchor(_G573996df *item, double *size) {
    _Ga28eeb66 *cell = GSCell(item);
    if (!cell) return gsPanelAnchorPoint(item, size);
    CGSize scene = gsScaledScreenSize(1, item);
    CGSize slot = cell.bounds.size;
    if (size) *size = MIN(slot.width, slot.height * scene.width / MAX(1, scene.height));
    id space = item.window.windowScene.coordinateSpace ?: UIScreen.mainScreen.fixedCoordinateSpace;
    return [cell convertPoint:CGPointMake(slot.width / 2, slot.height / 2) toCoordinateSpace:space];
}

static void GSShrink(_G573996df *item) {
    UIWindow *window = item.window;
    NSUInteger stamp = item.shelvedAt;
    _Ga28eeb66 *cell = GSCell(item);
    double width = 0;
    CGPoint point = GSScheduleAnchor(item, &width);
    CGFloat scale = width / MAX(1, item.content.bounds.size.width);
    BOOL fadeOnly = UIAccessibilityIsReduceMotionEnabled() || !cell ||
        !CGRectIntersectsRect(cell.frame, gsPanel.scroll.bounds);
    CGPoint center = window.center;
    [UIView animateWithDuration:fadeOnly ? .14 : .25 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction |
                UIViewAnimationOptionCurveEaseInOut animations:^{
        if (!fadeOnly) window.transform = CGAffineTransformScale(
            CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), scale, scale);
        window.alpha = 0;
    } completion:^(BOOL finished) {
        if (gsItemsByBundle[item.bundleId] != item || item.window != window || !item.minimized ||
            stamp != item.shelvedAt || GSCell(item) != cell) return;
        window.hidden = YES;
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1;
        if (!GSCanPresentFloatingUI()) return;
        if (gsDuckSchedule) GSAttach(GSCell(item));
        else gsLayoutSidebar(YES);
    }];
}

void GSScheduleShelve(_G573996df *item) {
    gsStopThrowing(item, NO);
    item.animSeq += 1;
    item.bump = CGPointZero;
    item.lift = 0;
    if (pending) { [pending addObject:item]; return; }
    gsRefreshPanelCells();
    gsPanel.scroll.contentOffset = CGPointZero;
    GSShrink(item);
    gsHaptic(NO);
}

static void GSPromote(_G573996df *main, BOOL reload) {
    if (pending || !gsDuckSchedule || gsSplitLaunchActive || !GSCanPresentFloatingUI() || !GSVisibleFloat(main)) return;
    BOOL replacing = GSCell(main) != nil;
    pending = [NSMutableArray array];
    for (_G573996df *old in gsItemsByBundle.allValues) {
        if (old == main || !GSVisibleFloat(old) || old.resizing || gsItemIsLocked(old)) continue;
        gsSetMinimized(old.bundleId, YES, nil, nil);
    }
    NSArray<_G573996df *> *batch = pending;
    pending = nil;
    // Reuse the tapped slot and its scroll position, even below the fold.
    if (replacing && batch.count == 1) batch.firstObject.shelvedAt = main.shelvedAt;
    if (batch.count || replacing || reload) gsRefreshPanelCells();
    if (batch.count && !replacing) gsPanel.scroll.contentOffset = CGPointZero;
    if (batch.count || replacing) {
        GSSchedulePlaceMain(main);
        gsLayoutFloatWindow(main);
    }
    for (_G573996df *old in batch) GSShrink(old);
}

void GSScheduleRaised(_G573996df *item) {
    if (!gsDuckSchedule || !item.window || item.minimized || item.splitRole || item.splitAway) return;
    if (!item.window.hidden && !item.duckOpenCallbacks) { GSPromote(item, NO); return; }
    // gsBuildFloatWindow raises before it unhides the window and resolves the launch.
    // Never unhide a failed launch, a stale instance, or a split transition here.
    NSUInteger seq = item.raisedAt;
    __weak _G573996df *weak = item;
    dispatch_async(dispatch_get_main_queue(), ^{
        _G573996df *ready = weak;
        if (ready && seq == gsRaiseSeq && ready.raisedAt == seq) GSPromote(ready, NO);
    });
}

void GSScheduleReload(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ GSScheduleReload(); }); return; }
    if (!gsDuckSchedule) {
        if (!usingRail) return;
        usingRail = NO;
        gsPanel.barArea.hidden = NO;
        gsPanel.expanded = NO;
        gsPanel.right = previousRight;
        gsPanel.y = previousY;
        gsPanel.scroll.alwaysBounceVertical = YES;
        gsPanel.scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic;
        gsPanel.scroll.contentOffset = CGPointZero;
        if (GSCanPresentFloatingUI()) gsRefreshPanelCells();
        else gsPanel.window.hidden = YES;
        return;
    }
    if (!GSCanPresentFloatingUI()) { gsPanel.window.hidden = YES; return; }
    _G573996df *main = nil;
    for (_G573996df *item in gsItemsByBundle.allValues)
        if (GSVisibleFloat(item) && (!main || item.raisedAt > main.raisedAt)) main = item;
    if (main) GSPromote(main, YES);
    else gsRefreshPanelCells(); // All shelved stays all shelved.
}

void GSScheduleLayout(_G554d6b94 *panel) {
    if (!usingRail) {
        usingRail = YES;
        previousRight = panel.right;
        previousY = panel.y;
        panel.seq += 1;
        panel.flashSeq += 1;
        panel.flashing = NO;
        panel.closing = NO;
        [panel.panel.layer removeAllAnimations];
        gsSidebarPanelResetAnimation(panel);
        panel.scroll.alwaysBounceVertical = NO;
        panel.scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        panel.scroll.contentOffset = CGPointZero;
    }
    panel.right = gsDuckRight;
    panel.barArea.hidden = YES;
    panel.expanded = panel.cells.count > 0 && GSCanPresentFloatingUI();
    panel.window.hidden = !panel.expanded;
    if (!panel.expanded) return;
    GSWindowLayout host = gsWindowGeom(panel.window);
    panel.hostSeen = host.orientation;
    GSRail r = GSMetrics(host.size);
    CGFloat stride = r.height + r.gap;
    CGFloat width = r.width + 8;
    CGFloat height = MIN((NSInteger)panel.cells.count, r.count) * stride - r.gap + 6;
    CGFloat x = panel.right ? host.size.width - width - r.edge + 4 : r.edge - 4;
    gsPlaceSidebarWindow(CGRectMake(x, r.top - 3, width, height), panel.window, panel.root);
    panel.panel.hidden = NO;
    panel.panel.frame = panel.root.bounds;
    panel.scroll.frame = panel.root.bounds;
    panel.contentH = stride * panel.cells.count - r.gap + 6;
    panel.scroll.contentSize = CGSizeMake(width, panel.contentH);
    CGFloat offset = MIN(panel.contentH - height, MAX(0, panel.scroll.contentOffset.y));
    if (offset != panel.scroll.contentOffset.y) panel.scroll.contentOffset = CGPointMake(0, offset);
    CGFloat y = 3;
    for (_Ga28eeb66 *cell in panel.cells) {
        cell.frame = CGRectMake(4, y, r.width, r.height);
        cell.clip.frame = cell.shield.frame = cell.bounds;
        CGFloat radius = MIN(12, r.height * .2);
        cell.clip.layer.cornerRadius = cell.shield.layer.cornerRadius = radius;
        GSApplyPreviewShadow(cell, cell.bounds, radius, YES);
        CGFloat half = r.width / 2;
        [cell.dots sizeToFit];
        cell.dots.center = CGPointMake(half, MIN(10, r.height * .17));
        cell.dotsBottom = MIN(24, floor(r.height * .38));
        cell.controls.center = CGPointMake(half, 13);
        CGFloat badge = r.height < 64 ? 0 : MIN(22, floor(r.height * .19));
        cell.badge.frame = CGRectMake(half - badge / 2, r.height - badge - 5, badge, badge);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        cell.ring.frame = cell.ringMask.frame = cell.bounds;
        cell.ringMask.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(cell.bounds, 1.5, 1.5)
                                                      cornerRadius:radius - 1.5].CGPath;
        CGFloat diagonal = ceil(hypot(r.width, r.height));
        cell.ringGradient.bounds = CGRectMake(0, 0, diagonal, diagonal);
        cell.ringGradient.position = CGPointMake(half, r.height / 2);
        [CATransaction commit];
        GSAttach(cell);
        y += stride;
    }
}
