#import "gracesplit-app.h"
#import <objc/message.h>
#import "../gracesplit/GSExternalKeyboard.h"

#pragma mark - Duck floating keyboard scene metadata (no text forwarding)

@interface GSExternalAppKeyboardRoute : NSObject {
@public
    GSExternalKBChannels channels;
}
@property (nonatomic, weak) UIWindowScene *scene;
@property (nonatomic) CGRect rect, measuredBounds;
@property (nonatomic) UIInterfaceOrientation measuredOrientation;
@property (nonatomic) BOOL visible, mayUseGuide;
@property (nonatomic) uint64_t sequence, measurementNonce;
@property (nonatomic) uint64_t publishedNonce, publishedRect, publishedExtent, publishedAt;
@end
@implementation GSExternalAppKeyboardRoute
- (instancetype)init {
    if ((self = [super init])) {
        channels = GSExternalKBEmptyChannels();
        _mayUseGuide = YES;
    }
    return self;
}
- (void)dealloc { GSExternalKBClose(&channels); }
@end

static NSMutableDictionary<NSString *, GSExternalAppKeyboardRoute *> *GSExternalAppRoutes;
static __weak GSExternalAppKeyboardRoute *GSExternalAppVisibleRoute;
static NSTimer *GSExternalAppMetadataTimer;
static NSMutableArray *GSExternalAppMetadataObservers;
static uint64_t GSExternalAppInstance;

static NSString *GSExternalAppSceneIdentifier(UIWindowScene *scene) {
    // Do not substitute UISceneSession.persistentIdentifier: that is NOT necessarily the
    // FBS scene identifier. A mismatch must fail closed, never fall back to PID-only routing.
    // Both are read-only OS scene accessors; unsupported releases simply remain internal.
    for (NSString *key in @[@"_FBSScene", @"_scene"]) {
        id fbScene = nil;
        @try { fbScene = [scene valueForKey:key]; }
        @catch (NSException *exception) { continue; }
        if (![fbScene respondsToSelector:@selector(identifier)]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(fbScene, @selector(identifier));
        if ([value isKindOfClass:NSString.class] && [value length]) return value;
    }
    return nil;
}

static void GSExternalAppSyncRoutes(void) {
    NSCAssert(NSThread.isMainThread, @"Duck keyboard UIKit must run on main");
    NSMutableSet *live = [NSMutableSet set];
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *scene = (UIWindowScene *)candidate;
        NSString *identifier = GSExternalAppSceneIdentifier(scene);
        if (!identifier.length) continue;
        [live addObject:identifier];
        GSExternalAppKeyboardRoute *route = GSExternalAppRoutes[identifier];
        if (route && route.scene == scene) continue;
        route = [GSExternalAppKeyboardRoute new];
        route.scene = scene;
        if (GSExternalKBOpen(&route->channels, GSExternalKBBase(getpid(), identifier))) {
            GSExternalAppRoutes[identifier] = route;
        }
    }
    for (NSString *identifier in [GSExternalAppRoutes.allKeys copy]) {
        if (![live containsObject:identifier]) [GSExternalAppRoutes removeObjectForKey:identifier];
    }
}

static UIView *GSExternalAppResponder(UIWindowScene *scene) {
    for (UIWindow *window in scene.windows) {
        if (window.hidden || window.alpha <= 0.01) continue;
        SEL selector = @selector(firstResponder);
        if ([window respondsToSelector:selector]) {
            id responder = ((id (*)(id, SEL))objc_msgSend)(window, selector);
            if ([responder isKindOfClass:UIView.class] && [responder isFirstResponder] &&
                ((UIView *)responder).window.windowScene == scene &&
                ([responder conformsToProtocol:@protocol(UITextInput)] ||
                 [responder conformsToProtocol:@protocol(UIKeyInput)])) return responder;
        }
        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
        for (NSUInteger i = 0; i < queue.count && i < 4096; i++) {
            UIView *view = queue[i];
            if (view.isFirstResponder && ([view conformsToProtocol:@protocol(UITextInput)] ||
                                          [view conformsToProtocol:@protocol(UIKeyInput)])) return view;
            if (queue.count < 4096) [queue addObjectsFromArray:view.subviews];
        }
    }
    return nil;
}

static BOOL GSExternalAppLease(GSExternalAppKeyboardRoute *route, uint64_t *nonce) {
    uint64_t request = 0, lease = 0;
    uint64_t now = GSExternalKBNow();
    if (!GSExternalKBGet(route->channels.request, &request) || !request ||
        !GSExternalKBGet(route->channels.lease, &lease) || !lease || lease > now || now - lease > 900) return NO;
    if (route.measurementNonce != request) {
        route.measurementNonce = request;
        route.visible = NO;
        route.rect = CGRectZero;
        route.measuredBounds = CGRectZero;
        route.mayUseGuide = YES;
    }
    if (nonce) *nonce = request;
    return YES;
}

static GSExternalAppKeyboardRoute *GSExternalAppNotificationRoute(void) {
    GSExternalAppKeyboardRoute *leased = nil;
    for (GSExternalAppKeyboardRoute *route in GSExternalAppRoutes.allValues) {
        if (!GSExternalAppLease(route, NULL) || !GSExternalAppResponder(route.scene)) continue;
        if (leased) return nil;
        leased = route;
    }
    return leased;
}

static void GSExternalAppKeyboardNotification(NSNotification *notification) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ GSExternalAppKeyboardNotification(notification); });
        return;
    }
    NSNumber *local = notification.userInfo[UIKeyboardIsLocalUserInfoKey];
    if (local && !local.boolValue) return;
    GSExternalAppSyncRoutes();
    BOOL hiding = [notification.name isEqualToString:UIKeyboardWillHideNotification] ||
                  [notification.name isEqualToString:UIKeyboardDidHideNotification];
    GSExternalAppKeyboardRoute *route = hiding ? GSExternalAppVisibleRoute : GSExternalAppNotificationRoute();
    if (!route || !route.scene) return;
    if (hiding) {
        route.visible = NO;
        route.mayUseGuide = NO;
        route.rect = CGRectZero;
        return;
    }
    NSValue *value = notification.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (![value isKindOfClass:NSValue.class]) return;
    UIWindowScene *scene = route.scene;
    CGRect frame = [scene.coordinateSpace convertRect:value.CGRectValue fromCoordinateSpace:scene.screen.coordinateSpace];
    CGRect bounds = scene.coordinateSpace.bounds;
    frame = CGRectIntersection(frame, bounds);
    route.measuredBounds = bounds;
    route.measuredOrientation = scene.interfaceOrientation;
    route.visible = !CGRectIsNull(frame) && frame.size.height >= 40 && frame.size.width >= 80;
    route.mayUseGuide = route.visible;
    route.rect = route.visible ? CGRectOffset(frame, -bounds.origin.x, -bounds.origin.y) : CGRectZero;
    if (route.visible) GSExternalAppVisibleRoute = route;
    // Never call unmarkText, setMarkedText, insertText, endEditing or reloadInputViews.
}

static void GSExternalAppPollKeyboardMetadata(void) {
    NSCAssert(NSThread.isMainThread, @"Duck keyboard UIKit must run on main");
    GSExternalAppSyncRoutes();
    NSUInteger leaseCount = 0;
    for (GSExternalAppKeyboardRoute *route in GSExternalAppRoutes.allValues) {
        if (GSExternalAppLease(route, NULL)) leaseCount++;
    }
    // Only the requested process with a live external keyboard lease needs a
    // heartbeat. All other apps stay event-driven instead of waking at 8 Hz.
    if (!leaseCount) {
        [GSExternalAppMetadataTimer invalidate];
        GSExternalAppMetadataTimer = nil;
        return;
    }
    if (!GSExternalAppMetadataTimer) {
        GSExternalAppMetadataTimer = [NSTimer timerWithTimeInterval:0.20 repeats:YES block:^(__unused NSTimer *timer) {
            GSExternalAppPollKeyboardMetadata();
        }];
        GSExternalAppMetadataTimer.tolerance = 0.03;
        [NSRunLoop.mainRunLoop addTimer:GSExternalAppMetadataTimer forMode:NSRunLoopCommonModes];
    }
    BOOL published = NO;
    for (GSExternalAppKeyboardRoute *route in GSExternalAppRoutes.allValues) {
        uint64_t nonce = 0;
        if (!GSExternalAppLease(route, &nonce)) continue;
        UIWindowScene *scene = route.scene;
        UIView *responder = GSExternalAppResponder(scene);
        CGRect bounds = scene.coordinateSpace.bounds;
        UIInterfaceOrientation orientation = scene.interfaceOrientation;
        if (!GSExternalKBRectIsValid((CGRect){CGPointZero, bounds.size}) ||
            bounds.size.width < 1 || bounds.size.height < 1) continue;
        BOOL geometry = CGRectEqualToRect(bounds, route.measuredBounds) && orientation == route.measuredOrientation;
        CGRect rect = route.rect;
        BOOL visible = route.visible;
        // Reading the native layout guide lets a mode switch adopt an ALREADY visible
        // keyboard, and remeasures after rotation without synthesizing keyboard events.
        // Hide notifications explicitly disable this fallback until the next real show.
        if (responder && route.mayUseGuide && (!geometry || !visible)) {
            UIWindow *window = responder.window;
            CGRect guide = window.keyboardLayoutGuide.layoutFrame;
            guide = [scene.coordinateSpace convertRect:guide fromCoordinateSpace:window];
            guide = CGRectIntersection(guide, bounds);
            if (!CGRectIsNull(guide) && guide.size.height >= 40 && guide.size.width >= 80) {
                rect = CGRectOffset(guide, -bounds.origin.x, -bounds.origin.y);
                geometry = YES;
                visible = YES;
            }
        }
        BOOL owner = leaseCount == 1 && responder && responder.window.windowScene == scene;
        unsigned flags = (owner ? GSExternalKBResponder : 0) |
                         (visible ? GSExternalKBVisible : 0) |
                         (geometry && GSExternalKBRectIsValid(rect) ? GSExternalKBGeometry : 0);
        if (!GSExternalKBRectIsValid(rect)) rect = CGRectZero;
        if (owner && visible) GSExternalAppVisibleRoute = route; // Includes guide-only adoption.
        uint64_t packedRect = GSExternalKBPackRect(rect);
        uint64_t packedExtent = GSExternalKBPackExtent(bounds.size, orientation, flags);
        uint64_t now = GSExternalKBNow();
        // UIKit emits overlapping show and frame notifications. Coalesce identical
        // bursts only; never delay a changed flag, orientation or request nonce.
        if (route.publishedAt && now - route.publishedAt < 80 && route.publishedNonce == nonce &&
            route.publishedRect == packedRect && route.publishedExtent == packedExtent) continue;
        route.publishedAt = 0;
        if (++route.sequence == 0) route.sequence = 1;
        // Seqlock-style metadata snapshot. Every commit, including hidden state, is a
        // heartbeat. Readers validate both commits plus request nonce and process instance.
        BOOL ok = notify_set_state(route->channels.commit, 0) == NOTIFY_STATUS_OK &&
                  notify_set_state(route->channels.instance, GSExternalAppInstance) == NOTIFY_STATUS_OK &&
                  notify_set_state(route->channels.rect, packedRect) == NOTIFY_STATUS_OK &&
                  notify_set_state(route->channels.extent, packedExtent) == NOTIFY_STATUS_OK &&
                  notify_set_state(route->channels.ack, nonce) == NOTIFY_STATUS_OK;
        if (ok && notify_set_state(route->channels.commit, route.sequence) == NOTIFY_STATUS_OK) {
            route.publishedNonce = nonce;
            route.publishedRect = packedRect;
            route.publishedExtent = packedExtent;
            route.publishedAt = now;
            published = YES;
        }
    }
    if (published) notify_post("com.duck.splitview.keyboard.report");
}

__attribute__((constructor)) static void GSExternalAppKeyboardInitialize(void) {
    NSString *process = NSProcessInfo.processInfo.processName;
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"] ||
        [process isEqualToString:@"InputUI"] || [process isEqualToString:@"SpringBoard"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        GSExternalAppRoutes = [NSMutableDictionary dictionary];
        // Metadata is requested only for a live external session. No periodic
        // responder/window scan in unrelated applications or in internal mode.
        GSExternalAppMetadataObservers = [NSMutableArray array];
        GSExternalAppInstance = GSExternalKBNonce();
        for (NSNotificationName name in @[UIKeyboardWillShowNotification, UIKeyboardDidShowNotification,
                                         UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                                         UIKeyboardWillHideNotification, UIKeyboardDidHideNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) {
                    GSExternalAppKeyboardNotification(notification);
                    GSExternalAppPollKeyboardMetadata();
                }];
            [GSExternalAppMetadataObservers addObject:observer];
        }
        for (NSNotificationName name in @[UISceneDidActivateNotification, UISceneDidDisconnectNotification,
                                         UIApplicationDidBecomeActiveNotification, UIApplicationDidEnterBackgroundNotification]) {
            id observer = [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *notification) { GSExternalAppPollKeyboardMetadata(); }];
            [GSExternalAppMetadataObservers addObject:observer];
        }
        NSString *query = [NSString stringWithFormat:@"com.duck.splitview.keyboard.query.%d", getpid()];
        int token;
        notify_register_dispatch(query.UTF8String, &token, dispatch_get_main_queue(), ^(int value) {
            GSExternalAppPollKeyboardMetadata();
        });
        GSExternalAppPollKeyboardMetadata();
    });
}
