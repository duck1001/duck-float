#import "GraceSplit.h"
#import "GSFloatFeatures.h"
#import "GSExternalKeyboard.h"
#import <objc/message.h>

@interface NSObject (GSExternalProcessState)
- (id)processState;
- (int)pid;
@end

// Controlled live-host adapter. We move the EXISTING remote keyboard UIView, never its
// pixels or input context. Unsupported OS focus/scene/host contracts fail back to native
// in-window input. Moving this private host across UIWindows still requires device validation.

static BOOL GSExternalCanHitLiveHost(void);

@interface GSExternalKeyboardWindow : UIWindow
@property (nonatomic, weak) UIView *keyboardHost;
@property (nonatomic, weak) UIView *viewport;
@end
@implementation GSExternalKeyboardWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeFirstResponder { return NO; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled || !self.keyboardHost ||
        !GSExternalCanHitLiveHost()) return nil;
    UIView *viewport = self.viewport;
    if (!viewport || !CGRectContainsPoint(viewport.bounds, [viewport convertPoint:point fromView:self])) return nil;
    UIView *hit = [super hitTest:point withEvent:event];
    return hit && (hit == self.keyboardHost || [hit isDescendantOfView:self.keyboardHost]) ? hit : nil;
}
@end

@interface GSExternalKeyboardController : UIViewController
@end
@implementation GSExternalKeyboardController
- (BOOL)canBecomeFirstResponder { return NO; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)prefersStatusBarHidden { return YES; }
@end

@interface GSExternalHostSnapshot : NSObject
@property (nonatomic, strong) UIView *host;
@property (nonatomic, weak) UIView *parent;
@property (nonatomic) NSUInteger index;
@property (nonatomic) CGRect bounds;
@property (nonatomic) CGPoint center;
@property (nonatomic) CGAffineTransform transform;
@property (nonatomic) UIViewAutoresizing autoresizing;
@property (nonatomic) BOOL translates, clips, masks;
@property (nonatomic, strong) CALayer *mask, *externalMask;
@property (nonatomic) CGAffineTransform placedTransform;
@property (nonatomic) CGPoint placedCenter;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *constraints;
@end
@implementation GSExternalHostSnapshot
@end

@interface GSExternalKeyboardSession : NSObject {
@public
    GSExternalKBChannels channels;
}
@property (nonatomic, weak) _G573996df *item;
@property (nonatomic, weak) UIWindow *ownerWindow;
@property (nonatomic, weak) id scene;
@property (nonatomic, copy) NSString *sceneID;
@property (nonatomic) pid_t pid;
@property (nonatomic) uint64_t nonce, instance, lastCommit, reportAt, requestedAt, lastQueryAt, leaseAt;
@property (nonatomic) BOOL verifiedFocus, needsAvoidance;
@property (nonatomic) CGRect lastRect, lastOverlayBounds, stageSafeRect;
@property (nonatomic) CGSize lastExtent;
@property (nonatomic) UIEdgeInsets lastSafeArea;
@property (nonatomic) NSInteger deviceOrientation, appOrientation;
@property (nonatomic, strong) GSExternalHostSnapshot *snapshot;
@property (nonatomic, strong) GSExternalKeyboardWindow *overlay;
@property (nonatomic, strong) UIView *stage, *viewport;
@property (nonatomic) CGRect dock;
@property (nonatomic) BOOL avoiding;
@property (nonatomic) CGPoint baseCenter, appliedCenter;
@property (nonatomic) CGAffineTransform baseTransform, appliedTransform;
@end
@implementation GSExternalKeyboardSession
- (instancetype)init {
    if ((self = [super init])) channels = GSExternalKBEmptyChannels();
    return self;
}
@end

static GSExternalKeyboardSession *GSExternalSession;
static GSExternalSceneFocusRequest GSExternalFocusRequest;
static BOOL GSExternalLoaded, GSExternalAvoidance = YES;
static NSInteger GSExternalPlacement;
static NSDictionary *GSExternalAppModes;
static NSString *GSExternalStatus = @"internal/default";
static BOOL GSExternalInTick;

static void GSExternalMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

static NSString *GSExternalIdentifier(id scene) {
    if (![scene respondsToSelector:@selector(identifier)]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(scene, @selector(identifier));
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static id GSExternalFocusedScene(void) {
    // Only query the existing workspace. Never foreground/activate an app to obtain focus.
    Class cls = NSClassFromString(@"SBMainWorkspace");
    if (![cls respondsToSelector:@selector(sharedInstance)]) return nil;
    id workspace = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
    id controller = gsValueForKeySafe(workspace, @"keyboardFocusController");
    return gsValueForKeySafe(controller, @"sceneWithFocusIncludingSpringBoard");
}

static BOOL GSExternalHasFocus(GSExternalKeyboardSession *session) {
    id focused = GSExternalFocusedScene();
    if (!focused) return NO;
    return focused == session.scene || [GSExternalIdentifier(focused) isEqualToString:session.sceneID];
}

static NSInteger GSExternalMode(_G573996df *item) {
    id value = GSExternalAppModes[item.bundleId ?: @""];
    if ([value isKindOfClass:NSNumber.class] && ([value integerValue] == 0 || [value integerValue] == 1)) {
        return [value integerValue];
    }
    return GSExternalPlacement;
}

static NSInteger GSExternalDeviceOrientation(_G573996df *item) {
    // hostSeen is cached on the item and can lag a rotation, especially while shelved.
    NSInteger value = gsWindowGeom(item.window).orientation;
    if (value < 1 || value > 4) value = item.hostSeen;
    if (value < 1 || value > 4) value = item.window.windowScene.interfaceOrientation;
    return value >= 1 && value <= 4 ? value : UIInterfaceOrientationPortrait;
}

static BOOL GSExternalUsable(_G573996df *item) {
    // This API may be called at touch frequency. Verify the focus once per
    // request/tick and keep unsupported OS contracts on the ordinary internal path.
    return item && GSCanPresentFloatingUI() &&
           gsItemsByBundle[item.bundleId] == item && item.splitRole == 0 &&
           item.scene && item.sceneView && item.window && !item.window.hidden &&
           !item.minimized && !item.splitAway && !gsItemIsLocked(item);
}

static BOOL GSExternalCanHitLiveHost(void) {
    GSExternalKeyboardSession *session = GSExternalSession;
    if (!NSThread.isMainThread || !session || !GSExternalUsable(session.item) ||
        session.ownerWindow != session.item.window || session.scene != session.item.scene ||
        session.pid != (pid_t)[[session.item.app processState] pid] ||
        session.deviceOrientation != GSExternalDeviceOrientation(session.item) ||
        !GSExternalHasFocus(session)) return NO;
    GSExternalKBSample sample = {0};
    if (!GSExternalKBRead(session->channels, session.nonce, &sample) || sample.instance != session.instance ||
        GSExternalKBNow() - session.reportAt > 750 || sample.orientation != session.item.orientation) return NO;
    return (sample.flags & 7) == 7;
}

static void GSExternalRestoreAvoidance(GSExternalKeyboardSession *session) {
    if (!session.avoiding) return;
    session.avoiding = NO;
    UIWindow *window = session.ownerWindow;
    if (!window) return;
    // A transition may replace just the scale or just the position. Restore only
    // the components still owned by us, never a replacement item's window.
    if (CGAffineTransformEqualToTransform(window.transform, session.appliedTransform) &&
        !CGAffineTransformEqualToTransform(session.baseTransform, session.appliedTransform)) {
        window.transform = session.baseTransform;
    }
    if (CGPointEqualToPoint(window.center, session.appliedCenter) &&
        !CGPointEqualToPoint(session.baseCenter, session.appliedCenter)) {
        window.center = session.baseCenter;
    }
}

static void GSExternalReturnHost(GSExternalKeyboardSession *session) {
    GSExternalRestoreAvoidance(session);
    session.overlay.userInteractionEnabled = NO;
    session.overlay.hidden = YES;
    GSExternalHostSnapshot *saved = session.snapshot;
    if (saved && (!saved.host.superview || saved.host.superview == session.viewport)) {
        UIView *host = saved.host;
        [host removeFromSuperview];
        host.transform = CGAffineTransformIdentity;
        host.bounds = saved.bounds;
        host.center = saved.center;
        host.transform = saved.transform;
        host.autoresizingMask = saved.autoresizing;
        host.translatesAutoresizingMaskIntoConstraints = saved.translates;
        host.clipsToBounds = saved.clips;
        host.layer.masksToBounds = saved.masks;
        host.layer.mask = saved.mask;
        UIView *parent = saved.parent;
        // Never resurrect a view belonging to a replaced/removed scene.
        if (parent && session.item.scene == session.scene &&
            (parent == session.item.sceneView || [parent isDescendantOfView:session.item.sceneView])) {
            [parent insertSubview:host atIndex:MIN(saved.index, parent.subviews.count)];
            [NSLayoutConstraint activateConstraints:saved.constraints ?: @[]];
            [parent setNeedsLayout];
            [parent layoutIfNeeded];
        }
    } else if (saved) {
        // UIKit may take its host back itself. Undo only our own transform/mask then,
        // and do not steal the view out of its new parent or overwrite a newer layout.
        UIView *host = saved.host;
        if (host.layer.mask == saved.externalMask) host.layer.mask = saved.mask;
        if (CGAffineTransformEqualToTransform(host.transform, saved.placedTransform)) host.transform = saved.transform;
        if (CGPointEqualToPoint(host.center, saved.placedCenter)) host.center = saved.center;
        host.clipsToBounds = saved.clips;
        host.layer.masksToBounds = saved.masks;
        host.autoresizingMask = saved.autoresizing;
        host.translatesAutoresizingMaskIntoConstraints = saved.translates;
        if (host.superview == saved.parent && session.item.scene == session.scene) {
            [NSLayoutConstraint activateConstraints:saved.constraints ?: @[]];
        }
    }
}

static void GSExternalRestoreHost(GSExternalKeyboardSession *session) {
    if (!session) return;
    @try {
        GSExternalReturnHost(session);
    } @catch (__unused NSException *exception) {
        // A private host or its constraints may have been replaced by UIKit. Never
        // force the view into another scene, or keep an invisible hit target alive.
        GSExternalStatus = @"internal/fallback: host return interrupted by UIKit";
    } @finally {
        session.overlay.userInteractionEnabled = NO;
        session.overlay.hidden = YES;
        session.overlay.keyboardHost = nil;
        session.overlay.viewport = nil;
        session.overlay.rootViewController = nil;
        session.overlay = nil;
        session.stage = nil;
        session.viewport = nil;
        session.snapshot = nil;
        session.dock = CGRectNull;
    }
}

static void GSExternalPublishSystemLease(uint64_t lease) {
    static int token = -1;
    static BOOL wasActive;
    if (token < 0) notify_register_check("com.duck.splitview.keyboard.floatlease", &token);
    if (token >= 0) {
        notify_set_state(token, lease);
        if (wasActive != (lease != 0)) notify_post("com.duck.splitview.keyboard.floatlease");
    }
    wasActive = lease != 0;
}

static void GSExternalSuspendLegacyControls(BOOL suspend) {
    static __weak UIWindow *ownedWindow;
    static BOOL interaction;
    if (!suspend || ownedWindow != gsKeyboardWindow) {
        ownedWindow.userInteractionEnabled = interaction;
        ownedWindow = nil;
    }
    if (!suspend || !gsKeyboardWindow) return;
    if (!ownedWindow) {
        ownedWindow = gsKeyboardWindow;
        interaction = ownedWindow.userInteractionEnabled;
    }
    gsHideKbModeList();
    ownedWindow.userInteractionEnabled = NO;
    ownedWindow.hidden = YES;
    ownedWindow.alpha = 0;
    // Do not restore visibility blindly: the legacy path must revalidate its OWN scene.
}

static void GSExternalEnd(NSString *reason) {
    GSExternalPublishSystemLease(0);
    GSExternalSuspendLegacyControls(NO);
    GSExternalKeyboardSession *session = GSExternalSession;
    if (session) {
        GSExternalRestoreHost(session);
        if (session->channels.request >= 0) notify_set_state(session->channels.request, 0);
        if (session->channels.lease >= 0) notify_set_state(session->channels.lease, 0);
        GSExternalKBClose(&session->channels);
    }
    GSExternalSession = nil;
    GSExternalStatus = reason ?: @"internal/default";
}

static BOOL GSExternalSourceRect(GSExternalHostSnapshot *saved, GSExternalKBSample sample,
                                 CGRect *source, CGAffineTransform *rotation) {
    UIView *host = saved.host;
    CGRect bounds = host.bounds;
    if (bounds.size.width < 2 || bounds.size.height < 2) return NO;
    CGAffineTransform transform = saved.transform;
    CGFloat length = hypot(transform.a, transform.b);
    if (length < 0.001) return NO;
    CGAffineTransform base = CGAffineTransformMake(round(transform.a / length), round(transform.b / length),
                                                  round(transform.c / length), round(transform.d / length), 0, 0);
    if (fabs(fabs(base.a * base.d - base.b * base.c) - 1) > 0.01) return NO;
    CGRect full = CGRectApplyAffineTransform(CGRectMake(-bounds.size.width / 2, -bounds.size.height / 2,
                                                       bounds.size.width, bounds.size.height), base);
    CGRect rect = CGRectIntersection(sample.rect, (CGRect){CGPointZero, sample.extent});
    if (CGRectIsNull(rect) || rect.size.width < 80 || rect.size.height < 30) return NO;
    CGFloat wTolerance = MAX(5, sample.extent.width * 0.025);
    CGFloat hTolerance = MAX(5, sample.extent.height * 0.025);
    if (fabs(full.size.width - sample.extent.width) <= wTolerance &&
        fabs(full.size.height - sample.extent.height) <= hTolerance) {
        CGFloat sx = full.size.width / sample.extent.width;
        CGFloat sy = full.size.height / sample.extent.height;
        *source = CGRectMake(full.origin.x + rect.origin.x * sx, full.origin.y + rect.origin.y * sy,
                             rect.size.width * sx, rect.size.height * sy);
    } else if (fabs(full.size.width - rect.size.width) <= MAX(5, rect.size.width * 0.025) &&
               fabs(full.size.height - rect.size.height) <= MAX(5, rect.size.height * 0.025)) {
        // Some OS releases expose a keyboard-sized rather than scene-sized remote host.
        *source = full;
    } else {
        // No global height/width cache, guessed 340pt height, or previous owner's geometry.
        return NO;
    }
    *rotation = base;
    return YES;
}

static CGPoint GSExternalPointInWindow(GSExternalKeyboardSession *session, CGPoint oriented) {
    CGPoint fixed = CGPointApplyAffineTransform(oriented, gsOrientationTransform(session.deviceOrientation));
    return [session.overlay convertPoint:fixed fromCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
}

static CGRect GSExternalConfigureStage(GSExternalKeyboardSession *session) {
    CGRect fixedBounds = UIScreen.mainScreen.fixedCoordinateSpace.bounds;
    BOOL landscape = session.deviceOrientation == 3 || session.deviceOrientation == 4;
    CGFloat shortSide = MIN(fixedBounds.size.width, fixedBounds.size.height);
    CGFloat longSide = MAX(fixedBounds.size.width, fixedBounds.size.height);
    CGSize size = landscape ? CGSizeMake(longSide, shortSide) : CGSizeMake(shortSide, longSide);
    CGPoint origin = GSExternalPointInWindow(session, CGPointZero);
    CGPoint xAxis = GSExternalPointInWindow(session, CGPointMake(1, 0));
    CGPoint yAxis = GSExternalPointInWindow(session, CGPointMake(0, 1));
    session.stage.transform = CGAffineTransformIdentity;
    session.stage.bounds = (CGRect){CGPointZero, size};
    session.stage.center = GSExternalPointInWindow(session, CGPointMake(size.width / 2, size.height / 2));
    session.stage.transform = CGAffineTransformMake(xAxis.x - origin.x, xAxis.y - origin.y,
                                                   yAxis.x - origin.x, yAxis.y - origin.y, 0, 0);
    CGRect safe = UIEdgeInsetsInsetRect(session.overlay.bounds, session.overlay.safeAreaInsets);
    safe = [session.overlay convertRect:safe toView:session.stage];
    safe = CGRectIntersection(safe, session.stage.bounds);
    return CGRectIsNull(safe) || CGRectIsEmpty(safe) ? session.stage.bounds : safe;
}

static BOOL GSExternalAttachHost(GSExternalKeyboardSession *session, GSExternalKBSample sample) {
    _G573996df *item = session.item;
    if (session.snapshot) return YES;
    UIView *host = gsFindSceneHost(item.sceneView);
    if (!host || host == item.sceneView || host.window != item.window || host.hidden ||
        host.alpha <= 0.01 || !host.superview || !item.window.windowScene) {
        GSExternalStatus = @"internal/fallback: no live per-scene keyboard host";
        return NO;
    }
    GSExternalHostSnapshot *saved = [GSExternalHostSnapshot new];
    saved.host = host;
    saved.parent = host.superview;
    saved.index = [host.superview.subviews indexOfObjectIdenticalTo:host];
    saved.bounds = host.bounds;
    saved.center = host.center;
    saved.transform = host.transform;
    saved.autoresizing = host.autoresizingMask;
    saved.translates = host.translatesAutoresizingMaskIntoConstraints;
    saved.clips = host.clipsToBounds;
    saved.masks = host.layer.masksToBounds;
    saved.mask = host.layer.mask;
    CGRect source;
    CGAffineTransform rotation;
    if (!GSExternalSourceRect(saved, sample, &source, &rotation)) {
        GSExternalStatus = @"internal/fallback: remote host and current scene geometry disagree";
        return NO;
    }
    NSMutableArray *constraints = [NSMutableArray array];
    for (UIView *view = host.superview; view; view = view.superview) {
        for (NSLayoutConstraint *constraint in view.constraints) {
            if (constraint.active && (constraint.firstItem == host || constraint.secondItem == host)) {
                [constraints addObject:constraint];
            }
        }
        if (view == item.sceneView) break;
    }
    saved.constraints = constraints;
    GSExternalKeyboardWindow *window = [[GSExternalKeyboardWindow alloc] initWithWindowScene:item.window.windowScene];
    if (!window || CGRectIsEmpty(item.window.windowScene.coordinateSpace.bounds)) return NO;
    window.frame = item.window.windowScene.coordinateSpace.bounds;
    window.backgroundColor = UIColor.clearColor;
    window.opaque = NO;
    window.accessibilityViewIsModal = NO;
    window.windowLevel = MAX(item.window.windowLevel + 1, UIWindowLevelStatusBar + 30);
    GSExternalKeyboardController *controller = [GSExternalKeyboardController new];
    controller.view = [[UIView alloc] initWithFrame:window.bounds];
    controller.view.backgroundColor = UIColor.clearColor;
    controller.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    window.rootViewController = controller;
    UIView *stage = [UIView new];
    stage.clipsToBounds = YES;
    [controller.view addSubview:stage];
    UIView *viewport = [UIView new];
    viewport.clipsToBounds = NO; // Live key popovers may extend above the reported input region.
    [stage addSubview:viewport];
    session.overlay = window;
    session.stage = stage;
    session.viewport = viewport;
    session.snapshot = saved;
    window.keyboardHost = host;
    window.viewport = viewport;
    [NSLayoutConstraint deactivateConstraints:constraints];
    [host removeFromSuperview];
    host.translatesAutoresizingMaskIntoConstraints = YES;
    host.autoresizingMask = UIViewAutoresizingNone;
    host.clipsToBounds = NO;
    host.layer.masksToBounds = NO;
    [viewport addSubview:host];
    // Do not makeKey[AndVisible], resign/becomeFirstResponder, reloadInputViews or unmark.
    // The scene's existing first responder and remote input session remain untouched.
    return YES;
}

static BOOL GSExternalPlaceHost(GSExternalKeyboardSession *session, GSExternalKBSample sample) {
    GSExternalHostSnapshot *saved = session.snapshot;
    CGRect source;
    CGAffineTransform rotation;
    if (saved.host.superview != session.viewport || !CGRectEqualToRect(saved.host.bounds, saved.bounds) ||
        !GSExternalSourceRect(saved, sample, &source, &rotation)) {
        GSExternalRestoreHost(session);
        GSExternalStatus = @"internal/fallback: host changed; awaiting fresh source layout";
        return NO;
    }
    // Cache inputs before unhiding the overlay: UIKit may update its insets on show.
    session.lastOverlayBounds = session.overlay.bounds;
    session.lastSafeArea = session.overlay.safeAreaInsets;
    CGRect safe = GSExternalConfigureStage(session);
    session.stageSafeRect = safe;
    CGFloat availableWidth = MAX(1, safe.size.width - 16);
    CGFloat availableHeight = MIN(session.stage.bounds.size.height * 0.72, MAX(1, safe.size.height - 80));
    CGFloat scale = MIN(availableWidth / source.size.width, availableHeight / source.size.height);
    if (!isfinite(scale) || scale < 0.1) return NO;
    scale = MIN(scale, 1.25);
    CGSize size = CGSizeMake(source.size.width * scale, source.size.height * scale);
    session.dock = CGRectMake(CGRectGetMidX(safe) - size.width / 2,
                              CGRectGetMaxY(safe) - size.height, size.width, size.height);
    session.viewport.frame = session.dock;
    UIView *host = saved.host;
    host.transform = CGAffineTransformConcat(rotation, CGAffineTransformMakeScale(scale, scale));
    host.center = CGPointMake(-source.origin.x * scale, -source.origin.y * scale);
    // Mask only the live surface, with headroom for key previews. The original mask is retained.
    CGRect expanded = CGRectMake(source.origin.x, source.origin.y - 64,
                                  source.size.width, source.size.height + 64);
    CGRect local = CGRectApplyAffineTransform(expanded, CGAffineTransformInvert(rotation));
    local = CGRectOffset(local, CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.bounds = host.bounds;
    mask.position = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
    mask.path = [UIBezierPath bezierPathWithRect:local].CGPath;
    host.layer.mask = mask;
    saved.externalMask = mask;
    saved.placedTransform = host.transform;
    saved.placedCenter = host.center;
    session.overlay.windowLevel = MAX(session.item.window.windowLevel + 1, UIWindowLevelStatusBar + 30);
    session.overlay.userInteractionEnabled = YES;
    session.overlay.hidden = NO;
    GSExternalStatus = @"external/live-host (private cross-window contract unverified)";
    return YES;
}

static void GSExternalAvoid(GSExternalKeyboardSession *session) {
    GSExternalRestoreAvoidance(session);
    _G573996df *item = session.item;
    if (!GSExternalAvoidance || item.resizing || item.throwing || !session.overlay || CGRectIsNull(session.dock)) return;
    id<UICoordinateSpace> fixed = UIScreen.mainScreen.fixedCoordinateSpace;
    CGAffineTransform orient = gsOrientationTransform(session.deviceOrientation);
    CGAffineTransform inverse = CGAffineTransformInvert(orient);
    CGRect rect = [item.content convertRect:item.content.bounds toCoordinateSpace:fixed];
    rect = CGRectApplyAffineTransform(rect, inverse);
    CGRect available = CGRectInset(session.stageSafeRect, 8, 8);
    available.size.height = MIN(CGRectGetMaxY(available), CGRectGetMinY(session.dock) - 8) - available.origin.y;
    if (rect.size.width < 1 || rect.size.height < 1 || available.size.width < 64 || available.size.height < 64 ||
        CGRectContainsRect(available, rect)) return;
    CGFloat factor = MIN(1, MIN(available.size.width / rect.size.width, available.size.height / rect.size.height));
    if (factor < 0.25) return; // Refuse an unusably tiny temporary window.
    CGSize size = CGSizeMake(rect.size.width * factor, rect.size.height * factor);
    CGPoint target = CGPointMake(MIN(MAX(CGRectGetMidX(rect), CGRectGetMinX(available) + size.width / 2),
                                    CGRectGetMaxX(available) - size.width / 2),
                                 MIN(MAX(CGRectGetMidY(rect), CGRectGetMinY(available) + size.height / 2),
                                    CGRectGetMaxY(available) - size.height / 2));
    UIWindow *window = item.window;
    CGPoint centerFixed = [window convertPoint:CGPointMake(CGRectGetMidX(window.bounds), CGRectGetMidY(window.bounds))
                             toCoordinateSpace:fixed];
    CGPoint center = CGPointApplyAffineTransform(centerFixed, inverse);
    CGPoint scaledContentCenter = CGPointMake(center.x + (CGRectGetMidX(rect) - center.x) * factor,
                                              center.y + (CGRectGetMidY(rect) - center.y) * factor);
    CGPoint moved = CGPointMake(center.x + target.x - scaledContentCenter.x,
                                 center.y + target.y - scaledContentCenter.y);
    CGPoint destinationFixed = CGPointApplyAffineTransform(moved, orient);
    id<UICoordinateSpace> space = window.windowScene ? window.windowScene.coordinateSpace : fixed;
    session.baseCenter = window.center;
    session.baseTransform = window.transform;
    if (factor < 1) window.transform = CGAffineTransformConcat(session.baseTransform, CGAffineTransformMakeScale(factor, factor));
    window.center = [space convertPoint:destinationFixed fromCoordinateSpace:fixed];
    session.appliedCenter = window.center;
    session.appliedTransform = window.transform;
    session.avoiding = YES;
    // Deliberately no writes to spot, wantScale, scale, lift, homeSpot or saved layout.
}

void GSExternalSetSceneFocusRequest(GSExternalSceneFocusRequest request) {
    GSExternalMain(^{ GSExternalFocusRequest = [request copy]; });
}

NSString *GSExternalKeyboardStatus(void) {
    return NSThread.isMainThread ? GSExternalStatus : @"diagnostics require main thread";
}

BOOL GSExternalKeyboardContainsFixedPoint(CGPoint point) {
    if (!NSThread.isMainThread) return NO;
    GSExternalKeyboardSession *session = GSExternalSession;
    if (!session.overlay || session.overlay.hidden || CGRectIsNull(session.dock)) return NO;
    CGPoint devicePoint = CGPointApplyAffineTransform(point, CGAffineTransformInvert(gsOrientationTransform(session.deviceOrientation)));
    return CGRectContainsPoint(session.dock, devicePoint);
}

void GSKeyboardPreferencesChanged(void) {
    GSExternalMain(^{
        GSExternalKeyboardSession *session = GSExternalSession;
        NSInteger oldMode = session ? GSExternalMode(session.item) : 0;
        BOOL oldAvoidance = GSExternalAvoidance;
        GSExternalLoaded = YES;
        CFPreferencesAppSynchronize(CFSTR("com.duck.splitview"));
        id placement = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("keyboardPlacement"), CFSTR("com.duck.splitview")));
        GSExternalPlacement = [placement isKindOfClass:NSNumber.class] && [placement integerValue] == 1 ? 1 : 0;
        id modes = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("keyboardAppModes"), CFSTR("com.duck.splitview")));
        GSExternalAppModes = [modes isKindOfClass:NSDictionary.class] ? [modes copy] : @{};
        id avoidance = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("keyboardAvoidance"), CFSTR("com.duck.splitview")));
        GSExternalAvoidance = [avoidance isKindOfClass:NSNumber.class] ? [avoidance boolValue] : YES;
        if (!gsPrefEnabled || GSDeviceIsLocked()) GSExternalEnd(@"internal/disabled or locked");
        else if (session && (oldMode != GSExternalMode(session.item) || oldAvoidance != GSExternalAvoidance)) {
            // Other pages also publish settingschanged. Do not disturb marked text
            // or move a live host just because a shadow or Arc slider changed.
            if (oldMode != GSExternalMode(session.item)) GSExternalRestoreHost(session);
            session.needsAvoidance = YES;
            GSKeyboardTick();
        }
    });
}

void GSKeyboardDidTouchItem(_G573996df *item) {
    GSExternalMain(^{
        if (!GSExternalLoaded) GSKeyboardPreferencesChanged();
        if (!GSExternalUsable(item)) {
            if (GSExternalSession) GSExternalEnd(@"internal/unavailable or other owner touched");
            return;
        }
        NSString *identifier = GSExternalIdentifier(item.scene);
        pid_t pid = (pid_t)[[item.app processState] pid];
        if (!identifier.length || pid <= 0) {
            GSExternalEnd(@"internal/fallback: missing exact scene identity or PID");
            return;
        }
        GSExternalKeyboardSession *session = GSExternalSession;
        if (!session || session.item != item || session.ownerWindow != item.window ||
            session.scene != item.scene || session.pid != pid ||
            ![session.sceneID isEqualToString:identifier]) {
            GSExternalEnd(@"internal/requesting scene focus");
            session = [GSExternalKeyboardSession new];
            session.item = item;
            session.ownerWindow = item.window;
            session.scene = item.scene;
            session.sceneID = identifier;
            session.pid = pid;
            session.nonce = GSExternalKBNonce();
            session.requestedAt = GSExternalKBNow();
            session.dock = CGRectNull;
            if (!GSExternalKBOpen(&session->channels, GSExternalKBBase(pid, identifier))) {
                GSExternalStatus = @"internal/fallback: metadata transport unavailable";
                return;
            }
            GSExternalSession = session;
        }
        if (!GSExternalHasFocus(session) && GSExternalFocusRequest) {
            // Project scene-only tap path, independently checked below on the next tick.
            // No guessed/decoded private selector and no full-screen app activation here.
            if (!GSExternalFocusRequest(item.scene)) GSExternalStatus = @"internal/fallback: scene-only focus request rejected";
        }
        GSKeyboardTick();
    });
}

void GSKeyboardWillRemoveItem(_G573996df *item) {
    GSExternalMain(^{ if (GSExternalSession.item == item) GSExternalEnd(@"internal/owner removed"); });
}

void GSKeyboardWillMinimizeItem(_G573996df *item) {
    GSExternalMain(^{ if (GSExternalSession.item == item) GSExternalEnd(@"internal/owner minimized or shelved"); });
}

void GSKeyboardWillLayoutItem(_G573996df *item) {
    GSExternalMain(^{
        GSExternalKeyboardSession *session = GSExternalSession;
        if (session.item != item) return;
        // Remove temporary avoidance BEFORE layout/persistence reads geometry. Ordinary
        // dragging/scaling does not detach the host repeatedly during a marked-text session.
        // Re-position once after a real app/window layout, not on each heartbeat.
        session.needsAvoidance = YES;
        GSExternalRestoreAvoidance(session);
        if (item.splitRole != 0 || session.appOrientation != item.orientation ||
            session.deviceOrientation != GSExternalDeviceOrientation(item)) {
            // UIKit must measure the real host in its source scene after a rotation.
            GSExternalRestoreHost(session);
        }
    });
}

void GSKeyboardDidLayoutItem(_G573996df *item) {
    GSExternalMain(^{ if (GSExternalSession.item == item) GSKeyboardTick(); });
}

BOOL GSExternalLayoutKeyboardHost(_G573996df *item) {
    if (!NSThread.isMainThread) {
        GSExternalMain(^{ GSExternalLayoutKeyboardHost(item); });
        return YES;
    }
    if (item.splitRole != 0) {
        if (GSExternalSession.item == item) GSExternalEnd(@"legacy split keyboard");
        return NO; // Preserve the existing role 1/2 keyboard implementation verbatim.
    }
    return YES; // Native internal mode must not run legacy role/alpha/height code, even role == 0.
}

void GSKeyboardTick(void) {
    GSExternalMain(^{
        if (GSExternalInTick) return;
        GSExternalInTick = YES;
        @try {
        if (!GSExternalLoaded) GSKeyboardPreferencesChanged();
        do {
            if (!GSExternalSession) break;
            if (!GSCanPresentFloatingUI()) {
                GSExternalEnd(@"internal/disabled, locked or presentation unavailable");
                break;
            }
            GSExternalKeyboardSession *session = GSExternalSession;
            if (!session) break;
            _G573996df *item = session.item;
            if (!GSExternalUsable(item) || session.ownerWindow != item.window || session.scene != item.scene ||
                ![GSExternalIdentifier(item.scene) isEqualToString:session.sceneID] ||
                session.pid != (pid_t)[[item.app processState] pid]) {
                GSExternalEnd(@"internal/owner scene or process generation changed");
                break;
            }
            uint64_t now = GSExternalKBNow();
            if (!GSExternalHasFocus(session)) {
                GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/fallback: exact scene focus not verified";
                if (session.verifiedFocus || now - session.requestedAt > 800) {
                    GSExternalEnd(@"internal/focus moved to another scene or app");
                }
                break;
            }
            session.verifiedFocus = YES;
            if (!session.leaseAt || now - session.leaseAt >= 200) {
                GSExternalPublishSystemLease(now);
                session.leaseAt = now;
                if (GSExternalMode(item) == 1) notify_set_state(session->channels.lease, now);
            }
            GSExternalSuspendLegacyControls(YES);
            if (GSExternalMode(item) != 1) {
                if (session.lastQueryAt) {
                    notify_set_state(session->channels.request, 0);
                    notify_set_state(session->channels.lease, 0);
                    session.lastQueryAt = session.lastCommit = session.reportAt = 0;
                    session.nonce = GSExternalKBNonce();
                }
                if (session.snapshot || session.avoiding) GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/native session";
                break;
            }
            if (!session.lastQueryAt || (now - session.lastQueryAt > 900 &&
                (!session.reportAt || now - session.reportAt > 750))) {
                // Retry only while the requesting scene remains focused; a suspended
                // process can miss the first Darwin notification.
                session.lastQueryAt = now;
                notify_set_state(session->channels.lease, now);
                notify_set_state(session->channels.request, session.nonce);
                NSString *query = [NSString stringWithFormat:@"com.duck.splitview.keyboard.query.%d", session.pid];
                notify_post(query.UTF8String);
            }
            GSExternalKBSample sample = {0};
            if (!GSExternalKBRead(session->channels, session.nonce, &sample)) {
                if (!session.reportAt || now - session.reportAt > 750) GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/fallback: awaiting scene/generation-checked metadata";
                break;
            }
            if (session.instance && session.instance != sample.instance) {
                GSExternalEnd(@"internal/process instance changed; new touch required");
                break;
            }
            session.instance = sample.instance;
            if (session.lastCommit != sample.commit) {
                session.lastCommit = sample.commit;
                session.reportAt = now;
            }
            if (now - session.reportAt > 750 ||
                (sample.flags & (GSExternalKBVisible | GSExternalKBResponder | GSExternalKBGeometry)) !=
                    (GSExternalKBVisible | GSExternalKBResponder | GSExternalKBGeometry)) {
                GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/keyboard hidden, stale or no exact scene responder";
                break;
            }
            NSInteger device = GSExternalDeviceOrientation(item);
            if (sample.orientation != item.orientation) {
                GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/awaiting current app orientation measurement";
                break;
            }
            BOOL rotated = session.deviceOrientation != device || session.appOrientation != item.orientation;
            session.deviceOrientation = device;
            session.appOrientation = item.orientation;
            if (rotated && session.snapshot) {
                GSExternalRestoreHost(session);
                GSExternalStatus = @"internal/remeasuring source host after rotation";
                break;
            }
            // Dragging changes the floating content, not the docked keyboard. Only
            // rebuild the stage and its mask when the host or its geometry changed.
            GSExternalHostSnapshot *saved = session.snapshot;
            BOOL hostUnchanged = saved && !rotated && !session.overlay.hidden &&
                saved.host.superview == session.viewport && !saved.host.hidden &&
                saved.host.layer.mask == saved.externalMask &&
                CGRectEqualToRect(saved.host.bounds, saved.bounds) &&
                CGAffineTransformEqualToTransform(saved.host.transform, saved.placedTransform) &&
                CGPointEqualToPoint(saved.host.center, saved.placedCenter) &&
                CGRectEqualToRect(sample.rect, session.lastRect) &&
                CGSizeEqualToSize(sample.extent, session.lastExtent) &&
                CGRectEqualToRect(session.overlay.bounds, session.lastOverlayBounds) &&
                UIEdgeInsetsEqualToEdgeInsets(session.overlay.safeAreaInsets, session.lastSafeArea);
            if (hostUnchanged) {
                UIWindowLevel level = MAX(item.window.windowLevel + 1, UIWindowLevelStatusBar + 30);
                if (session.overlay.windowLevel != level) session.overlay.windowLevel = level;
            } else {
                if (!GSExternalAttachHost(session, sample) || !GSExternalPlaceHost(session, sample)) {
                    GSExternalRestoreHost(session);
                    break;
                }
                session.lastRect = sample.rect;
                session.lastExtent = sample.extent;
                session.needsAvoidance = YES;
            }
            if (item.resizing || item.throwing) {
                if (session.avoiding) GSExternalRestoreAvoidance(session);
                session.needsAvoidance = YES; // Also handle gestures ending without a final layout.
            } else if (session.needsAvoidance) {
                session.needsAvoidance = NO;
                GSExternalAvoid(session);
            }
        } while (0);
        } @catch (__unused NSException *exception) {
            GSExternalEnd(@"internal/fallback: system rejected live host placement");
        } @finally {
            GSExternalInTick = NO;
        }
    });
}

__attribute__((constructor)) static void GSExternalKeyboardInitialize(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        GSKeyboardPreferencesChanged();
        // Normal operation is driven by the integrator's main-thread tick. These notifications
        // shorten metadata/lock cleanup latency; none intercept or consume UIKit notifications.
        int token;
        notify_register_dispatch("com.duck.splitview.keyboard.report", &token, dispatch_get_main_queue(), ^(int value) {
            GSKeyboardTick();
        });
        // Preference changes arrive once through GSFeaturePreferencesChanged.
        notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int value) {
            GSKeyboardTick();
        });
    });
}
