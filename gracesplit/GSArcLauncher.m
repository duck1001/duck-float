#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/message.h>
#import <notify.h>
#import "GSFloatFeatures.h"
#import "GSArcGeometry.h"
#import "GSExternalKeyboard.h"

/* Built in, not an adapter for a third-party Arc package. No hooks, haptics,
 * sound, secure-content flags, event replay, or capture-protection tricks.
 * Prefer the project's native gesture surface, restricted to two small bottom
 * corners. On unsupported systems or in compatibility mode, two independent
 * corner windows reserve touches from touch-down. Never replay touches.
 * The full-screen drawing window is always non-key and noninteractive. */
static NSString *const GSArcDomain = @"com.duck.splitview";
static BOOL GSArcIsSpringBoard(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
}
static id GSArcRead(NSString *key, id fallback) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                         (__bridge CFStringRef)GSArcDomain));
    return value ?: fallback;
}
static double GSArcNumber(NSString *key, double fallback, double low, double high) {
    id value = GSArcRead(key, nil);
    return [value isKindOfClass:NSNumber.class] ? GSArcClamp([value doubleValue], low, high) : fallback;
}
static NSArray<NSString *> *GSArcStrings(id value) {
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableOrderedSet *result = [NSMutableOrderedSet orderedSet];
    for (id item in value) {
        if ([item isKindOfClass:NSString.class] && [item length] && [item length] <= 512)
            [result addObject:item];
    }
    return result.array;
}
static id GSArcGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    @try {
        if ([object respondsToSelector:selector]) return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {}
    return nil;
}
static NSArray<NSString *> *GSArcToolActions(void) {
    return @[@"restoreLast", @"showShelf", @"hideAll", @"restoreAll", @"minimize", @"fullscreen"];
}
static NSString *GSArcToolName(NSString *action) {
    return @{@"restoreLast":@"恢复最近浮窗", @"showShelf":@"浮窗收纳架", @"hideAll":@"隐藏全部浮窗",
             @"restoreAll":@"恢复全部浮窗", @"minimize":@"最小化当前浮窗", @"fullscreen":@"当前浮窗全屏"}[action] ?: action;
}
static NSString *GSArcToolSymbol(NSString *action) {
    return @{@"restoreLast":@"arrow.uturn.backward", @"showShelf":@"square.stack.3d.up",
             @"hideAll":@"eye.slash", @"restoreAll":@"rectangle.stack", @"minimize":@"minus.rectangle",
             @"fullscreen":@"arrow.up.left.and.arrow.down.right"}[action] ?: @"circle";
}
static UIImage *GSArcAppIcon(NSString *bundle) {
    SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    @try {
        if ([UIImage respondsToSelector:selector]) {
            id image = ((id (*)(id, SEL, id, NSInteger, CGFloat))objc_msgSend)(UIImage.class, selector,
                        bundle, 2, UIScreen.mainScreen.scale);
            if ([image isKindOfClass:UIImage.class]) return image;
        }
    } @catch (__unused NSException *exception) {}
    return [UIImage systemImageNamed:@"app.dashed"];
}
static NSString *GSArcAppName(NSString *bundle) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL selector = NSSelectorFromString(@"applicationProxyForIdentifier:");
    @try {
        if ([proxyClass respondsToSelector:selector]) {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, selector, bundle);
            id name = GSArcGet(proxy, @"localizedName");
            if ([name isKindOfClass:NSString.class] && [name length]) return name;
        }
    } @catch (__unused NSException *exception) {}
    return bundle;
}
static NSString *GSArcFrontmostBundle(void) {
    /* Read-only, readable SpringBoard selectors. If exclusion lookup is
     * unavailable, a nonempty exclusion list pauses the launcher (fail closed).
     * Lock/global-switch checks always use the shared guard. */
    UIApplication *application = UIApplication.sharedApplication;
    id front = GSArcGet(application, @"_accessibilityFrontMostApplication");
    if (!front) front = GSArcGet(application, @"frontmostApplication");
    id bundle = GSArcGet(front, @"bundleIdentifier");
    if (![bundle isKindOfClass:NSString.class]) bundle = GSArcGet(front, @"displayIdentifier");
    return [bundle isKindOfClass:NSString.class] ? bundle : nil;
}

@interface GSArcConfiguration : NSObject
@property BOOL enabled;
@property BOOL hideDuringCapture;
@property BOOL useSystemGesture;
@property NSInteger side;
@property NSInteger appLayers;
@property NSInteger toolLayers;
@property NSInteger openMode;
@property CGFloat triggerSize;
@property CGFloat edgeMargin;
@property CGFloat sensitivity;
@property (copy) NSArray<NSString *> *apps;
@property (copy) NSArray<NSString *> *tools;
@property (copy) NSArray<NSString *> *excluded;
+ (instancetype)read;
@end
@implementation GSArcConfiguration
+ (instancetype)read {
    CFPreferencesAppSynchronize((__bridge CFStringRef)GSArcDomain);
    GSArcConfiguration *c = [self new];
    c.enabled = GSArcNumber(@"arcEnabled", 1, 0, 1) != 0;
    c.side = (NSInteger)GSArcNumber(@"arcSide", 2, 0, 2);
    c.triggerSize = GSArcNumber(@"arcTriggerSize", 36, 16, 80);
    c.edgeMargin = GSArcNumber(@"arcEdgeMargin", 9, 0, 40);
    c.sensitivity = GSArcNumber(@"arcSensitivity", 1, .5, 2);
    c.appLayers = (NSInteger)GSArcNumber(@"arcAppLayers", 2, 0, 4);
    c.toolLayers = (NSInteger)GSArcNumber(@"arcToolLayers", 1, 0, 3);
    c.openMode = (NSInteger)GSArcNumber(@"arcOpenMode", 0, 0, 1);
    c.hideDuringCapture = GSArcNumber(@"arcHideDuringCapture", 1, 0, 1) != 0;
    c.useSystemGesture = GSArcNumber(@"arcUseSystemGesture", 1, 0, 1) != 0;
    c.apps = GSArcStrings(GSArcRead(@"arcApplications", @[]));
    c.excluded = GSArcStrings(GSArcRead(@"arcExcludedApps", @[]));
    NSArray *tools = GSArcStrings(GSArcRead(@"arcTools", @[@"restoreLast", @"showShelf", @"hideAll", @"restoreAll"]));
    NSMutableArray *supported = [NSMutableArray array];
    for (NSString *tool in tools) if ([GSArcToolActions() containsObject:tool]) [supported addObject:tool];
    c.tools = supported;
    return c;
}
@end

@class GSArcSurfaceView, GSArcHotspotView, GSArcGestureRecognizer;
@interface GSArcManager : NSObject
@property (nonatomic, strong) GSArcConfiguration *configuration;
@property (nonatomic, strong) GSArcSurfaceView *surface;
@property (nonatomic) BOOL active;
- (void)reload;
- (void)dismiss;
- (BOOL)canUse;
- (BOOL)acceptTouchAt:(CGPoint)point right:(BOOL)right;
- (GSArcGeometry)geometryForRight:(BOOL)right;
- (CGPoint)pointForTouch:(UITouch *)touch;
- (void)gestureChanged:(GSArcGestureRecognizer *)gesture;
- (void)surfaceDidLayout;
- (void)refreshAvailability;
@end

@interface GSArcDrawingWindow : UIWindow @end
@implementation GSArcDrawingWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event { return NO; }
- (BOOL)canBecomeKeyWindow { return NO; }
@end
@interface GSArcHotspotController : UIViewController @end
@implementation GSArcHotspotController
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
@end

@interface GSArcHotspotWindow : UIWindow @end
@implementation GSArcHotspotWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden) return NO;
    UIView *root = self.rootViewController.view;
    return root && [root pointInside:[root convertPoint:point fromView:self] withEvent:event];
}
@end

@interface GSArcDialView : UIView
@property GSArcGeometry geometry;
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *rings;
@property NSInteger selectedRing;
@property NSInteger selectedSlot;
@end
static CGPoint GSArcPolar(GSArcGeometry g, double radius, double angle) {
    return CGPointMake(g.originX + (g.right ? -1 : 1) * cos(angle) * radius,
                       g.originY - sin(angle) * radius);
}
@implementation GSArcDialView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO; self.userInteractionEnabled = NO;
        _selectedRing = _selectedSlot = -1;
    }
    return self;
}
- (void)drawRect:(CGRect)rect {
    GSArcGeometry g = self.geometry;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context || !g.ringCount) return;
    CGPoint origin = CGPointMake(g.originX, g.originY);
    for (int ring = 0; ring < g.ringCount; ring++) {
        UIColor *color = ring < g.toolLayers ? [UIColor colorWithRed:.22 green:.17 blue:.12 alpha:.91]
                                                  : [UIColor colorWithRed:.08 green:.14 blue:.22 alpha:.91];
        CGContextSetStrokeColorWithColor(context, color.CGColor);
        CGContextSetLineWidth(context, MAX(1, g.ringWidth - 2));
        CGContextAddArc(context, origin.x, origin.y, g.deadRadius + (ring + .5) * g.ringWidth,
                        g.right ? -M_PI : -M_PI_2, g.right ? -M_PI_2 : 0, 0);
        CGContextStrokePath(context);
        NSArray *items = ring < (int)self.rings.count ? self.rings[ring] : @[];
        if (ring == self.selectedRing && self.selectedSlot >= 0 && self.selectedSlot < (NSInteger)items.count) {
            double step = GS_ARC_HALF_PI / items.count;
            double start = step * self.selectedSlot, end = start + step;
            double inner = g.deadRadius + ring * g.ringWidth + 1, outer = inner + g.ringWidth - 2;
            CGPoint p = GSArcPolar(g, inner, start);
            CGContextMoveToPoint(context, p.x, p.y);
            for (int i = 0; i <= 16; i++) {
                p = GSArcPolar(g, outer, start + (end - start) * i / 16);
                CGContextAddLineToPoint(context, p.x, p.y);
            }
            for (int i = 16; i >= 0; i--) {
                p = GSArcPolar(g, inner, start + (end - start) * i / 16);
                CGContextAddLineToPoint(context, p.x, p.y);
            }
            CGContextClosePath(context);
            CGContextSetFillColorWithColor(context, [UIColor colorWithRed:.12 green:.52 blue:1 alpha:.85].CGColor);
            CGContextFillPath(context);
        }
        [items enumerateObjectsUsingBlock:^(NSDictionary *item, NSUInteger index, BOOL *stop) {
            GSArcPoint center = GSArcSlotCenter(g, ring, (int)index, (int)items.count);
            double radius = g.deadRadius + (ring + .5) * g.ringWidth;
            CGFloat size = MIN(g.iconSize, MAX(10, GS_ARC_HALF_PI * radius / MAX(1, items.count) - 7));
            CGRect iconRect = CGRectMake(center.x - size / 2, center.y - size / 2, size, size);
            BOOL app = [item[@"kind"] isEqualToString:@"app"];
            UIBezierPath *back = [UIBezierPath bezierPathWithRoundedRect:iconRect cornerRadius:size * .23];
            [(app ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:.12]) setFill];
            [back fill];
            UIImage *image = item[@"image"];
            if (image) {
                CGContextSaveGState(context); [back addClip];
                CGRect drawRect = app ? iconRect : CGRectInset(iconRect, size * .18, size * .18);
                [image drawInRect:drawRect];
                CGContextRestoreGState(context);
            }
        }];
    }
}
@end

@interface GSArcSurfaceView : UIView
@property (nonatomic, strong) GSArcDialView *dial;
@property (nonatomic, strong) UIVisualEffectView *hud;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *hintLabel;
- (void)showTitle:(NSString *)title hint:(NSString *)hint geometry:(GSArcGeometry)g toast:(BOOL)toast;
@end
@implementation GSArcSurfaceView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor; self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _dial = [[GSArcDialView alloc] initWithFrame:self.bounds];
        _dial.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_dial]; _dial.hidden = YES;
        _hud = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
        _hud.layer.cornerRadius = 16; _hud.clipsToBounds = YES; _hud.hidden = YES;
        [self addSubview:_hud];
        _titleLabel = [UILabel new]; _titleLabel.textColor = UIColor.whiteColor;
        _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]; _titleLabel.numberOfLines = 2;
        _hintLabel = [UILabel new]; _hintLabel.textColor = [UIColor colorWithWhite:1 alpha:.8];
        _hintLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]; _hintLabel.numberOfLines = 0;
        [_hud.contentView addSubview:_titleLabel]; [_hud.contentView addSubview:_hintLabel];
    }
    return self;
}
- (void)showTitle:(NSString *)title hint:(NSString *)hint geometry:(GSArcGeometry)g toast:(BOOL)toast {
    self.titleLabel.text = title; self.hintLabel.text = hint; self.hud.hidden = NO;
    CGFloat width = MIN(360, MAX(120, self.bounds.size.width - 36));
    BOOL landscape = self.bounds.size.width > self.bounds.size.height * 1.2;
    if (landscape && !toast) width = MIN(width, MAX(120, self.bounds.size.width - g.outerRadius - 50));
    CGSize titleSize = [self.titleLabel sizeThatFits:CGSizeMake(width - 24, CGFLOAT_MAX)];
    CGSize hintSize = [self.hintLabel sizeThatFits:CGSizeMake(width - 24, CGFLOAT_MAX)];
    CGFloat height = titleSize.height + hintSize.height + 30;
    CGFloat x = (self.bounds.size.width - width) / 2;
    CGFloat y = toast ? self.bounds.size.height * .32 : MAX(self.safeAreaInsets.top + 12, g.originY - g.outerRadius - height - 12);
    if (landscape && !toast) { x = g.right ? self.safeAreaInsets.left + 16 : self.bounds.size.width - self.safeAreaInsets.right - width - 16; y = self.safeAreaInsets.top + 16; }
    y = MIN(y, MAX(self.safeAreaInsets.top, self.bounds.size.height - self.safeAreaInsets.bottom - height - 12));
    self.hud.frame = CGRectMake(x, y, width, height);
    self.titleLabel.frame = CGRectMake(12, 12, width - 24, titleSize.height);
    self.hintLabel.frame = CGRectMake(12, CGRectGetMaxY(self.titleLabel.frame) + 6, width - 24, hintSize.height);
}
@end

@interface GSArcSurfaceController : UIViewController
@property (nonatomic, weak) GSArcManager *manager;
@end
@implementation GSArcSurfaceController
- (void)loadView { self.view = [[GSArcSurfaceView alloc] initWithFrame:UIScreen.mainScreen.bounds]; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self.manager surfaceDidLayout]; }
- (void)viewSafeAreaInsetsDidChange { [super viewSafeAreaInsetsDidChange]; [self.manager surfaceDidLayout]; }
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [self.manager dismiss];
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
        [weakSelf.manager surfaceDidLayout];
    }];
}
@end
@interface GSArcGestureRecognizer : UIGestureRecognizer <UIGestureRecognizerDelegate>
@property (nonatomic, weak) GSArcManager *manager;
@property (nonatomic) BOOL right;
@property (nonatomic) CGPoint currentPoint;
@end
@implementation GSArcGestureRecognizer {
    CGPoint _startPoint;
    __weak UITouch *_trackedTouch;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (touch.type != UITouchTypeDirect || !self.manager.surface.window) return NO;
    if (_trackedTouch) return YES; // a second finger will cancel, never commit
    CGPoint point = [self.manager pointForTouch:touch];
    GSArcGeometry geometry = [self.manager geometryForRight:self.right];
    if (!GSArcContainsTrigger(geometry, point.x, point.y)) return NO;
    return [self.manager acceptTouchAt:point right:self.right];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_trackedTouch || touches.count != 1 || event.allTouches.count != 1 || ![self.manager canUse]) {
        self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *touch = touches.anyObject;
    self.currentPoint = _startPoint = [self.manager pointForTouch:touch];
    if (![self.manager acceptTouchAt:_startPoint right:self.right]) { self.state = UIGestureRecognizerStateFailed; return; }
    _trackedTouch = touch;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = _trackedTouch;
    if (!touch || ![touches containsObject:touch]) return;
    if (![self.manager canUse] || event.allTouches.count > 1) {
        self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    self.currentPoint = [self.manager pointForTouch:touch];
    CGFloat dx = (self.currentPoint.x - _startPoint.x) * (self.right ? -1 : 1);
    CGFloat dy = _startPoint.y - self.currentPoint.y;
    CGFloat threshold = GSArcClamp(12 / self.manager.configuration.sensitivity, 6, 24);
    if (self.state == UIGestureRecognizerStatePossible) {
        CGPoint hit = self.currentPoint;
        if (!isfinite(hit.x) || !isfinite(hit.y) || dx < -6 || dy < -6) {
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (hypot(dx, dy) < threshold) return;
        self.state = UIGestureRecognizerStateBegan;
    } else self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (![_trackedTouch isKindOfClass:UITouch.class] || ![touches containsObject:_trackedTouch]) return;
    self.currentPoint = [self.manager pointForTouch:_trackedTouch];
    self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}
- (void)reset { [super reset]; _trackedTouch = nil; self.currentPoint = CGPointZero; }
@end

@interface GSArcHotspotView : UIView
@property (nonatomic, weak) GSArcManager *manager;
@property (nonatomic) BOOL right;
@end
@implementation GSArcHotspotView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) { self.backgroundColor = UIColor.clearColor; self.opaque = NO; }
    return self;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGPoint p = [self convertPoint:point toView:self.window];
    p = [self.window convertPoint:p toWindow:self.manager.surface.window];
    p = [self.manager.surface convertPoint:p fromView:self.manager.surface.window];
    return [self.manager acceptTouchAt:p right:self.right];
}
- (void)drawRect:(CGRect)rect {
    CGFloat radius = MIN(16, MIN(self.bounds.size.width, self.bounds.size.height) - 2);
    CGPoint center = CGPointMake(self.right ? self.bounds.size.width : 0, self.bounds.size.height);
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center radius:radius
                         startAngle:self.right ? -M_PI + .16 : -M_PI_2 + .16
                           endAngle:self.right ? -M_PI_2 - .16 : -.16 clockwise:YES];
    [[UIColor colorWithRed:.35 green:.7 blue:1 alpha:.8] setStroke];
    path.lineWidth = 3; path.lineCapStyle = kCGLineCapRound; [path stroke];
}
@end

@interface GSArcManager ()
@property (nonatomic, strong) GSArcDrawingWindow *drawingWindow;
@property (nonatomic, strong) NSArray<GSArcHotspotWindow *> *hotspotWindows;
@property (nonatomic, strong) NSArray<GSArcGestureRecognizer *> *gestures;
@property (nonatomic, strong) NSTimer *guardTimer;
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *rings;
@property (nonatomic, strong) NSDictionary *selectedItem;
@property (nonatomic) GSArcGeometry currentGeometry;
@property (nonatomic) NSInteger page;
@property (nonatomic) NSInteger pageCount;
@property (nonatomic) NSUInteger revision;
@property (nonatomic) NSUInteger hoverRevision;
@property (nonatomic) NSUInteger toastRevision;
@property (nonatomic) BOOL dismissing;
@property (nonatomic) BOOL layingOut;
@property (nonatomic) BOOL needsMoveAfterPage;
@property (nonatomic) CGPoint lastPoint;
@property (nonatomic) CGPoint pageTurnPoint;
@property (nonatomic) CGSize lastSize;
@property (nonatomic) UIEdgeInsets lastInsets;
@end

@implementation GSArcManager
- (instancetype)init {
    if ((self = [super init])) {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(captureChanged:) name:UIScreenCapturedDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(screenshotTaken:) name:UIApplicationUserDidTakeScreenshotNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UIDeviceOrientationDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UIScreenModeDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UIApplicationDidFinishLaunchingNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:@"SBFrontmostApplicationDidChangeNotification" object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UISceneDidActivateNotification object:nil];
        [center addObserver:self selector:@selector(environmentChanged:) name:UISceneDidDisconnectNotification object:nil];
    }
    return self;
}
- (void)dealloc { [self.guardTimer invalidate]; [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)reload {
    [self dismiss]; self.revision++;
    self.configuration = [GSArcConfiguration read]; self.page = 0;
    [self refreshAvailability];
}
- (BOOL)canUse {
    if (!self.configuration.enabled || (!self.configuration.appLayers && !self.configuration.toolLayers) ||
        !GSCanPresentFloatingUI()) return NO;
    if (self.configuration.hideDuringCapture && UIScreen.mainScreen.isCaptured) return NO;
    if (self.configuration.excluded.count) {
        NSString *front = GSArcFrontmostBundle();
        if (!front || [self.configuration.excluded containsObject:front]) return NO;
    }
    return YES;
}
- (GSArcGeometry)geometryForRight:(BOOL)right {
    CGSize size = self.surface ? self.surface.bounds.size : UIScreen.mainScreen.bounds.size;
    UIEdgeInsets safe = self.surface ? self.surface.safeAreaInsets : UIEdgeInsetsZero;
    GSArcConfiguration *c = self.configuration;
    return GSArcMakeGeometry(size.width, size.height, safe.left, safe.right, safe.top, safe.bottom,
                             c.edgeMargin, c.triggerSize, c.sensitivity, (int)c.appLayers, (int)c.toolLayers, right);
}
- (CGPoint)pointForTouch:(UITouch *)touch {
    UIView *source = touch.window ?: self.gestures.firstObject.view;
    if (!source || !self.drawingWindow) return CGPointMake(-1, -1);
    CGPoint point = [touch locationInView:source];
    CGPoint fixed = [source convertPoint:point toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
    return [self.surface convertPoint:fixed fromCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
}
- (BOOL)acceptTouchAt:(CGPoint)point right:(BOOL)right {
    if (![self canUse] || !self.drawingWindow || self.drawingWindow.hidden) return NO;
    NSInteger side = self.configuration.side;
    if ((side == 0 && right) || (side == 1 && !right)) return NO;
    if (!GSArcContainsTrigger([self geometryForRight:right], point.x, point.y)) return NO;
    CGPoint fixed = [self.surface convertPoint:point toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
    return !GSExternalKeyboardContainsFixedPoint(fixed);
}
- (void)ensureWindows {
    if (!self.configuration.enabled) return;
    UIWindowScene *oldScene = self.drawingWindow.windowScene;
    if (oldScene && ![UIApplication.sharedApplication.connectedScenes containsObject:oldScene]) {
        [self dismiss]; self.drawingWindow.hidden = YES;
        for (GSArcGestureRecognizer *gesture in self.gestures) [gesture.view removeGestureRecognizer:gesture];
        for (UIWindow *window in self.hotspotWindows) window.hidden = YES;
        self.hotspotWindows = nil; self.gestures = nil; self.surface = nil; self.drawingWindow = nil;
    }
    if (self.drawingWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class] || ((UIWindowScene *)candidate).screen != UIScreen.mainScreen) continue;
        if (candidate.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)candidate; break; }
        if (candidate.activationState == UISceneActivationStateForegroundInactive) scene = (UIWindowScene *)candidate;
    }
    /* SpringBoard versions without an application UIWindowScene retain legacy
     * system windows. Support that path without creating/making a scene key. */
    if (!scene) for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.screen == UIScreen.mainScreen && window.windowScene && window.windowScene.activationState != UISceneActivationStateUnattached) {
            scene = window.windowScene; break;
        }
    }
    if (!scene && !UIApplication.sharedApplication.windows.count) return; /* Retry after launch. */
    self.drawingWindow = scene ? [[GSArcDrawingWindow alloc] initWithWindowScene:scene]
                              : [[GSArcDrawingWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.drawingWindow.frame = scene ? scene.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    // Drawing only. Keep the dial readable above free windows (+20) and shelf
    // (+50) without intercepting hits or competing with system alert windows.
    self.drawingWindow.windowLevel = UIWindowLevelStatusBar + 60;
    self.drawingWindow.backgroundColor = UIColor.clearColor;
    self.drawingWindow.userInteractionEnabled = NO;
    GSArcSurfaceController *controller = [GSArcSurfaceController new]; controller.manager = self;
    self.drawingWindow.rootViewController = controller;
    self.surface = (GSArcSurfaceView *)controller.view;
    NSMutableArray *windows = [NSMutableArray array], *gestures = [NSMutableArray array];
    for (int right = 0; right < 2; right++) {
        GSArcHotspotWindow *window = scene ? [[GSArcHotspotWindow alloc] initWithWindowScene:scene]
                                            : [[GSArcHotspotWindow alloc] initWithFrame:CGRectZero];
        window.backgroundColor = UIColor.clearColor; window.windowLevel = UIWindowLevelStatusBar + 3;
        UIViewController *root = [GSArcHotspotController new];
        GSArcHotspotView *view = [[GSArcHotspotView alloc] initWithFrame:CGRectZero];
        view.manager = self; view.right = right; root.view = view; window.rootViewController = root;
        GSArcGestureRecognizer *gesture = [[GSArcGestureRecognizer alloc] initWithTarget:self action:@selector(gestureChanged:)];
        gesture.manager = self; gesture.right = right; gesture.delegate = gesture;
        gesture.cancelsTouchesInView = YES; gesture.delaysTouchesBegan = NO; gesture.delaysTouchesEnded = NO;
        gesture.requiresExclusiveTouchType = YES; gesture.allowedTouchTypes = @[@(UITouchTypeDirect)];
        [view addGestureRecognizer:gesture]; [windows addObject:window]; [gestures addObject:gesture];
    }
    self.hotspotWindows = windows; self.gestures = gestures;
    [self.drawingWindow layoutIfNeeded]; [self surfaceDidLayout];
}
- (void)surfaceDidLayout {
    if (self.layingOut || !self.surface || self.hotspotWindows.count != 2) return;
    self.layingOut = YES;
    CGSize size = self.surface.bounds.size; UIEdgeInsets safe = self.surface.safeAreaInsets;
    if (!CGSizeEqualToSize(size, self.lastSize) || !UIEdgeInsetsEqualToEdgeInsets(safe, self.lastInsets)) {
        [self dismiss]; self.lastSize = size; self.lastInsets = safe;
    }
    for (int right = 0; right < 2; right++) {
        GSArcGeometry g = [self geometryForRight:right];
        CGRect rect = CGRectMake(g.originX - (right ? g.triggerSize : 0), g.originY - g.triggerSize,
                                 g.triggerSize, g.triggerSize);
        rect = [self.surface convertRect:rect toView:self.drawingWindow];
        rect = [self.drawingWindow convertRect:rect toWindow:nil];
        GSArcHotspotWindow *window = self.hotspotWindows[right];
        if (!CGRectEqualToRect(window.frame, rect)) window.frame = rect;
        [window.rootViewController.view setNeedsDisplay];
    }
    self.layingOut = NO;
}
- (void)refreshAvailability {
    BOOL usable = [self canUse];
    if (usable) [self ensureWindows];
    if (!usable && (self.active || (self.surface && !self.surface.hud.hidden))) [self dismiss];
    UIView *system = usable && self.configuration.useSystemGesture ? GSSystemGestureSurface() : nil;
    UIWindow *container = [system isKindOfClass:UIWindow.class] ? (UIWindow *)system : system.window;
    if (!container || container.screen != UIScreen.mainScreen || system.hidden || !system.userInteractionEnabled)
        system = nil;
    self.drawingWindow.hidden = !usable;
    for (NSUInteger index = 0; index < self.hotspotWindows.count; index++) {
        BOOL sideEnabled = self.configuration.side == 2 || self.configuration.side == (NSInteger)index;
        GSArcHotspotWindow *marker = self.hotspotWindows[index];
        GSArcGestureRecognizer *gesture = self.gestures[index];
        // Exactly one recipient per side. In native mode the corner markers
        // draw only; both touch delays are off and a short tap never recognizes.
        UIView *recipient = usable && sideEnabled ? (system ?: marker.rootViewController.view) : nil;
        if (gesture.view != recipient) {
            if (self.active) [self dismiss];
            [gesture.view removeGestureRecognizer:gesture];
            if (recipient) [recipient addGestureRecognizer:gesture];
        }
        marker.userInteractionEnabled = usable && sideEnabled && !system;
        marker.hidden = !usable || !sideEnabled;
    }
    // An exclusion list may need a fallback foreground-app check on OS versions
    // without a change notification. No other idle state needs a repeating timer.
    BOOL needsTimer = self.configuration.enabled && self.configuration.excluded.count && GSCanPresentFloatingUI();
    if (!needsTimer) { [self.guardTimer invalidate]; self.guardTimer = nil; }
    else if (!self.guardTimer) {
        __weak typeof(self) weakSelf = self;
        self.guardTimer = [NSTimer timerWithTimeInterval:.8 repeats:YES block:^(__unused NSTimer *timer) {
            [weakSelf refreshAvailability];
        }];
        self.guardTimer.tolerance = .1;
        [NSRunLoop.mainRunLoop addTimer:self.guardTimer forMode:NSRunLoopCommonModes];
    }
    if (usable) [self surfaceDidLayout];
}
- (void)captureChanged:(NSNotification *)notification {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self captureChanged:notification]; }); return; }
    if (self.configuration.hideDuringCapture && UIScreen.mainScreen.isCaptured) [self dismiss];
    [self refreshAvailability];
}
- (void)screenshotTaken:(NSNotification *)notification {
    /* This notification is AFTER the screenshot. Dismissing now cannot remove
     * pixels from the screenshot that has already been taken. */
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self screenshotTaken:notification]; }); return; }
    if (self.configuration.hideDuringCapture) [self dismiss];
}
- (void)environmentChanged:(NSNotification *)notification {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self environmentChanged:notification]; }); return; }
    [self dismiss]; [self refreshAvailability];
}
- (NSDictionary *)itemWithKind:(NSString *)kind value:(NSString *)value {
    BOOL app = [kind isEqualToString:@"app"];
    NSString *title = app ? GSArcAppName(value) : GSArcToolName(value);
    NSString *symbol = [kind isEqualToString:@"page"] ? ([value isEqualToString:@"next"] ? @"chevron.forward" : @"chevron.backward") : GSArcToolSymbol(value);
    if ([kind isEqualToString:@"page"]) title = [value isEqualToString:@"next"] ? @"下一页（停留翻页）" : @"上一页（停留翻页）";
    UIImage *image = app ? GSArcAppIcon(value) : [[UIImage systemImageNamed:symbol] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    NSMutableDictionary *item = [@{@"kind":kind, @"value":value, @"title":title ?: value} mutableCopy];
    if (image) item[@"image"] = image;
    return item;
}
- (void)distribute:(NSArray *)items into:(NSMutableArray<NSMutableArray *> *)rings
            start:(NSInteger)start layers:(NSInteger)layers reserveLast:(NSInteger)reserve {
    NSUInteger cursor = 0;
    for (NSInteger offset = 0; offset < layers; offset++) {
        NSInteger ring = start + offset;
        NSInteger capacity = GSArcRingCapacity(self.currentGeometry, (int)ring) - (offset == layers - 1 ? reserve : 0);
        NSUInteger remaining = items.count - cursor;
        NSInteger count = MIN(MAX(0, capacity), (NSInteger)ceil((double)remaining / (layers - offset)));
        /* Ensure later rings' capacities cannot strand an item. */
        NSInteger laterCapacity = 0;
        for (NSInteger next = offset + 1; next < layers; next++)
            laterCapacity += GSArcRingCapacity(self.currentGeometry, (int)(start + next)) - (next == layers - 1 ? reserve : 0);
        count = MAX(count, (NSInteger)remaining - laterCapacity);
        count = MIN(count, MIN((NSInteger)remaining, MAX(0, capacity)));
        for (NSInteger i = 0; i < count; i++) [rings[ring] addObject:items[cursor++]];
    }
}
- (void)buildRings {
    GSArcGeometry g = self.currentGeometry;
    NSMutableArray<NSMutableArray *> *rings = [NSMutableArray array];
    for (int ring = 0; ring < g.ringCount; ring++) [rings addObject:[NSMutableArray array]];
    NSMutableArray *tools = [NSMutableArray array];
    for (NSString *action in self.configuration.tools) [tools addObject:[self itemWithKind:@"tool" value:action]];
    [self distribute:tools into:rings start:0 layers:g.toolLayers reserveLast:0];
    NSInteger capacity = 0;
    for (int ring = g.toolLayers; ring < g.ringCount; ring++) capacity += GSArcRingCapacity(g, ring);
    BOOL overflow = g.appLayers > 0 && (NSInteger)self.configuration.apps.count > capacity;
    NSInteger pageSize = MAX(1, capacity - (overflow ? 2 : 0));
    self.pageCount = g.appLayers ? MAX(1, (NSInteger)ceil((double)self.configuration.apps.count / pageSize)) : 1;
    self.page = MAX(0, MIN(self.page, self.pageCount - 1));
    NSMutableArray *apps = [NSMutableArray array];
    if (g.appLayers) {
        NSInteger start = self.page * pageSize, end = MIN((NSInteger)self.configuration.apps.count, start + pageSize);
        for (NSInteger index = start; index < end; index++) [apps addObject:[self itemWithKind:@"app" value:self.configuration.apps[index]]];
        [self distribute:apps into:rings start:g.toolLayers layers:g.appLayers reserveLast:overflow ? 2 : 0];
        if (overflow) {
            [rings.lastObject addObject:[self itemWithKind:@"page" value:@"previous"]];
            [rings.lastObject addObject:[self itemWithKind:@"page" value:@"next"]];
        }
    }
    self.rings = rings; self.surface.dial.rings = rings; self.surface.dial.geometry = g;
    self.surface.dial.selectedRing = self.surface.dial.selectedSlot = -1; self.selectedItem = nil;
    [self.surface.dial setNeedsDisplay];
}
- (NSString *)baseHint {
    if (!self.configuration.apps.count)
        return @"尚未选择 App。请到 设置 → Duck 浮窗 → Arc 圆盘 → 选择应用；不会自动打开其他 App。";
    if (!self.configuration.appLayers) return @"App 层已设为无；仅显示启用的工具层。回到圆心或滑出圆盘后松手取消。";
    NSString *mode = (!gsPrefFloatOnly && self.configuration.openMode == 1) ? @"全屏打开" : @"自由浮窗";
    if (self.pageCount > 1) return [NSString stringWithFormat:@"%@ · 第 %ld/%ld 页；在翻页箭头停留 0.7 秒，移到 App 后松手。", mode, (long)self.page + 1, (long)self.pageCount];
    return [NSString stringWithFormat:@"%@ · 按方向和距离选中，松手打开；回到圆心或移出圆盘松手取消。", mode];
}
- (void)updateSelection:(CGPoint)point allowPaging:(BOOL)allowPaging {
    self.lastPoint = point;
    if (self.needsMoveAfterPage) {
        if (hypot(point.x - self.pageTurnPoint.x, point.y - self.pageTurnPoint.y) < 8) return;
        self.needsMoveAfterPage = NO;
    }
    int counts[GS_ARC_MAX_RINGS] = {0};
    for (NSUInteger index = 0; index < self.rings.count && index < GS_ARC_MAX_RINGS; index++) counts[index] = (int)self.rings[index].count;
    GSArcHit hit = GSArcHitTest(self.currentGeometry, counts, point.x, point.y);
    NSDictionary *item = hit.ring >= 0 ? self.rings[hit.ring][hit.slot] : nil;
    BOOL changed = item != self.selectedItem;
    if (changed) { self.hoverRevision++; self.selectedItem = item; }
    self.surface.dial.selectedRing = hit.ring; self.surface.dial.selectedSlot = hit.slot;
    [self.surface.dial setNeedsDisplay];
    NSString *title = item[@"title"] ?: @"Arc 圆盘";
    if (!self.configuration.appLayers && !self.configuration.toolLayers) title = @"App 和工具层均设为无";
    [self.surface showTitle:title hint:[self baseHint] geometry:self.currentGeometry toast:NO];
    if (changed && allowPaging && [item[@"kind"] isEqualToString:@"page"]) {
        NSUInteger token = self.hoverRevision, revision = self.revision;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            GSArcManager *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.active || strongSelf.revision != revision ||
                strongSelf.hoverRevision != token || strongSelf.selectedItem != item || ![strongSelf canUse]) return;
            NSInteger delta = [item[@"value"] isEqualToString:@"next"] ? 1 : -1;
            strongSelf.page = (strongSelf.page + delta + strongSelf.pageCount) % strongSelf.pageCount;
            strongSelf.hoverRevision++; [strongSelf buildRings];
            strongSelf.needsMoveAfterPage = YES; strongSelf.pageTurnPoint = strongSelf.lastPoint;
            [strongSelf.surface showTitle:@"已翻页，移向 App 后松手" hint:[strongSelf baseHint]
                                geometry:strongSelf.currentGeometry toast:NO];
            /* No selection survives a page turn: holding/releasing the arrow
             * can never accidentally launch the app which replaced a slot. */
        });
    }
}
- (void)showToast:(NSString *)message {
    if (![self canUse]) return;
    self.surface.dial.hidden = YES;
    NSUInteger token = ++self.toastRevision;
    [self.surface showTitle:@"Duck 浮窗 · Arc" hint:message geometry:[self geometryForRight:NO] toast:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakSelf.toastRevision == token && !weakSelf.active) weakSelf.surface.hud.hidden = YES;
    });
}
- (void)gestureChanged:(GSArcGestureRecognizer *)gesture {
    if (self.dismissing) return;
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            if (![self canUse]) { [self dismiss]; return; }
            self.dismissing = YES;
            for (GSArcGestureRecognizer *other in self.gestures) if (other != gesture) other.enabled = NO;
            self.dismissing = NO;
            self.active = YES; self.toastRevision++; self.page = 0; self.needsMoveAfterPage = NO;
            self.currentGeometry = [self geometryForRight:gesture.right];
            [self buildRings]; self.surface.dial.hidden = NO;
            [self updateSelection:gesture.currentPoint allowPaging:YES];
            if (!UIAccessibilityIsReduceMotionEnabled()) {
                self.surface.dial.alpha = 0;
                self.surface.dial.transform = CGAffineTransformMakeTranslation(gesture.right ? 24 : -24, 24);
                [UIView animateWithDuration:.16 animations:^{
                    self.surface.dial.alpha = 1; self.surface.dial.transform = CGAffineTransformIdentity;
                }];
            }
            break;
        }
        case UIGestureRecognizerStateChanged:
            if (![self canUse]) [self dismiss];
            else if (self.active) [self updateSelection:gesture.currentPoint allowPaging:YES];
            break;
        case UIGestureRecognizerStateEnded: {
            if (!self.active) { [self dismiss]; return; }
            /* Always resolve the release position; the page-turn movement
             * guard keeps the replacement page from inheriting a selection. */
            [self updateSelection:gesture.currentPoint allowPaging:NO];
            NSDictionary *item = self.selectedItem;
            CGPoint point = [self.surface convertPoint:gesture.currentPoint toView:self.drawingWindow];
            point = [self.drawingWindow convertPoint:point toWindow:nil];
            BOOL permitted = [self canUse];
            [self dismiss]; NSUInteger revision = self.revision;
            if (!permitted || !item) return;
            NSString *kind = item[@"kind"], *value = item[@"value"];
            if ([kind isEqualToString:@"page"]) { [self showToast:@"在翻页箭头停留 0.7 秒翻页，再移向应用后松手；松开箭头不会打开应用。"]; return; }
            NSString *action = [kind isEqualToString:@"app"] ? ((!gsPrefFloatOnly && self.configuration.openMode == 1) ? @"fullscreen" : @"present") : value;
            NSString *bundle = [kind isEqualToString:@"app"] ? value : nil;
            __weak typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                GSArcManager *strongSelf = weakSelf;
                if (!strongSelf || strongSelf.revision != revision || ![strongSelf canUse]) return;
                GSPerformAction(action, bundle, point, ^(NSString *error) {
                    if (!error.length) return;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (strongSelf.revision == revision && !strongSelf.active) [strongSelf showToast:error];
                    });
                });
            });
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: [self dismiss]; break;
        default: break;
    }
}
- (void)dismiss {
    if (self.dismissing) return;
    self.dismissing = YES; self.revision++; self.active = NO; self.hoverRevision++; self.toastRevision++; self.needsMoveAfterPage = NO;
    for (GSArcGestureRecognizer *gesture in self.gestures) gesture.enabled = NO;
    [self.surface.dial.layer removeAllAnimations];
    self.surface.dial.alpha = 1; self.surface.dial.transform = CGAffineTransformIdentity;
    self.surface.dial.hidden = YES; self.surface.hud.hidden = YES; self.selectedItem = nil;
    self.rings = @[]; self.surface.dial.rings = @[];
    for (GSArcGestureRecognizer *gesture in self.gestures) gesture.enabled = YES;
    self.dismissing = NO;
}
@end

static GSArcManager *GSArcSharedManager;
static void GSArcOnMain(dispatch_block_t block) {
    if (NSThread.isMainThread) block(); else dispatch_async(dispatch_get_main_queue(), block);
}
void GSArcPreferencesChanged(void) {
    if (!GSArcIsSpringBoard()) return;
    GSArcOnMain(^{
        if (!GSArcSharedManager) GSArcSharedManager = [GSArcManager new];
        [GSArcSharedManager reload];
    });
}
void GSArcDismiss(void) {
    if (!GSArcIsSpringBoard()) return;
    GSArcOnMain(^{ [GSArcSharedManager dismiss]; });
}
__attribute__((constructor)) static void GSArcInitialize(void) {
    @autoreleasepool {
        if (!GSArcIsSpringBoard()) return;
        // Settings are reloaded by GSFeaturePreferencesChanged after the global gates.
        static int lockToken;
        notify_register_dispatch("com.apple.springboard.lockstate", &lockToken, dispatch_get_main_queue(), ^(__unused int token) {
            [GSArcSharedManager dismiss]; [GSArcSharedManager refreshAvailability];
        });
        // Opening an Arc window does not require a prior floating app. The
        // central initialization in GraceSplit04 creates the manager once.
    }
}
