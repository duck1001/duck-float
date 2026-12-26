// FloatDock 0.0.3 — notification banner adapter (SpringBoard only, ARC).
#import "GraceSplit.h"
#import "GSFloatFeatures.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>
#import <notify.h>

static CFStringRef const GSNPDomain = CFSTR("com.duck.splitview");
static char GSNPRecognizerKey, GSNPBannerFlagKey;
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
    // The shared gate already rejects an unknown or locked device.
    return GSNPAction != 0 && GSCanPresentFloatingUI();
}
static void GSNPToast(NSString *text) {
    if (GSNPAllowed() && text.length) gsShowToast(text, 0, 3);
}

@interface GSNPNotificationTarget : NSObject
@property (nonatomic, strong) id request;
@property (nonatomic, copy) NSString *actionId;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *notificationId;
@property (nonatomic, copy) NSURL *launchURL;
@end
@implementation GSNPNotificationTarget
@end

static id GSNPInstalledApplication(NSString *bundleId) {
    // Never pass the shared dispatcher's symbolic targets as bundle IDs.
    if (!bundleId.length || [@[@"com.apple.springboard", @"com.apple.backboardd",
                              @"current", @"last"] containsObject:bundleId]) return nil;
    Class cls = NSClassFromString(@"LSApplicationProxy");
    SEL selector = NSSelectorFromString(@"applicationProxyForIdentifier:");
    NSMethodSignature *signature = GSNPSignature(cls, selector, 3);
    const char *type = GSNPUnqualifiedType(signature.methodReturnType);
    if (!type || *type != '@' || *GSNPUnqualifiedType([signature getArgumentTypeAtIndex:2]) != '@') return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, bundleId);
    if (!proxy || GSNPTrue(proxy, @"isPlaceholder") || GSNPTrue(proxy, @"isRestricted") ||
        GSNPTrue(proxy, @"isLaunchProhibited")) return nil;
    NSString *identifier = GSNPString(GSNPObject(proxy, @"bundleIdentifier")) ?:
                           GSNPString(GSNPObject(proxy, @"applicationIdentifier"));
    if (![identifier isEqualToString:bundleId]) return nil;
    // A proxy alone isn't install proof. Never override an explicit negative.
    BOOL installed = NO;
    if (GSNPReadBool(proxy, @"isInstalled", &installed) || GSNPReadBool(proxy, @"installed", &installed))
        return installed ? proxy : nil;
    id workspace = GSNPObject(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace");
    selector = NSSelectorFromString(@"applicationIsInstalled:");
    signature = GSNPSignature(workspace, selector, 3);
    type = GSNPUnqualifiedType(signature.methodReturnType);
    if (!type || (*type != 'B' && *type != 'c') ||
        *GSNPUnqualifiedType([signature getArgumentTypeAtIndex:2]) != '@') return nil;
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, selector, bundleId) ? proxy : nil;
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
static id GSNPRequest(UIViewController *controller) {
    // Some short looks are embedded in a notification controller which owns
    // the request. Consult only the local NC controller chain, not the list.
    Class owner = NSClassFromString(@"NCNotificationViewController");
    Class banner = NSClassFromString(@"NCNotificationBannerViewController");
    for (NSUInteger i = 0; controller && i < 4; ++i, controller = controller.parentViewController) {
        if (i && ![controller isKindOfClass:owner] && ![controller isKindOfClass:banner]) break;
        id request = GSNPObject(controller, @"notificationRequest");
        if (request) return request;
    }
    return nil;
}
static GSNPNotificationTarget *GSNPTargetForController(UIViewController *controller) {
    id request = GSNPRequest(controller);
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
    target.actionId = GSNPString(GSNPObject(action, @"identifier"));
    target.bundleId = owner;
    target.notificationId = GSNPString(GSNPObject(request, @"notificationIdentifier"));
    target.launchURL = GSNPSafeLaunchURL(action, proxy);
    return target;
}

@class GSNPPullGestureRecognizer;
static void GSNPAttach(UIView *look, UIViewController *controller);
static void GSNPDetach(UIView *look);
static void GSNPInstallHooks(void);
static void GSNPPerform(GSNPNotificationTarget *target, CGPoint point);

static UIViewController *GSNPControllerForLook(UIView *look) {
    Class shortLook = NSClassFromString(@"NCNotificationShortLookViewController");
    Class notification = NSClassFromString(@"NCNotificationViewController");
    Class banner = NSClassFromString(@"NCNotificationBannerViewController");
    UIResponder *responder = look;
    for (NSUInteger i = 0; responder && i < 24; ++i, responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIWindow.class]) break;
        if ([responder isKindOfClass:UIViewController.class] &&
            ([responder isKindOfClass:shortLook] || [responder isKindOfClass:notification] ||
             [responder isKindOfClass:banner])) return (UIViewController *)responder;
    }
    return nil;
}
// Require positive banner evidence. Geometry, request destinations and the
// short-look class alone cannot distinguish Notification Center cells.
static BOOL GSNPBannerContext(UIView *look, UIViewController *controller) {
    Class cls = NSClassFromString(@"NCNotificationShortLookView");
    UIView *root = controller.viewIfLoaded;
    if (!cls || ![look isKindOfClass:cls] || !look.window || !root ||
        [root isKindOfClass:UIWindow.class] || ![look isDescendantOfView:root]) return NO;
    BOOL banner = NO;
    if (GSNPReadBool(look, @"_isBanner", &banner) || GSNPReadBool(look, @"isBanner", &banner))
        return banner;
    NSNumber *marked = objc_getAssociatedObject(look, &GSNPBannerFlagKey);
    if (marked) return marked.boolValue;
    if (GSNPReadBool(controller, @"isBanner", &banner)) return banner;
    Class host = NSClassFromString(@"NCNotificationBannerViewController");
    return host && ([controller isKindOfClass:host] || [controller.parentViewController isKindOfClass:host]);
}
static BOOL GSNPLiveBanner(UIView *look, UIViewController *controller) {
    if (!GSNPBannerContext(look, controller) || look.window.hidden || look.hidden || look.alpha < 0.1 ||
        look.window.screen != UIScreen.mainScreen) return NO;
    UIWindowScene *scene = look.window.windowScene;
    if (scene && scene.activationState != UISceneActivationStateForegroundActive) return NO;
    if (controller.presentedViewController ||
        GSNPObject(controller, @"_presentedLongLookViewController") ||
        GSNPTrue(controller, @"isLookStyleLongLook") ||
        GSNPTrue(controller, @"isCoalescedNotificationBundle") ||
        GSNPTrue(look, @"auxiliaryOptionsVisible")) return NO;
    CGRect frame = [look convertRect:look.bounds toView:look.window];
    return CGRectIntersectsRect(frame, look.window.bounds) &&
           CGRectGetHeight(frame) >= 38 && CGRectGetHeight(frame) <= 300 &&
           CGRectGetWidth(frame) >= 100 && CGRectGetMinY(frame) < 220;
}
static BOOL GSNPTouchIsReserved(UITouch *touch, UIView *look, UIView *root) {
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
    // The hit may be the short look's grabber/overlay rather than a subview
    // of the look. It must still belong to this controller at this position.
    UIView *view = touch.view;
    for (NSUInteger i = 0; view && i < 24; ++i, view = view.superview) {
        if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UITextView.class]) return NO;
        if (view == root) return YES;
    }
    return NO;
}
// Follow only the actual hit path. The native pull pan may be on the banner
// host above the short look, or there may be no UIKit pan at all. Do not
// reserve siblings, scroll views, window recognizers or global edge gestures.
static NSArray<UIGestureRecognizer *> *GSNPLocalRecognizers(UITouch *touch, UIView *root) {
    NSMutableArray *result = [NSMutableArray array];
    UIView *view = touch.view;
    BOOL aboveRoot = NO;
    for (NSUInteger i = 0; view && i < 32; ++i, view = view.superview) {
        if ([view isKindOfClass:UIWindow.class] || [view isKindOfClass:UIScrollView.class]) break;
        if (aboveRoot) {
            NSString *name = NSStringFromClass(view.class);
            BOOL bannerHost = [name hasPrefix:@"BNBanner"] || [name hasPrefix:@"BNContent"] ||
                              [name hasPrefix:@"NCNotificationBanner"];
            if (!bannerHost && (CGRectGetHeight(view.bounds) > 300 || !view.superview.superview)) break;
        }
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if (gesture.enabled && ![gesture isKindOfClass:UIScreenEdgePanGestureRecognizer.class])
                [result addObject:gesture];
        }
        if (view == root) aboveRoot = YES;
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
@property (nonatomic, strong) UITouch *trackedTouch;
@property (nonatomic) CGPoint startPoint;
@property (nonatomic) CGPoint lastPoint;
@property (nonatomic) NSTimeInterval startTime;
@property (nonatomic) CGFloat distance;
@property (nonatomic) NSUInteger preferencesGeneration;
@property (nonatomic) NSUInteger touchGeneration;
@property (nonatomic) BOOL prepared;
@property (nonatomic) BOOL committed;
@end

@implementation GSNPPullGestureRecognizer
- (instancetype)init {
    self = [super initWithTarget:self action:@selector(duckNotificationPullRecognized:)];
    if (self) {
        self.delegate = self;
        self.name = @"Duck notification banner long pull";
        // Taps are released on lift as soon as we fail. Only a recognized
        // long pull cancels delivery to the original hit view.
        self.cancelsTouchesInView = YES;
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = YES;
        self.requiresExclusiveTouchType = YES;
        self.allowedTouchTypes = @[@(UITouchTypeDirect)];
    }
    return self;
}
- (BOOL)nativeRecognizer:(UIGestureRecognizer *)other {
    // Only a local pan or tap participating in this exact touch can wait.
    return other != self && [self.nativeRecognizers containsObject:other] &&
           ([other isKindOfClass:UIPanGestureRecognizer.class] ||
            [other isKindOfClass:UITapGestureRecognizer.class]);
}
- (BOOL)nativeHasAlreadyWon {
    for (UIGestureRecognizer *other in self.nativeRecognizers) {
        if (other == self || !other.enabled) continue;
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
    GSNPNotificationTarget *target = self.notificationTarget;
    id request = GSNPRequest(self.bannerController);
    NSString *owner = GSNPString(GSNPObject(request, @"sectionIdentifier"));
    if (![owner isEqualToString:target.bundleId]) return NO;
    // Getters may return immutable copies. Match the same section and stable
    // request ID; without an ID the original object is the only safe proof.
    NSString *identifier = GSNPString(GSNPObject(request, @"notificationIdentifier"));
    return identifier || target.notificationId ? [identifier isEqualToString:target.notificationId] :
                                                 request == target.request;
}
- (BOOL)refreshTarget {
    GSNPNotificationTarget *old = self.notificationTarget;
    GSNPNotificationTarget *target = GSNPTargetForController(self.bannerController);
    if (!target || ![target.bundleId isEqualToString:old.bundleId] ||
        (target.notificationId || old.notificationId ? ![target.notificationId isEqualToString:old.notificationId] :
                                                       target.request != old.request) ||
        ((target.actionId || old.actionId) && ![target.actionId isEqualToString:old.actionId]) ||
        ((target.launchURL || old.launchURL) && ![target.launchURL isEqual:old.launchURL])) return NO;
    self.notificationTarget = target;
    return YES;
}
- (void)failToSystem {
    BOOL active = self.prepared;
    self.prepared = NO;
    self.trackedTouch = nil;
    self.notificationTarget = nil;
    self.nativeRecognizers = nil;
    ++self.touchGeneration;
    if (active && self.state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateFailed;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (self.prepared) { [self failToSystem]; return NO; }
    @try {
        if (!GSNPAllowed() || GSNPBusy ||
            !GSNPLiveBanner(self.bannerLook, self.bannerController) ||
            !GSNPTouchIsReserved(touch, self.bannerLook, self.view)) return NO;
        GSNPNotificationTarget *target = GSNPTargetForController(self.bannerController);
        if (!target) return NO; // Resolve BEFORE reserving even one native pan.
        NSMutableArray *native = [GSNPLocalRecognizers(touch, self.view) mutableCopy];
        [native removeObjectIdenticalTo:self];
        self.nativeRecognizers = native;
        if ([self nativeHasAlreadyWon]) { self.nativeRecognizers = nil; return NO; }
        self.notificationTarget = target;
        self.preferencesGeneration = GSNPPreferencesGeneration;
        self.distance = GSNPDistance;
        self.prepared = YES;
        return YES;
    } @catch (__unused NSException *exception) { [self failToSystem]; return NO; }
}
// Dynamic dependencies, not requireGestureRecognizerToFail: modifications to
// Apple's recognizers. Outside our preflighted strip these both return NO.
- (BOOL)shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    // UIKit need not ask this question when no competing pan participates.
    // The callback is an arbitration policy, never a recognition prerequisite.
    return self.prepared && [self nativeRecognizer:other];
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
            self.lastPoint.y - self.startPoint.y < self.distance || ![self refreshTarget]) {
            [self failToSystem]; return;
        }
        // Commit only on lift. Reversing before lift, cancellation, preview or
        // any failed preflight leaves the original notification untouched.
        ++self.touchGeneration;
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
    self.committed = NO;
}
- (void)duckNotificationPullRecognized:(UIGestureRecognizer *)gesture {
    @try {
        if (gesture != self || self.committed || self.state != UIGestureRecognizerStateRecognized ||
            ![self sessionIsValid]) return;
        self.committed = YES;
        GSNPPerform(self.notificationTarget, self.lastPoint);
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
    // didMoveToWindow often precedes layout, activation and the entrance
    // animation. Check visibility only at touch time, not at installation.
    if (!GSNPBannerContext(look, controller)) { GSNPDetach(look); return; }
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

static void GSNPPerform(GSNPNotificationTarget *target, CGPoint point) {
    if (!GSNPAllowed() || GSNPBusy || !target.bundleId.length) return;
    GSNPBusy = YES;
    NSUInteger operation = ++GSNPOperationGeneration;
    NSUInteger preferences = GSNPPreferencesGeneration;
    // The shared dispatcher restores/minimize-recovers an existing window.
    __block BOOL completed = NO;
    void (^completion)(NSString *) = ^(NSString *error) {
        if (operation != GSNPOperationGeneration || completed) return;
        completed = YES;
        if (error.length) {
            GSNPBusy = NO;
            GSNPToast(@"FloatDock：打开失败，原通知仍保留，请用系统方式打开");
            return;
        }
        if (preferences != GSNPPreferencesGeneration || !GSNPAllowed()) { GSNPBusy = NO; return; }
        if (!target.launchURL) {
            GSNPBusy = NO;
            GSNPToast(@"FloatDock：仅打开或恢复 App，未转送通知会话；原通知仍可点击");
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
                if (!delivered) GSNPToast(@"FloatDock：通知链接未投递；仅恢复 App，原通知仍可点击");
            });
        });
    };
    // One scene wait, home transition and one bounded URL handoff.
    int64_t timeout = 23LL;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, timeout * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (operation != GSNPOperationGeneration || !GSNPBusy) return;
        GSNPBusy = NO;
        ++GSNPOperationGeneration; // A late callback must not dispatch a second URL.
        GSNPToast(@"FloatDock：打开超时，原通知仍保留；不会重试或自动全屏打开");
    });
    @try {
        GSPerformAction(@"present", target.bundleId, point, completion);
    } @catch (__unused NSException *exception) {
        if (operation == GSNPOperationGeneration) {
            GSNPBusy = NO;
            ++GSNPOperationGeneration;
            GSNPToast(@"FloatDock：打开失败，原通知仍保留，请用系统方式打开");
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
        if (!self.window) { GSNPDetach(self); return; }
        GSNPAttach(self, nil);
        if (!objc_getAssociatedObject(self, &GSNPRecognizerKey)) {
            // One bounded retry after the responder chain has been linked.
            __weak UIView *weakLook = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                UIView *look = weakLook;
                if (!look.window || objc_getAssociatedObject(look, &GSNPRecognizerKey)) return;
                @try { GSNPAttach(look, nil); }
                @catch (__unused NSException *exception) { GSNPDetach(look); }
            });
        }
    } @catch (__unused NSException *exception) { GSNPDetach(self); }
}
static void GSNPLookSetBanner(UIView *self, SEL selector, BOOL banner) {
    if (GSNPOrigSetBanner) ((void (*)(id, SEL, BOOL))GSNPOrigSetBanner)(self, selector, banner);
    @try {
        objc_setAssociatedObject(self, &GSNPBannerFlagKey, @(banner), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (banner && self.window) GSNPAttach(self, nil);
        else if (!banner) GSNPDetach(self);
    } @catch (__unused NSException *exception) { GSNPDetach(self); }
}
static void GSNPControllerDidAppear(UIViewController *self, SEL selector, BOOL animated) {
    if (GSNPOrigDidAppear) ((void (*)(id, SEL, BOOL))GSNPOrigDidAppear)(self, selector, animated);
    @try {
        Class cls = NSClassFromString(@"NCNotificationShortLookView");
        UIView *root = self.viewIfLoaded;
        if (!cls || !root) return;
        id look = GSNPObject(self, @"_notificationShortLookViewIfLoaded");
        if ([look isKindOfClass:cls] && [look isDescendantOfView:root]) {
            GSNPAttach(look, self);
            return;
        }
        // Private getter optional: search only this short-look controller.
        NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:root];
        for (NSUInteger i = 0; i < views.count; ++i) {
            UIView *candidate = views[i];
            if ([candidate isKindOfClass:cls]) { GSNPAttach(candidate, self); break; }
            for (UIView *child in candidate.subviews) {
                if (views.count >= 48) break;
                [views addObject:child];
            }
        }
    } @catch (__unused NSException *exception) { /* Missing ABI: leave native. */ }
}
static void GSNPInstallHooks(void) {
    Class look = NSClassFromString(@"NCNotificationShortLookView");
    Class controller = NSClassFromString(@"NCNotificationShortLookViewController");
    GSNPInstallHook(look, @selector(didMoveToWindow), (IMP)GSNPLookDidMoveToWindow, &GSNPOrigDidMove, NO);
    GSNPInstallHook(look, NSSelectorFromString(@"_setBanner:"), (IMP)GSNPLookSetBanner, &GSNPOrigSetBanner, YES);
    GSNPInstallHook(controller, @selector(viewDidAppear:), (IMP)GSNPControllerDidAppear, &GSNPOrigDidAppear, YES);
}

static void GSNPInvalidate(void) {
    ++GSNPPreferencesGeneration;
    ++GSNPOperationGeneration;
    GSNPBusy = NO;
    for (GSNPPullGestureRecognizer *gesture in GSNPRecognizers.allObjects) [gesture failToSystem];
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
    // The retired action 2 and the default both mean free float; 0 stays native.
    NSInteger nextAction = action == 0 ? 0 : 1;
    CGFloat nextDistance = isfinite(distance) ? MIN(180.0, MAX(36.0, distance)) : 72.0;
    static BOOL lastEnabled;
    static dispatch_once_t observeLock;
    dispatch_once(&observeLock, ^{
        static int lockToken;
        notify_register_dispatch("com.apple.springboard.lockstate", &lockToken,
            dispatch_get_main_queue(), ^(__unused int token) { GSNPInvalidate(); });
    });
    if (GSNPPreferencesGeneration && nextAction == GSNPAction && nextDistance == GSNPDistance &&
        lastEnabled == gsPrefEnabled) {
        GSNPInstallHooks();
        return; // Other preference pages must not invalidate an in-flight URL delivery.
    }
    GSNPAction = nextAction;
    GSNPDistance = nextDistance;
    lastEnabled = gsPrefEnabled;
    GSNPInvalidate();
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
