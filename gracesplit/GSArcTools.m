#import "GSArcTools.h"
#import "GraceSplit.h"
#import <objc/message.h>
#import <notify.h>
#import <string.h>

static BOOL GSATAllowed(void) {
    @try {
        return NSThread.isMainThread && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] &&
               GSCanPresentFloatingUI();
    } @catch (__unused NSException *e) { return NO; }
}

static void GSATToast(NSString *message) {
    if (message.length && GSATAllowed()) gsShowToast(message, 0, 3);
}

// Compact arm64/arm64e ABI: return type then explicit arguments. '?' is a
// block, not an arbitrary object. Reject changes instead of guessing a cast.
static char GSATType(const char *t) {
    if (!t) return 0;
    t += strspn(t, "rnNoORV");
    return t[0] == '@' && t[1] == '?' ? '?' : t[0];
}
static BOOL GSATMatches(id target, SEL sel, const char *abi) {
    if (![target respondsToSelector:sel]) return NO;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (sig.numberOfArguments != strlen(abi) + 1 || GSATType(sig.methodReturnType) != abi[0]) return NO;
    for (NSUInteger i = 2; i < sig.numberOfArguments; i++)
        if (GSATType([sig getArgumentTypeAtIndex:i]) != abi[i - 1]) return NO;
    return YES;
}
static id GSATGet(id obj, NSString *name) {
    SEL s = NSSelectorFromString(name);
    return GSATMatches(obj, s, "@") ? ((id (*)(id, SEL))objc_msgSend)(obj, s) : nil;
}
static id GSATShared(NSString *name) {
    return GSATGet(NSClassFromString(name), @"sharedInstance");
}
static NSNumber *GSATFlag(id obj, NSString *name) {
    SEL s = NSSelectorFromString(name);
    if (GSATMatches(obj, s, "B")) return @(((BOOL (*)(id, SEL))objc_msgSend)(obj, s));
    if (GSATMatches(obj, s, "c")) return @(((signed char (*)(id, SEL))objc_msgSend)(obj, s) != 0);
    return nil; // Unknown is different from disconnected.
}
// nil = unsupported; a real NO is a refusal, not permission to try another path.
static NSNumber *GSATRequest(id obj, NSString *name) {
    SEL s = NSSelectorFromString(name);
    if (GSATMatches(obj, s, "B")) return @(((BOOL (*)(id, SEL))objc_msgSend)(obj, s));
    if (!GSATMatches(obj, s, "v")) return nil;
    ((void (*)(id, SEL))objc_msgSend)(obj, s);
    return @YES;
}
static NSNumber *GSATRequestBool(id obj, NSString *name, BOOL value) {
    SEL s = NSSelectorFromString(name);
    if (GSATMatches(obj, s, "BB")) return @(((BOOL (*)(id, SEL, BOOL))objc_msgSend)(obj, s, value));
    if (!GSATMatches(obj, s, "vB")) return nil;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, s, value);
    return @YES;
}

static BOOL GSATRecording(void) {
    // isCaptured alone also includes mirroring and AirPlay.
    if ([GSATFlag(GSATShared(@"SBStatusBarStateAggregator"), @"isScreenRecording") boolValue]) return YES;
    if ([GSATFlag(GSATShared(@"SBScreenRecordingController"), @"isRecording") boolValue]) return YES;
    if (!UIScreen.mainScreen.isCaptured) return NO;
    for (NSString *name in @[@"RPSystemRecorder", @"RPScreenRecorder"]) {
        id recorder = GSATGet(NSClassFromString(name), @"sharedRecorder");
        if ([GSATFlag(recorder, @"isRecording") boolValue]) return YES;
    }
    return NO;
}
static void GSATRecord(void) {
    // Only expose the system control. The user must tap Screen Recording
    // in Control Center; we never start a capture, request audio or save data.
    GSATToast(@"请在控制中心轻点「屏幕录制」开始或停止录屏");
    id center = GSATShared(@"SBControlCenterController");
    SEL s = NSSelectorFromString(@"presentAnimated:completion:");
    if (GSATMatches(center, s, "vB?"))
        ((void (*)(id, SEL, BOOL, void (^)(void)))objc_msgSend)(center, s, YES, nil);
    else GSATRequestBool(center, @"presentAnimated:", YES);
}
static void GSATScreenshot(void) {
    // Use the OS screenshot pipeline, not a framebuffer/window snapshot.
    NSNumber *sent = GSATRequest(UIApplication.sharedApplication, @"takeScreenshot") ?:
                     GSATRequest(GSATShared(@"SBScreenshotManager"), @"takeScreenshot");
    if (!sent.boolValue) GSATToast(sent ? @"系统不允许当前截屏" : @"系统截图接口不可用，请使用设备截屏按键");
}
static void GSATSearch(void) {
    // Leave app visibility, indexing, and launching to Spotlight.
    NSNumber *sent = GSATRequestBool(GSATShared(@"SBSpotlightController"), @"presentSpotlightAnimated:", YES) ?:
                     GSATRequestBool(GSATShared(@"SBIconController"), @"presentSpotlightAnimated:", YES) ?:
                     GSATRequestBool(GSATShared(@"SBSearchGesture"), @"revealAnimated:", YES);
    if (!sent.boolValue) GSATToast(@"当前无法唤起搜索，请在主屏幕向下轻扫");
}

// Use only the system's already-selected connection. No configuration edits,
// profile enumeration, grade guessing or per-app NEVPNManager account.
static id GSATVPN(BOOL *connected) {
    for (NSString *name in @[@"SBVPNController", @"SBVPNConnectionController", @"VPNConnectionStore"]) {
        id obj = GSATShared(name);
        if ([name isEqualToString:@"VPNConnectionStore"]) obj = GSATGet(obj, @"currentConnection");
        NSNumber *state = GSATFlag(obj, @"isVPNConnected") ?: GSATFlag(obj, @"isConnected") ?: GSATFlag(obj, @"connected");
        if (state) { *connected = state.boolValue; return obj; }
    }
    return nil;
}
static void GSATVPNSettings(void) {
    if (!GSATAllowed()) return;
    GSATToast(@"无法直接切换 VPN，请在「设置 → 通用 → VPN 与设备管理」中操作");
    NSURL *url = [NSURL URLWithString:@"App-Prefs:root=General&path=ManagedConfigurationList/VPN"];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL accepted) {
        if (!accepted) GSATToast(@"请前往「设置 → 通用 → VPN 与设备管理」切换 VPN");
    }];
}
static NSUInteger GSATVPNGeneration;
static void GSATToggleVPN(void) {
    NSUInteger request = ++GSATVPNGeneration;
    BOOL connected = NO;
    id vpn = GSATVPN(&connected);
    if (!vpn) { GSATVPNSettings(); return; }
    if (GSATFlag(vpn, @"isConnecting").boolValue || GSATFlag(vpn, @"isDisconnecting").boolValue ||
        GSATFlag(vpn, @"isVPNConnecting").boolValue || GSATFlag(vpn, @"isVPNDisconnecting").boolValue) {
        GSATToast(@"VPN 正在切换，请稍后重试"); return;
    }
    NSNumber *sent = GSATRequest(vpn, connected ? @"disconnect" : @"connect") ?:
                     GSATRequestBool(vpn, @"setVPNConnected:", !connected) ?:
                     GSATRequestBool(vpn, @"setVPNEnabled:", !connected);
    if (!sent) { GSATVPNSettings(); return; }
    if (!sent.boolValue) { GSATToast(@"系统拒绝切换 VPN，请在系统设置中查看"); return; }
    // A void return only acknowledges dispatch. Never paint a synthetic state.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (request != GSATVPNGeneration || !GSATAllowed()) return;
        @try {
            BOOL current = NO;
            if (GSATVPN(&current) && current != connected) return;
        } @catch (__unused NSException *e) {}
        GSATToast(@"尚未确认 VPN 状态变化，请在系统设置中查看");
    });
}

static void GSATShelveFront(void) {
    // Resolve once, before 'present' moves the foreground application home.
    NSString *bundle = [gsForegroundBundleId() copy];
    if (!bundle.length) { GSATToast(@"请先打开要收纳的前台应用"); return; }
    GSPerformAction(@"present", bundle, CGPointZero, ^(NSString *error) {
        if (!GSATAllowed()) return;
        if (error.length) { GSATToast(error); return; }
        _G573996df *item = gsItemsByBundle[bundle];
        if (!item.window || item.splitRole || item.splitAway || item.duckOpenCallbacks) {
            GSATToast(@"应用正在切换窗口，暂时无法收纳"); return;
        }
        GSPerformAction(@"minimize", bundle, CGPointZero, ^(NSString *reason) {
            if (reason.length) GSATToast(reason);
            else if (GSATAllowed() && !item.minimized && !gsItemIsLocked(item))
                GSATToast(@"浮窗暂时无法收纳，请稍后重试");
        });
    });
}

static UIWindow *GSATPrompt;
static int GSATLockToken = -1;
static void GSATClosePrompt(UIWindow *window) {
    if (!window || window != GSATPrompt) return;
    if (GSATLockToken >= 0) notify_cancel(GSATLockToken);
    GSATLockToken = -1;
    window.hidden = YES;
    GSATPrompt = nil;
}

// This function is reachable only from the destructive alert action.
static BOOL GSATRequestRelaunch(void) {
    Class cls = NSClassFromString(@"SBSRelaunchAction");
    id service = GSATGet(NSClassFromString(@"FBSSystemService"), @"sharedService");
    SEL make = NSSelectorFromString(@"actionWithReason:options:targetURL:");
    SEL send = NSSelectorFromString(@"sendActions:withResult:");
    if (!GSATMatches(cls, make, "@@Q@") ||
        !(GSATMatches(service, send, "v@?") || GSATMatches(service, send, "v@@"))) return NO;
    id action = ((id (*)(id, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)
        (cls, make, @"FloatDock: user confirmed SpringBoard relaunch", 0, nil);
    if (![action isKindOfClass:cls] || !GSATAllowed()) return NO;
    ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, send, [NSSet setWithObject:action], nil);
    return YES;
}
static void GSATConfirmRelaunch(void) {
    if (GSATPrompt) return;
    UIWindowScene *scene = GSATGet(gsSceneManager(), @"windowScene");
    if (![scene isKindOfClass:UIWindowScene.class] || scene.screen != UIScreen.mainScreen ||
        scene.activationState != UISceneActivationStateForegroundActive) {
        GSATToast(@"当前无法显示注销确认框"); return;
    }
    UIWindow *window = gsWindowWithScene(UIWindow.class, scene);
    window.frame = scene.coordinateSpace.bounds;
    window.windowLevel = UIWindowLevelStatusBar + 70;
    window.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = root;
    __weak UIWindow *weakWindow = window;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"要注销并重启 SpringBoard 吗？"
        message:@"系统界面将重新载入，当前操作会中断。请先保存工作。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel
        handler:^(__unused UIAlertAction *a) { GSATClosePrompt(weakWindow); }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"注销" style:UIAlertActionStyleDestructive
        handler:^(__unused UIAlertAction *a) {
            UIWindow *live = weakWindow;
            if (!live || live != GSATPrompt) return;
            BOOL valid = !live.hidden && live.windowScene && live.windowScene.screen == UIScreen.mainScreen &&
                         live.windowScene.activationState == UISceneActivationStateForegroundActive;
            GSATClosePrompt(live);
            if (!valid || !GSATAllowed()) return;
            @try { if (GSATRequestRelaunch()) return; }
            @catch (__unused NSException *e) {}
            GSATToast(@"系统不支持或拒绝了重启界面请求");
        }]];
    // Invalidate the consent surface on *any* lock-state transition, even
    // when the lock manager has not updated yet. Never reuse stale consent.
    if (!window || notify_register_dispatch("com.apple.springboard.lockstate", &GSATLockToken,
        dispatch_get_main_queue(), ^(__unused int token) { GSATClosePrompt(weakWindow); }) != NOTIFY_STATUS_OK) {
        GSATToast(@"无法安全显示注销确认框"); return;
    }
    GSATPrompt = window;
    @try {
        window.hidden = NO;
        [root presentViewController:alert animated:YES completion:nil];
        if (root.presentedViewController == alert) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                GSATClosePrompt(weakWindow);
            });
            return;
        }
    } @catch (__unused NSException *e) {}
    GSATClosePrompt(window);
    GSATToast(@"当前无法显示注销确认框");
}

BOOL GSDuckArcToolActive(NSString *key) {
    if (![key isKindOfClass:NSString.class]) return NO;
    BOOL vpn = [key isEqualToString:@"vpn"];
    if ((!vpn && ![key isEqualToString:@"screenRecord"]) || !GSATAllowed()) return NO;
    @try {
        if (!vpn) return GSATRecording();
        BOOL connected = NO;
        if (GSATVPN(&connected)) return connected;
        return GSATFlag(GSATShared(@"SBStatusBarStateAggregator"), @"isVPNConnected").boolValue;
    } @catch (__unused NSException *e) { return NO; }
}

BOOL GSDuckArcPerform(NSString *key) {
    if (![key isKindOfClass:NSString.class]) return NO;
    dispatch_block_t action;
    if ([key isEqualToString:@"screenRecord"]) action = ^{ GSATRecord(); };
    else if ([key isEqualToString:@"screenshot"]) action = ^{ GSATScreenshot(); };
    else if ([key isEqualToString:@"search"]) action = ^{ GSATSearch(); };
    else if ([key isEqualToString:@"vpn"]) action = ^{ GSATToggleVPN(); };
    else if ([key isEqualToString:@"respring"]) action = ^{ GSATConfirmRelaunch(); };
    else if ([key isEqualToString:@"shelveFront"]) action = ^{ GSATShelveFront(); };
    else return NO;
    dispatch_block_t perform = ^{
        if (!GSATAllowed() || GSATPrompt) return;
        @try { action(); }
        @catch (__unused NSException *e) { GSATToast(@"当前系统暂时无法使用此工具"); }
    };
    if (NSThread.isMainThread) perform(); else dispatch_async(dispatch_get_main_queue(), perform);
    return YES;
}
