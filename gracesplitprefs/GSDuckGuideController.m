#import "GSDuckGuideController.h"

// A chapter starts with [title, symbol], followed by [question, answer] pairs.
typedef NSArray<NSString *> *GSDuckEntry;
typedef NSArray<GSDuckEntry> *GSDuckChapter;

static NSArray<GSDuckChapter> *GSDuckHandbook(void) {
    return @[
        @[
            @[@"第一次打开浮窗", @"sparkles"],
            @[@"先用一个熟悉的 App 试试", @"解锁后，到「设置 → Duck 浮窗」确认「启用」和「长按菜单」已打开。回到桌面，长按一个 App 图标，选「浮窗打开」。本版只使用自由浮窗，不提供上下分屏。"],
            @[@"用一分钟练习移动和缩放", @"① 按住浮窗顶部，直接拖到屏幕中间再松手。\n② 从右下角往中心拖，窗口会等比缩小；往外拖则放大。四角没有可见角标。\n③ 轻点左上角收纳，再点侧边小窗里的画面切回来。以上按默认的新手势设置操作。"],
            @[@"先分清主窗、小窗和卡片", @"主窗是正在操作的浮窗；小窗是收在屏幕侧边的预览；卡片在系统多任务界面里。三处的三点菜单用途不同。想稍后再用，先收纳，不要点关闭。"]
        ],
        @[
            @[@"从哪里打开？", @"rectangle.stack"],
            @[@"桌面 · 长按菜单", @"长按桌面上的 App 图标，在快捷菜单中选「浮窗打开」。若图标已进入抖动编辑状态，先退出编辑，再长按到菜单出现。"],
            @[@"多任务 · 下拉浮窗", @"打开多任务界面，找到目标 App 的单张卡片。按住卡片向正下方拉出一段明显距离再松手，尽量别横移。轻轻挪一点可能不够；向上划是系统的另一种操作。"],
            @[@"多任务 · 卡片菜单", @"打开「卡片菜单」后，可点后台卡片顶部的「···」，选「开浮窗」或「收起」。不想用下拉手势，可以只留这个入口。它不受「主窗顶部三点菜单」控制。"],
            @[@"正在使用 App · 上滑悬停", @"从屏幕底边上滑进入多任务手势，向上移动超过约三分之一屏高，手指停稳片刻，看到「松手变浮窗」再抬手。若平常切换 App 容易误触，可单独关闭「上滑悬停」。"],
            @[@"另外两个入口", @"想直接找常用 App，可先在「Arc 圆盘启动器」选好应用，再从屏幕底角滑出。收到新通知时，也可以从横幅底部中央向下长拉。两种入口分别设置。"]
        ],
        @[
            @[@"新手势与传统菜单", @"hand.tap"],
            @[@"模式怎么切换？", @"「主窗顶部三点菜单」默认关闭，使用新手势和可选的窗口调度。打开它即切回传统操作，停用主窗新手势与自动调度。要重新用四角缩放或自动切窗，先关掉这个菜单开关。"],
            @[@"拖顶部移动，拖四角缩放", @"移动时，从主窗顶部避开两角的位置起拖。缩放时，按住任一角向外或向内拖，整个画面以中心为基准等比变化，不单独拉宽或拉高。也可以拖动底条缩放。轻点和拖动不同，想拖就按下后直接移动。"],
            @[@"轻点上角收纳", @"打开后，轻点左上角或右上角，都收到「侧边位置」选定的那一侧，不按你点的是哪一角决定。若只想用四角缩放，可关闭这项轻点动作。"],
            @[@"轻点中间关闭", @"轻点主窗顶部中央或底部中央即可关闭。这里的“中间”指上下两条边的中段，不是 App 画面正中心。若常在底条缩放时误关，建议先关掉这项。"],
            @[@"拖到底边全屏", @"横竖屏都从主窗顶部起拖，向下移动，等浮窗的底边贴到屏幕底部再松手。判断的是窗口底边，不是手指的位置。左右边缘收纳优先，想全屏请沿屏幕中间往下拖。拖底条是缩放。"],
            @[@"传统模式 · 用按钮代替轻点", @"点主窗顶部的「···」显示操作：红色叉号关闭，黄色减号收起，绿色取景框转全屏。拖顶部仍可移动。即使主窗不显示三点，后台卡片和侧边小窗仍各有自己的菜单。"]
        ],
        @[
            @[@"大小、位置与窗口调度", @"rectangle.on.rectangle"],
            @[@"每次新建都是大号吗？", @"新建按大号 55% 的缩放比例起步。实际大小受屏幕可用空间和方向限制，不是固定占屏幕面积的 55%。手动缩放只保留到这次浮窗关闭；收纳不是关闭。"],
            @[@"默认居中与记忆窗口位置", @"「默认居中」默认开启，只决定新窗的起点，不会锁住窗口。想让某个 App 总在顺手的位置打开，先关「默认居中」，再开「记忆窗口位置」，拖到目标位置后松手。横屏和竖屏按 App 分别记录，记位置不记大小。"],
            @[@"窗口调度 · 两个 App 轮流用", @"保持主窗三点菜单关闭，开启「窗口调度」。例如，先开备忘录，再开日历，备忘录会收为侧边小窗。点备忘录的预览画面把它切回主窗，日历让到侧边。关掉调度后，开第二个浮窗不再自动收起前一个。"],
            @[@"侧边位置与预览数量", @"侧边可选左侧或右侧，横竖屏共用同一侧。预览数量可选 2、4、6、8，默认 4 个。它决定一屏预览多少个，不是窗口总数上限。还有更多时，在预览列表里上下滚动。"],
            @[@"只看到一条细边？", @"轻点侧边收纳条展开，或从 Arc 选择「浮窗收纳架」。点小窗内容切换；点小窗顶部的「···」则展开关闭、全屏按钮。要找某个 App，先滚动列表，不必重新打开。"]
        ],
        @[
            @[@"收纳、关闭与后台", @"minus.rectangle"],
            @[@"暂时让开 · 收纳", @"拖主窗顶部靠近左右边缘，出现收纳提示后松手；也可以用上角轻点、传统菜单里的减号，或 Arc 的最小化工具。收纳把浮窗留在侧边，方便稍后切回。"],
            @[@"向上甩出关闭", @"开启「甩出关闭」后，拖住浮窗顶部向上甩出屏幕可关闭窗口。只想把窗口挪高时，慢慢拖到合适位置就松手，别继续往屏幕外推。这个开关和「轻点中间关闭」是分开的。"],
            @[@"关闭时保留后台", @"默认开启，只关闭浮窗，不主动要求 App 退出。关闭此开关后，关窗时会向系统请求退出 App，是否真正退出由系统决定。未保存内容可能丢失，请先保存。保留后台也不能保证 App 一直运行或不被系统回收。"],
            @[@"调暗后台", @"打开后，未运行的 App 画面会变暗，启动后恢复。这是画面状态提示，不是省电开关，也不控制窗口外圈的阴影。若只想让未选中的窗口阴影变浅，请改「非活动透明度倍率」。"]
        ],
        @[
            @[@"Arc 圆盘 · 选应用和工具", @"circle.grid.3x3"],
            @[@"先把常用 App 放进去", @"进「Arc 圆盘启动器」，打开「启用 Arc 圆盘」。进入「选择应用与顺序」，搜索应用名或标识符，点加号添加。按住已选项右侧的拖动柄调整顺序；点已选项或减号移除。改动即时保存。默认不会替你选择 App。"],
            @[@"从底角滑出，松手打开", @"从启用的屏幕底角斜向屏幕内拖，不要抬手。左右改变方向选扇区，向外多拖一点选更外层，看到想要的 App 再松手，以自由浮窗打开。要取消，退回圆心或移出圆盘再松手。"],
            @[@"圈层、顺序与翻页", @"工具在内，App 在外；按从内到外、从底边到竖边的顺序排列，左右镜像。App 可设 1–4 层，默认 2 层；工具可设 1–3 层，默认 1 层。选「无」会隐藏该类内容。应用太多时，在最外层翻页箭头停约 0.7 秒，再移到目标图标松手，不要在箭头上松手。"],
            @[@"选择工具与顺序", @"像排应用一样添加、排序工具。「恢复最近浮窗」找最近使用的现有窗口；「浮窗收纳架」查看已收起的小窗。要操作眼前的窗口，可添加「最小化当前浮窗」和「当前浮窗全屏」。"],
            @[@"隐藏全部与恢复全部", @"「隐藏全部浮窗」把当前显示的浮窗一起收起。「恢复全部浮窗」只针对这次成组隐藏后仍在收纳中的窗口，不会把此前单独收起的窗口或已经关闭的 App 全部重开。"]
        ],
        @[
            @[@"Arc 圆盘 · 触发与避让", @"slider.horizontal.3"],
            @[@"选哪一侧？划不出来怎么调？", @"「触发侧边」默认双侧，也可只留左侧或右侧。它决定从哪个底角划出，和小窗的「侧边位置」无关。先确认总开关与 Arc 都已启用、设备已解锁，再试着扩大触发区。旋转屏幕或修改偏好会取消正在进行的手势。"],
            @[@"半径、边距和灵敏度", @"触发区半径 16–80 点，默认 36 点，越大越容易按中。底角边距 0–40 点，默认 9 点，从安全区内缘算起。灵敏度 0.5–2 倍，默认 1 倍，越高所需拖动越短。容易误触时，先减小半径或降低灵敏度。"],
            @[@"优先使用系统手势视图", @"默认开启，只有从热区向内划过一定距离才识别，系统手势可能抢先。若一直划不出，可尝试关闭。关闭或系统视图不可用时，会改用独立热区，从按下就接收触摸，不能把点击还给下面的 App。若挡住按钮，请缩小热区、改边距或换一侧。"],
            @[@"排除前台应用", @"把游戏等容易冲突的 App 加进排除列表。它在前台时暂停 Arc，并不是禁止它作为浮窗打开。若列表非空且无法识别当前前台 App，圆盘也会暂停。排查时可以先移除排除项。"],
            @[@"录屏、镜像与截图", @"「录屏 / 镜像时收起」根据系统状态收起圆盘和热区。通知可能延迟，录制开头仍可能拍到圆盘。截图通知在事后才到，不能阻止截图或抹掉已截到的内容。涉及隐私时，请先手动收好圆盘和浮窗。"]
        ],
        @[
            @[@"浮窗阴影与范围", @"square.on.square"],
            @[@"先看预览，再调颜色和深浅", @"打开「启用阴影」，拖动滑块查看示意预览，它不会创建真实浮窗。颜色填六位 HEX 色值，例如黑色 #000000，或偏蓝的 #24354A。「透明度」从 0 到 1，0 不可见，数值越高越浓，默认 0.35。"],
            @[@"模糊和扩散有什么区别？", @"模糊半径控制边缘软硬，范围 0–40 点，默认 14。扩散控制阴影轮廓的大小，范围 −8 到 24 点，默认 0；负值往里收，正值往外扩。想让边缘柔和又不占太大范围，先加一点模糊，再略减扩散。"],
            @[@"偏移决定光从哪里来", @"水平和垂直偏移都可在 −30 到 30 点间调整。水平正值向右，垂直正值向下，负值相反。默认水平 0、垂直 6，像从上方打光。想让阴影环绕四周，两项都设为 0。"],
            @[@"不同状态分别调整", @"非活动透明度倍率为 0–1，默认 1。例如普通透明度 0.4、倍率 0.5，非活动窗口的阴影就按 0.2 显示。「收纳缩略窗阴影」只管侧边小窗，阴影范围随小窗缩小；总阴影关闭时也不显示。"],
            @[@"深色模式独立配置", @"开启后可单独设置深色阴影颜色和透明度；关闭时沿用普通配置。两种外观共用模糊、扩散和偏移。若只是阴影调乱了，用页底「恢复全部阴影默认值」，不必重置整个 Duck。"]
        ],
        @[
            @[@"App 内／外键盘", @"keyboard"],
            @[@"内部和外部指的是什么？", @"指屏幕键盘显示在哪里，不是蓝牙或实体键盘。「内部」默认随 App 显示在浮窗内，建议先用它。「外部」尝试把键盘放到浮窗外、屏幕底部，适合小窗打字。先点浮窗内的输入框，让目标 App 获得输入焦点。"],
            @[@"只想让聊天 App 用外部键盘", @"在「App 内／外键盘」把全局位置保留为「内部」。进入「按 App 覆盖…」，搜索名称或 Bundle ID（应用标识符），点目标 App 选「外部」。单独设置优先于全局；选「继承全局」会删除这条覆盖，之后跟随全局变化。"],
            @[@"启用键盘避让", @"默认开启。外部键盘显示后，如有足够空间，浮窗会尝试临时上移或缩小，让出键盘区域。这不改写记忆位置，也不等于开启外部键盘。空间太小、正在缩放或甩动时，避让可能不执行。"],
            @[@"选了外部，键盘还在里面？", @"先查该 App 有没有单独设为「内部」。切换应用、转屏后可收起键盘，再点输入框。外置依赖系统版本、App、输入法和焦点状态，条件不满足会尝试回退内部。若输入异常，先为此 App 指定「内部」；并非每种输入法都支持外置。"]
        ],
        @[
            @[@"通知横幅下拉", @"bell.badge"],
            @[@"长拉不是长按", @"在「通知横幅下拉」将「长拉动作」设为「自由浮窗」（默认）。解锁后等一条新的横幅通知，从未展开横幅底部中央约 24 点高的窄条起手，避开按钮。用一根手指直接向下拉，约一秒内达到设定距离并抬手，不要先按住等预览。"],
            @[@"触发距离怎么选？", @"可设 36–180 点，默认 72 点。看的是抬手时相对起点的向下距离，不是拖过的总路程。拉到一半又退回、横向偏得太多或停留太久，可能交回系统。容易误开就调大，经常拉不够就调小。"],
            @[@"想保留系统快捷回复", @"普通区域的轻点、长按和操作按钮仍按系统方式处理。从底部中央短拉时，原生展开或快捷回复动画可能稍晚。若更常用系统下拉，选「系统默认」。锁屏、通知中心列表、已展开的预览或目标不可用时，不走浮窗长拉。"],
            @[@"为什么没进原会话？", @"只有通知默认动作提供可用链接时，才尝试跳转到对应页面，否则只是打开或恢复 App。长拉不等同于点原通知，不会替你自动标为已读或清除原通知。若只打开首页、失败或超时，请用系统方式点原通知。"]
        ],
        @[
            @[@"常见问题与重置", @"questionmark.circle"],
            @[@"选项变灰，或手势突然失效？", @"先检查首页「启用」。四角缩放、轻点和自动调度都要求关闭「主窗顶部三点菜单」，再检查对应动作的开关。若位置没有记住，先关「默认居中」。收纳后再切回不是新建，要检查初始大小和位置，请关闭浮窗后重开。"],
            @[@"两个 App 没有自动切换？", @"确认「窗口调度」开启，并用两个不同 App 测试。切换时点小窗的画面，不是小窗上方的三点。若向下拖却收到了侧边，请把窗口移到屏幕中间，再从顶部垂直下拖到窗口底边贴底。"],
            @[@"应用列表里找不到 App？", @"先清空搜索，核对应用名和标识符。Arc 选择页可点右上角刷新。若系统未提供应用列表，Arc 已选项目仍可排序或移除，键盘页可把已有覆盖改回「继承全局」。部分 App 或系统版本可能不支持所有入口。"],
            @[@"先局部恢复，再考虑全部重置", @"只有某个 App 输入异常，先改回「继承全局」或「内部」；只有阴影需要还原，就在阴影页恢复默认值。全局重置前，建议先记下自己排好的应用、工具顺序和特殊设置。"],
            @[@"重置所有设置", @"回到 Duck 浮窗设置首页底部，点「重置所有设置」。选「取消」可保留现状；确认「重置」会恢复 Duck 的默认设置，包括入口、手势、调度、圆盘列表与顺序、通知、阴影、键盘覆盖及各 App 的记忆位置。此操作不能用来找回已关闭窗口中的内容。"]
        ]
    ];
}

@interface GSDuckGuideController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<GSDuckChapter> *chapters;
@property (nonatomic, copy) NSArray<GSDuckChapter> *visibleChapters;
@property (nonatomic, copy) NSArray<NSString *> *terms;
@property (nonatomic, strong) NSMutableSet<NSString *> *expanded;
@property (nonatomic, strong) NSMutableSet<NSString *> *searchExpanded;
@end

@implementation GSDuckGuideController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"使用说明";
    self.chapters = GSDuckHandbook();
    self.visibleChapters = self.chapters;
    self.terms = @[];
    self.expanded = [NSMutableSet setWithObject:self.chapters[0][0][0]];
    self.searchExpanded = [NSMutableSet set];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 90;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"DuckEntry"];

    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation = NO;
    search.hidesNavigationBarDuringPresentation = NO;
    search.searchBar.placeholder = @"搜索手势、圆盘、键盘…";
    search.searchResultsUpdater = self;
    self.definesPresentationContext = YES;
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    [self updateToggle];
}

- (NSMutableSet<NSString *> *)openTitles {
    return self.terms.count ? self.searchExpanded : self.expanded;
}

- (void)updateToggle {
    BOOL allOpen = self.openTitles.count == self.visibleChapters.count;
    UIBarButtonItem *button = [[UIBarButtonItem alloc] initWithTitle:allOpen ? @"全部收起" : @"全部展开"
                                                              style:UIBarButtonItemStylePlain
                                                             target:self action:@selector(toggleAll:)];
    button.enabled = self.visibleChapters.count > 0;
    self.navigationItem.rightBarButtonItem = button;
}

- (void)toggleAll:(UIBarButtonItem *)sender {
    NSMutableSet<NSString *> *titles = self.openTitles;
    if (titles.count == self.visibleChapters.count) {
        [titles removeAllObjects];
    } else {
        for (GSDuckChapter chapter in self.visibleChapters) [titles addObject:chapter[0][0]];
    }
    [self.tableView reloadData];
    [self updateToggle];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text ?: @"";
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in [query componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (word.length) [words addObject:word];
    }
    if ([self.terms isEqualToArray:words]) return;
    self.terms = words;
    [self.searchExpanded removeAllObjects];
    if (!words.count) {
        self.visibleChapters = self.chapters;
    } else {
        NSMutableArray<GSDuckChapter> *results = [NSMutableArray array];
        for (GSDuckChapter chapter in self.chapters) {
            NSString *title = chapter[0][0];
            NSMutableArray<GSDuckEntry> *hits = [NSMutableArray arrayWithObject:chapter[0]];
            for (NSUInteger i = 1; i < chapter.count; i++) {
                GSDuckEntry entry = chapter[i];
                BOOL matched = YES;
                for (NSString *word in words) {
                    if (![title localizedCaseInsensitiveContainsString:word] &&
                        ![entry[0] localizedCaseInsensitiveContainsString:word] &&
                        ![entry[1] localizedCaseInsensitiveContainsString:word]) {
                        matched = NO;
                        break;
                    }
                }
                if (matched) [hits addObject:entry];
            }
            if (hits.count > 1) {
                [results addObject:[hits copy]];
                [self.searchExpanded addObject:title];
            }
        }
        self.visibleChapters = results;
    }
    [self.tableView reloadData];
    [self updateToggle];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:NO];
}

- (NSAttributedString *)highlightedText:(NSString *)text {
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text];
    for (NSString *term in self.terms) {
        NSUInteger start = 0;
        while (start < text.length) {
            NSRange match = [text rangeOfString:term options:NSCaseInsensitiveSearch
                                         range:NSMakeRange(start, text.length - start) locale:NSLocale.currentLocale];
            if (match.location == NSNotFound || !match.length) break;
            [result addAttribute:NSBackgroundColorAttributeName value:[UIColor.systemYellowColor colorWithAlphaComponent:0.32] range:match];
            start = NSMaxRange(match);
        }
    }
    return result;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.visibleChapters.count ?: 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section != 0) return nil;
    if (!self.visibleChapters.count) return @"没有匹配的内容。试试更短的词，如“上角”或“键盘”，或清空搜索。";
    if (!self.terms.count) return @"轻点章节展开或收起。也可以用空格分开多个关键词。";
    NSUInteger count = 0;
    for (GSDuckChapter chapter in self.visibleChapters) count += chapter.count - 1;
    return [NSString stringWithFormat:@"找到 %lu 条说明，分布在 %lu 个章节", (unsigned long)count, (unsigned long)self.visibleChapters.count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.visibleChapters.count) return 0;
    GSDuckChapter chapter = self.visibleChapters[section];
    return [self.openTitles containsObject:chapter[0][0]] ? chapter.count : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DuckEntry" forIndexPath:indexPath];
    GSDuckEntry entry = self.visibleChapters[indexPath.section][indexPath.row];
    BOOL heading = indexPath.row == 0;
    UIListContentConfiguration *content = heading ? [UIListContentConfiguration cellConfiguration] : [UIListContentConfiguration subtitleCellConfiguration];
    content.textProperties.numberOfLines = 0;
    content.textProperties.font = [UIFont preferredFontForTextStyle:heading ? UIFontTextStyleHeadline : UIFontTextStyleSubheadline];
    content.textProperties.adjustsFontForContentSizeCategory = YES;
    content.attributedText = [self highlightedText:entry[0]];
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(15, 16, 15, 16);
    cell.selectionStyle = heading ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessoryView = nil;
    cell.accessibilityValue = nil;
    cell.accessibilityHint = nil;
    cell.accessibilityTraits = heading ? (UIAccessibilityTraitButton | UIAccessibilityTraitHeader) : UIAccessibilityTraitStaticText;
    if (heading) {
        BOOL open = [self.openTitles containsObject:entry[0]];
        content.image = [UIImage systemImageNamed:entry[1]];
        content.imageProperties.tintColor = UIColor.systemBlueColor;
        UIImageView *arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:open ? @"chevron.down" : @"chevron.forward"]];
        arrow.tintColor = open ? UIColor.systemBlueColor : UIColor.tertiaryLabelColor;
        cell.accessoryView = arrow;
        cell.accessibilityValue = open ? @"已展开" : @"已收起";
        cell.accessibilityHint = open ? @"轻点两下收起本节" : @"轻点两下展开本节";
    } else {
        content.textProperties.color = UIColor.systemBlueColor;
        content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = YES;
        content.secondaryTextProperties.numberOfLines = 0;
        content.secondaryTextProperties.color = UIColor.labelColor;
        content.textToSecondaryTextVerticalPadding = 7;
        content.secondaryAttributedText = [self highlightedText:entry[1]];
    }
    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (indexPath.row || !self.visibleChapters.count) return;
    NSString *title = self.visibleChapters[indexPath.section][0][0];
    NSMutableSet<NSString *> *titles = self.openTitles;
    if ([titles containsObject:title]) [titles removeObject:title];
    else [titles addObject:title];
    [tableView reloadSections:[NSIndexSet indexSetWithIndex:indexPath.section]
             withRowAnimation:UIAccessibilityIsReduceMotionEnabled() ? UITableViewRowAnimationNone : UITableViewRowAnimationFade];
    [self updateToggle];
}

@end
