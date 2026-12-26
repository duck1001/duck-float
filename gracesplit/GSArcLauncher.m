#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/message.h>
#import <notify.h>
#import "GraceSplit.h"
#import "GSFloatFeatures.h"
#import "GSArcGeometry.h"
#import "GSExternalKeyboard.h"
#import "GSArcInteraction.h"
#import "GSArcTools.h"
#import "GSArcAdjustment.h"

/* Use the same main-display scene as floating apps. No key windows, event
 * replay, sound or haptics. Touch windows are limited to the two corners. */
static GSArcPoint GSArcLocal(CGPoint p) { return (GSArcPoint){p.x, p.y}; }
static CGPoint GSArcCGPoint(GSArcPoint p) { return CGPointMake(p.x, p.y); }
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
    return @[@"restoreLast", @"showShelf", @"hideAll", @"restoreAll", @"minimize", @"fullscreen",
             @"screenRecord", @"screenshot", @"search", @"vpn", @"respring", @"shelveFront",
             @"brightness", @"volume", @"torch"];
}
static NSString *GSArcToolName(NSString *action) {
    return @{@"restoreLast":@"恢复最近浮窗", @"showShelf":@"浮窗收纳架", @"hideAll":@"隐藏全部浮窗",
             @"restoreAll":@"恢复全部浮窗", @"minimize":@"最小化当前浮窗", @"fullscreen":@"当前浮窗全屏",
             @"screenRecord":@"录屏", @"screenshot":@"截图", @"search":@"搜索应用", @"vpn":@"VPN",
             @"respring":@"注销（重启 SpringBoard）", @"shelveFront":@"将前台应用放置在侧边",
             @"brightness":@"亮度", @"volume":@"音量", @"torch":@"手电筒"}[action] ?: action;
}
static NSString *GSArcToolSymbol(NSString *action) {
    return @{@"restoreLast":@"arrow.uturn.backward", @"showShelf":@"square.stack.3d.up",
             @"hideAll":@"eye.slash", @"restoreAll":@"rectangle.stack", @"minimize":@"minus.rectangle",
             @"fullscreen":@"arrow.up.left.and.arrow.down.right",
             @"screenRecord":@"record.circle", @"screenshot":@"camera.viewfinder", @"search":@"magnifyingglass",
             @"vpn":@"lock.shield.fill", @"respring":@"arrow.clockwise", @"shelveFront":@"sidebar.right",
             @"brightness":@"sun.max.fill", @"volume":@"speaker.wave.2.fill", @"torch":@"flashlight.on.fill"}[action] ?: @"circle";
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
@property CGFloat triggerSize;
@property CGFloat edgeMargin;
@property CGFloat sensitivity;
@property BOOL rectangular;
@property int firstRow;
@property CGFloat iconSize;
@property CGFloat spacing;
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
    c.hideDuringCapture = GSArcNumber(@"arcHideDuringCapture", 1, 0, 1) != 0;
    c.useSystemGesture = GSArcNumber(@"arcUseSystemGesture", 0, 0, 1) != 0;
    c.rectangular = GSArcNumber(@"arcTriggerShape", 0, 0, 1) != 0;
    c.firstRow = (int)GSArcNumber(@"arcFirstRow", 6, 4, 7);
    c.iconSize = GSArcNumber(@"arcIconSize", 28, 20, 40);
    c.spacing = GSArcNumber(@"arcIconSpacing", 0, 0, 12);
    c.apps = GSArcStrings(GSArcRead(@"arcApplications", @[]));
    c.excluded = GSArcStrings(GSArcRead(@"arcExcludedApps", @[]));
    NSArray *tools = GSArcStrings(GSArcRead(@"arcTools", @[@"screenRecord", @"screenshot", @"search", @"vpn", @"respring", @"shelveFront"]));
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
- (BOOL)arm:(GSArcGestureRecognizer *)gesture;
- (GSArcPhase)move:(GSArcGestureRecognizer *)gesture;
- (void)resetGesture:(GSArcGestureRecognizer *)gesture;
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
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeBottom; }
@end

@interface GSArcHotspotWindow : UIWindow
@property (nonatomic, weak) UIView *hotspot;
@end
@implementation GSArcHotspotWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.userInteractionEnabled || self.hidden || !CGRectContainsPoint(self.bounds, point)) return nil;
    UIView *hotspot = self.hotspot;
    return [hotspot hitTest:[hotspot convertPoint:point fromView:self] withEvent:event];
}
@end

/* Keep a single layout in the manager. This view only consumes solved points. */
@interface GSArcDialView : UIView
- (void)populate:(NSArray<NSArray<NSDictionary *> *> *)rings layout:(const GSArcLayout *)layout;
- (void)select:(GSArcHit)hit;
- (void)showAdjustment:(double)value layout:(const GSArcLayout *)layout;
@end
@implementation GSArcDialView {
    UIVisualEffectView *_glass;
    NSMutableDictionary<NSNumber *, UIImageView *> *_icons;
    UIImageView *_selected;
    CAShapeLayer *_track, *_fill;
}
- (void)clearDial {
    for (UIView *view in _icons.allValues) [view removeFromSuperview];
    _icons = [NSMutableDictionary dictionary]; _selected = nil;
    [_glass removeFromSuperview]; _glass = nil;
    [_track removeFromSuperlayer]; _track = nil;
    [_fill removeFromSuperlayer]; _fill = nil;
}
- (void)populate:(NSArray<NSArray<NSDictionary *> *> *)rings layout:(const GSArcLayout *)layout {
    [self clearDial]; self.userInteractionEnabled = NO;
    GSArcGeometry g = layout->geometry;
    CGFloat outer = layout->outerRadius, inner = layout->deadRadius;
    CGRect box = CGRectMake(g.originX - (g.right ? outer : 0), g.originY - outer, outer, outer);
    _glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    _glass.frame = box;
    _glass.contentView.backgroundColor = [UIColor colorWithRed:.10 green:.21 blue:.35 alpha:.25];
    CGPoint origin = CGPointMake(g.right ? outer : 0, outer);
    CGFloat start = g.right ? -M_PI : -M_PI_2, end = start + M_PI_2;
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:origin radius:outer startAngle:start endAngle:end clockwise:YES];
    [path addArcWithCenter:origin radius:inner startAngle:end endAngle:start clockwise:NO]; [path closePath];
    CAShapeLayer *mask = [CAShapeLayer layer]; mask.path = path.CGPath; mask.frame = _glass.bounds;
    UIView *shape = [[UIView alloc] initWithFrame:_glass.bounds]; [shape.layer addSublayer:mask];
    _glass.maskView = shape; [self addSubview:_glass];
    CGFloat size = layout->diameter;
    for (int i = 0; i < g.ringCount; i++) {
        for (int j = 0; j < layout->counts[i]; j++) {
            NSDictionary *item = rings[i][j];
            BOOL app = [item[@"kind"] isEqualToString:@"app"];
            UIImage *image = item[@"image"];
            UIImageView *view = [[UIImageView alloc] initWithImage:image];
            view.bounds = CGRectMake(0, 0, size, size);
            view.center = GSArcCGPoint(layout->centers[i][j]);
            view.contentMode = UIViewContentModeScaleAspectFit;
            if (!app) {
                view.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:size * .46];
                view.contentMode = UIViewContentModeCenter;
            }
            BOOL active = [item[@"kind"] isEqualToString:@"tool"] && GSDuckArcToolActive(item[@"value"]);
            view.backgroundColor = app ? UIColor.whiteColor : (active ? UIColor.systemRedColor : [UIColor colorWithWhite:1 alpha:.13]);
            view.layer.cornerRadius = app ? size * .24 : size / 2;
            view.clipsToBounds = YES; [self addSubview:view];
            _icons[@(i * GS_ARC_MAX_SLOTS + j)] = view;
        }
    }
}
- (void)select:(GSArcHit)hit {
    UIImageView *next = _icons[@(hit.ring * GS_ARC_MAX_SLOTS + hit.slot)];
    if (_selected == next) return;
    UIImageView *old = _selected; _selected = next;
    if (next) [self bringSubviewToFront:next];
    old.layer.borderWidth = 0; next.layer.borderColor = UIColor.systemCyanColor.CGColor;
    next.layer.borderWidth = 2;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : .1 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        old.transform = CGAffineTransformIdentity;
        next.transform = CGAffineTransformMakeScale(1.22, 1.22);
    } completion:nil];
}
- (void)showAdjustment:(double)value layout:(const GSArcLayout *)layout {
    if (!_track) {
        [self clearDial];
        GSArcGeometry g = layout->geometry;
        CGFloat r = (layout->outerRadius + layout->deadRadius) * .5;
        CGFloat a = GS_ARC_EDGE_ANGLE, b = M_PI_2 - a;
        UIBezierPath *p = [UIBezierPath bezierPathWithArcCenter:CGPointMake(g.originX, g.originY) radius:r
                         startAngle:g.right ? -M_PI + a : -a endAngle:g.right ? -M_PI + b : -b clockwise:g.right];
        _track = [CAShapeLayer layer]; _fill = [CAShapeLayer layer];
        for (CAShapeLayer *layer in @[_track, _fill]) {
            layer.path = p.CGPath; layer.fillColor = UIColor.clearColor.CGColor;
            layer.strokeColor = (layer == _fill ? UIColor.systemCyanColor : [UIColor colorWithWhite:.12 alpha:.8]).CGColor;
            layer.lineWidth = layer == _fill ? 16 : 24; layer.lineCap = kCALineCapRound;
            [self.layer addSublayer:layer];
        }
    }
    [CATransaction begin]; [CATransaction setDisableActions:YES]; _fill.strokeEnd = value; [CATransaction commit];
}
@end

@interface GSArcSurfaceView : UIView
@property (nonatomic, strong) GSArcDialView *dial;
@property (nonatomic, strong) UIVisualEffectView *hud;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *hintLabel;
- (void)showTitle:(NSString *)title hint:(NSString *)hint radius:(CGFloat)outer right:(BOOL)right toast:(BOOL)toast;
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
- (void)showTitle:(NSString *)title hint:(NSString *)hint radius:(CGFloat)outer right:(BOOL)right toast:(BOOL)toast {
    self.titleLabel.text = title; self.hintLabel.text = hint; self.hud.hidden = NO;
    CGFloat width = MIN(360, MAX(120, self.bounds.size.width - 36));
    BOOL landscape = self.bounds.size.width > self.bounds.size.height * 1.2;
    if (landscape && !toast) width = MIN(width, MAX(120, self.bounds.size.width - outer - 50));
    CGSize titleSize = [self.titleLabel sizeThatFits:CGSizeMake(width - 24, CGFLOAT_MAX)];
    CGSize hintSize = [self.hintLabel sizeThatFits:CGSizeMake(width - 24, CGFLOAT_MAX)];
    CGFloat height = titleSize.height + hintSize.height + 30;
    CGFloat x = (self.bounds.size.width - width) / 2;
    CGFloat y = toast ? self.bounds.size.height * .32 : MAX(self.safeAreaInsets.top + 12, (self.bounds.size.height - self.safeAreaInsets.bottom) - outer - height - 12);
    if (landscape && !toast) { x = right ? self.safeAreaInsets.left + 16 : self.bounds.size.width - self.safeAreaInsets.right - width - 16; y = self.safeAreaInsets.top + 16; }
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
- (void)loadView { self.view = [UIView new]; self.view.backgroundColor = UIColor.clearColor; }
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
    __weak UITouch *_trackedTouch;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (touch.type != UITouchTypeDirect || !self.manager.surface.window) return NO;
    if (_trackedTouch) return YES;
    return [self.manager acceptTouchAt:[self.manager pointForTouch:touch] right:self.right];
}
- (void)abortTouch {
    self.state = self.state == UIGestureRecognizerStatePossible ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_trackedTouch || touches.count != 1 || event.allTouches.count > 1) { [self abortTouch]; return; }
    _trackedTouch = touches.anyObject;
    self.currentPoint = [self.manager pointForTouch:_trackedTouch];
    if (![self.manager arm:self]) [self abortTouch];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_trackedTouch || ![touches containsObject:_trackedTouch]) return;
    if (event.allTouches.count > 1) { [self abortTouch]; return; }
    self.currentPoint = [self.manager pointForTouch:_trackedTouch];
    GSArcPhase phase = [self.manager move:self];
    if (phase == GSArcIdle) { [self abortTouch]; return; }
    if (phase != GSArcArmed) self.state = self.state == UIGestureRecognizerStatePossible ?
        UIGestureRecognizerStateBegan : UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_trackedTouch || ![touches containsObject:_trackedTouch]) return;
    self.currentPoint = [self.manager pointForTouch:_trackedTouch];
    if (self.state == UIGestureRecognizerStatePossible || event.allTouches.count > 1 || [self.manager move:self] == GSArcIdle)
        [self abortTouch];
    else self.state = UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self abortTouch]; }
- (void)reset {
    [super reset]; _trackedTouch = nil;
    [self.manager resetGesture:self];
}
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
    if (!self.window || !self.manager.surface.window || !CGRectContainsPoint(self.bounds, point)) return NO;
    id<UICoordinateSpace> fixed = UIScreen.mainScreen.fixedCoordinateSpace;
    CGPoint p = [self convertPoint:point toCoordinateSpace:fixed];
    p = [self.manager.surface convertPoint:p fromCoordinateSpace:fixed];
    return [self.manager acceptTouchAt:p right:self.right];
}
- (void)drawRect:(CGRect)rect {
    CGFloat radius = MIN(30, MIN(self.bounds.size.width, self.bounds.size.height) - 2);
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
@property (nonatomic, strong) NSArray<GSArcGestureRecognizer *> *gestures, *nativeGestures;
@property (nonatomic) NSInteger lastOrientation;
@property (nonatomic, strong) NSTimer *guardTimer;
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *rings;
@property (nonatomic, strong) NSDictionary *selectedItem;
@property (nonatomic) GSArcGeometry currentGeometry;
@property (nonatomic) NSInteger page;
@property (nonatomic) NSInteger pageCount;
@property (nonatomic) NSInteger toolPage;
@property (nonatomic) NSInteger toolPageCount;
@property (nonatomic, weak) GSArcGestureRecognizer *owner;
@property (nonatomic) BOOL refreshing;
@property (nonatomic) BOOL layingOut;
@property (nonatomic) CGSize lastSize;
@property (nonatomic) UIEdgeInsets lastInsets;
@end

@implementation GSArcManager {
    GSArcInteraction _input;
    GSArcLayout _layout;
    double _level;
}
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
    [self dismiss]; self.configuration = [GSArcConfiguration read];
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
        c.edgeMargin, c.triggerSize, c.sensitivity, (int)c.appLayers, (int)c.toolLayers, right,
        c.rectangular, c.firstRow, c.iconSize, c.spacing);
}
- (CGPoint)pointForTouch:(UITouch *)touch {
    UIView *source = touch.window ?: touch.view;
    if (!source || !self.drawingWindow) return CGPointMake(NAN, NAN);
    CGPoint point = [touch locationInView:source];
    CGPoint fixed = [source convertPoint:point toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
    return [self.surface convertPoint:fixed fromCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
}
- (BOOL)acceptTouchAt:(CGPoint)point right:(BOOL)right {
    if (!self.drawingWindow || self.drawingWindow.hidden || self.surface.bounds.size.width <= 1 ||
        self.surface.bounds.size.height <= 1) return NO;
    NSInteger side = self.configuration.side;
    if ((side == 0 && right) || (side == 1 && !right)) return NO;
    if (!GSArcContainsTrigger([self geometryForRight:right], point.x, point.y) || ![self canUse]) return NO;
    CGPoint fixed = [self.surface convertPoint:point toCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
    return !GSExternalKeyboardContainsFixedPoint(fixed);
}
- (UIWindowScene *)mainScene {
    UIWindowScene *main = nil;
    @try { main = GSArcGet(gsSceneManager(), @"windowScene"); }
    @catch (__unused NSException *exception) {}
    if ([main isKindOfClass:UIWindowScene.class] && main.screen == UIScreen.mainScreen &&
        main.activationState != UISceneActivationStateUnattached) return main;
    UIWindowScene *fallback = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class] || ((UIWindowScene *)candidate).screen != UIScreen.mainScreen) continue;
        if (candidate.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)candidate;
        if (candidate.activationState == UISceneActivationStateForegroundInactive) fallback = (UIWindowScene *)candidate;
    }
    return fallback;
}
- (void)ensureWindows {
    UIWindowScene *scene = [self mainScene];
    if (!scene || self.drawingWindow.windowScene == scene) return;
    if (self.drawingWindow) {
        [self dismiss]; self.drawingWindow.hidden = YES;
        for (GSArcGestureRecognizer *gesture in self.gestures) [gesture.view removeGestureRecognizer:gesture];
        for (GSArcGestureRecognizer *gesture in self.nativeGestures) [gesture.view removeGestureRecognizer:gesture];
        self.nativeGestures = nil;
        for (UIWindow *window in self.hotspotWindows) window.hidden = YES;
        self.hotspotWindows = nil; self.gestures = nil; self.surface = nil; self.drawingWindow = nil;
    }
    self.drawingWindow = (GSArcDrawingWindow *)gsWindowWithScene(GSArcDrawingWindow.class, scene);
    self.drawingWindow.frame = scene.coordinateSpace.bounds;
    // Drawing only. Keep the dial readable above free windows (+20) and shelf
    // (+50) without intercepting hits or competing with system alert windows.
    self.drawingWindow.windowLevel = UIWindowLevelStatusBar + 60;
    self.drawingWindow.backgroundColor = UIColor.clearColor;
    self.drawingWindow.userInteractionEnabled = NO;
    GSArcSurfaceController *controller = [GSArcSurfaceController new]; controller.manager = self;
    self.drawingWindow.rootViewController = controller;
    self.surface = [[GSArcSurfaceView alloc] initWithFrame:CGRectZero];
    [controller.view addSubview:self.surface];
    NSMutableArray *windows = [NSMutableArray array], *gestures = [NSMutableArray array], *native = [NSMutableArray array];
    for (int right = 0; right < 2; right++) {
        GSArcHotspotWindow *window = (GSArcHotspotWindow *)gsWindowWithScene(GSArcHotspotWindow.class, scene);
        window.backgroundColor = UIColor.clearColor; window.windowLevel = UIWindowLevelStatusBar + 55;
        UIViewController *root = [GSArcHotspotController new];
        GSArcHotspotView *view = [[GSArcHotspotView alloc] initWithFrame:CGRectZero];
        view.manager = self; view.right = right;
        window.rootViewController = root;
        [root.view addSubview:view];
        window.hotspot = view;
        for (int input = 0; input < 2; input++) {
            GSArcGestureRecognizer *gesture = [[GSArcGestureRecognizer alloc] initWithTarget:self action:@selector(gestureChanged:)];
            gesture.manager = self; gesture.right = right; gesture.delegate = gesture;
            gesture.cancelsTouchesInView = YES; gesture.delaysTouchesBegan = NO; gesture.delaysTouchesEnded = NO;
            gesture.requiresExclusiveTouchType = YES; gesture.allowedTouchTypes = @[@(UITouchTypeDirect)];
            [((input == 0) ? gestures : native) addObject:gesture];
        }
        [windows addObject:window];
    }
    self.hotspotWindows = windows; self.gestures = gestures; self.nativeGestures = native;
    [self.drawingWindow layoutIfNeeded]; [self surfaceDidLayout];
}
- (void)surfaceDidLayout {
    if (self.layingOut || !self.surface || self.hotspotWindows.count != 2) return;
    self.layingOut = YES;
    GSWindowLayout host = gsWindowGeom(self.drawingWindow);
    CGSize size = host.size;
    if (size.width > 1 && size.height > 1) {
        BOOL changed = host.orientation != self.lastOrientation || !CGSizeEqualToSize(size, self.lastSize);
        [UIView performWithoutAnimation:^{
            gsPlaceSidebarWindow((CGRect){CGPointZero, size}, self.drawingWindow, self.surface);
            UIEdgeInsets safe = self.surface.safeAreaInsets;
            if (changed || !UIEdgeInsetsEqualToEdgeInsets(safe, self.lastInsets)) {
                [self dismiss];
                self.lastOrientation = host.orientation; self.lastSize = size; self.lastInsets = safe;
            }
            for (int right = 0; right < 2; right++) {
                GSArcGeometry g = [self geometryForRight:right];
                CGRect rect = CGRectMake(right ? g.width - g.triggerSize : 0, g.height - g.triggerSize,
                                         g.triggerSize, g.triggerSize);
                GSArcHotspotWindow *window = self.hotspotWindows[right];
                gsPlaceSidebarWindow(rect, window, window.hotspot);
                [window.hotspot setNeedsDisplay];
            }
        }];
    }
    self.layingOut = NO;
}
- (void)refreshAvailability {
    if (self.refreshing) return;
    self.refreshing = YES;
    BOOL usable = [self canUse];
    if (usable) [self ensureWindows];
    if (!usable && self.surface && !self.drawingWindow.hidden) [self dismiss];
    // A system gesture view is not proof that the OS dispatches touches to
    // it. Never replace independent input merely because this view exists.
    UIView *system = usable && self.configuration.useSystemGesture ? GSSystemGestureSurface() : nil;
    UIWindow *container = [system isKindOfClass:UIWindow.class] ? (UIWindow *)system : system.window;
    if (!container || container.screen != UIScreen.mainScreen || CGRectIsEmpty(system.bounds)) system = nil;
    for (UIView *v = system; v; v = v.superview) {
        if (v.hidden || v.alpha <= .01 || !v.userInteractionEnabled) { system = nil; break; }
    }
    self.drawingWindow.hidden = !usable;
    for (NSUInteger index = 0; index < self.hotspotWindows.count; index++) {
        BOOL sideEnabled = self.configuration.side == 2 || self.configuration.side == (NSInteger)index;
        GSArcHotspotWindow *marker = self.hotspotWindows[index];
        GSArcGestureRecognizer *gesture = self.gestures[index];
        // The system gesture view can exist without receiving corner touches.
        // Keep dedicated corners available, even when native input is requested.
        UIView *recipient = usable && sideEnabled ? marker.hotspot : nil;
        if (gesture.view != recipient) {
            if (self.owner == gesture) [self dismiss];
            [gesture.view removeGestureRecognizer:gesture];
            [recipient addGestureRecognizer:gesture];
        }
        GSArcGestureRecognizer *native = self.nativeGestures[index];
        UIView *nativeRecipient = usable && sideEnabled ? system : nil;
        if (native.view != nativeRecipient) {
            if (self.owner == native) [self dismiss];
            [native.view removeGestureRecognizer:native];
            [nativeRecipient addGestureRecognizer:native];
        }
        marker.userInteractionEnabled = usable && sideEnabled;
        marker.hidden = !usable || !sideEnabled;
    }
    // Retry early initialization as well as missing foreground notifications.
    BOOL needsTimer = self.configuration.enabled && (!self.drawingWindow ||
        (self.configuration.excluded.count && GSCanPresentFloatingUI()));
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
    self.refreshing = NO;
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
    for (int i = 0; i < g.ringCount; i++) [rings addObject:[NSMutableArray array]];
    for (int tools = 1; tools >= 0; tools--) {
        NSArray *values = tools ? self.configuration.tools : self.configuration.apps;
        GSArcPage slice = GSArcSlice(g, tools, values.count, tools ? self.toolPage : self.page);
        if (tools) self.toolPageCount = slice.pages; else self.pageCount = slice.pages;
        NSInteger start = tools ? 0 : g.toolLayers, layers = tools ? g.toolLayers : g.appLayers;
        if (!layers) continue;
        NSMutableArray *items = [NSMutableArray array];
        for (size_t i = 0; i < slice.count; i++)
            [items addObject:[self itemWithKind:tools ? @"tool" : @"app" value:values[slice.start + i]]];
        [self distribute:items into:rings start:start layers:layers reserveLast:slice.pages > 1 ? 2 : 0];
        if (slice.pages > 1) {
            [rings[start + layers - 1] addObject:[self itemWithKind:@"page" value:@"previous"]];
            [rings[start + layers - 1] addObject:[self itemWithKind:@"page" value:@"next"]];
        }
    }
    int counts[GS_ARC_MAX_RINGS] = {0};
    for (int i = 0; i < g.ringCount; i++) counts[i] = (int)rings[i].count;
    GSArcBuildLayout(&_layout, g, counts);
    self.rings = rings; self.selectedItem = nil;
    [self.surface.dial populate:self.rings layout:&_layout];
}
- (NSString *)baseHint {
    NSMutableArray *details = [NSMutableArray array];
    if (self.toolPageCount > 1) [details addObject:[NSString stringWithFormat:@"工具 %ld/%ld", (long)self.toolPage+1, (long)self.toolPageCount]];
    if (self.pageCount > 1) [details addObject:[NSString stringWithFormat:@"应用 %ld/%ld", (long)self.page+1, (long)self.pageCount]];
    if (details.count) {
        [details addObject:@"停留箭头 0.7 秒翻页，再移动选择。"];
        return [details componentsJoinedByString:@" · "];
    }
    if (self.configuration.appLayers && !self.configuration.apps.count)
        return @"尚未选择 App，请在 FloatDock → Arc 圆盘中选择应用。";
    if (!self.configuration.appLayers && !self.configuration.tools.count) return @"请先在 Arc 圆盘中选择工具。";
    return @"移到图标后松手执行，回到圆心或移出圆盘取消。";
}
- (void)preview:(NSString *)title hint:(NSString *)hint {
    [self.surface showTitle:title hint:hint radius:_layout.outerRadius + self.configuration.edgeMargin
                      right:self.currentGeometry.right toast:NO];
}
- (void)showToast:(NSString *)message {
    if (![self canUse] || self.owner) return;
    self.surface.dial.hidden = YES;
    unsigned long generation = _input.generation;
    [self.surface showTitle:@"FloatDock · Arc" hint:message radius:0 right:NO toast:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self->_input.generation == generation) self.surface.hud.hidden = YES;
    });
}
- (void)adjustAt:(CGPoint)p initial:(BOOL)initial {
    if (_input.phase != GSArcAdjusting || (!initial && _input.requireMove)) return;
    NSString *key = self.selectedItem[@"value"];
    double next = initial ? 0 : GSArcFraction(self.currentGeometry, p.x, p.y, _level);
    if (!initial) {
        double steps = [key isEqualToString:@"torch"] ? 4 : 100;
        next = round(next * steps) / steps;
        if (fabs(next - _level) < .005) return;
    }
    if (![self canUse]) { [self dismiss]; return; }
    if (!GSArcAccessTool(key, !initial, &next)) {
        [self dismiss];
        [self showToast:[NSString stringWithFormat:@"当前设备或系统不支持调节%@。", GSArcToolName(key)]];
        return;
    }
    _level = next;
    [self.surface.dial showAdjustment:_level layout:&_layout];
    [self preview:[NSString stringWithFormat:@"%@ · %.0f%%", GSArcToolName(key), 100 * _level]
             hint:@"沿弧向上增大，向下减小，松手结束。"];
}
- (void)fireHold:(unsigned long)token {
    if (!self.owner || _input.hover != token) return;
    if (![self canUse]) { [self dismiss]; return; }
    CGPoint p = self.owner.currentPoint;
    BOOL tools = _input.hit.ring < self.currentGeometry.toolLayers;
    GSArcHold hold = GSArcFireHold(&_input, token, CACurrentMediaTime(), GSArcLocal(p));
    if (hold == GSArcAdjustTool) [self adjustAt:p initial:YES];
    if (hold == GSArcFlipPage) {
        NSInteger delta = [self.selectedItem[@"value"] isEqualToString:@"next"] ? 1 : -1;
        if (tools) self.toolPage = (self.toolPage + delta + self.toolPageCount) % self.toolPageCount;
        else self.page = (self.page + delta + self.pageCount) % self.pageCount;
        [self buildRings];
        [self preview:@"已翻页，移向图标后松手" hint:[self baseHint]];
    }
}
- (void)updateSelection:(CGPoint)point releasing:(BOOL)releasing {
    if (_input.phase == GSArcAdjusting) { [self adjustAt:point initial:NO]; return; }
    if (_input.phase != GSArcTracking || _input.requireMove) return;
    GSArcHit hit = GSArcHitTest(&_layout, point.x, point.y);
    NSDictionary *item = hit.ring >= 0 ? self.rings[hit.ring][hit.slot] : nil;
    GSArcHold hold = GSArcNoHold;
    if ([item[@"kind"] isEqualToString:@"page"]) hold = GSArcFlipPage;
    if ([item[@"kind"] isEqualToString:@"tool"] && GSArcAdjustable(item[@"value"])) hold = GSArcAdjustTool;
    if (!GSArcSelect(&_input, hit, hold, CACurrentMediaTime())) return;
    self.selectedItem = item;
    if (releasing) return;
    [self.surface.dial select:hit];
    NSString *hint = hold == GSArcAdjustTool ? @"停留 1 秒后沿弧滑动调节。" : [self baseHint];
    if (self.configuration.hideDuringCapture && [item[@"kind"] isEqualToString:@"tool"] &&
        [item[@"value"] isEqualToString:@"screenRecord"]) {
        // Explain before the recording starts: once captured the overlay must stay hidden.
        hint = @"已开启录屏时隐藏，开始后请从系统控制中心停止录屏。";
    }
    [self preview:item[@"title"] ?: @"Arc 圆盘" hint:hint];
    if (hold != GSArcNoHold) {
        unsigned long token = _input.hover;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(GSArcDelay(hold) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self fireHold:token]; });
    }
}
- (void)performItem:(NSDictionary *)item at:(CGPoint)point generation:(unsigned long)generation {
    if (!item || generation != _input.generation || ![self canUse]) return;
    NSString *kind = item[@"kind"], *value = item[@"value"];
    if ([kind isEqualToString:@"page"]) { [self showToast:@"在翻页箭头停留 0.7 秒，再移动到图标后松手。"]; return; }
    BOOL app = [kind isEqualToString:@"app"];
    if (!app && GSArcAdjustable(value)) { [self showToast:@"停留 1 秒后沿弧滑动调节。"]; return; }
    if (!app && GSDuckArcPerform(value)) return;
    GSPerformAction(app ? @"present" : value, app ? value : nil, point, ^(NSString *error) {
        if (!error.length) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_input.generation == generation) [self showToast:error];
        });
    });
}
- (void)clearSurface {
    GSArcDialView *dial = self.surface.dial;
    [dial.layer removeAllAnimations]; dial.transform = CGAffineTransformIdentity;
    dial.alpha = 1; dial.hidden = YES; self.surface.hud.hidden = YES;
    [dial clearDial]; self.selectedItem = nil; self.rings = nil;
}
- (BOOL)arm:(GSArcGestureRecognizer *)gesture {
    if (self.owner || ![self acceptTouchAt:gesture.currentPoint right:gesture.right]) return NO;
    GSArcGeometry g = [self geometryForRight:gesture.right];
    if (!GSArcBegin(&_input, g, GSArcLocal(gesture.currentPoint))) return NO;
    self.owner = gesture; self.currentGeometry = g;
    [self clearSurface]; // also invalidates an unfinished close animation on touch-down
    return YES;
}
- (GSArcPhase)move:(GSArcGestureRecognizer *)gesture {
    if (self.owner != gesture || ![self canUse]) return GSArcIdle;
    return GSArcMove(&_input, self.currentGeometry, GSArcLocal(gesture.currentPoint));
}
- (void)resetGesture:(GSArcGestureRecognizer *)gesture {
    if (self.owner != gesture) return;
    self.owner = nil; GSArcCancel(&_input); [self clearSurface];
}
- (void)gestureChanged:(GSArcGestureRecognizer *)gesture {
    if (self.owner != gesture) return;
    if (![self canUse]) { [self dismiss]; return; }
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            self.page = self.toolPage = 0; [self buildRings];
            GSArcDialView *dial = self.surface.dial; dial.hidden = NO;
            [self preview:@"Arc 圆盘" hint:[self baseHint]];
            [self updateSelection:gesture.currentPoint releasing:NO];
            if (!UIAccessibilityIsReduceMotionEnabled()) {
                dial.transform = CGAffineTransformMakeTranslation(gesture.right ? 14 : -14, 14);
                [UIView animateWithDuration:.14 animations:^{ dial.transform = CGAffineTransformIdentity; }];
            }
            break;
        }
        case UIGestureRecognizerStateChanged:
            [self updateSelection:gesture.currentPoint releasing:NO]; break;
        case UIGestureRecognizerStateEnded: {
            [self updateSelection:gesture.currentPoint releasing:YES];
            if (self.owner != gesture) return;
            NSDictionary *item = GSArcFinish(&_input) ? self.selectedItem : nil;
            unsigned long generation = _input.generation;
            CGPoint point = [self.surface convertPoint:gesture.currentPoint toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
            self.owner = nil; self.surface.hud.hidden = YES;
            GSArcDialView *dial = self.surface.dial;
            [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : .13 delay:0
                options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                dial.alpha = 0;
                dial.transform = CGAffineTransformMakeTranslation(gesture.right ? 18 : -18, 18);
            } completion:^(BOOL finished) {
                if (generation != self->_input.generation) return;
                [self clearSurface];
                if (!finished || !item) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self performItem:item at:point generation:generation];
                });
            }];
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: [self resetGesture:gesture]; break;
        default: break;
    }
}
- (void)dismiss {
    GSArcGestureRecognizer *owner = self.owner;
    self.owner = nil;
    GSArcCancel(&_input);
    owner.enabled = NO; owner.enabled = YES;
    [self clearSurface];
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
            // Lock-state delivery may precede the lock manager updating its value.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [GSArcSharedManager refreshAvailability];
            });
        });
        // Opening an Arc window does not require a prior floating app. The
        // central initialization in GraceSplit04 creates the manager once.
    }
}
