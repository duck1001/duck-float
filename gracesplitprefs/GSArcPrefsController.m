#import "GSArcPrefsController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/message.h>
#import <notify.h>
#import <math.h>

static NSString *const GSAPDomain = @"com.duck.splitview";
static id GSAPRead(NSString *key, id fallback) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                         (__bridge CFStringRef)GSAPDomain));
    return value ?: fallback;
}
static void GSAPWrite(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                            (__bridge CFStringRef)GSAPDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)GSAPDomain);
    notify_post("com.duck.splitview.settingschanged");
}
static double GSAPNumber(NSString *key, double fallback, double low, double high) {
    id value = GSAPRead(key, nil);
    double number = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : fallback;
    return isfinite(number) ? fmax(low, fmin(high, number)) : fallback;
}
static NSArray<NSString *> *GSAPArray(id value) {
    NSMutableOrderedSet *set = [NSMutableOrderedSet orderedSet];
    if ([value isKindOfClass:NSArray.class]) for (id item in value)
        if ([item isKindOfClass:NSString.class] && [item length] && [item length] <= 512) [set addObject:item];
    return set.array;
}
static NSArray *GSAPDefaultTools(void) { return @[@"screenRecord", @"screenshot", @"search", @"vpn", @"respring", @"shelveFront"]; }
static NSArray *GSAPAllTools(void) {
    return @[
             @{@"id":@"screenRecord", @"name":@"录屏", @"symbol":@"record.circle", @"hint":@"从系统控制中心开始或停止录制"},
             @{@"id":@"screenshot", @"name":@"截图", @"symbol":@"camera.viewfinder", @"hint":@"收起圆盘后截屏"},
             @{@"id":@"search", @"name":@"搜索应用", @"symbol":@"magnifyingglass", @"hint":@"打开系统搜索"},
             @{@"id":@"vpn", @"name":@"VPN", @"symbol":@"network", @"hint":@"切换当前 VPN；连接时圆盘按钮为红色"},
             @{@"id":@"respring", @"name":@"注销", @"symbol":@"arrow.clockwise", @"hint":@"确认后重新启动 SpringBoard"},
             @{@"id":@"shelveFront", @"name":@"将前台应用放置在侧边", @"symbol":@"sidebar.right", @"hint":@"将当前应用转为浮窗并收纳"},
             @{@"id":@"brightness", @"name":@"亮度", @"symbol":@"sun.max", @"hint":@"停留 1 秒后沿弧滑动"},
             @{@"id":@"volume", @"name":@"音量", @"symbol":@"speaker.wave.2", @"hint":@"停留 1 秒后沿弧滑动"},
             @{@"id":@"torch", @"name":@"手电筒", @"symbol":@"flashlight.on.fill", @"hint":@"轻选开关，停留 1 秒调节亮度"},
             @{@"id":@"restoreLast", @"name":@"恢复最近浮窗", @"symbol":@"arrow.uturn.backward"},
             @{@"id":@"showShelf", @"name":@"浮窗收纳架", @"symbol":@"square.stack.3d.up"},
             @{@"id":@"hideAll", @"name":@"隐藏全部浮窗", @"symbol":@"eye.slash"},
             @{@"id":@"restoreAll", @"name":@"恢复全部浮窗", @"symbol":@"rectangle.stack"},
             @{@"id":@"minimize", @"name":@"最小化当前浮窗", @"symbol":@"minus.rectangle"},
             @{@"id":@"fullscreen", @"name":@"当前浮窗全屏", @"symbol":@"arrow.up.left.and.arrow.down.right"}];
}
static id GSAPGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    @try { if ([object respondsToSelector:selector]) return ((id (*)(id, SEL))objc_msgSend)(object, selector); }
    @catch (__unused NSException *exception) {}
    return nil;
}
static BOOL GSAPBool(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    @try { if ([object respondsToSelector:selector]) return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector); }
    @catch (__unused NSException *exception) {}
    return NO;
}
static NSArray *GSAPInstalledApps(BOOL *available) {
    /* Read-only LaunchServices enumeration; no private framework link, no
     * obfuscated names, no package probing, and never choose a default App. */
    id workspace = GSAPGet(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace");
    id proxies = GSAPGet(workspace, @"allApplications");
    if (![proxies isKindOfClass:NSArray.class] && ![proxies isKindOfClass:NSSet.class])
        proxies = GSAPGet(workspace, @"allInstalledApplications");
    *available = [proxies isKindOfClass:NSArray.class] || [proxies isKindOfClass:NSSet.class];
    NSMutableDictionary *unique = [NSMutableDictionary dictionary];
    if (*available) for (id proxy in proxies) {
        id bundle = GSAPGet(proxy, @"applicationIdentifier") ?: GSAPGet(proxy, @"bundleIdentifier");
        if (![bundle isKindOfClass:NSString.class] || ![bundle length] || [bundle isEqualToString:@"com.apple.springboard"]) continue;
        id type = GSAPGet(proxy, @"applicationType");
        if ([type isKindOfClass:NSString.class] && ![type isEqualToString:@"User"] && ![type isEqualToString:@"System"]) continue;
        id tags = GSAPGet(proxy, @"appTags");
        if ([tags respondsToSelector:@selector(containsObject:)] && [tags containsObject:@"hidden"]) continue;
        if (GSAPBool(proxy, @"isPlaceholder") || GSAPBool(proxy, @"isRestricted") || GSAPBool(proxy, @"isLaunchProhibited")) continue;
        id name = GSAPGet(proxy, @"localizedName");
        if (![name isKindOfClass:NSString.class] || ![name length]) name = bundle;
        unique[bundle] = @{@"id":bundle, @"name":name};
    }
    return [unique.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult result = [a[@"name"] localizedStandardCompare:b[@"name"]];
        return result == NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : result;
    }];
}
static UIImage *GSAPIcon(NSString *bundle) {
    SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    @try {
        if ([UIImage respondsToSelector:selector]) {
            id image = ((id (*)(id, SEL, id, NSInteger, CGFloat))objc_msgSend)(UIImage.class, selector, bundle, 2, UIScreen.mainScreen.scale);
            if ([image isKindOfClass:UIImage.class]) return image;
        }
    } @catch (__unused NSException *exception) {}
    return [UIImage systemImageNamed:@"app.dashed"];
}

@interface GSArcSelectionController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) NSString *preferenceKey;
@property (nonatomic) BOOL tools;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL enumerationAvailable;
@property (nonatomic, strong) NSMutableArray<NSString *> *selected;
@property (nonatomic, copy) NSArray<NSDictionary *> *allItems;
@property (nonatomic, copy) NSArray<NSDictionary *> *availableItems;
@property (nonatomic, copy) NSDictionary<NSString *, NSDictionary *> *byIdentifier;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *icons;
@property (nonatomic, strong) UISearchController *search;
- (instancetype)initWithKey:(NSString *)key title:(NSString *)title;
@end
@implementation GSArcSelectionController
- (instancetype)initWithKey:(NSString *)key title:(NSString *)title {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        self.preferenceKey = key; self.title = title; self.tools = [key isEqualToString:@"arcTools"];
        self.selected = [GSAPArray(GSAPRead(key, self.tools ? GSAPDefaultTools() : @[])) mutableCopy];
        self.allItems = @[]; self.availableItems = @[]; self.byIdentifier = @{}; self.icons = [NSMutableDictionary dictionary];
        if (self.tools) {
            NSSet *supported = [NSSet setWithArray:[GSAPAllTools() valueForKey:@"id"]];
            NSIndexSet *unknown = [self.selected indexesOfObjectsPassingTest:^BOOL(NSString *item, NSUInteger index, BOOL *stop) { return ![supported containsObject:item]; }];
            [self.selected removeObjectsAtIndexes:unknown];
        }
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.tableView.allowsSelectionDuringEditing = YES;
    self.tableView.rowHeight = 64; self.tableView.editing = YES;
    if (!self.tools) {
        self.search = [[UISearchController alloc] initWithSearchResultsController:nil]; self.search.searchResultsUpdater = self;
        self.search.obscuresBackgroundDuringPresentation = NO;
        self.search.searchBar.placeholder = @"搜索可选应用名称或标识符";
        self.navigationItem.searchController = self.search; self.navigationItem.hidesSearchBarWhenScrolling = NO;
        self.definesPresentationContext = YES;
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(loadItems)];
    }
    [self loadItems];
}
- (void)loadItems {
    if (self.loading) return;
    if (self.tools) { self.enumerationAvailable = YES; [self acceptItems:GSAPAllTools()]; return; }
    self.loading = YES; self.navigationItem.rightBarButtonItem.enabled = NO; [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            BOOL available = NO; NSArray *items = GSAPInstalledApps(&available);
            dispatch_async(dispatch_get_main_queue(), ^{
                GSArcSelectionController *strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf.loading = NO; strongSelf.enumerationAvailable = available;
                strongSelf.navigationItem.rightBarButtonItem.enabled = YES; [strongSelf acceptItems:items];
            });
        }
    });
}
- (void)acceptItems:(NSArray<NSDictionary *> *)items {
    self.allItems = items;
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    for (NSDictionary *item in items) byID[item[@"id"]] = item;
    self.byIdentifier = byID; [self filterItems];
}
- (void)filterItems {
    NSString *query = [self.search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSSet *selected = [NSSet setWithArray:self.selected];
    NSMutableArray *filtered = [NSMutableArray array];
    for (NSDictionary *item in self.allItems) {
        if ([selected containsObject:item[@"id"]]) continue;
        if (!query.length || [item[@"name"] localizedCaseInsensitiveContainsString:query] ||
            [item[@"id"] localizedCaseInsensitiveContainsString:query]) [filtered addObject:item];
    }
    self.availableItems = filtered; [self.tableView reloadData];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController { [self filterItems]; }
- (void)saveSelection { GSAPWrite(self.preferenceKey, self.selected.copy); [self filterItems]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? self.selected.count : MAX((NSUInteger)1, self.availableItems.count);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? [NSString stringWithFormat:@"已选 %lu 项 · 拖动右侧排序", (unsigned long)self.selected.count] : (self.tools ? @"可启用的工具" : @"可选应用");
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        if ([self.preferenceKey isEqualToString:@"arcExcludedApps"]) return @"这些 App 位于前台时暂停 Arc；点击已选项或减号移除。若系统无法读取前台 App，非空排除列表会保守暂停圆盘。";
        return @"点击已选项或减号移除；按住右侧拖动柄调整顺序。顺序按内层到外层、底边到竖边排列，右侧圆盘镜像。改动立即保存。";
    }
    if (self.tools) return @"点击加号启用。工具层为“无”时所有工具都不显示；单层也保留全部已选工具，图标会按扇区宽度缩小。";
    return @"应用列表来自系统只读接口；不主动打开 App。未选择 App 时圆盘会提示去设置，不会替你选择任意应用。刷新可重新读取安装列表。";
}
- (BOOL)hasItemAt:(NSIndexPath *)indexPath {
    return indexPath.section == 0 ? indexPath.row < (NSInteger)self.selected.count : indexPath.row < (NSInteger)self.availableItems.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ArcChoice"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"ArcChoice"];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    cell.textLabel.textColor = UIColor.labelColor; cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryType = UITableViewCellAccessoryNone; cell.imageView.image = nil; cell.showsReorderControl = indexPath.section == 0;
    if (![self hasItemAt:indexPath]) {
        cell.textLabel.text = self.loading ? @"正在读取应用…" : (!self.enumerationAvailable ? @"系统未提供可读取的应用列表" : @"没有更多匹配项目");
        cell.detailTextLabel.text = !self.enumerationAvailable && !self.loading ? @"已选项仍可排序或移除；可点击右上角刷新。" : nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone; return cell;
    }
    NSDictionary *item; NSString *identifier;
    if (indexPath.section == 0) { identifier = self.selected[indexPath.row]; item = self.byIdentifier[identifier]; }
    else { item = self.availableItems[indexPath.row]; identifier = item[@"id"]; }
    cell.textLabel.text = item[@"name"] ?: identifier;
    cell.detailTextLabel.text = self.tools ? (item[@"hint"] ?: @"浮窗工具") : (item ? identifier : @"应用未被系统枚举（可能已卸载）；可移除或稍后刷新。");
    if (self.tools) cell.imageView.image = [UIImage systemImageNamed:(item[@"symbol"] ?: @"circle") withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular]];
    else {
        UIImage *icon = self.icons[identifier];
        if (!icon) { icon = GSAPIcon(identifier); if (icon) self.icons[identifier] = icon; }
        if (icon) {
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(32, 32), NO, 0);
            [icon drawInRect:CGRectMake(0, 0, 32, 32)];
            cell.imageView.image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
        }
    }
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessibilityHint = indexPath.section == 0 ? @"轻点移除，或使用重排控件调整顺序" : @"轻点选择";
    return cell;
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return [self hasItemAt:indexPath]; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (![self hasItemAt:indexPath]) return UITableViewCellEditingStyleNone;
    return indexPath.section == 0 ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleInsert;
}
- (void)toggle:(NSIndexPath *)indexPath {
    if (![self hasItemAt:indexPath]) return;
    if (indexPath.section == 0) [self.selected removeObjectAtIndex:indexPath.row];
    else [self.selected addObject:self.availableItems[indexPath.row][@"id"]];
    [self saveSelection];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath { [self toggle:indexPath]; }
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath { [self toggle:indexPath]; }
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return indexPath.section == 0 && [self hasItemAt:indexPath]; }
- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)source toProposedIndexPath:(NSIndexPath *)destination {
    return destination.section == 0 ? destination : [NSIndexPath indexPathForRow:MAX(0, (NSInteger)self.selected.count - 1) inSection:0];
}
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)source toIndexPath:(NSIndexPath *)destination {
    if (source.section != 0 || destination.section != 0 || source.row >= (NSInteger)self.selected.count) return;
    NSString *value = self.selected[source.row]; [self.selected removeObjectAtIndex:source.row];
    [self.selected insertObject:value atIndex:MIN((NSUInteger)destination.row, self.selected.count)];
    /* Membership is unchanged; do not reload during UIKit's row-move commit. */
    GSAPWrite(self.preferenceKey, self.selected.copy);
}
@end

@interface GSArcKeySlider : UISlider
@property (nonatomic, copy) NSString *preferenceKey;
@end
@implementation GSArcKeySlider @end
@interface GSArcKeySegment : UISegmentedControl
@property (nonatomic, copy) NSString *preferenceKey;
@end
@implementation GSArcKeySegment @end
@interface GSArcKeySwitch : UISwitch
@property (nonatomic, copy) NSString *preferenceKey;
@end
@implementation GSArcKeySwitch @end

@interface GSArcControlCell : UITableViewCell
@property (nonatomic, strong) UILabel *caption;
@property (nonatomic, strong) UIStackView *stack;
- (void)installControl:(UIView *)control title:(NSString *)title;
@end
@implementation GSArcControlCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if ((self = [super initWithStyle:style reuseIdentifier:identifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _caption = [UILabel new]; _caption.numberOfLines = 0; _caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _caption.adjustsFontForContentSizeCategory = YES;
        _stack = [[UIStackView alloc] initWithArrangedSubviews:@[_caption]];
        _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 10; _stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_stack];
        [NSLayoutConstraint activateConstraints:@[
            [_stack.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [_stack.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
            [_stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:12],
            [_stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-12]]];
    }
    return self;
}
- (void)installControl:(UIView *)control title:(NSString *)title {
    self.caption.text = title;
    while (self.stack.arrangedSubviews.count > 1) { UIView *old = self.stack.arrangedSubviews.lastObject; [self.stack removeArrangedSubview:old]; [old removeFromSuperview]; }
    [self.stack addArrangedSubview:control];
}
@end
@implementation GSArcPrefsController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (instancetype)initWithSpecifier:(id)specifier {
    if ((self = [self init])) self.specifier = specifier;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Arc 圆盘";
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 64;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    CFPreferencesAppSynchronize((__bridge CFStringRef)GSAPDomain); [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 5; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) { case 0:return 2; case 1:return 4; case 2:return 5; case 3:return 2; default:return 3; }
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"FloatDock · 内置启动器", @"应用、工具与层数", @"底角手势", @"录屏与排除应用", @"圆盘布局"][section];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"从所选底角向屏幕内拖动，按方向与距离选择，松手执行。回到圆心或移出圆盘后松手取消。内置实现，不依赖第三方 Arc；不播放音效、不产生震动。锁屏或总开关关闭时不可用。";
        case 1: return @"工具在内、应用在外。停在箭头上 0.7 秒翻页，再移到图标松手。亮度、音量和手电筒可停留 1 秒调节。VPN 连接和录屏中显示红色。";
        case 2: return @"默认使用独立底角热区，按下后向内滑约 20 点展开。热区会占用底角点击；可缩小范围或改用系统手势视图。旧版升级后若划不出，请关闭「优先使用系统手势视图」。边距只改变圆盘位置。";
        case 4: return @"每向外一排多两个位置；屏幕较小时会自动缩放。";
        default: return @"录屏/屏幕镜像隐藏仅根据 UIScreen.isCaptured 及系统通知收起圆盘和热区；通知延迟或系统差异可能留下首帧，不能保证完全不可见。截图通知发生在截图之后，只能事后收起，不能阻止或移除本次截图中的圆盘。不使用内容保护机制。排除列表非空但无法读取前台 App 时，为避免误触会保守暂停圆盘。";
    }
}
- (UITableViewCell *)switchCell:(NSString *)key title:(NSString *)title fallback:(BOOL)fallback {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = title; cell.textLabel.numberOfLines = 0;
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    GSArcKeySwitch *control = [GSArcKeySwitch new]; control.preferenceKey = key;
    control.on = GSAPNumber(key, fallback, 0, 1) != 0; control.accessibilityLabel = title;
    [control addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = control; return cell;
}
- (UITableViewCell *)segmentCell:(NSString *)key title:(NSString *)title items:(NSArray *)items fallback:(NSInteger)fallback {
    GSArcControlCell *cell = [[GSArcControlCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    GSArcKeySegment *control = [[GSArcKeySegment alloc] initWithItems:items]; control.preferenceKey = key;
    control.selectedSegmentIndex = (NSInteger)GSAPNumber(key, fallback, 0, items.count - 1);
    control.accessibilityLabel = title;
    [control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    [cell installControl:control title:title]; return cell;
}
- (NSString *)sliderCaption:(NSString *)key value:(double)value {
    if ([key isEqualToString:@"arcSensitivity"]) return [NSString stringWithFormat:@"灵敏度 · %.2f×", value];
    if ([key isEqualToString:@"arcFirstRow"]) return [NSString stringWithFormat:@"首排容量 · %.0f 个", value];
    NSString *name = @{@"arcTriggerSize":@"触发区大小", @"arcEdgeMargin":@"圆盘边距", @"arcIconSize":@"图标大小", @"arcIconSpacing":@"图标间距"}[key];
    return [NSString stringWithFormat:@"%@ · %.0f pt", name, value];
}
- (UITableViewCell *)sliderCell:(NSString *)key minimum:(double)minimum maximum:(double)maximum fallback:(double)fallback {
    GSArcControlCell *cell = [[GSArcControlCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    GSArcKeySlider *slider = [GSArcKeySlider new]; slider.preferenceKey = key;
    slider.minimumValue = minimum; slider.maximumValue = maximum; slider.value = GSAPNumber(key, fallback, minimum, maximum);
    slider.accessibilityLabel = [[[self sliderCaption:key value:slider.value] componentsSeparatedByString:@" · "] firstObject];
    slider.accessibilityValue = [self sliderCaption:key value:slider.value]; slider.accessibilityHint = @"调节后即时保存并生效";
    // While tracking, update the visible value continuously, but post the
    // expensive cross-process reload only on release or a VoiceOver adjustment.
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(sliderFinished:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [cell installControl:slider title:[self sliderCaption:key value:slider.value]]; return cell;
}
- (UITableViewCell *)linkCell:(NSString *)key title:(NSString *)title {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSArray *selected = GSAPArray(GSAPRead(key, [key isEqualToString:@"arcTools"] ? GSAPDefaultTools() : @[]));
    if ([key isEqualToString:@"arcTools"]) {
        NSSet *supported = [NSSet setWithArray:[GSAPAllTools() valueForKey:@"id"]];
        NSMutableArray *known = [NSMutableArray array];
        for (NSString *tool in selected) if ([supported containsObject:tool]) [known addObject:tool];
        selected = known;
    }
    cell.textLabel.text = title; cell.textLabel.numberOfLines = 0;
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody]; cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 项", (unsigned long)selected.count];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return cell;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger section = indexPath.section, row = indexPath.row;
    if (section == 0) {
        if (row == 0) return [self switchCell:@"arcEnabled" title:@"启用 Arc 圆盘" fallback:YES];
        return [self segmentCell:@"arcSide" title:@"触发侧边" items:@[@"左侧", @"右侧", @"双侧"] fallback:2];
    }
    if (section == 1) {
        switch (row) {
            case 0:return [self linkCell:@"arcApplications" title:@"选择应用与顺序"];
            case 1:return [self segmentCell:@"arcAppLayers" title:@"App 层数" items:@[@"无", @"1", @"2", @"3", @"4"] fallback:2];
            case 2:return [self linkCell:@"arcTools" title:@"选择工具与顺序"];
            default:return [self segmentCell:@"arcToolLayers" title:@"工具层数" items:@[@"无", @"1", @"2", @"3"] fallback:1];
        }
    }
    if (section == 2) {
        if (row == 0) return [self sliderCell:@"arcTriggerSize" minimum:16 maximum:80 fallback:36];
        if (row == 1) return [self sliderCell:@"arcEdgeMargin" minimum:0 maximum:40 fallback:9];
        if (row == 2) return [self sliderCell:@"arcSensitivity" minimum:.5 maximum:2 fallback:1];
        if (row == 3) return [self segmentCell:@"arcTriggerShape" title:@"触发区形状" items:@[@"扇形", @"圆角矩形"] fallback:0];
        return [self switchCell:@"arcUseSystemGesture" title:@"优先使用系统手势视图" fallback:NO];
    }
    if (section == 4) {
        if (row == 0) return [self sliderCell:@"arcFirstRow" minimum:4 maximum:7 fallback:6];
        if (row == 1) return [self sliderCell:@"arcIconSize" minimum:20 maximum:40 fallback:28];
        return [self sliderCell:@"arcIconSpacing" minimum:0 maximum:12 fallback:0];
    }
    if (row == 0) return [self switchCell:@"arcHideDuringCapture" title:@"录屏 / 镜像时收起（截图仅事后）" fallback:YES];
    return [self linkCell:@"arcExcludedApps" title:@"排除前台应用"];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *key = nil, *title = nil;
    if (indexPath.section == 1 && indexPath.row == 0) { key = @"arcApplications"; title = @"应用与顺序"; }
    if (indexPath.section == 1 && indexPath.row == 2) { key = @"arcTools"; title = @"工具与顺序"; }
    if (indexPath.section == 3 && indexPath.row == 1) { key = @"arcExcludedApps"; title = @"排除前台应用"; }
    if (key) [self.navigationController pushViewController:[[GSArcSelectionController alloc] initWithKey:key title:title] animated:YES];
}
- (void)switchChanged:(GSArcKeySwitch *)control { GSAPWrite(control.preferenceKey, @(control.on)); }
- (void)segmentChanged:(GSArcKeySegment *)control {
    if (control.selectedSegmentIndex != UISegmentedControlNoSegment) GSAPWrite(control.preferenceKey, @(control.selectedSegmentIndex));
}
- (void)sliderChanged:(GSArcKeySlider *)slider {
    BOOL sensitivity = [slider.preferenceKey isEqualToString:@"arcSensitivity"];
    double step = sensitivity ? .05 : 1;
    double value = fmax(slider.minimumValue, fmin(slider.maximumValue, round(slider.value / step) * step));
    slider.value = value; slider.accessibilityValue = [self sliderCaption:slider.preferenceKey value:value];
    UIView *ancestor = slider.superview;
    while (ancestor && ![ancestor isKindOfClass:GSArcControlCell.class]) ancestor = ancestor.superview;
    if ([ancestor isKindOfClass:GSArcControlCell.class]) ((GSArcControlCell *)ancestor).caption.text = slider.accessibilityValue;
    /* VoiceOver adjustments are not accompanied by a touch-up. */
    if (!slider.tracking) [self sliderFinished:slider];
}
- (void)sliderFinished:(GSArcKeySlider *)slider {
    BOOL sensitivity = [slider.preferenceKey isEqualToString:@"arcSensitivity"];
    double value = sensitivity ? round(slider.value * 20.0) / 20.0 : round(slider.value);
    NSNumber *current = GSAPRead(slider.preferenceKey, nil);
    if ([current isKindOfClass:NSNumber.class] && current.doubleValue == value) return;
    GSAPWrite(slider.preferenceKey, sensitivity ? @(value) : @((NSInteger)llround(value)));
}
@end
