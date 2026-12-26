#import "GSFeaturePrefsController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#import <math.h>
#import <notify.h>

// Self-contained UIKit settings. No imports/calls into the SpringBoard tweak.
// Add this .m to the preferences bundle only (the existing *.m wildcard suffices).
static CFStringRef const GSFPDomain = CFSTR("com.duck.splitview");
static char GSFPModelKey, GSFPControlKey;
static NSDictionary<NSString *, id> *GSFPDefaults(void) {
    return @{@"enabled":@YES, @"duckCenter":@YES, @"rememberFloatLayout":@YES,
        @"throwClose":@YES, @"duckKeep":@YES, @"dimInactive":@YES,
        @"cardPull":@YES, @"holdPair":@YES, @"cardMenu":@YES, @"iconMenu":@YES,
        @"duckClassic":@NO, @"duckCorner":@YES, @"duckTapClose":@YES, @"duckBottom":@YES,
        @"duckSchedule":@YES, @"duckRight":@0, @"duckCount":@4, @"duckNotch":@50,
        @"shadowEnabled":@YES, @"shadowColor":@"#000000", @"shadowOpacity":@0.35,
        @"shadowBlur":@14, @"shadowSpread":@0, @"shadowOffsetX":@0, @"shadowOffsetY":@6,
        @"shadowInactiveFactor":@1, @"shadowDarkSeparate":@NO,
        @"shadowDarkColor":@"#000000", @"shadowDarkOpacity":@0.35,
        @"keyboardPlacement":@0, @"keyboardAvoidance":@YES, @"keyboardAppModes":@{},
        @"notificationPullAction":@1, @"notificationPullDistance":@72};
}
static double GSFPNumber(NSDictionary *p, NSString *key, double low, double high) {
    id value = p[key]; id fallback = GSFPDefaults()[key];
    double n = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : [fallback doubleValue];
    if (!isfinite(n)) n = [fallback doubleValue];
    return MIN(high, MAX(low, n));
}
static UIColor *GSFPColor(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return nil;
    NSString *hex = [[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] uppercaseString];
    if ([hex hasPrefix:@"#"]) hex = [hex substringFromIndex:1];
    if (hex.length != 6 || [hex rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet]].location != NSNotFound) return nil;
    unsigned int rgb = 0; [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
    return [UIColor colorWithRed:((rgb>>16)&255)/255.0 green:((rgb>>8)&255)/255.0 blue:(rgb&255)/255.0 alpha:1];
}
@interface GSFPControlTarget : NSObject
@property (nonatomic, copy) void (^block)(UIControl *);
- (void)fire:(UIControl *)sender;
@end
@implementation GSFPControlTarget
- (void)fire:(UIControl *)sender { if (self.block) self.block(sender); }
@end
static void GSFPOn(UIControl *control, UIControlEvents events, void (^block)(UIControl *)) {
    GSFPControlTarget *target = [GSFPControlTarget new]; target.block = block;
    // One target per control; the control, not UIKit's target list, owns it.
    NSMutableArray<GSFPControlTarget *> *targets = objc_getAssociatedObject(control, &GSFPControlKey);
    if (!targets) { targets = [NSMutableArray array]; objc_setAssociatedObject(control, &GSFPControlKey, targets, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [targets addObject:target]; [control addTarget:target action:@selector(fire:) forControlEvents:events];
}
@interface GSFPRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic) NSInteger kind; // 0 switch, 1 slider, 2 choice, 3 HEX color, 4 action, 5 segments
@property (nonatomic, copy) NSArray<NSNumber *> *segmentValues;
@property (nonatomic, weak) UISegmentedControl *segment;
@property (nonatomic) double low;
@property (nonatomic) double high;
@property (nonatomic) double step;
@property (nonatomic, copy) NSArray<NSString *> *choices;
@property (nonatomic, copy) void (^action)(void);
@end
@implementation GSFPRow
@end
@interface GSFPSection : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSMutableArray<GSFPRow *> *rows;
@end
@implementation GSFPSection
@end
static GSFPRow *GSFPR(NSString *title, NSString *key, NSInteger kind) {
    GSFPRow *r = [GSFPRow new]; r.title = title; r.key = key; r.kind = kind; return r;
}
static GSFPRow *GSFPS(NSString *title, NSString *key, double low, double high, double step) {
    GSFPRow *r = GSFPR(title,key,1); r.low=low; r.high=high; r.step=step; return r;
}
static GSFPRow *GSFPC(NSString *title, NSString *key, NSArray<NSString *> *choices) {
    GSFPRow *r = GSFPR(title,key,2); r.choices=choices; return r;
}
static GSFPRow *GSFPToggle(NSString *title, NSString *key, NSString *subtitle) {
    GSFPRow *r=GSFPR(title,key,0); r.subtitle=subtitle; return r;
}
static GSFPRow *GSFPSegments(NSString *title, NSString *key, NSArray<NSString *> *choices, NSArray<NSNumber *> *values) {
    GSFPRow *r=GSFPR(title,key,5); r.choices=choices; r.segmentValues=values; return r;
}
static GSFPSection *GSFPSectionMake(NSString *title, NSString *footer, NSArray<GSFPRow *> *rows) {
    GSFPSection *s=[GSFPSection new]; s.title=title; s.footer=footer; s.rows=[rows mutableCopy]; return s;
}

@interface GSFPModel : NSObject <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, weak) UITableViewController *owner;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *values;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *pending;
@property (nonatomic, strong) NSMutableArray<GSFPSection *> *sections;
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL scheduled;
@property (nonatomic) BOOL requiresMaster;
@property (nonatomic, strong) id resignObserver;
- (void)setValue:(id)value key:(NSString *)key immediate:(BOOL)immediate;
- (void)flush;
- (void)reload;
@end
@implementation GSFPModel
- (instancetype)init {
    if ((self=[super init])) {
        self.pending=[NSMutableDictionary dictionary]; self.sections=[NSMutableArray array]; [self reload];
        __weak GSFPModel *weakSelf=self;
        self.resignObserver=[NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note){ [weakSelf flush]; }];
    }
    return self;
}
- (void)dealloc { if (_resignObserver) [NSNotificationCenter.defaultCenter removeObserver:_resignObserver]; }
- (void)reload {
    [self flush]; CFPreferencesAppSynchronize(GSFPDomain);
    id saved=CFBridgingRelease(CFPreferencesCopyMultiple(NULL,GSFPDomain,kCFPreferencesCurrentUser,kCFPreferencesAnyHost));
    NSDictionary *defaults=GSFPDefaults();
    self.values=[defaults mutableCopy];
    if ([saved isKindOfClass:NSDictionary.class]) {
        for (NSString *key in defaults) {
            id value=saved[key], fallback=defaults[key];
            BOOL valid=([fallback isKindOfClass:NSNumber.class] && [value isKindOfClass:NSNumber.class]) ||
                ([fallback isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class]) ||
                ([fallback isKindOfClass:NSDictionary.class] && [value isKindOfClass:NSDictionary.class]);
            if (valid) self.values[key]=value;
        }
    }
    if (self.changed) self.changed();
}
- (void)setValue:(id)value key:(NSString *)key immediate:(BOOL)immediate {
    if (!value || !key.length) return;
    self.values[key]=value; self.pending[key]=value;
    if (self.changed) self.changed();
    if (immediate) { [self flush]; return; }
    if (self.scheduled) return;
    self.scheduled=YES; NSUInteger generation=++self.generation; __weak GSFPModel *weakSelf=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,120*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        GSFPModel *m=weakSelf; if (m && generation==m.generation) [m flush];
    });
}
- (void)flush {
    ++self.generation; self.scheduled=NO; if (!self.pending.count) return;
    NSDictionary<NSString *,id> *writes=[self.pending copy]; [self.pending removeAllObjects];
    for (NSString *key in writes) CFPreferencesSetAppValue((__bridge CFStringRef)key,(__bridge CFPropertyListRef)writes[key],GSFPDomain);
    CFPreferencesAppSynchronize(GSFPDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),CFSTR("com.duck.splitview.settingschanged"),NULL,NULL,YES);
}
- (GSFPRow *)row:(NSIndexPath *)index {
    if (index.section<0 || (NSUInteger)index.section>=self.sections.count) return nil;
    NSArray<GSFPRow *> *rows=self.sections[(NSUInteger)index.section].rows;
    return index.row>=0 && (NSUInteger)index.row<rows.count ? rows[(NSUInteger)index.row] : nil;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return (NSInteger)self.sections.count; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section>=0 && (NSUInteger)section<self.sections.count ? (NSInteger)self.sections[(NSUInteger)section].rows.count : 0; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return self.sections[(NSUInteger)section].title; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    NSString *footer=self.sections[(NSUInteger)section].footer;
    if (section==0 && self.requiresMaster && ![self.values[@"enabled"] boolValue]) {
        NSString *notice=@"FloatDock已停用，请先在设置首页打开「启用」。";
        return footer.length ? [NSString stringWithFormat:@"%@\n%@",notice,footer] : notice;
    }
    return footer;
}
// Disable dependent controls without rewriting the user's saved choices.
- (BOOL)enabledForKey:(NSString *)key {
    if (!self.requiresMaster) return YES;
    if (![self.values[@"enabled"] boolValue]) return NO;
    BOOL gestures=![self.values[@"duckClassic"] boolValue];
    if ([key isEqualToString:@"duckCorner"] ||
        [key isEqualToString:@"duckBottom"] || [key isEqualToString:@"duckSchedule"]) return gestures;
    if ([key isEqualToString:@"duckRight"] || [key isEqualToString:@"duckCount"] || [key isEqualToString:@"duckNotch"])
        return gestures && [self.values[@"duckSchedule"] boolValue];
    return YES;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    GSFPRow *r=[self row:index];
    BOOL enabled=[self enabledForKey:r.key];
    UITableViewCellStyle style=r.subtitle.length ? UITableViewCellStyleSubtitle : UITableViewCellStyleValue1;
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:style reuseIdentifier:nil];
    if (!enabled) { cell.userInteractionEnabled=NO; cell.contentView.alpha=0.45; }
    cell.textLabel.text=r.title; cell.textLabel.numberOfLines=0; cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody]; cell.textLabel.adjustsFontForContentSizeCategory=YES;
    cell.detailTextLabel.adjustsFontForContentSizeCategory=YES; cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    __weak GSFPModel *weakSelf=self;
    if (r.kind==0) {
        UISwitch *toggle=[UISwitch new]; id v=self.values[r.key]; toggle.on=[v respondsToSelector:@selector(boolValue)] ? [v boolValue] : [GSFPDefaults()[r.key] boolValue];
        if (r.subtitle.length) {
            cell.detailTextLabel.text=r.subtitle; cell.detailTextLabel.numberOfLines=0;
            cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
            cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;
        }
        toggle.enabled=enabled; toggle.accessibilityLabel=r.title; toggle.accessibilityHint=r.subtitle;
        cell.accessoryView=toggle; cell.selectionStyle=UITableViewCellSelectionStyleNone;
        GSFPOn(toggle,UIControlEventValueChanged,^(UIControl *sender){
            [weakSelf setValue:@(((UISwitch *)sender).on) key:r.key immediate:YES];
            if ([r.key isEqualToString:@"duckCenter"] || [r.key isEqualToString:@"duckClassic"] || [r.key isEqualToString:@"duckSchedule"])
                [weakSelf.owner.tableView reloadData];
        });
    } else if (r.kind==1) {
        cell.textLabel.text=nil; cell.selectionStyle=UITableViewCellSelectionStyleNone;
        UILabel *title=[UILabel new], *value=[UILabel new]; title.text=r.title; title.numberOfLines=0;
        title.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody]; title.adjustsFontForContentSizeCategory=YES;
        value.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]; value.adjustsFontForContentSizeCategory=YES;
        UISlider *slider=[UISlider new]; slider.enabled=enabled; slider.minimumValue=r.low; slider.maximumValue=r.high;
        BOOL integerDistance=[r.key isEqualToString:@"duckNotch"];
        double initial=GSFPNumber(self.values,r.key,r.low,r.high);
        slider.value=integerDistance ? round(initial) : initial;
        value.text=[NSString stringWithFormat:r.step<1 ? @"%.2f" : @"%.0f",slider.value]; slider.accessibilityLabel=r.title; slider.accessibilityValue=value.text;
        UIStackView *labels=[[UIStackView alloc] initWithArrangedSubviews:@[title,value]]; labels.spacing=12; [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[labels,slider]]; stack.axis=UILayoutConstraintAxisVertical; stack.spacing=8; stack.translatesAutoresizingMaskIntoConstraints=NO;
        [cell.contentView addSubview:stack]; UILayoutGuide *g=cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],[stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],[stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:5],[stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-5],[slider.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
        GSFPOn(slider,UIControlEventValueChanged,^(UIControl *sender){
            UISlider *s=(UISlider *)sender; double n=MIN(r.high,MAX(r.low,round(s.value/r.step)*r.step));
            value.text=[NSString stringWithFormat:r.step<1 ? @"%.2f" : @"%.0f",n]; s.accessibilityValue=value.text;
            if (integerDistance) s.value=n;
            NSNumber *stored=integerDistance ? @((NSInteger)n) : @(n);
            [weakSelf setValue:stored key:r.key immediate:NO];
        });
        GSFPOn(slider,UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel,^(__unused UIControl *sender){ [weakSelf flush]; });
    } else if (r.kind==5) {
        UISegmentedControl *segment=[[UISegmentedControl alloc] initWithItems:r.choices];
        NSUInteger selected=[r.segmentValues indexOfObject:self.values[r.key]];
        if (selected==NSNotFound) selected=[r.segmentValues indexOfObject:GSFPDefaults()[r.key]];
        segment.selectedSegmentIndex=selected==NSNotFound ? UISegmentedControlNoSegment : (NSInteger)selected;
        segment.enabled=enabled; segment.accessibilityLabel=r.title; [segment sizeToFit];
        r.segment=segment; cell.accessoryView=segment; cell.selectionStyle=UITableViewCellSelectionStyleNone;
        GSFPOn(segment,UIControlEventValueChanged,^(UIControl *sender){
            NSInteger i=((UISegmentedControl *)sender).selectedSegmentIndex;
            if (i>=0 && (NSUInteger)i<r.segmentValues.count)
                [weakSelf setValue:r.segmentValues[(NSUInteger)i] key:r.key immediate:YES];
        });
    } else if (r.kind==2) {
        NSInteger n=(NSInteger)GSFPNumber(self.values,r.key,0,MAX(0,(NSInteger)r.choices.count-1));
        cell.detailTextLabel.text=r.choices[(NSUInteger)n]; cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    } else if (r.kind==3) {
        NSString *hex=[self.values[r.key] isKindOfClass:NSString.class] ? self.values[r.key] : @"#000000";
        cell.detailTextLabel.text=hex; UIView *swatch=[[UIView alloc] initWithFrame:CGRectMake(0,0,28,28)]; swatch.backgroundColor=GSFPColor(hex) ?: UIColor.blackColor; swatch.layer.cornerRadius=6; swatch.layer.borderWidth=1; swatch.layer.borderColor=UIColor.separatorColor.CGColor; cell.accessoryView=swatch;
    } else { cell.textLabel.textColor=UIColor.systemBlueColor; cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator; }
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES]; GSFPRow *r=[self row:index]; if (!r) return;
    if (r.kind==4) { if (r.action) r.action(); return; }
    if (r.kind==3) {
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:r.title message:@"输入 6 位 RGB 色值，例如 #000000。透明度由独立滑块控制。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field){ field.text=[self.values[r.key] isKindOfClass:NSString.class] ? self.values[r.key] : @"#000000"; field.autocapitalizationType=UITextAutocapitalizationTypeAllCharacters; field.autocorrectionType=UITextAutocorrectionTypeNo; field.accessibilityLabel=@"HEX 颜色"; }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakAlert=alert; __weak GSFPModel *weakSelf=self;
        UIAlertAction *save=[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){ NSString *hex=[weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].uppercaseString; if (![hex hasPrefix:@"#"]) hex=[@"#" stringByAppendingString:hex ?: @""]; if (GSFPColor(hex)) { [weakSelf setValue:hex key:r.key immediate:YES]; [weakSelf.owner.tableView reloadData]; } }];
        [alert addAction:save]; save.enabled=GSFPColor(alert.textFields.firstObject.text)!=nil;
        __weak UIAlertAction *weakSave=save;
        GSFPOn(alert.textFields.firstObject,UIControlEventEditingChanged,^(UIControl *c){ weakSave.enabled=GSFPColor(((UITextField *)c).text)!=nil; });
        [self.owner presentViewController:alert animated:YES completion:nil]; return;
    }
    if (r.kind==2) {
        UIAlertController *sheet=[UIAlertController alertControllerWithTitle:r.title message:nil preferredStyle:UIAlertControllerStyleActionSheet]; __weak GSFPModel *weakSelf=self;
        [r.choices enumerateObjectsUsingBlock:^(NSString *title,NSUInteger n,BOOL *stop){ [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){ [weakSelf setValue:@(n) key:r.key immediate:YES]; [weakSelf.owner.tableView reloadData]; }]]; }];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        UITableViewCell *cell=[table cellForRowAtIndexPath:index]; sheet.popoverPresentationController.sourceView=cell ?: table; sheet.popoverPresentationController.sourceRect=cell ? cell.bounds : CGRectMake(CGRectGetMidX(table.bounds),CGRectGetMidY(table.bounds),1,1);
        [self.owner presentViewController:sheet animated:YES completion:nil];
    }
}
@end

static GSFPModel *GSFPInstall(UITableViewController *owner, NSString *title) {
    owner.title=title; GSFPModel *m=[GSFPModel new]; m.owner=owner;
    objc_setAssociatedObject(owner,&GSFPModelKey,m,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    owner.tableView.dataSource=m; owner.tableView.delegate=m; owner.tableView.rowHeight=UITableViewAutomaticDimension; owner.tableView.estimatedRowHeight=62;
    return m;
}
#define GSFP_LIFECYCLE \
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; } \
- (instancetype)initWithSpecifier:(id)specifier { if ((self = [self init])) self.specifier = specifier; return self; } \
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; GSFPModel *m=objc_getAssociatedObject(self,&GSFPModelKey); [m reload]; [self.tableView reloadData]; } \
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [(GSFPModel *)objc_getAssociatedObject(self,&GSFPModelKey) flush]; }

static GSFPRow *GSPrefsLink(UITableViewController *owner, NSString *title, Class destination) {
    GSFPRow *row = GSFPR(title, nil, 4);
    __weak UITableViewController *weakOwner = owner;
    row.action = ^{ [weakOwner.navigationController pushViewController:[[destination alloc] init] animated:YES]; };
    return row;
}

@implementation GSFunctionsPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"功能设置");
    [m.sections addObject:GSFPSectionMake(nil,nil,@[
        GSPrefsLink(self,@"App 内／外键盘",GSKeyboardPrefsController.class),
        GSPrefsLink(self,@"通知横幅下拉",GSNotificationPrefsController.class)])];
}
@end

@implementation GSFloatPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"浮窗"); m.requiresMaster=YES;
    [m.sections addObject:GSFPSectionMake(@"窗口布局",nil,@[
        GSFPToggle(@"默认居中",@"duckCenter",@"没有记忆数据时在屏幕中央打开。已有记录优先。"),
        GSFPToggle(@"共享位置与大小",@"rememberFloatLayout",@"所有 App 共用上次手动调整的主窗位置与大小。横竖屏分开保存，侧边预览不计入。")])];
    [m.sections addObject:GSFPSectionMake(@"操作与外观",nil,@[
        GSPrefsLink(self,@"打开方式",GSOpenPrefsController.class),
        GSPrefsLink(self,@"手势操作",GSGesturePrefsController.class),
        GSPrefsLink(self,@"窗口调度",GSSchedulePrefsController.class),
        GSPrefsLink(self,@"主浮窗阴影",GSShadowPrefsController.class)])];
    [m.sections addObject:GSFPSectionMake(@"关闭浮窗",nil,@[
        GSFPToggle(@"甩出关闭",@"throwClose",@"将浮窗向上甩出屏幕即可关闭。"),
        GSFPToggle(@"关闭时保留后台",@"duckKeep",@"开启时只关闭浮窗。关闭此选项会请求退出 App，未保存的内容可能丢失。")])];
    [m.sections addObject:GSFPSectionMake(@"显示",nil,@[
        GSFPToggle(@"调暗后台",@"dimInactive",@"未运行的 App 画面变暗，启动后恢复。")])];
}
@end

@implementation GSOpenPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"打开方式"); m.requiresMaster=YES;
    [m.sections addObject:GSFPSectionMake(@"滑动打开",nil,@[
        GSFPToggle(@"下拉浮窗",@"cardPull",@"在多任务界面下拉 App 卡片，松手打开浮窗。"),
        GSFPToggle(@"上滑悬停",@"holdPair",@"上滑悬停后松手，将当前 App 转为浮窗。")])];
    [m.sections addObject:GSFPSectionMake(@"菜单入口",nil,@[
        GSFPToggle(@"后台卡片三点菜单",@"cardMenu",@"在后台 App 卡片顶部显示三点菜单，不受主窗经典模式影响。"),
        GSFPToggle(@"长按菜单",@"iconMenu",@"长按桌面 App 图标，从菜单打开浮窗。")])];
}
@end

@implementation GSGesturePrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"手势操作"); m.requiresMaster=YES;
    [m.sections addObject:GSFPSectionMake(@"经典模式",nil,@[
        GSFPToggle(@"主窗顶部三点菜单",@"duckClassic",@"开启时顶部使用菜单，只有底部两角可缩放；上角收纳、拖到底边全屏和调度暂停。后台卡片菜单独立。")])];
    [m.sections addObject:GSFPSectionMake(@"主窗手势",@"新手势模式可拖动四角等比缩放。两种模式的底边中央都只能轻点关闭，不能拖动缩放。",@[
        GSFPToggle(@"轻点上角收纳",@"duckCorner",@"轻点左上角或右上角，将主窗收至侧边。"),
        GSFPToggle(@"轻点中间关闭",@"duckTapClose",@"轻点底部中央关闭；未开启主窗三点菜单时，顶部中央也可关闭。"),
        GSFPToggle(@"拖到底边全屏",@"duckBottom",@"拖动主窗顶部，等浮窗底边贴到屏幕底部后松手，横竖屏均可。")])];
}
@end

@implementation GSSchedulePrefsController {
    GSFPRow *_sideRow;
    int _sideToken;
    BOOL _observingSide;
}
GSFP_LIFECYCLE
// SpringBoard also changes this value. Notifications include our own slider writes:
// never flush pending values or rebuild the table while a finger is on the slider.
- (void)syncSide:(NSNotification *)note {
    GSFPModel *m=objc_getAssociatedObject(self,&GSFPModelKey);
    CFPreferencesAppSynchronize(GSFPDomain);
    id value=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("duckRight"),GSFPDomain));
    NSNumber *side=[value isKindOfClass:NSNumber.class] && [value boolValue] ? @1 : @0;
    if ([side isEqualToNumber:m.values[@"duckRight"]]) return;
    m.values[@"duckRight"]=side;
    _sideRow.segment.selectedSegmentIndex=side.integerValue;
}
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"窗口调度"); m.requiresMaster=YES;
    NSString *notice=[m.values[@"duckClassic"] boolValue] ? @"经典模式已开启，窗口调度不可用。请先在「手势操作」中关闭「主窗顶部三点菜单」。" : nil;
    [m.sections addObject:GSFPSectionMake(nil,notice,@[
        GSFPToggle(@"窗口调度",@"duckSchedule",@"新开浮窗时，将上一个浮窗收至侧边，主窗自动避让。轻点侧边预览即可切换主窗。")])];
    _sideRow=GSFPSegments(@"侧边位置",@"duckRight",@[@"左侧",@"右侧"],@[@0,@1]);
    [m.sections addObject:GSFPSectionMake(@"侧边预览",@"在预览上左右横滑可让整列换边，横竖屏共用同一侧。上下竖滑可滚动查看更多预览。",@[
        _sideRow, GSFPSegments(@"预览数量",@"duckCount",@[@"2",@"4",@"6",@"8"],@[@2,@4,@6,@8])])];
    [m.sections addObject:GSFPSectionMake(@"安全距离",@"竖屏从屏幕顶部、横屏从刘海侧留出距离，自动避让系统安全区。可设为 0–80 点，默认 50 点。",@[
        GSFPS(@"安全距离（点）",@"duckNotch",0,80,1)])];
    __weak GSSchedulePrefsController *weakSelf=self;
    _observingSide=notify_register_dispatch("com.duck.splitview.settingschanged",&_sideToken,dispatch_get_main_queue(),^(__unused int token){
        [weakSelf syncSide:nil];
    })==NOTIFY_STATUS_OK;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(syncSide:) name:UIApplicationDidBecomeActiveNotification object:nil];
}
- (void)dealloc {
    if (_observingSide) notify_cancel(_sideToken);
    [NSNotificationCenter.defaultCenter removeObserver:self name:UIApplicationDidBecomeActiveNotification object:nil];
}
@end

@interface GSFPShadowPreview : UIView
@property (nonatomic, copy) NSDictionary<NSString *,id> *preferences;
@property (nonatomic, strong) UISegmentedControl *appearance;
@property (nonatomic, strong) NSArray<UIView *> *cards;
@end
@implementation GSFPShadowPreview
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.appearance=[[UISegmentedControl alloc] initWithItems:@[@"跟随系统",@"浅色示意",@"深色示意"]]; self.appearance.selectedSegmentIndex=0; self.appearance.accessibilityLabel=@"仅更改预览外观，不更改偏好";
        [self addSubview:self.appearance]; __weak GSFPShadowPreview *weakSelf=self;
        GSFPOn(self.appearance,UIControlEventValueChanged,^(__unused UIControl *s){ [weakSelf setNeedsLayout]; });
        NSMutableArray<UIView *> *cards=[NSMutableArray array];
        for (NSString *name in @[@"活动主浮窗",@"非活动主浮窗"]) {
            UIView *card=[UIView new]; card.layer.cornerRadius=14; card.isAccessibilityElement=YES; card.accessibilityLabel=name;
            UILabel *label=[UILabel new]; label.text=name; label.textAlignment=NSTextAlignmentCenter; label.numberOfLines=0; label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]; label.adjustsFontForContentSizeCategory=YES; label.tag=71; [card addSubview:label]; [self addSubview:card]; [cards addObject:card];
        }
        self.cards=cards;
    } return self;
}
- (void)layoutSubviews {
    [super layoutSubviews]; NSDictionary *p=self.preferences ?: GSFPDefaults();
    BOOL dark=self.appearance.selectedSegmentIndex==2 || (self.appearance.selectedSegmentIndex==0 && self.traitCollection.userInterfaceStyle==UIUserInterfaceStyleDark);
    self.backgroundColor=dark ? [UIColor colorWithWhite:.10 alpha:1] : [UIColor colorWithWhite:.92 alpha:1];
    self.appearance.frame=CGRectMake(18,12,MAX(100,self.bounds.size.width-36),34);
    BOOL separate=dark && [p[@"shadowDarkSeparate"] boolValue];
    UIColor *color=GSFPColor(p[separate ? @"shadowDarkColor" : @"shadowColor"]) ?: UIColor.blackColor;
    double opacity=GSFPNumber(p,separate ? @"shadowDarkOpacity" : @"shadowOpacity",0,1);
    CGFloat width=MAX(90,MIN(150,(self.bounds.size.width-100)/2));
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    [self.cards enumerateObjectsUsingBlock:^(UIView *card,NSUInteger i,BOOL *stop){
        card.frame=CGRectMake(i ? self.bounds.size.width/2+18 : self.bounds.size.width/2-width-18,100,width,72);
        card.backgroundColor=dark ? [UIColor colorWithWhite:.24 alpha:1] : UIColor.whiteColor;
        UILabel *label=(UILabel *)[card viewWithTag:71]; label.frame=CGRectInset(card.bounds,6,6); label.textColor=dark ? UIColor.whiteColor : UIColor.blackColor;
        CGFloat spread=GSFPNumber(p,@"shadowSpread",-8,24);
        CGRect path=CGRectInset(card.bounds,-spread,-spread); CGFloat radius=MIN(MIN(path.size.width,path.size.height)*.5,MAX(0,14+spread));
        card.layer.shadowPath=[UIBezierPath bezierPathWithRoundedRect:path cornerRadius:radius].CGPath;
        card.layer.shadowColor=color.CGColor; card.layer.shadowRadius=GSFPNumber(p,@"shadowBlur",0,40);
        card.layer.shadowOffset=CGSizeMake(GSFPNumber(p,@"shadowOffsetX",-30,30),GSFPNumber(p,@"shadowOffsetY",-30,30));
        CGFloat alpha=[p[@"shadowEnabled"] boolValue] ? opacity : 0;
        if (i==1) alpha*=GSFPNumber(p,@"shadowInactiveFactor",0,1);
        card.layer.shadowOpacity=alpha; card.accessibilityValue=[NSString stringWithFormat:@"阴影透明度 %.2f，模糊 %.0f 点",alpha,card.layer.shadowRadius];
    }]; [CATransaction commit];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous { [super traitCollectionDidChange:previous]; [self setNeedsLayout]; }
@end

@implementation GSShadowPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"主浮窗阴影");
    GSFPShadowPreview *preview=[[GSFPShadowPreview alloc] initWithFrame:CGRectMake(0,0,self.view.bounds.size.width,230)]; preview.autoresizingMask=UIViewAutoresizingFlexibleWidth; self.tableView.tableHeaderView=preview;
    __weak GSFPModel *weakModel=m; __weak GSFPShadowPreview *weakPreview=preview;
    m.changed=^{ weakPreview.preferences=[weakModel.values copy]; [weakPreview setNeedsLayout]; };
    preview.preferences=[m.values copy];
    [m.sections addObject:GSFPSectionMake(@"基本阴影",@"拖动时预览立即更新；偏好写入及运行时刷新通知最多约每 120 毫秒一次，抬手时立即提交。预览为示意，不会创建真实浮窗。",@[
        GSFPR(@"启用阴影",@"shadowEnabled",0), GSFPR(@"阴影颜色（HEX）",@"shadowColor",3),
        GSFPS(@"透明度",@"shadowOpacity",0,1,.01), GSFPS(@"模糊半径（点）",@"shadowBlur",0,40,1), GSFPS(@"扩散（点）",@"shadowSpread",-8,24,1),
        GSFPS(@"水平偏移（点）",@"shadowOffsetX",-30,30,1), GSFPS(@"垂直偏移（点）",@"shadowOffsetY",-30,30,1)])];
    [m.sections addObject:GSFPSectionMake(@"主窗状态",@"阴影仅用于主浮窗，侧边预览不显示阴影。主浮窗处于非活动状态时，阴影透明度会乘以此倍率。",@[
        GSFPS(@"非活动透明度倍率",@"shadowInactiveFactor",0,1,.01)])];
    [m.sections addObject:GSFPSectionMake(@"深色模式",@"关闭独立配置时，深色模式沿用普通颜色和透明度。形状、模糊和偏移始终共用。",@[
        GSFPR(@"深色模式独立配置",@"shadowDarkSeparate",0), GSFPR(@"深色阴影颜色（HEX）",@"shadowDarkColor",3), GSFPS(@"深色透明度",@"shadowDarkOpacity",0,1,.01)])];
    GSFPRow *reset=GSFPR(@"恢复全部阴影默认值",nil,4); __weak GSShadowPrefsController *weakSelf=self;
    reset.action=^{ UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"重置阴影？" message:@"仅重置本页阴影设置，不影响键盘、通知或其它设置。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"重置" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a){
            GSFPModel *model=weakModel; NSDictionary<NSString *,id> *defaults=GSFPDefaults();
            for (NSString *key in defaults) if ([key hasPrefix:@"shadow"]) [model setValue:defaults[key] key:key immediate:NO];
            [model flush]; [model.owner.tableView reloadData]; UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,@"阴影已恢复默认值");
        }]]; [weakSelf presentViewController:alert animated:YES completion:nil]; };
    [m.sections addObject:GSFPSectionMake(nil,nil,@[reset])];
}
@end

static id GSFPGet(id object, NSString *name) {
    @try {
        SEL sel=NSSelectorFromString(name); if (![object respondsToSelector:sel]) return nil;
        NSMethodSignature *sig=[object methodSignatureForSelector:sel];
        if (sig.numberOfArguments!=2 || sig.methodReturnType[0]!='@') return nil;
        return ((id (*)(id,SEL))objc_msgSend)(object,sel);
    } @catch (__unused NSException *e) { return nil; }
}
static BOOL GSFPApplicationInstalled(id proxy) {
    @try {
        SEL selector=NSSelectorFromString(@"isInstalled");
        if (![proxy respondsToSelector:selector]) return YES;
        NSMethodSignature *signature=[proxy methodSignatureForSelector:selector];
        if (signature.numberOfArguments!=2) return NO;
        const char *type=signature.methodReturnType;
        if (!type || (*type!='B' && *type!='c')) return NO;
        return ((BOOL (*)(id,SEL))objc_msgSend)(proxy,selector);
    } @catch (__unused NSException *exception) { return NO; }
}
@interface GSFPApplication : NSObject
@property (nonatomic, copy) NSString *bundle;
@property (nonatomic, copy) NSString *name;
@end
@implementation GSFPApplication
@end
@interface GSFPKeyboardAppsController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, strong) GSFPModel *preferences;
@property (nonatomic, copy) NSArray<GSFPApplication *> *apps;
@property (nonatomic, copy) NSArray<GSFPApplication *> *filtered;
@property (nonatomic, strong) UISearchController *search;
@property (nonatomic, copy) NSString *status;
@end
@implementation GSFPKeyboardAppsController
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=@"按 App 覆盖"; self.apps=@[]; self.filtered=@[]; self.status=@"正在读取已安装应用…";
    self.tableView.rowHeight=UITableViewAutomaticDimension; self.tableView.estimatedRowHeight=70;
    self.search=[[UISearchController alloc] initWithSearchResultsController:nil]; self.search.searchResultsUpdater=self; self.search.obscuresBackgroundDuringPresentation=NO; self.search.searchBar.placeholder=@"应用名称或 Bundle ID"; self.navigationItem.searchController=self.search; self.definesPresentationContext=YES;
    __weak GSFPKeyboardAppsController *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        id workspace=GSFPGet(NSClassFromString(@"LSApplicationWorkspace"),@"defaultWorkspace");
        id proxies=GSFPGet(workspace,@"allInstalledApplications"); if (![proxies isKindOfClass:NSArray.class]) proxies=GSFPGet(workspace,@"allApplications");
        BOOL supported=[proxies isKindOfClass:NSArray.class]; NSMutableArray<GSFPApplication *> *apps=[NSMutableArray array]; NSMutableSet<NSString *> *seen=[NSMutableSet set];
        if (supported) for (id proxy in proxies) {
            id bundle=GSFPGet(proxy,@"applicationIdentifier") ?: GSFPGet(proxy,@"bundleIdentifier");
            id type=GSFPGet(proxy,@"applicationType");
            if (![bundle isKindOfClass:NSString.class] || ![bundle length] || [seen containsObject:bundle]) continue;
            if ([type isKindOfClass:NSString.class] && ![@[@"User",@"System"] containsObject:type]) continue;
            if (!GSFPApplicationInstalled(proxy)) continue;
            if ([@[@"com.apple.springboard",@"com.apple.backboardd"] containsObject:bundle]) continue;
            id name=GSFPGet(proxy,@"localizedName"); GSFPApplication *app=[GSFPApplication new]; app.bundle=bundle; app.name=[name isKindOfClass:NSString.class] && [name length] ? name : bundle; [apps addObject:app]; [seen addObject:bundle];
        }
        [apps sortUsingComparator:^NSComparisonResult(GSFPApplication *a,GSFPApplication *b){ return [a.name localizedStandardCompare:b.name]; }];
        dispatch_async(dispatch_get_main_queue(),^{
            GSFPKeyboardAppsController *owner=weakSelf; if (!owner) return;
            id saved=owner.preferences.values[@"keyboardAppModes"];
            if ([saved isKindOfClass:NSDictionary.class]) for (id key in saved) {
                if (![key isKindOfClass:NSString.class] || ![key length] || [seen containsObject:key]) continue;
                GSFPApplication *app=[GSFPApplication new]; app.bundle=key; app.name=[NSString stringWithFormat:@"%@（已有覆盖）",key]; [apps addObject:app];
            }
            owner.apps=[apps copy]; owner.status=supported ? @"点选应用设置“继承全局 / 内部 / 外部”。继承会删除该 Bundle ID 的覆盖。外部键盘需要实机验证，失败时运行时可回退内部。" : @"系统未提供可用应用列表；这里只显示已有覆盖，可改回继承。未使用模拟或虚构应用列表。";
            [owner updateSearchResultsForSearchController:owner.search];
        });
    });
}
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [self.preferences flush]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *query=[search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<GSFPApplication *> *filtered=[NSMutableArray array];
    for (GSFPApplication *app in self.apps) if (!query.length || [app.name localizedCaseInsensitiveContainsString:query] || [app.bundle localizedCaseInsensitiveContainsString:query]) [filtered addObject:app];
    self.filtered=[filtered copy]; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.filtered.count; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section { return self.status; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (index.row<0 || (NSUInteger)index.row>=self.filtered.count) return cell;
    GSFPApplication *app=self.filtered[(NSUInteger)index.row]; id modes=self.preferences.values[@"keyboardAppModes"]; id mode=[modes isKindOfClass:NSDictionary.class] ? modes[app.bundle] : nil;
    NSString *label=[mode isKindOfClass:NSNumber.class] && ([mode integerValue]==0 || [mode integerValue]==1) ? ([mode integerValue]==1 ? @"外部" : @"内部") : @"继承全局";
    cell.textLabel.text=[NSString stringWithFormat:@"%@ · %@",app.name,label]; cell.detailTextLabel.text=app.bundle; cell.textLabel.numberOfLines=0; cell.detailTextLabel.numberOfLines=0; cell.textLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody]; cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]; cell.textLabel.adjustsFontForContentSizeCategory=YES; cell.detailTextLabel.adjustsFontForContentSizeCategory=YES; cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator; return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES]; if (index.row<0 || (NSUInteger)index.row>=self.filtered.count) return;
    GSFPApplication *app=self.filtered[(NSUInteger)index.row]; UIAlertController *sheet=[UIAlertController alertControllerWithTitle:app.name message:app.bundle preferredStyle:UIAlertControllerStyleActionSheet]; __weak GSFPKeyboardAppsController *weakSelf=self;
    [@[@"继承全局",@"内部",@"外部"] enumerateObjectsUsingBlock:^(NSString *title,NSUInteger n,BOOL *stop){ [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){
        GSFPKeyboardAppsController *owner=weakSelf; if (!owner) return; [owner.preferences flush]; CFPreferencesAppSynchronize(GSFPDomain);
        id latest=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("keyboardAppModes"),GSFPDomain));
        NSMutableDictionary<NSString *,NSNumber *> *modes=[NSMutableDictionary dictionary];
        if ([latest isKindOfClass:NSDictionary.class]) for (id key in latest) { id value=latest[key]; if ([key isKindOfClass:NSString.class] && [value isKindOfClass:NSNumber.class] && ([value integerValue]==0 || [value integerValue]==1)) modes[key]=value; }
        if (n==0) [modes removeObjectForKey:app.bundle]; else modes[app.bundle]=@(n-1);
        [owner.preferences setValue:[modes copy] key:@"keyboardAppModes" immediate:YES]; [owner.tableView reloadData];
    }]]; }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]]; UITableViewCell *cell=[table cellForRowAtIndexPath:index]; sheet.popoverPresentationController.sourceView=cell ?: table; sheet.popoverPresentationController.sourceRect=cell ? cell.bounds : CGRectMake(20,20,1,1); [self presentViewController:sheet animated:YES completion:nil];
}
@end

@implementation GSKeyboardPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"键盘位置");
    [m.sections addObject:GSFPSectionMake(@"全局行为",@"内部是默认且兼容性较高的模式。外部键盘依赖系统、应用和输入法，需在 iOS 17 实机验证；条件不满足时运行时可回退内部。避让只调整布局，不保证第三方输入法均支持外置。",@[
        GSFPC(@"键盘位置",@"keyboardPlacement",@[@"内部（默认）",@"外部"]), GSFPR(@"启用键盘避让",@"keyboardAvoidance",0)])];
    GSFPRow *apps=GSFPR(@"按 App 覆盖…",nil,4); __weak GSKeyboardPrefsController *weakSelf=self; __weak GSFPModel *weakModel=m;
    apps.action=^{ GSFPKeyboardAppsController *picker=[[GSFPKeyboardAppsController alloc] initWithStyle:UITableViewStyleInsetGrouped]; picker.preferences=weakModel; [weakSelf.navigationController pushViewController:picker animated:YES]; };
    [m.sections addObject:GSFPSectionMake(@"应用设置",@"覆盖按 Bundle ID 保存为 0（内部）或 1（外部）。选择继承不保存 -1，而是删除覆盖，立即跟随全局设置。",@[apps])];
}
@end

@implementation GSNotificationPrefsController
GSFP_LIFECYCLE
- (void)viewDidLoad {
    [super viewDidLoad]; GSFPModel *m=GSFPInstall(self,@"通知横幅下拉");
    [m.sections addObject:GSFPSectionMake(@"触发动作",@"从未展开横幅的底部中央区域开始明确长拉，达到距离后抬手。普通区域点击、长按及操作按钮继续使用系统行为。保留区内短拉交回原生时，其展开或快捷回复动画可能延迟，需实机核对。",@[
        GSFPC(@"长拉动作",@"notificationPullAction",@[@"系统默认",@"自由浮窗（默认）"]), GSFPS(@"触发距离（点）",@"notificationPullDistance",36,180,1)])];
    [m.sections addObject:GSFPSectionMake(@"通知打开方式",@"锁屏、目标不可用、通知中心列表或已展开预览等情况保留系统处理。只有通知默认动作提供可用 URL 时才尽力定向导航；否则仅打开或恢复 App，不保证进入原会话，不执行原通知响应链、不自动标读，也不自动清除原通知。",@[])];
}
@end
