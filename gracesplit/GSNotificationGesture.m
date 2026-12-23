// Duck 浮窗 0.0.1 — notification banner adapter (SpringBoard only, ARC).
// Integration, arbitration and device-test checklist are at the end of this file.
#import "GraceSplit.h"
#import "GSFloatFeatures.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

static CFStringRef const GSNPDomain = CFSTR("com.duck.splitview");
static char GSNPRecognizerKey;
static NSInteger GSNPAction = 1;
static CGFloat GSNPDistance = 72.0;
static NSUInteger GSNPPreferencesGeneration;
static NSUInteger GSNPOperationGeneration;
static BOOL GSNPBusy;
static NSHashTable *GSNPRecognizers;
static IMP GSNPOrigDidMove;
static IMP GSNPOrigSetBanner;
static IMP GSNPOrigDidAppear;

// Read only named, exported accessors with the expected ABI. No KVC, ivar
// probing, decoded names, notification-payload search, or guessed selectors.
static const char *GSNPUnqualifiedType(const char *type) {
    while (type && *type && strchr("rnNoORV", *type)) ++type;
    return type;
}
static NSMethodSignature *GSNPSignature(id object, SEL selector, NSUInteger count) {
    if (!object || ![object respondsToSelector:selector]) return nil;
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    return signature.numberOfArguments == count ? signature : nil;
}
static id GSNPObject(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    NSMethodSignature *signature = GSNPSignature(object, selector, 2);
    const char *type = GSNPUnqualifiedType(signature.methodReturnType);
    if (!type || *type != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}
static BOOL GSNPReadBool(id object, NSString *name, BOOL *result) {
    SEL selector = NSSelectorFromString(name);
    NSMethodSignature *signature = GSNPSignature(object, selector, 2);
    const char *type = GSNPUnqualifiedType(signature.methodReturnType);
    if (!type || (*type != 'B' && *type != 'c')) return NO;
    if (result) *result = ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    return YES;
}
static BOOL GSNPTrue(id object, NSString *name) {
    BOOL value = NO;
    return GSNPReadBool(object, name, &value) && value;
}
static NSString *GSNPString(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
static BOOL GSNPAllowed(void) {
    return NSThread.isMainThread && gsPrefEnabled && GSNPAction != 0 &&
           !GSDeviceIsLocked() && GSCanPresentFloatingUI();
}
static NSInteger GSNPEffectiveAction(void) {
    return GSNPAction == 2 && gsPrefFloatOnly ? 1 : GSNPAction;
}
static void GSNPToast(NSString *text) {
    if (GSNPAllowed() && text.length) gsShowToast(text, 0, 3);
}

@interface GSNPNotificationTarget : NSObject
@property (nonatomic, strong) id request;
@property (nonatomic, strong) id defaultAction;
@property (nonatomic, strong) id applicationProxy;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *notificationId;
@property (nonatomic, copy) NSURL *launchURL;
@end
@implementation GSNPNotificationTarget
@end

static id GSNPInstalledApplication(NSString *bundleId) {
    if (!bundleId.length || [@[@"com.apple.springboard", @"com.apple.backboardd"]
                            containsObject:bundleId]) return nil;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL selector = NSSelectorFromString(@"applicationProxyForIdentifier:");
    NSMethodSignature *signature = GSNPSignature(cls, selector, 3);
    const char *type = GSNPUnqualifiedType(signature.methodReturnType);
    if (!type || *type != '@') return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, bundleId);
    if (!GSNPTrue(proxy, @"isInstalled") || GSNPTrue(proxy, @"isPlaceholder") ||
        GSNPTrue(proxy, @"isRestricted") || GSNPTrue(proxy, @"isLaunchProhibited")) return nil;
    NSString *identifier = GSNPString(GSNPObject(proxy, @"applicationIdentifier"));
    return [identifier isEqualToString:bundleId] ? proxy : nil;
}
static NSURL *GSNPSafeLaunchURL(id action, id proxy) {
    id value = GSNPObject(action, @"launchURL");
    if (![value isKindOfClass:NSURL.class]) return nil;
    NSURL *url = value;
    NSString *scheme = url.scheme.lowercaseString;
    if (!scheme.length || url.absoluteString.length > 8192) return nil;
    // These are never notification navigation into a hosted application.
    if ([@[@"file", @"data", @"javascript", @"tel", @"sms", @"mailto",
           @"prefs", @"app-prefs", @"itms", @"itms-apps", @"minis"] containsObject:scheme]) return nil;
    if ([@[@"http", @"https"] containsObject:scheme]) return url;
    id schemes = GSNPObject(proxy, @"claimedURLSchemes");
    if (![schemes isKindOfClass:NSSet.class] && ![schemes isKindOfClass:NSArray.class]) return nil;
    for (id entry in schemes) {
        if ([entry isKindOfClass:NSString.class] && [[entry lowercaseString] isEqualToString:scheme]) return url;
    }
    return nil;
}
static GSNPNotificationTarget *GSNPTargetForController(UIViewController *controller) {
    id request = GSNPObject(controller, @"notificationRequest");
    Class requestClass = NSClassFromString(@"NCNotificationRequest");
    Class actionClass = NSClassFromString(@"NCNotificationAction");
    if (!requestClass || ![request isKindOfClass:requestClass]) return nil;
    id action = GSNPObject(request, @"defaultAction");
    if (!actionClass || ![action isKindOfClass:actionClass] ||
        GSNPTrue(action, @"isDestructiveAction")) return nil;
    NSString *owner = GSNPString(GSNPObject(request, @"sectionIdentifier"));
    NSString *launchBundle = GSNPString(GSNPObject(action, @"launchBundleID"));
    // Cross-app or non-app sections belong to the system, not a guessed target.
    if (!owner || (launchBundle && ![launchBundle isEqualToString:owner])) return nil;
    id proxy = GSNPInstalledApplication(owner);
    if (!proxy) return nil;
    GSNPNotificationTarget *target = [GSNPNotificationTarget new];
    target.request = request;
    target.defaultAction = action;
    target.applicationProxy = proxy;
    target.bundleId = owner;
    target.notificationId = GSNPString(GSNPObject(request, @"notificationIdentifier"));
    target.launchURL = GSNPSafeLaunchURL(action, proxy);
    return target;
}

@class GSNPPullGestureRecognizer;
static void GSNPAttach(UIView *look, UIViewController *controller);
static void GSNPDetach(UIView *look);
static void GSNPInstallHooks(void);
static void GSNPPerform(GSNPNotificationTarget *target, NSInteger action, CGPoint point);

static UIViewController *GSNPControllerForLook(UIView *look) {
    Class cls = NSClassFromString(@"NCNotificationShortLookViewController");
    UIResponder *responder = look;
    for (NSUInteger i = 0; responder && i < 24; ++i, responder = responder.nextResponder) {
        if (cls && [responder isKindOfClass:cls]) return (UIViewController *)responder;
    }
    return nil;
}
static BOOL GSNPLiveBanner(UIView *look, UIViewController *controller) {
    Class cls = NSClassFromString(@"NCNotificationShortLookView");
    if (!cls || ![look isKindOfClass:cls] || !GSNPTrue(look, @"_isBanner") ||
        !controller || !controller.isViewLoaded || !look.window ||
        look.window.hidden || look.hidden || look.alpha < 0.1 ||
        look.window.screen != UIScreen.mainScreen ||
        ![look isDescendantOfView:controller.view]) return NO;
    UIWindowScene *scene = look.window.windowScene;
    if (scene && scene.activationState != UISceneActivationStateForegroundActive) return NO;
    if (controller.presentedViewController ||
        GSNPObject(controller, @"_presentedLongLookViewController") ||
        GSNPTrue(controller, @"isLookStyleLongLook") ||
        GSNPTrue(controller, @"isCoalescedNotificationBundle") ||
        GSNPTrue(look, @"auxiliaryOptionsVisible")) return NO;
    // A positive _isBanner, not the class name or a request's destination list,
    // distinguishes the transient banner from Notification Center list cells.
    CGRect frame = [look convertRect:look.bounds toView:look.window];
    return CGRectGetHeight(frame) >= 38 && CGRectGetHeight(frame) <= 300 &&
           CGRectGetWidth(frame) >= 100 && CGRectGetMinY(frame) < 220;
}
static BOOL GSNPTouchIsReserved(UITouch *touch, UIView *look) {
    if (touch.type != UITouchTypeDirect || touch.tapCount > 1) return NO;
    CGPoint p = [touch locationInView:look];
    CGRect bounds = look.bounds;
    // Only the bottom-center 24 pt of an unexpanded banner are reserved.
    // Text/header/side buttons remain entirely native; do not add an overlay.
    CGFloat inset = MIN(44.0, CGRectGetWidth(bounds) * 0.18);
    CGRect strip = CGRectMake(CGRectGetMinX(bounds) + inset,
                              CGRectGetMaxY(bounds) - 24.0,
                              CGRectGetWidth(bounds) - inset * 2, 24.0);
    if (!CGRectContainsPoint(strip, p)) return NO;
    UIView *view = touch.view;
    for (NSUInteger i = 0; view && i < 24; ++i, view = view.superview) {
        if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UITextView.class]) return NO;
        if (view == look) return YES;
    }
    return NO;
}
// Bounded, local inspection only, once per touch. Never scan SpringBoard's UI.
static NSArray<UIGestureRecognizer *> *GSNPLocalRecognizers(UIView *root) {
    NSMutableArray *result = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger i = 0; i < queue.count && i < 128; ++i) {
        UIView *view = queue[i];
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if (![result containsObject:gesture]) [result addObject:gesture];
        }
        for (UIView *child in view.subviews) {
            if (queue.count >= 128) break;
            [queue addObject:child];
        }
    }
    return result;
}
static CGPoint GSNPScreenPoint(UITouch *touch, UIView *look) {
    UIWindow *window = look.window;
    return [window convertPoint:[touch locationInView:window]
             toCoordinateSpace:window.screen.coordinateSpace];
}

@interface GSNPPullGestureRecognizer : UIGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *bannerLook;
@property (nonatomic, weak) UIViewController *bannerController;
@property (nonatomic, strong) GSNPNotificationTarget *notificationTarget;
@property (nonatomic, copy) NSArray<UIGestureRecognizer *> *nativeRecognizers;
@property (nonatomic, strong) NSMutableSet<UIGestureRecognizer *> *nativeReservations;
@property (nonatomic, strong) UITouch *trackedTouch;
@property (nonatomic) CGPoint startPoint;
@property (nonatomic) CGPoint lastPoint;
@property (nonatomic) NSTimeInterval startTime;
@property (nonatomic) CGFloat distance;
@property (nonatomic) NSInteger pullAction;
@property (nonatomic) NSUInteger preferencesGeneration;
@property (nonatomic) NSUInteger touchGeneration;
@property (nonatomic) BOOL prepared;
@property (nonatomic) BOOL nativePanDependencyConfirmed;
@end

@implementation GSNPPullGestureRecognizer
- (instancetype)init {
    self = [super initWithTarget:self action:@selector(duckNotificationPullRecognized:)];
    if (self) {
        self.delegate = self;
        self.name = @"Duck notification banner long pull";
        self.cancelsTouchesInView = NO;
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = NO;
        self.requiresExclusiveTouchType = YES;
        self.allowedTouchTypes = @[@(UITouchTypeDirect)];
    }
    return self;
}
- (BOOL)nativeRecognizer:(UIGestureRecognizer *)other {
    // No dependencies on a window, Notification Center edge pan, or any view
    // outside this one confirmed notification controller's subtree.
    return other != self && [self.nativeRecognizers containsObject:other] &&
           ([other isKindOfClass:UIPanGestureRecognizer.class] ||
            [other isKindOfClass:UITapGestureRecognizer.class]);
}
- (BOOL)nativeHasAlreadyWon {
    for (UIGestureRecognizer *other in self.nativeRecognizers) {
        if (other == self || !other.enabled || [self.nativeReservations containsObject:other]) continue;
        if (other.state == UIGestureRecognizerStateBegan ||
            other.state == UIGestureRecognizerStateChanged ||
            other.state == UIGestureRecognizerStateRecognized) return YES;
    }
    return NO;
}
- (BOOL)sessionIsValid {
    if (!self.prepared || !GSNPAllowed() || GSNPBusy ||
        self.preferencesGeneration != GSNPPreferencesGeneration ||
        !GSNPLiveBanner(self.bannerLook, self.bannerController) || [self nativeHasAlreadyWon]) return NO;
    id request = GSNPObject(self.bannerController, @"notificationRequest");
    if (request != self.notificationTarget.request ||
        GSNPObject(request, @"defaultAction") != self.notificationTarget.defaultAction) return NO;
    NSString *identifier = GSNPString(GSNPObject(request, @"notificationIdentifier"));
    return (!identifier && !self.notificationTarget.notificationId) ||
           [identifier isEqualToString:self.notificationTarget.notificationId];
}
- (void)failToSystem {
    if (self.state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateFailed;
    self.prepared = NO;
    self.trackedTouch = nil;
    self.notificationTarget = nil;
    ++self.touchGeneration;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (self.prepared) { [self failToSystem]; return NO; }
    @try {
        if (!GSNPAllowed() || GSNPBusy ||
            !GSNPLiveBanner(self.bannerLook, self.bannerController) ||
            !GSNPTouchIsReserved(touch, self.bannerLook)) return NO;
        GSNPNotificationTarget *target = GSNPTargetForController(self.bannerController);
        if (!target) return NO; // Resolve BEFORE reserving even one native pan.
        NSMutableArray *native = [GSNPLocalRecognizers(self.view) mutableCopy];
        [native removeObjectIdenticalTo:self]; // Do not retain ourselves if UIKit rejects this touch.
        self.nativeRecognizers = native;
        self.nativeReservations = [NSMutableSet set];
        self.nativePanDependencyConfirmed = NO;
        BOOL hasNativePan = NO;
        for (UIGestureRecognizer *other in self.nativeRecognizers) {
            if (other.enabled && [other isKindOfClass:UIPanGestureRecognizer.class]) hasNativePan = YES;
        }
        if (!hasNativePan || [self nativeHasAlreadyWon]) return NO;
        self.notificationTarget = target;
        self.preferencesGeneration = GSNPPreferencesGeneration;
        self.distance = GSNPDistance;
        self.pullAction = GSNPEffectiveAction();
        self.prepared = YES;
        return YES;
    } @catch (__unused NSException *exception) { [self failToSystem]; return NO; }
}
// Dynamic dependencies, not requireGestureRecognizerToFail: modifications to
// Apple's recognizers. Outside our preflighted strip these both return NO.
- (BOOL)shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    BOOL reserve = self.prepared && [self nativeRecognizer:other];
    if (reserve) {
        [self.nativeReservations addObject:other];
        if ([other isKindOfClass:UIPanGestureRecognizer.class]) self.nativePanDependencyConfirmed = YES;
    }
    return reserve;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [self shouldBeRequiredToFailByGestureRecognizer:other];
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
    return self.prepared && [self nativeRecognizer:other];
}
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return YES; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    @try {
        if (!self.prepared || self.trackedTouch || touches.count != 1) { [self failToSystem]; return; }
        self.trackedTouch = touches.anyObject;
        self.startTime = self.trackedTouch.timestamp;
        self.startPoint = self.lastPoint = GSNPScreenPoint(self.trackedTouch, self.bannerLook);
        NSUInteger generation = ++self.touchGeneration;
        __weak GSNPPullGestureRecognizer *weakSelf = self;
        // Do not hold a stationary touch hostage from native long-press/preview.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            GSNPPullGestureRecognizer *strongSelf = weakSelf;
            if (strongSelf && strongSelf.touchGeneration == generation && strongSelf.prepared &&
                strongSelf.lastPoint.y - strongSelf.startPoint.y < 12.0) [strongSelf failToSystem];
        });
        // A finite reservation, never a recognizer waiting indefinitely.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.05 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            GSNPPullGestureRecognizer *strongSelf = weakSelf;
            if (strongSelf && strongSelf.touchGeneration == generation && strongSelf.prepared)
                [strongSelf failToSystem];
        });
    } @catch (__unused NSException *exception) { [self failToSystem]; }
}
- (BOOL)updateTouch:(UITouch *)touch {
    if (![self sessionIsValid] || touch != self.trackedTouch) return NO;
    self.lastPoint = GSNPScreenPoint(touch, self.bannerLook);
    CGFloat dx = fabs(self.lastPoint.x - self.startPoint.x);
    CGFloat dy = self.lastPoint.y - self.startPoint.y;
    NSTimeInterval elapsed = touch.timestamp - self.startTime;
    if (!isfinite(dx) || !isfinite(dy) || elapsed > 1.05 || dy < -6.0 ||
        dx > MAX(18.0, MAX(0.0, dy) * 0.55)) return NO;
    if (elapsed > 0.28 && dy < 12.0) return NO;
    return YES;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    @try {
        if (![touches containsObject:self.trackedTouch] || ![self updateTouch:self.trackedTouch])
            [self failToSystem];
    } @catch (__unused NSException *exception) { [self failToSystem]; }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    @try {
        if (![touches containsObject:self.trackedTouch] || ![self updateTouch:self.trackedTouch] ||
            !self.nativePanDependencyConfirmed ||
            self.lastPoint.y - self.startPoint.y < self.distance ||
            !GSNPTrue(self.notificationTarget.applicationProxy, @"isInstalled")) {
            [self failToSystem]; return;
        }
        // Commit only on lift. Reversing before lift, cancellation, preview or
        // any failed preflight leaves the original notification untouched.
        self.cancelsTouchesInView = YES;
        self.state = UIGestureRecognizerStateRecognized;
    } @catch (__unused NSException *exception) { [self failToSystem]; }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.trackedTouch || self.prepared) [self failToSystem];
}
- (void)reset {
    [super reset];
    ++self.touchGeneration;
    self.prepared = NO;
    self.trackedTouch = nil;
    self.notificationTarget = nil;
    self.nativeRecognizers = nil;
    self.nativeReservations = nil;
    self.nativePanDependencyConfirmed = NO;
    self.cancelsTouchesInView = NO;
}
- (void)duckNotificationPullRecognized:(UIGestureRecognizer *)gesture {
    @try {
        if (self.state != UIGestureRecognizerStateRecognized || ![self sessionIsValid]) return;
        GSNPNotificationTarget *target = self.notificationTarget;
        NSInteger action = self.pullAction;
        if (action == 2 && gsPrefFloatOnly) action = 1;
        GSNPPerform(target, action, self.lastPoint);
    } @catch (__unused NSException *exception) {
        // Never synthesize a tap or execute a default notification response.
    }
}
@end

static void GSNPDetach(UIView *look) {
    GSNPPullGestureRecognizer *gesture = objc_getAssociatedObject(look, &GSNPRecognizerKey);
    if (!gesture) return;
    [gesture failToSystem];
    gesture.enabled = NO;
    [gesture.view removeGestureRecognizer:gesture];
    objc_setAssociatedObject(look, &GSNPRecognizerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void GSNPAttach(UIView *look, UIViewController *controller) {
    if (!NSThread.isMainThread || !look) return;
    if (!controller) controller = GSNPControllerForLook(look);
    if (!GSNPLiveBanner(look, controller)) { GSNPDetach(look); return; }
    UIView *root = controller.viewIfLoaded;
    GSNPPullGestureRecognizer *existing = objc_getAssociatedObject(look, &GSNPRecognizerKey);
    if (existing && existing.view == root && existing.bannerController == controller) return;
    GSNPDetach(look);
    GSNPPullGestureRecognizer *gesture = [GSNPPullGestureRecognizer new];
    gesture.bannerLook = look;
    gesture.bannerController = controller;
    [root addGestureRecognizer:gesture];
    objc_setAssociatedObject(look, &GSNPRecognizerKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!GSNPRecognizers) GSNPRecognizers = [NSHashTable weakObjectsHashTable];
    [GSNPRecognizers addObject:gesture];
}

static void GSNPPerform(GSNPNotificationTarget *target, NSInteger action, CGPoint point) {
    if (!GSNPAllowed() || GSNPBusy || !target.bundleId.length || action == 0) return;
    GSNPBusy = YES;
    NSUInteger operation = ++GSNPOperationGeneration;
    NSUInteger preferences = GSNPPreferencesGeneration;
    // The shared dispatcher restores/minimize-recovers an existing window.
    // Its split path also goes through present; no raw duplicate window launch.
    __block BOOL completed = NO;
    void (^completion)(NSString *) = ^(NSString *error) {
        if (operation != GSNPOperationGeneration || completed) return;
        completed = YES;
        if (error.length) {
            GSNPBusy = NO;
            GSNPToast(@"Duck 浮窗：打开失败，原通知仍保留，请用系统方式打开");
            return;
        }
        if (preferences != GSNPPreferencesGeneration || !GSNPAllowed()) { GSNPBusy = NO; return; }
        if (!target.launchURL) {
            GSNPBusy = NO;
            GSNPToast(@"Duck 浮窗：仅打开或恢复 App，未转送通知会话；原通知仍可点击");
            return;
        }
        NSString *bundle = [target.bundleId copy];
        NSString *url = [target.launchURL.absoluteString copy];
        __weak _G573996df *opened = gsItemsByBundle[bundle];
        __weak UIWindow *openedWindow = opened.window;
        // This existing helper can block up to five seconds: NEVER call on main.
        // Explicit target + suspended URL payload, not native response execution.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            __block BOOL allowed = NO;
            dispatch_sync(dispatch_get_main_queue(), ^{
                _G573996df *item = gsItemsByBundle[bundle];
                allowed = operation == GSNPOperationGeneration &&
                          preferences == GSNPPreferencesGeneration && GSNPAllowed() &&
                          item && item == opened && item.window && item.window == openedWindow &&
                          !item.minimized && !item.splitAway && !gsItemIsLocked(item);
            });
            BOOL delivered = NO;
            if (allowed) {
                @try { delivered = gsOpenURLInBackground(bundle, url, NULL); }
                @catch (__unused NSException *exception) { delivered = NO; }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (operation != GSNPOperationGeneration) return;
                GSNPBusy = NO;
                if (!allowed) return;
                if (!delivered) GSNPToast(@"Duck 浮窗：通知链接未投递；仅恢复 App，原通知仍可点击");
            });
        });
    };
    // Bound the entire chain, not just one cold launch: up to two scene waits
    // (12 s each), a home transition and one background URL handoff (5 s).
    int64_t timeout = action == 2 ? 36LL : 23LL;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, timeout * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (operation != GSNPOperationGeneration || !GSNPBusy) return;
        GSNPBusy = NO;
        ++GSNPOperationGeneration; // A late callback must not dispatch a second URL.
        GSNPToast(@"Duck 浮窗：打开超时，原通知仍保留；不会重试或自动全屏打开");
    });
    @try {
        if (action == 2 && !gsPrefFloatOnly)
            GSPerformAction(@"split", target.bundleId, point, completion);
        else
            GSPerformAction(@"present", target.bundleId, point, completion);
    } @catch (__unused NSException *exception) {
        if (operation == GSNPOperationGeneration) {
            GSNPBusy = NO;
            ++GSNPOperationGeneration;
            GSNPToast(@"Duck 浮窗：打开失败，原通知仍保留，请用系统方式打开");
        }
    }
}

// Each hook owns its own original IMP. Adding a local override for an inherited
// method is essential: method_setImplementation on UIView's Method would hook
// every UIView in SpringBoard, which this adapter must never do.
static BOOL GSNPInstallHook(Class cls, SEL selector, IMP replacement, IMP *original,
                            BOOL booleanArgument) {
    if (!cls || !original) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != (booleanArgument ? 3U : 2U)) return NO;
    char result[16] = {0}, argument[16] = {0};
    method_getReturnType(method, result, sizeof(result));
    if (strcmp(GSNPUnqualifiedType(result), "v") != 0) return NO;
    if (booleanArgument) {
        method_getArgumentType(method, 2, argument, sizeof(argument));
        const char *type = GSNPUnqualifiedType(argument);
        if (!type || (*type != 'B' && *type != 'c')) return NO;
    }
    IMP previous = method_getImplementation(method);
    if (previous == replacement) return *original != NULL;
    if (*original) return YES; // Do not re-hook another tweak installed later.
    *original = previous;
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        Method own = class_getInstanceMethod(cls, selector);
        Method inherited = class_getInstanceMethod(class_getSuperclass(cls), selector);
        if (!own || own == inherited) { *original = NULL; return NO; }
        *original = method_setImplementation(own, replacement);
    }
    return *original && *original != replacement;
}
static void GSNPLookDidMoveToWindow(UIView *self, SEL selector) {
    if (GSNPOrigDidMove) ((void (*)(id, SEL))GSNPOrigDidMove)(self, selector);
    @try {
        if (self.window) GSNPAttach(self, nil);
        else GSNPDetach(self);
    } @catch (__unused NSException *exception) { GSNPDetach(self); }
}
static void GSNPLookSetBanner(UIView *self, SEL selector, BOOL banner) {
    if (GSNPOrigSetBanner) ((void (*)(id, SEL, BOOL))GSNPOrigSetBanner)(self, selector, banner);
    @try {
        if (banner && self.window) GSNPAttach(self, nil);
        else if (!banner) GSNPDetach(self);
    } @catch (__unused NSException *exception) { GSNPDetach(self); }
}
static void GSNPControllerDidAppear(UIViewController *self, SEL selector, BOOL animated) {
    if (GSNPOrigDidAppear) ((void (*)(id, SEL, BOOL))GSNPOrigDidAppear)(self, selector, animated);
    @try {
        id look = GSNPObject(self, @"_notificationShortLookViewIfLoaded");
        if ([look isKindOfClass:UIView.class]) GSNPAttach(look, self);
    } @catch (__unused NSException *exception) { /* Missing ABI: leave native. */ }
}
static void GSNPInstallHooks(void) {
    Class look = NSClassFromString(@"NCNotificationShortLookView");
    Class controller = NSClassFromString(@"NCNotificationShortLookViewController");
    GSNPInstallHook(look, @selector(didMoveToWindow), (IMP)GSNPLookDidMoveToWindow, &GSNPOrigDidMove, NO);
    GSNPInstallHook(look, NSSelectorFromString(@"_setBanner:"), (IMP)GSNPLookSetBanner, &GSNPOrigSetBanner, YES);
    GSNPInstallHook(controller, @selector(viewDidAppear:), (IMP)GSNPControllerDidAppear, &GSNPOrigDidAppear, YES);
}

void GSNotificationPreferencesChanged(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ GSNotificationPreferencesChanged(); });
        return;
    }
    CFPreferencesAppSynchronize(GSNPDomain);
    id actionValue = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("notificationPullAction"), GSNPDomain));
    id distanceValue = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("notificationPullDistance"), GSNPDomain));
    double action = [actionValue isKindOfClass:NSNumber.class] ? [actionValue doubleValue] : 1.0;
    double distance = [distanceValue isKindOfClass:NSNumber.class] ? [distanceValue doubleValue] : 72.0;
    NSInteger nextAction = isfinite(action) && action >= 0 && action <= 2 && floor(action) == action ? (NSInteger)action : 1;
    CGFloat nextDistance = isfinite(distance) ? MIN(180.0, MAX(36.0, distance)) : 72.0;
    static BOOL lastEnabled, lastFloatOnly;
    if (GSNPPreferencesGeneration && nextAction == GSNPAction && nextDistance == GSNPDistance &&
        lastEnabled == gsPrefEnabled && lastFloatOnly == gsPrefFloatOnly) {
        GSNPInstallHooks();
        return; // Other preference pages must not invalidate an in-flight URL delivery.
    }
    GSNPAction = nextAction;
    GSNPDistance = nextDistance;
    lastEnabled = gsPrefEnabled;
    lastFloatOnly = gsPrefFloatOnly;
    ++GSNPPreferencesGeneration;
    ++GSNPOperationGeneration;
    GSNPBusy = NO;
    for (GSNPPullGestureRecognizer *gesture in GSNPRecognizers.allObjects) [gesture failToSystem];
    // Idempotent, event-driven retry in case the notification framework was
    // not loaded during our constructor. No global layout hook or polling.
    GSNPInstallHooks();
}
__attribute__((constructor)) static void GSNPInitialize(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    // Initial read and all preference changes come through GSFeaturePreferencesChanged.
    dispatch_async(dispatch_get_main_queue(), ^{
        static id didLaunchObserver;
        didLaunchObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil
            queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *notification) {
                GSNPInstallHooks();
            }];
    });
}

/*
 INTEGRATION / ACCEPTANCE NOTES — Duck 浮窗 0.0.1

 - This is the only implementation file owned by the notification adapter.
   The existing .m wildcard in the gracesplit directory picks it up; do not add a second copy.
   It imports GSFloatFeatures.h and implements GSNotificationPreferencesChanged.
   The parent owns gsPrefFloatOnly (default YES), enabled, old bannerPair
   (default NO), the preference UI and the shared present/split dispatcher.
   Preference domain and Darwin notification are com.duck.splitview and
   com.duck.splitview.settingschanged. Keys:
     notificationPullAction: 0 native / 1 free float (default) / 2 vertical split.
     notificationPullDistance: default 72 pt, clamped to 36...180 pt.
   Pure-float mode converts 2 to 1 both at preflight and at commit. No dependency
   on bannerPair, and no notification action execution is hooked or replaced.

 - Deliberate arbitration: start with ONE direct finger on the bottom-center
   24 pt of a confirmed transient banner, excluding the side 44 pt (or 18% on
   narrower banners), buttons, text inputs, a notification stack and long look.
   Move down >=12 pt within 0.28 s, stay within max(18 pt, 0.55*dy) horizontally,
   and lift within 1.05 s with net dy >= configured threshold. No velocity-only
   trigger. Reversing below threshold before lift fails to native. Recognition
   is on lift, never when the finger merely crosses the threshold.

 - Only that controller subtree's native UIPan/UITap recognizers dynamically
   wait for this recognizer to fail, and only after an installed target has
   been resolved. Touch delivery isn't delayed. A short release/failure frees
   the native pending pan/tap; its animation can therefore start late inside
   the reserved strip. Native long-press and unknown/ancestor recognizers are
   NOT made to wait and can win; if they have begun we do not open anything.
   No simultaneous native-open + floating-open chain, no synthetic/replayed
   touch, no disabling/re-enabling Apple's recognizers. Native gestures outside
   the strip are unchanged. A system recognizer outside the local subtree may
   legitimately win even a long pull; we never force-cancel it.

 - Fail open to native: disabled/0, locked/unavailable SpringBoard UI, wrong
   screen/scene, Notification Center (positive _isBanner is REQUIRED), expanded
   preview/quick reply/actions, UIControl/UITextView, multiple/indirect touches,
   sideways/up/slow/cancelled/short/reversed pull, changed/reused notification,
   no app request/default action, non-app/cross-app/destructive action,
   absent LSApplicationProxy/install proof, no native local pan, or no observed
   dynamic pan failure dependency. No system
   default response is executed to guess the app AFTER consuming a pull.
   A failure after recognition cannot resurrect a touch stream: show an error,
   leave the notification intact, and let the next native interaction retry.

 - Request fidelity is BEST EFFORT, NOT a full notification-response adapter.
   Read NCNotificationRequest.sectionIdentifier / notificationIdentifier /
   defaultAction and NCNotificationAction.launchBundleID / launchURL. Resolve
   installed owner before arbitration. Never mine arbitrary userInfo for URLs.
   Successful present restores an existing window. If defaultAction supplies a
   safe URL, deliver it ONCE to that explicit bundle via the existing suspended
   gsOpenURLInBackground helper, off main. No bulletin response, UN default
   action, native banner tap or action runner is executed, so there is no second
   intentional full-screen activation. No clear/read/dismiss side effect either.
   Without a usable URL, the visible toast explicitly says only the App/home/
   previous page was opened/restored, not the conversation. Keep the original
   notification as the fidelity-preserving system fallback. App-specific payload
   responses, action identifiers, marking-read and content-extension state are
   NOT preserved. Even successful URL IPC does not prove navigation succeeded.

 - Runtime/private API risks to VERIFY ON AN iOS 17 DEVICE, not assumptions:
   Named NCNotificationShortLookView[_isBanner, _setBanner:, didMoveToWindow]
   and NCNotificationShortLookViewController[viewDidAppear:,
   _notificationShortLookViewIfLoaded, notificationRequest] are documented in
   public runtime header dumps, not guaranteed across every iOS 17 point release.
   UIKit headers are absent from the iOS 17 simulator dump; do NOT claim device
   validation from it. Missing classes/accessors/ABI safely mean native-only.
   Sources: github.com/nst/iOS-Runtime-Headers (UserNotificationsUIKit.framework),
   github.com/matbrik/iOS17-Runtime-Headers (NCNotificationRequest/Action in
   UserNotificationsKit.framework; LSApplicationProxy in CoreServices.framework).
   No alternate class names are guessed, and no binary strings are decoded.
   Dynamic failure relationships and native pending pans require actual-device
   validation (short-pull catch-up, long-press, interruption, and late private
   pan installation). An extension preview or ancestor recognizer may win first.
   The existing background-URL API requests suspended activation but cannot
   guarantee that an app/OS won't foreground a scene or ignore its link. Never
   run a native default-response chain as an additional fallback. A lock after
   URL IPC is queued cannot revoke that IPC; guards run before every dispatch.
   Hook chaining preserves the previous IMP and never mutates a superclass's
   inherited method, but a later third-party swizzle can still supersede a hook.
   No automatic retry, full UI scan, high-frequency polling or build-time work.

 - DEVICE CHECKLIST (NOT RUN; no compilation/installation/device access):
   1. Body tap, short bottom-strip pull, long hold, text/quick reply, all action
      buttons, swipe-up dismissal and Notification Center scrolling stay native.
   2. One long bottom-strip pull opens the correct app exactly once; a second
      pull restores its existing/minimized window. Reverse/cancel/multitouch
      opens nothing. Repeat while banner/request is replaced or disappears.
   3. Test 0/1/2, 36/72/180 pt, malformed preferences and live preference changes;
      2 with floatOnly YES must be free float, never a split. Old bannerPair OFF
      must not auto-pair a normal tap; that separate behavior is parent-owned.
   4. Lock before/during pull, preview already open, Face ID, Always-On, rotation,
      different scene, expanded group, no app installed and third-party gesture
      tweaks must fall back safely. Unsupported exact classes: native-only.
   5. Test a notification WITH a declared launchURL, one with payload-only chat
      data and one with no default launch action. Confirm best-effort URL vs
      explicit App-only toast; native tap is still available. Test IPC failure,
      timeout and app refusal, and verify no second window/full-screen launch.
*/
