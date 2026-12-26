#import "GraceSplit.h"
#import "GSScheduler.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "GSExternalKeyboard.h"


@interface NSObject (GSPrivate)
- (id)processState;
- (int)pid;
- (BOOL)isRunning;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
+ (id)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleId;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (void)activateApplication:(id)app;
- (NSString *)identifier;
- (id)settings;
- (NSInteger)taskState;
- (NSInteger)visibility;
- (BOOL)isForeground;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (double)statusBarHeight;
- (double)defaultStatusBarHeightForOrientation:(NSInteger)orientation;
- (CGRect)frame;
- (UIEdgeInsets)peripheryInsets;
- (void)fire:(id)sender;
@end

void gsReapDeadItems(void) {
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (gsItemsByBundle[item.bundleId] != item || item.duckOpenCallbacks) {
            continue; // The scene wait owns launch timeout and failure, not the reaper.
        }
        id processState = [item.app processState];
        int pid = (int)[processState pid];
        if (pid > 0 && gsTouchBridgeHasBundle(item.bundleId) && pid != gsTouchPidForBundle(item.bundleId)) {
            gsRecordFloatPid(item.bundleId, pid);
        }
        if (![processState isRunning]) {
            if (item.splitRole == 0 || !gsSplitTopBundleId || !gsSplitBottomBundleId) {
                gsCloseItem(item, NO);
            } else if (gsSplitHostActive && !gsSplitGestureArmed) {
                BOOL alive = gsIsSwitcherVisible();
                NSString *key = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId);
                if (!alive) {
                    gsSaveAndTeardownSplit();
                    id saved = gsSavedSplitGroup(key);
                    if (saved) {
                        gsOpenSplitPair(saved);
                    }
                } else {
                    gsLastSplitPairKey = key;
                    gsSaveAndTeardownSplit();
                }
            } else {
                gsLastSplitPairKey = [NSString stringWithFormat:@"%@|%@", gsSplitTopBundleId, gsSplitBottomBundleId];
                gsSaveAndTeardownSplit();
            }
        } else if (item.splitRole == 0 && gsAppIsForeground(item.bundleId)) {
            gsCloseItem(item, NO);
        }
    }
}

void gsSplitTick(void) {
    UIUserInterfaceStyle style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    NSInteger styleValue = style == UIUserInterfaceStyleDark ? 2 : 1;
    if (styleValue != gsKeyboardStyleValue) {
        BOOL hadStyle = gsKeyboardStyleValue >= 0;
        gsKeyboardStyleValue = styleValue;
        if (hadStyle) {
            NSMutableArray *scenes = [NSMutableArray array];
            for (_G573996df *item in [gsItemsByBundle allValues]) {
                GSApplyFloatShadow(item);
                if (item.scene) {
                    [scenes addObject:item.scene];
                }
            }
            if (gsPanel.window) gsLayoutSidebar(YES);
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                if (item.splitCover) {
                    gsSetSplitCover(item, YES);
                }
            }
            for (id scene in scenes) {
                if ([scene respondsToSelector:@selector(updateSettingsWithBlock:)]) {
                    @try {
                        [scene updateSettingsWithBlock:^(id settings) {
                            gsApplyInterfaceStyle(settings);
                        }];
                    } @catch (NSException *exception) {
                    }
                }
            }
        }
    }
    double now = CACurrentMediaTime();
    if (now - gsSplitTickAt < 0.04) {
        goto layoutItems;
    }
    gsSplitTickAt = now;
    gsHandleLayoutState(nil);
    if (!gsSplitTopBundleId) {
        goto layoutItems;
    }
    {
        NSString *key = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId);
        NSString *saved = gsSplitClipIdForPair(key);
        BOOL splitAlive = NO;
        if (!saved) {
            if (gsSplitHostActive) {
                gsSplitHostActive = NO;
            }
        } else if ([gsForegroundWebClipId() isEqualToString:saved]) {
            splitAlive = YES;
            if (!gsSplitHostActive) {
                gsSplitHostSynced = YES;
                gsSplitHostActive = YES;
                gsPendingSplitPairId = nil;
                gsHostRecoveryEstablished();
            }
        } else if (gsSplitHostActive) {
            gsSplitHostActive = NO;
        }
        gsUpdateStatusBarVisibility(NO);
        BOOL flagA = gsSwitcherTransitioning();
        BOOL flagB = gsIsSwitcherVisible();
        BOOL flagC = gsRetrySplitHostLaunch() || gsPendingSplitPair();
        BOOL anyAway = NO;
        for (NSInteger role = 1; role < 3; role++) {
            _G573996df *item = gsSplitItem(role);
            if (!item) {
                continue;
            }
            if (![[item.app processState] isRunning]) {
                continue;
            }
            BOOL known = gsAppIsForeground(item.bundleId);
            if (!known) {
                if (gsSplitAwaySince[role] == 0) {
                    gsSplitAwaySince[role] = now;
                }
            } else {
                gsSplitAwaySince[role] = 0;
                if (!item.splitAway && !flagC) {
                    if (!gsSplitGestureArmed && gsSplitTopBundleId) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(NO);
                    }
                    gsShelveSplitItem(item);
                    goto nextRole;
                }
            }
            if ((!known && item.splitAway) && !flagA && now - gsSplitAwaySince[role] > 0.5 &&
                now - gsDeletedItemAt > 1.0) {
                item.splitAway = NO;
                gsRecordFloatPid(item.bundleId, (int)[[item.app processState] pid]);
                item.orientation = 1;
                gsApplyOrientation(item);
                gsUpdateSceneSettings(item);
                item.sceneView = gsMakeSceneView(item);
                if (item.clip && item.sceneView) {
                    [item.clip insertSubview:item.sceneView atIndex:0];
                }
                if (item.splitCover) {
                    item.sceneView.hidden = YES;
                }
                if (item.clip && item.splitShot && !item.splitCover) {
                    UIImageView *shot = [[UIImageView alloc] initWithImage:item.splitShot];
                    shot.userInteractionEnabled = NO;
                    shot.frame = CGRectMake(0, 0, item.splitShot.size.width, item.splitShot.size.height);
                    [item.clip insertSubview:shot aboveSubview:item.sceneView];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000), dispatch_get_main_queue(), ^{
                        [UIView animateWithDuration:0.2 animations:^{
                            shot.alpha = 0;
                        } completion:^(BOOL finished) {
                            [shot removeFromSuperview];
                        }];
                    });
                }
                if (gsSplitGestureArmed) {
                    gsClearVisibleItemContainers();
                } else {
                    gsLayoutSplitItem(item);
                }
            }
        nextRole:
            anyAway = anyAway || item.splitAway;
            if (!gsSplitGestureArmed && !item.splitAway) {
                gsClearSceneBackground(item);
            }
        }
if (!gsSplitHostActive && !anyAway && !flagA) {
            if (flagC || gsOpeningSplitPair || flagB || gsSplitCardBundleId) {
                gsSplitAwayAt = 0;
            } else if (gsSplitAwayAt == 0) {
                gsSplitAwayAt = now;
            } else if (now - gsSplitAwayAt > 1.5) {
                gsSplitAwayAt = 0;
                gsSaveAndTeardownSplit();
                goto layoutItems;
            }
        } else {
            gsSplitAwayAt = 0;
        }
        if (gsSplitTopBundleId && !gsSplitGestureArmed) {
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                if (!item.scene || role == gsSplitMiniRole) {
                    continue;
                }
                if (gsSplitOrientationForItem(item) == item.orientation) {
                    NSString *identifier = [item.scene identifier];
                    NSInteger asked = gsDeviceOrientationForItem(item);
                    if (identifier && [gsSceneDeviceOrientations[identifier] integerValue] != asked) {
                        gsApplyOrientation(item);
                    }
                } else {
                    gsSetSplitCover(item, YES);
                    gsUpdateSceneSettings(item);
                    gsLayoutSplitItem(item);
                    __weak _G573996df *weakItem = item;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000), dispatch_get_main_queue(), ^{
                        _G573996df *strongItem = weakItem;
                        if (strongItem.splitRole != 0 && strongItem.splitRole != gsSplitMiniRole) {
                            gsSetSplitCover(strongItem, NO);
                        }
                    });
                }
            }
        }
        if (!gsSplitHostSynced) {
            if (now - gsSplitHostSyncAt > 5.0 && !gsSplitGestureArmed && now - gsSplitSyncAt > 30.0) {
                gsSplitSyncAt = now;
            }
        } else {
            if (splitAlive || (!flagB && !flagA)) {
                GSHostLayout host = gsCurrentGeometry();
                if (host.orientation != 0 && host.orientation != gsOrientation) {
                    if (!gsSplitGestureArmed && gsSplitTopBundleId) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(NO);
                    }
                    gsOrientation = host.orientation;
                    gsSplitHostCheckAt = now;
                    for (NSInteger role = 1; role < 3; role++) {
                        _G573996df *item = gsSplitItem(role);
                        if (item && !item.splitAway) {
                            gsUpdateSceneSettings(item);
                        }
                    }
                    gsClearVisibleItemContainers();
                }
            }
            BOOL stale = NO;
            if (splitAlive && !anyAway && !flagB && now - gsSplitGestureTime > 0.7 &&
                now - gsSplitHostCheckAt > 0.6 && !flagA) {
                stale = YES;
                gsSplitHostSyncPending = YES;
            }
            if (!gsSplitHostSyncPending && !gsSplitGestureArmed && !flagB && now - gsSplitGestureTime > 0.7) {
                goto layoutItems;
            }
            BOOL visible = NO;
            if (stale) {
                id containers = gsValueForKeySafe(gsSwitcherController, @"visibleItemContainers");
                UIView *pageView = nil;
                if ([containers isKindOfClass:[NSDictionary class]]) {
                    NSString *key = gsSplitClipIdForPair(gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId)) ?: @"";
                    UIView *found = nil;
                    for (id value in [containers allValues]) {
                        if ([value isKindOfClass:[UIView class]] && [value window]) {
                            NSString *name = gsWebClipIdFromLayout(gsValueForKeySafe(value, @"appLayout"));
                            if ([name isEqualToString:key]) {
                                found = value;
                                break;
                            }
                        }
                    }
                    if (found) {
                        pageView = gsValueForKeySafe(found, @"_pageView");
                    }
                }
                if (![pageView isKindOfClass:[UIView class]] || !pageView.window) {
                    visible = YES;
                } else {
                    CGRect rect = [pageView convertRect:pageView.bounds toView:nil];
                    CGSize screen = gsFixedSize();
                    visible = screen.width * screen.height * 0.9 <= rect.size.width * rect.size.height;
                }
            }
            if (gsSplitTopBundleId && gsSplitGestureArmed != !visible) {
                gsSplitGestureArmed = !visible;
                gsSetSplitWindowsVisible(visible);
            }
        }
    }
layoutItems:
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (!item.splitAway && item.window) {
            // gsApplyOrientation foregrounds the scene. Keep shelved content at its
            // last real orientation, and re-evaluate it only on explicit restore.
            if (gsDuckSchedule && !item.splitRole && (item.minimized || item.window.hidden ||
                                                     item.duckOpenCallbacks)) continue;
            GSWindowLayout layout = gsWindowGeom(item.window);
            NSInteger hostSeen = item.hostSeen;
            NSInteger orientation = gsPickOrientation(item, layout.orientation);
            if (orientation != item.orientation || layout.orientation != hostSeen) {
                if (gsDuckSchedule && !item.splitRole && !GSCanPresentFloatingUI()) {
                    item.hostSeen = hostSeen;
                    continue;
                }
                BOOL changed = orientation != item.orientation;
                if (layout.orientation != hostSeen || changed) GSKeyboardWillLayoutItem(item);
                item.orientation = orientation;
                if (!item.splitRole && layout.orientation != hostSeen) GSRestoreFloatLayout(item);
                if (changed) {
                    gsApplyOrientation(item);
                }
                [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                    gsLayoutFloatWindow(item);
                    if (item.minimized) {
                        gsLayoutSidebar(YES);
                    }
                } completion:nil];
            }
        }
    }
    if (gsPanel.window && !gsPanel.window.hidden) {
        GSHostLayout host = gsCurrentGeometry();
        if (host.orientation != gsPanel.hostSeen) {
            if (gsDuckSchedule) {
                // Keep the hit region and transformed preview in the same coordinate space.
                [UIView performWithoutAnimation:^{ gsLayoutSidebar(YES); }];
            } else {
                [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                    gsLayoutSidebar(YES);
                } completion:nil];
            }
        }
    }
    // Also run on the free-only goto layoutItems path, after legacy split work.
    GSKeyboardTick();
}

void gsSetMinimized(NSString *bundleId, BOOL minimized, NSNumber *right, NSNumber *y) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    UIWindow *window = item.window;
    if (!window || item.minimized == minimized) {
        return;
    }
    BOOL scheduled = gsDuckSchedule && !item.splitRole;
    if (scheduled && (!GSCanPresentFloatingUI() || item.splitAway || !item.sceneView || !item.scene ||
                      item.duckOpenCallbacks || gsSplitLaunchActive || [gsSplitLaunching containsObject:bundleId] ||
                      [gsSplitCardBundleId isEqualToString:bundleId] || (minimized && window.hidden))) return;
    if (minimized) {
        if (item.splitRole != 0) {
            gsTeardownSplit(NO);
        }
        if (gsItemIsLocked(item) && gsBridgeState(bundleId) != 1) {
            NSUInteger request = item.raisedAt;
            dispatch_async(dispatch_get_global_queue(25, 0), ^{
                BOOL ok = gsPingTouchBridge(bundleId, NO);
                dispatch_async(dispatch_get_main_queue(), ^{
                    _G573996df *current = gsItemsByBundle[bundleId];
                    if (current != item || current.window != window || current.minimized ||
                        current.raisedAt != request || scheduled != (gsDuckSchedule && !current.splitRole) ||
                        (scheduled && (!GSCanPresentFloatingUI() || window.hidden))) return;
                    if (ok && current && !gsItemIsLocked(current)) {
                        gsSetMinimized(bundleId, YES, right, y);
                    } else if (current) {
                        gsShowUnsupportedItem(current);
                    }
                });
            });
            return;
        }
        if (gsItemIsLocked(item)) {
            gsShowUnsupportedItem(item);
            return;
        }
        GSKeyboardWillMinimizeItem(item);
        [window.layer removeAnimationForKey:@"fd.shadowIn"];
    }
    if (!item.controls.hidden) {
        gsSetControlsVisible(item, NO);
    }
    __weak _G573996df *weakItem = item;
    if (!minimized) {
        double size = 0;
        CGPoint point = scheduled ? GSScheduleAnchor(item, &size) : gsPanelAnchorPoint(item, &size);
        BOOL freeRestore = !item.splitRole && !item.splitAway && !gsSplitLaunchActive &&
                           ![gsSplitLaunching containsObject:bundleId] && ![gsSplitCardBundleId isEqualToString:bundleId];
        BOOL reduceMotion = freeRestore && UIAccessibilityIsReduceMotionEnabled();
        // A quick reversal should start at the visible frame, not jump to the shelf first.
        CALayer *visible = freeRestore && !window.hidden ? window.layer.presentationLayer : nil;
        CGAffineTransform from = visible ? visible.affineTransform : CGAffineTransformIdentity;
        CGFloat alpha = visible ? visible.opacity : (size > 0 && !reduceMotion ? 1 : 0);
        CGPoint oldCenter = window.center;
        item.minimized = NO;
        [window.layer removeAllAnimations];
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1;
        item.awaitingFirstFrame = NO;
        if (freeRestore) GSRestoreFloatLayout(item);
        if (scheduled) {
            NSInteger orientation = gsPickOrientation(item, gsWindowGeom(window).orientation);
            if (orientation != item.orientation) {
                item.orientation = orientation;
                gsApplyOrientation(item);
            }
            // The source can still be in a rail cell while rotation was skipped.
            // Always reattach even if the original cell disappeared during a reload.
            if (item.sceneView.superview != item.clip) [item.clip insertSubview:item.sceneView atIndex:0];
            // Layout in the current host orientation before exposing the old hidden window.
            gsLayoutFloatWindow(item);
            window.hidden = NO;
            if (item.raisedAt && item.raisedAt == gsRaiseSeq) GSScheduleRaised(item);
            else gsRaiseItem(item);
        } else {
            gsLayoutFloatWindow(item);
            window.hidden = NO;
            gsRaiseItem(item);
            gsRefreshPanelCells();
            gsSetPanelExpanded(NO);
        }
        CGPoint center = window.center;
        if (reduceMotion) {
            from = CGAffineTransformIdentity;
        } else if (visible) {
            from.tx += oldCenter.x - center.x;
            from.ty += oldCenter.y - center.y;
        } else {
            CGFloat width = item.content.bounds.size.width;
            CGFloat scale = size > 0 && width > 0 ? size / width : 0.06;
            from = CGAffineTransformScale(
                CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), scale, scale);
        }
        window.transform = from;
        window.alpha = alpha;
        UIViewAnimationOptions options = freeRestore ?
            (UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction) : 0;
        [UIView animateWithDuration:(reduceMotion ? 0.14 : (freeRestore ? 0.28 : 0.34)) delay:0
            usingSpringWithDamping:(freeRestore ? 0.92 : 0.88) initialSpringVelocity:0 options:options animations:^{
            window.transform = CGAffineTransformIdentity;
            window.alpha = 1;
        } completion:nil];
    } else {
        if (scheduled) {
            item.minimized = YES;
            item.shelvedAt = ++gsShelveCounter;
            GSScheduleShelve(item);
            return;
        }
        NSUInteger count = gsMinimizedItems().count;
        _G554d6b94 *bar = gsSidebar();
        if (!right) {
            if (count == 0) {
                bar.right = item.spot.x >= 0.5;
            }
        } else {
            bar.right = right.boolValue;
            bar.y = y.doubleValue;
        }
        item.minimized = YES;
        item.shelvedAt = ++gsShelveCounter;
        gsRefreshPanelCells();
        CGPoint point = gsPanelAnchorPoint(item, NULL);
        CGPoint center = window.center;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            window.transform = CGAffineTransformScale(
                CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), 0.06, 0.06);
            window.alpha = 0;
        } completion:^(BOOL finished) {
            _G573996df *strongItem = weakItem;
            if (strongItem.minimized && strongItem.window == window) {
                window.hidden = YES;
                window.transform = CGAffineTransformIdentity;
                window.alpha = 1;
                gsRefreshPanelCells();
                gsHaptic(NO);
                if (!gsPanel.expanded) {
                    [UIView animateWithDuration:0.12 animations:^{
                        gsSidebarFlashBar(gsPanel);
                    }];
                }
            }
        }];
    }
}

void gsCloseItemForBundle(NSString *bundleId) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    if (item) {
        gsCloseItem(item, YES);
    }
}

void gsCloseItem(_G573996df *item, BOOL background) {
    if (!item || gsItemsByBundle[item.bundleId] != item) return;
    if (!item.window && item.duckOpenCallbacks && !item.scene) {
        [gsItemsByBundle removeObjectForKey:item.bundleId];
        GSResolveFloatLaunch(item, @"打开过程中被关掉了");
        return;
    }
    // Restore the live keyboard while the scene and its original parent still exist.
    GSKeyboardWillRemoveItem(item);
    if (item.splitRole != 0) {
        gsTeardownSplit(!gsSplitGestureArmed);
    }
    if (gsItemsByBundle[item.bundleId] != item) return;
    [gsItemsByBundle removeObjectForKey:item.bundleId];
    NSString *identifier = [item.scene identifier];
    if (identifier) {
        [gsSceneOrientations removeObjectForKey:identifier];
        [gsSceneSettingsValues removeObjectForKey:identifier];
    }
    gsRecordFloatPid(item.bundleId, 0);
    if ([item.underLock respondsToSelector:@selector(invalidate)]) {
        [item.underLock invalidate];
    }
    item.underLock = nil;
    gsInvalidateSceneView(item.sceneView);
    UIWindow *window = item.window;
    if (item.window) {
        [UIView animateWithDuration:0.2 animations:^{
            window.alpha = 0;
            window.transform = CGAffineTransformMakeScale(0.85, 0.85);
        } completion:^(BOOL finished) {
            window.hidden = YES;
        }];
    }
    if (background && item.scene && !gsAppIsForeground(item.bundleId)) {
        [item.scene updateSettingsWithBlock:^(id settings) {
            [settings setForeground:NO];
            if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
                [settings setBackgrounded:YES];
            }
        }];
    }
    gsRefreshPanelCells();
    if (gsItemsByBundle.count == 0) {
        [gsReapTimer invalidate];
        gsReapTimer = nil;
        [gsSplitTickTimer invalidate];
        gsSplitTickTimer = nil;
    }
}

BOOL gsRecentlyClosed(NSString *bundleId) {
    if (!bundleId.length) {
        return NO;
    }
    @synchronized ([_G67543cb4 class]) {
        NSDate *date = gsClosedDates[bundleId];
        return date && date.timeIntervalSinceNow > -4.0;
    }
}

void gsOpenApplication(NSString *bundleId) {
    if (!bundleId.length) {
        return;
    }
    char name[23];
    const unsigned char bytes[] = {0x5e, 0x8e, 0xe9, 0x03, 0x4e, 0x65, 0xbd, 0xfc, 0x0b, 0x41,
                                   0x69, 0xa4, 0xf8, 0x36, 0x43, 0x85, 0xa9, 0xfe, 0x28, 0x42,
                                   0x8d, 0xdc};
    for (NSInteger i = 0; i < 22; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x35 + 0x12));
    }
    name[22] = 0;
    BOOL opened = NO;
    @try {
        NSString *className = [NSString stringWithUTF8String:name];
        memset(name, 0, 23);
        id workspace = [NSClassFromString(className) defaultWorkspace];
        opened = [workspace respondsToSelector:@selector(openApplicationWithBundleID:)] &&
                 [workspace openApplicationWithBundleID:bundleId];
    } @catch (NSException *exception) {
    }
    if (!opened) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id controller = [NSClassFromString(gsApplicationControllerClassName()) sharedInstance];
            id app = [controller applicationWithBundleIdentifier:bundleId];
            char name2[15];
            const unsigned char bytes2[] = {0x36, 0x6e, 0xa6, 0xf3, 0xc2, 0x27, 0x61,
                                            0xa2, 0xef, 0x0b, 0x47, 0x9e, 0xdc, 0xf2};
            for (NSInteger i = 0; i < 14; i++) {
                name2[i] = (char)(bytes2[i] ^ (i * -0x39 + 0x65));
            }
            name2[14] = 0;
            NSString *className2 = [NSString stringWithUTF8String:name2];
            memset(name2, 0, 15);
            id manager = [NSClassFromString(className2) sharedInstance];
            if (app && [manager respondsToSelector:@selector(activateApplication:)]) {
                [manager activateApplication:app];
            }
        });
    }
}

void gsCloseAndRelaunch(NSString *bundleId) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    if (!item) {
        return;
    }
    @synchronized ([_G67543cb4 class]) {
        if (!gsClosedDates) {
            gsClosedDates = [NSMutableDictionary dictionary];
        }
        gsClosedDates[bundleId] = [NSDate date];
    }
    gsCloseItem(item, NO);
    dispatch_async(dispatch_get_global_queue(25, 0), ^{
        gsOpenApplication(bundleId);
    });
}

static NSMutableDictionary *gsItemState(_G573996df *item) {
    id processState = [item.app processState];
    id settings = [item.scene settings];
    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    state[@"task_state"] = @([processState taskState]);
    state[@"visibility"] = @([processState visibility]);
    state[@"process_foreground"] = @([processState isForeground]);
    state[@"scene_foreground"] = @([settings isForeground]);
    char name[10];
    const unsigned char bytes[] = {0xdd, 0x31, 0x72, 0xa8, 0xf6, 0x77, 0x9d, 0xca, 0x0b};
    for (NSInteger i = 0; i < 9; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x49 + 0xa8));
    }
    name[9] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:name];
    memset(name, 0, 10);
    SEL selector = NSSelectorFromString(selectorName);
    if ([settings respondsToSelector:selector]) {
        state[@"under_lock"] = @(((BOOL (*)(id, SEL))objc_msgSend)(settings, selector));
    }
    state[@"ignore_lock"] = @(item.underLock != nil);
    state[@"bridge"] = @(gsBridgeState(item.bundleId));
    if ([settings respondsToSelector:@selector(safeAreaInsetsPortrait)]) {
        state[@"safe_portrait"] = NSStringFromUIEdgeInsets([settings safeAreaInsetsPortrait]);
    }
    if ([settings respondsToSelector:@selector(statusBarHeight)]) {
        state[@"status_bar"] = @([settings statusBarHeight]);
    }
    if ([settings respondsToSelector:@selector(defaultStatusBarHeightForOrientation:)]) {
        state[@"default_bar"] = @([settings defaultStatusBarHeightForOrientation:1]);
    }
    if ([settings respondsToSelector:@selector(frame)]) {
        state[@"scene_frame"] = NSStringFromCGRect([settings frame]);
    }
    if (gsFullInsetsFrom) {
        state[@"full_insets_from"] = gsFullInsetsFrom;
    }
    if ([settings respondsToSelector:@selector(peripheryInsets)]) {
        state[@"periphery"] = NSStringFromUIEdgeInsets([settings peripheryInsets]);
    }
    return state;
}

int gsItemInfo(NSString *bundleId, NSDictionary **info) {
    __block NSDictionary *result = nil;
    __block int pid = 0;
    int storedPid = gsTouchPidForBundle(bundleId);
    void (^block)(void) = ^{
        _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
        if (!item) {
            result = @{@"window": @NO};
        } else {
            pid = (int)[[item.app processState] pid];
            result = @{
                @"window": [NSNumber numberWithInt:(item.window != nil)],
                @"live_pid": @(pid),
                @"minimized": @(item.minimized),
                @"scene": item.scene ? @YES : @NO,
                @"state": gsItemState(item),
            };
            if (pid > 0 && storedPid > 0 && pid != storedPid) {
                gsRecordFloatPid(bundleId, pid);
            }
        }
    };
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
    if (info) {
        NSMutableDictionary *copy = [result mutableCopy];
        copy[@"stored_pid"] = @(storedPid);
        *info = copy;
    }
    return pid;
}

NSArray *gsItemsSnapshot(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (!item.window) {
            continue;
        }
        CGRect bounds = item.window.bounds;
        CGPoint center = item.window.center;
        CGRect frame = CGRectInset(CGRectMake(center.x - bounds.size.width * 0.5,
                                              center.y - bounds.size.height * 0.5,
                                              bounds.size.width, bounds.size.height), 28, 28);
        NSString *orientation = @"unknown";
        if (item.orientation >= 1 && item.orientation <= 4) {
            static NSString *const names[] = {@"portrait", @"portrait_upside_down",
                                              @"landscape_right", @"landscape_left"};
            orientation = names[item.orientation - 1];
        }
        NSString *split = item.splitRole == 1 ? @"top" : item.splitRole == 2 ? @"bottom" : @"";
        [items addObject:@{
            @"bundle_id": item.bundleId,
            @"pid": @((int)[[item.app processState] pid]),
            @"frame": @{
                @"x": @(frame.origin.x),
                @"y": @(center.y - bounds.size.height * 0.5),
                @"width": @(bounds.size.width),
                @"height": @(bounds.size.height),
            },
            @"scale": @(item.scale),
            @"orientation": orientation,
            @"minimized": @(item.minimized),
            @"split": split,
            @"state": gsItemState(item),
        }];
    }
    return items;
}

NSString *gsKeyboardHostClassName(void) {
    char name[25];
    const unsigned char bytes[] = {0x79, 0x78, 0x7d, 0x70, 0x27, 0x30, 0x32, 0x38, 0x3f, 0x17,
                                   0x08, 0x3f, 0x1b, 0xf8, 0xed, 0xfd, 0xde, 0xf2, 0xd7, 0xdf,
                                   0xe4, 0xd0, 0xa5, 0xb0};
    for (NSInteger i = 0; i < 24; i++) {
        name[i] = (char)(bytes[i] ^ (i * 7 + 0x26));
    }
    name[24] = 0;
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, 25);
    return result;
}

_G573996df *gsSplitItem(NSInteger role) {
    NSString *bundleId = role == 1 ? gsSplitTopBundleId : role == 2 ? gsSplitBottomBundleId : nil;
    return bundleId ? gsItemsByBundle[bundleId] : nil;
}

void gsUpdateWindowLevels(void) {
    NSArray *items = [[gsItemsByBundle allValues] sortedArrayUsingComparator:^NSComparisonResult(
        _G573996df *a, _G573996df *b) {
        BOOL aShelved = gsItemIsLocked(a);
        BOOL bShelved = gsItemIsLocked(b);
        if (aShelved == bShelved) {
            if (a.raisedAt < b.raisedAt) {
                return NSOrderedAscending;
            }
            return a.raisedAt > b.raisedAt ? NSOrderedDescending : NSOrderedSame;
        }
        return aShelved ? NSOrderedDescending : NSOrderedAscending;
    }];
    NSUInteger index = 0;
    for (_G573996df *item in items) {
        if (!item.window) {
            continue;
        }
        double level;
        if (item.splitRole == 0) {
            level = UIWindowLevelStatusBar + 20.0 + 0.01 * index++;
        } else {
            double offset = gsSplitEnabled ? 1.5 : 0.1;
            if (item.splitRole != gsFocusedSplitRole) {
                offset = 0;
            }
            level = UIWindowLevelStatusBar - 2.0 + offset;
        }
        if (item.window.windowLevel != level) {
            item.window.windowLevel = level;
        }
    }
}

void gsLayoutKeyboardHost(_G573996df *item) {
    GSExternalLayoutKeyboardHost(item);
}

void gsHideKbModeList(void) {
    [[gsKeyboardRoot viewWithTag:30] removeFromSuperview];
}
