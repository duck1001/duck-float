#import "GraceSplit.h"
#import "GSFloatFeatures.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>

BOOL gsPrefFloatOnly = YES;
BOOL gsDuckClassic = NO, gsDuckSchedule = YES, gsDuckRight = NO;
BOOL gsDuckTapClose = YES, gsDuckCorner = YES, gsDuckBottom = YES, gsDuckKeep = YES, gsDuckCenter = YES;
NSInteger gsDuckCount = 4, gsDuckNotch = 50;
static NSString *const GSDomain = @"com.duck.splitview";
static NSDictionary *GSFeaturePrefs;
static NSMutableDictionary *GSLayoutStore;
static NSMutableDictionary<NSString *, NSMutableArray *> *GSOpenRequests;
static NSMutableArray<NSString *> *GSHiddenGroup;
static NSString *GSLastFloat;
static void FDInitLayout(void);

static id GSPref(NSString *key, id fallback) {
    id value = GSFeaturePrefs[key];
    return value ?: fallback;
}
static double GSNumber(NSString *key, double fallback, double minimum, double maximum) {
    id value = GSPref(key, @(fallback));
    double number = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : fallback;
    return GSFiniteClamp(number, fallback, minimum, maximum);
}
static UIColor *GSColor(NSString *text, UIColor *fallback) {
    if (![text isKindOfClass:NSString.class]) return fallback;
    NSString *hex = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([hex hasPrefix:@"#"]) hex = [hex substringFromIndex:1];
    if (hex.length != 6) return fallback;
    unsigned int rgb = 0;
    NSScanner *scanner = [NSScanner scannerWithString:hex];
    if (![scanner scanHexInt:&rgb] || !scanner.isAtEnd) return fallback;
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                          green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}
void GSReloadFeaturePreferences(void) {
    CFStringRef domain = (__bridge CFStringRef)GSDomain;
    CFPreferencesAppSynchronize(domain);
    CFDictionaryRef values = CFPreferencesCopyMultiple(NULL, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    GSFeaturePrefs = CFBridgingRelease(values) ?: @{};
    gsPrefFloatOnly = YES;
    gsDuckClassic = GSNumber(@"duckClassic", 0, 0, 1) != 0;
    BOOL gestures = !gsDuckClassic && gsPrefEnabled;
    gsDuckSchedule = gestures && GSNumber(@"duckSchedule", 1, 0, 1) != 0;
    gsDuckRight = GSNumber(@"duckRight", 0, 0, 1) != 0;
    gsDuckCount = (NSInteger)GSNumber(@"duckCount", 4, 2, 8);
    gsDuckNotch = (NSInteger)round(GSNumber(@"duckNotch", 50, 0, 80));
    gsDuckTapClose = gsPrefEnabled && GSNumber(@"duckTapClose", 1, 0, 1) != 0;
    gsDuckCorner = gestures && GSNumber(@"duckCorner", 1, 0, 1) != 0;
    gsDuckBottom = gestures && GSNumber(@"duckBottom", 1, 0, 1) != 0;
    gsDuckKeep = GSNumber(@"duckKeep", 1, 0, 1) != 0;
    gsDuckCenter = GSNumber(@"duckCenter", 1, 0, 1) != 0;
    FDInitLayout();
}
BOOL GSDeviceIsLocked(void) {
    // Fail closed on unsupported systems. Never infer unlock from a hosted scene or bridge state.
    Class cls = NSClassFromString(@"SBLockScreenManager");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    id manager = [cls respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(cls, shared) : nil;
    BOOL known = NO;
    for (NSString *name in @[@"isUILocked", @"isPasscodeLocked"]) {
        SEL selector = NSSelectorFromString(name);
        if ([manager respondsToSelector:selector]) {
            known = YES;
            if (((BOOL (*)(id, SEL))objc_msgSend)(manager, selector)) return YES;
        }
    }
    return !known;
}
BOOL GSCanPresentFloatingUI(void) {
    return NSThread.isMainThread && gsPrefEnabled && !GSDeviceIsLocked();
}

void GSApplyPreviewShadow(UIView *view, CGRect contentRect, CGFloat cornerRadius, BOOL shelf) {
    if (!view || CGRectIsEmpty(contentRect) || !isfinite(contentRect.size.width) || !isfinite(contentRect.size.height)) return;
    if (shelf) {
        view.layer.shadowOpacity = 0;
        view.layer.shadowPath = nil;
        return;
    }
    BOOL dark = view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    BOOL separate = dark && [GSPref(@"shadowDarkSeparate", @NO) boolValue];
    double opacity = GSNumber(separate ? @"shadowDarkOpacity" : @"shadowOpacity", 0.35, 0, 1);
    UIColor *color = GSColor(GSPref(separate ? @"shadowDarkColor" : @"shadowColor", @"#000000"), UIColor.blackColor);
    double spread = GSNumber(@"shadowSpread", 0, -8, 24);
    CGRect pathRect = CGRectInset(contentRect, -spread, -spread);
    if (CGRectIsEmpty(pathRect)) pathRect = CGRectInset(contentRect, contentRect.size.width * .49, contentRect.size.height * .49);
    double radius = GSShadowExpandedRadius(cornerRadius, spread, pathRect.size.width, pathRect.size.height);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.layer.shadowColor = color.CGColor;
    view.layer.shadowRadius = GSNumber(@"shadowBlur", 14, 0, 40);
    view.layer.shadowOffset = CGSizeMake(GSNumber(@"shadowOffsetX", 0, -30, 30),
                                        GSNumber(@"shadowOffsetY", 6, -30, 30));
    view.layer.shadowOpacity = [GSPref(@"shadowEnabled", @YES) boolValue] ? opacity : 0;
    view.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:pathRect cornerRadius:radius].CGPath;
    [CATransaction commit];
}
void GSApplyFloatShadow(_G573996df *item) {
    if (!item.window || !item.clip) return;
    if (item.splitRole || item.minimized || item.awaitingFirstFrame) {
        item.window.layer.shadowOpacity = 0;
        return;
    }
    CGRect rect = [item.clip convertRect:item.clip.bounds toView:item.window];
    GSApplyPreviewShadow(item.window, rect, item.clip.layer.cornerRadius, NO);
    if (item.raisedAt != gsRaiseSeq) item.window.layer.shadowOpacity *= GSNumber(@"shadowInactiveFactor", 1, 0, 1);
}

// Main-window layout only. One orientation is independent of both the other
// orientation and the scene's own rotation policy. No application identifiers.
static NSString *const FDLayoutPath = @"/var/mobile/Documents/memory.txt";
static NSString *const FDLayoutFormat = @"FloatDock.layout.v1";
static NSString *const FDLayoutPref = @"floatDockMainLayout";
static dispatch_queue_t FDLayoutQueue;
static NSUInteger FDRevision;

static NSDictionary *FDReadDocument(void) {
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:FDLayoutPath error:nil];
    if (!attrs || ![attrs[NSFileType] isEqual:NSFileTypeRegular] || [attrs fileSize] > 4096) return nil;
    NSData *data = [NSData dataWithContentsOfFile:FDLayoutPath];
    id doc = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"format"] isEqual:FDLayoutFormat] ||
        ![doc[@"layouts"] isKindOfClass:NSDictionary.class]) return nil;
    return doc;
}
static void FDPersistLayout(void) {
    NSUInteger revision = ++FDRevision;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (revision != FDRevision) return;
        NSDictionary *state = @{ @"format":FDLayoutFormat, @"layouts":[GSLayoutStore copy],
                                 @"revision":NSUUID.UUID.UUIDString };
        dispatch_async(FDLayoutQueue, ^{
            // Fallback for environments where Documents is unavailable. No disk I/O while panning.
            CFPreferencesSetAppValue((__bridge CFStringRef)FDLayoutPref, (__bridge CFPropertyListRef)state,
                                     (__bridge CFStringRef)GSDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)GSDomain);
            NSFileManager *fm = NSFileManager.defaultManager;
            NSDictionary *attrs = [fm attributesOfItemAtPath:FDLayoutPath error:nil];
            if (attrs && !FDReadDocument()) return; // Never replace somebody else's memory.txt.
            NSData *data = [NSJSONSerialization dataWithJSONObject:state options:NSJSONWritingPrettyPrinted error:nil];
            if (!data) return;
            [fm createDirectoryAtPath:FDLayoutPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            [data writeToFile:FDLayoutPath options:attrs ? NSDataWritingAtomic : NSDataWritingWithoutOverwriting error:nil];
        });
    });
}
static void FDInitLayout(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        FDLayoutQueue = dispatch_queue_create("com.duck.splitview.layout", DISPATCH_QUEUE_SERIAL);
        GSLayoutStore = [NSMutableDictionary dictionary];
        NSDictionary *fallback = GSPref(FDLayoutPref, nil);
        if (![fallback isKindOfClass:NSDictionary.class] || ![fallback[@"format"] isEqual:FDLayoutFormat]) fallback = nil;
        NSDictionary *doc = FDReadDocument();
        if (fallback && ![fallback[@"revision"] isEqual:doc[@"revision"]]) doc = fallback;
        NSDictionary *saved = doc[@"layouts"];
        for (NSString *key in @[@"portrait", @"landscape"]) {
            id value = [saved isKindOfClass:NSDictionary.class] ? saved[key] : nil;
            if (![value isKindOfClass:NSDictionary.class]) continue;
            BOOL valid = YES;
            for (NSString *field in @[@"x", @"y", @"scale"]) {
                id n = value[field];
                if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue])) valid = NO;
            }
            if (valid) GSLayoutStore[key] = @{@"x":value[@"x"], @"y":value[@"y"], @"scale":value[@"scale"]};
        }
        static int reset;
        notify_register_dispatch("com.duck.splitview.layoutreset", &reset, dispatch_get_main_queue(), ^(__unused int token) {
            [GSLayoutStore removeAllObjects];
            FDPersistLayout();
        });
    });
}
static NSString *FDLayoutKey(void) {
    CGSize host = gsCurrentGeometry().bounds.size;
    return host.width > host.height ? @"landscape" : @"portrait";
}
static NSDictionary *FDMainPosition(_G573996df *item) {
    return @{@"x":@(GSFiniteClamp(item.spot.x,.5,0,1)), @"y":@(GSFiniteClamp(item.spot.y,.5,0,1)),
             @"scale":@(GSFiniteClamp(item.wantScale,.55,.25,.7))};
}
void GSRestoreFloatLayout(_G573996df *item) {
    if (!item.window || item.splitRole || item.minimized || item.splitAway) return;
    FDInitLayout();
    NSString *key = FDLayoutKey();
    BOOL remember = [GSPref(@"rememberFloatLayout", @YES) boolValue];
    NSDictionary *layout = remember ? GSLayoutStore[key] : nil;
    if (layout) {
        item.spot = CGPointMake(GSFiniteClamp([layout[@"x"] doubleValue],.5,0,1),
                                GSFiniteClamp([layout[@"y"] doubleValue],.5,0,1));
        item.wantScale = GSFiniteClamp([layout[@"scale"] doubleValue],.55,.25,.7);
    } else if (remember || item.duckOpenCallbacks) {
        if (gsDuckCenter || !item.duckOpenCallbacks) item.spot = CGPointMake(.5,.5);
        item.wantScale = gsPrefFloatScale;
    }
}
void GSSaveFloatLayout(_G573996df *item) {
    if (!item.window || item.window.hidden || item.minimized || item.splitAway || item.splitRole ||
        item.duckOpenCallbacks || item.resizing || item.lift || gsItemsByBundle[item.bundleId] != item ||
        ![GSPref(@"rememberFloatLayout", @YES) boolValue] || !GSCanPresentFloatingUI()) return;
    FDInitLayout();
    NSString *key = FDLayoutKey();
    NSDictionary *pos = FDMainPosition(item);
    if ([GSLayoutStore[key] isEqual:pos]) return;
    GSLayoutStore[key] = pos;
    FDPersistLayout();
}

void GSResolveFloatLaunch(_G573996df *item, NSString *error) {
    NSArray *callbacks = [item.duckOpenCallbacks copy];
    item.duckOpenCallbacks = nil; // Detach first: a completion may immediately open a new scene.
    if (!error && item.window && !item.window.hidden && !item.minimized && !item.splitRole &&
        [GSPref(@"rememberFloatLayout", @YES) boolValue] && !GSLayoutStore[FDLayoutKey()]) {
        GSSaveFloatLayout(item); // seed once; never replace on automatic demotion
    }
    for (void (^callback)(NSString *) in callbacks) {
        NSString *result = error;
        if (!result && (!GSCanPresentFloatingUI() || !item.window ||
                        gsItemsByBundle[item.bundleId] != item)) result = @"浮窗已关闭或设备已锁定";
        callback(result);
    }
}

void GSInvalidateFloatRequests(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ GSInvalidateFloatRequests(); }); return; }
    NSString *reason = @"窗口请求已取消或设备已锁定";
    NSDictionary *groups = [GSOpenRequests copy];
    [GSOpenRequests removeAllObjects];
    for (_G573996df *item in [gsItemsByBundle.allValues copy]) {
        if (item.window || !item.duckOpenCallbacks || gsItemsByBundle[item.bundleId] != item) continue;
        if (item.scene) gsCloseItem(item, YES);
        else [gsItemsByBundle removeObjectForKey:item.bundleId];
        GSResolveFloatLaunch(item, reason);
    }
    for (NSArray *batch in groups.allValues) {
        for (void (^callback)(NSString *) in batch) callback(reason);
    }
    GSArcDismiss();
    GSKeyboardTick();
}

static void GSFinishOpen(NSString *bundleId, NSMutableArray *batch, NSString *error) {
    // Identity, not just bundle ID: a late completion cannot consume a later request.
    if (!batch || GSOpenRequests[bundleId] != batch) return;
    NSArray *callbacks = [batch copy];
    [GSOpenRequests removeObjectForKey:bundleId];
    if (!error) GSLastFloat = [bundleId copy];
    for (void (^callback)(NSString *) in callbacks) callback(error);
}
static void GSOpenAttempt(NSString *bundleId, CGPoint point, NSInteger remaining, NSMutableArray *batch) {
    if (GSOpenRequests[bundleId] != batch) return;
    if (!GSCanPresentFloatingUI()) { GSFinishOpen(bundleId, batch, @"当前无法显示浮窗，请先解锁并启用 FloatDock"); return; }
    _G573996df *item = gsItemsByBundle[bundleId];
    if (!item && gsAppIsForeground(bundleId)) {
        if (remaining <= 0) { GSFinishOpen(bundleId, batch, @"App 尚未完成前后台切换，请稍后重试"); return; }
        if (remaining == 24 || remaining == 12) gsScheduleHomePress();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            GSOpenAttempt(bundleId, point, remaining - 1, batch);
        });
        return;
    }
    if (item.window && !item.duckOpenCallbacks) {
        if (item.splitAway) { GSFinishOpen(bundleId, batch, @"该 App 暂时不可用"); return; }
        if (item.splitRole) gsTeardownSplit(NO);
        if (item.splitAway || gsItemsByBundle[bundleId] != item) {
            GSFinishOpen(bundleId, batch, @"该 App 正在切换窗口，请稍后重试"); return;
        }
        if (item.minimized) gsSetMinimized(bundleId, NO, nil, nil);
        gsRaiseItem(item);
        item.window.alpha = 1;
        item.window.hidden = NO;
        GSFinishOpen(bundleId, batch, nil);
        return;
    }
    gsOpenFloatWindow(point, bundleId, ^(NSString *error) {
        if (error || GSOpenRequests[bundleId] != batch) { GSFinishOpen(bundleId, batch, error); return; }
        _G573996df *opened = gsItemsByBundle[bundleId];
        if (!opened.window || opened.splitAway || !GSCanPresentFloatingUI()) {
            GSFinishOpen(bundleId, batch, @"目标窗口当前不可用"); return;
        }
        // A legacy launch may have temporarily hidden a newly built view for
        // its transition. Do not report an invisible window as a successful open.
        if (opened.window.hidden && !opened.splitRole && !opened.minimized) {
            if ([gsSplitCardBundleId isEqualToString:bundleId] || gsAppIsForeground(bundleId)) {
                GSFinishOpen(bundleId, batch, @"该 App 正在切换模式，请稍后重试"); return;
            }
            opened.window.alpha = 1;
            opened.window.hidden = NO;
        }
        GSFinishOpen(bundleId, batch, nil);
    });
}

static _G573996df *GSLatestItem(BOOL includeMinimized) {
    _G573996df *best = nil;
    for (_G573996df *item in gsItemsByBundle.allValues) {
        if (!item.window || item.splitRole || item.splitAway || item.duckOpenCallbacks ||
            (!includeMinimized && (item.minimized || item.window.hidden))) continue;
        if (!best || best.raisedAt < item.raisedAt) best = item;
    }
    return best;
}
void GSPerformAction(NSString *action, NSString *bundleId, CGPoint point, void (^completion)(NSString *)) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ GSPerformAction(action, bundleId, point, completion); });
        return;
    }
    void (^finish)(NSString *) = ^(NSString *error) {
        if (completion) completion(error);
        else if (error.length) gsShowToast(error, 0, 3);
    };
    if (!GSCanPresentFloatingUI()) { finish(@"请先解锁并启用 FloatDock"); return; }
    NSString *target = [bundleId isKindOfClass:NSString.class] ? bundleId : nil;
    if ([target isEqualToString:@"current"]) target = gsForegroundBundleId();
    if ([target isEqualToString:@"last"]) target = GSLastFloat ?: GSLatestItem(YES).bundleId;
    if ([action isEqualToString:@"hideAll"]) {
        NSMutableArray *hidden = GSHiddenGroup ?: [NSMutableArray array];
        for (_G573996df *item in [gsItemsByBundle.allValues copy]) {
            if (!item.window || item.splitRole || item.minimized) continue;
            if (![hidden containsObject:item.bundleId]) [hidden addObject:item.bundleId];
            gsSetMinimized(item.bundleId, YES, nil, nil);
        }
        GSHiddenGroup = hidden;
        finish(nil); return;
    }
    if ([action isEqualToString:@"restoreAll"]) {
        for (NSString *identifier in [GSHiddenGroup copy]) {
            _G573996df *item = gsItemsByBundle[identifier];
            if (item.window && item.minimized) gsSetMinimized(identifier, NO, nil, nil);
        }
        GSHiddenGroup = nil;
        finish(nil); return;
    }
    if ([action isEqualToString:@"showShelf"]) {
        if (!gsMinimizedItems().count) { finish(@"收纳条中还没有窗口"); return; }
        gsLayoutSidebar(YES);
        gsSetPanelExpanded(YES);
        finish(nil); return;
    }
    if ([action isEqualToString:@"restoreLast"]) {
        target = GSLatestItem(YES).bundleId;
        if (!target.length) { finish(@"还没有可恢复的浮窗"); return; }
        action = @"present";
    }
    if (!target.length) target = ([action isEqualToString:@"present"] || [action isEqualToString:@"split"])
        ? gsForegroundBundleId() : GSLatestItem(NO).bundleId;
    if (!target.length || [@[@"com.apple.springboard", @"com.apple.backboardd"] containsObject:target]) {
        finish(@"没有可用的目标 App"); return;
    }
    _G573996df *item = gsItemsByBundle[target];
    if ([action isEqualToString:@"toggle"]) {
        if (item.window && !item.minimized) { gsSetMinimized(target, YES, nil, nil); finish(nil); return; }
        action = @"present";
    }
    if ([action isEqualToString:@"minimize"] || [action isEqualToString:@"close"] || [action isEqualToString:@"fullscreen"]) {
        if (!item.window && ![action isEqualToString:@"fullscreen"]) { finish(@"目标 App 没有浮窗"); return; }
        if ([action isEqualToString:@"minimize"]) gsSetMinimized(target, YES, nil, nil);
        else if ([action isEqualToString:@"close"]) gsCloseBundle(target);
        else if (item.window) gsCloseAndRelaunch(target);
        else gsOpenApplication(target);
        finish(nil); return;
    }
    if ([action isEqualToString:@"split"] && !gsPrefFloatOnly) {
        NSString *foreground = gsForegroundBundleId();
        if (foreground.length && ![foreground isEqualToString:target]) {
            NSString *partner = [foreground copy];
            GSPerformAction(@"present", target, point, ^(NSString *error) {
                if (error) { finish(error); return; }
                if (!GSCanPresentFloatingUI()) { finish(@"当前无法显示浮窗"); return; }
                if (gsPrefFloatOnly) { finish(nil); return; } // the requested free window already exists
                GSSwitchSplitWithResult(target, partner, YES, finish);
            });
            return;
        }
        action = @"present";
    } else if ([action isEqualToString:@"split"]) action = @"present";
    if (![action isEqualToString:@"present"]) { finish(@"不支持的浮窗动作"); return; }
    if (!isfinite(point.x) || !isfinite(point.y) || CGPointEqualToPoint(point, CGPointZero)) {
        CGSize size = UIScreen.mainScreen.bounds.size;
        point = CGPointMake(size.width * .5, size.height * .5);
    }
    if (!GSOpenRequests) GSOpenRequests = [NSMutableDictionary dictionary];
    NSMutableArray *requests = GSOpenRequests[target];
    if (requests) { [requests addObject:[finish copy]]; return; }
    GSOpenRequests[target] = [NSMutableArray arrayWithObject:[finish copy]];
    GSOpenAttempt(target, point, 24, GSOpenRequests[target]);
}

void GSFeaturePreferencesChanged(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ GSFeaturePreferencesChanged(); }); return; }
    if (gsPrefFloatOnly || !gsPrefEnabled) {
        if (gsSplitTopBundleId) gsTeardownSplit(NO);
        if (gsIconAskWindow) { gsIconAskWindow.hidden = YES; gsIconAskWindow = nil; }
        gsClearSplitCard(YES);
        if (gsSwitcherPanState == 2) { gsSwitcherPanState = 0; gsShowSwitcherHint(nil); }
        gsHideIslandCard();
        gsBannerPendingItem = nil;
        [gsBannerTimer invalidate];
        gsBannerTimer = nil;
    }
    if (!gsPrefEnabled) GSInvalidateFloatRequests();
    for (_G573996df *item in [gsItemsByBundle.allValues copy]) {
        GSDuckUpdateChrome(item);
        [item.controls viewWithTag:0x445350].hidden = gsPrefFloatOnly;
        for (UIGestureRecognizer *recognizer in [item.grabber.gestureRecognizers copy]) {
            if (![recognizer.name isEqualToString:@"Duck split drag"]) continue;
            BOOL wasDragging = recognizer.state == UIGestureRecognizerStateBegan ||
                               recognizer.state == UIGestureRecognizerStateChanged;
            recognizer.enabled = !gsPrefFloatOnly;
            if (gsPrefFloatOnly && wasDragging && !item.minimized) {
                gsShowCaps(0, nil, NO);
                item.spot = CGPointMake(gsSavedSpotX, gsSavedSpotY);
                item.wantScale = gsSavedWantScale;
                gsLayoutFloatWindow(item);
                item.window.alpha = 1;
            }
        }
        GSApplyFloatShadow(item);
    }
    GSScheduleReload();
    if (!gsDuckSchedule && gsPanel.window) gsLayoutSidebar(YES);
    GSKeyboardPreferencesChanged();
    GSArcPreferencesChanged();
    GSNotificationPreferencesChanged();
}
