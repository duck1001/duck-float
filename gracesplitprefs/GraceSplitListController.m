#import "GraceSplitListController.h"
#include <CoreFoundation/CoreFoundation.h>
#include <notify.h>
#import "GSArcPrefsController.h"
#import "GSFeaturePrefsController.h"

@implementation GraceSplitListController

- (NSString *)plistName {
    return @"GraceSplit";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = @"FloatDock";
    [self reloadSpecifiers];
}

// UIKit screens are not PSViewControllers. Never pass one to controllerForSpecifier:.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    NSString *page = [spec propertyForKey:@"duckPage"];
    if (!page) { [super tableView:tableView didSelectRowAtIndexPath:indexPath]; return; }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.presentedViewController || !self.view.window) return;
    NSDictionary *pages = @{
        @"GSFloatPrefsController": [GSFloatPrefsController class],
        @"GSOpenPrefsController": [GSOpenPrefsController class],
        @"GSGesturePrefsController": [GSGesturePrefsController class],
        @"GSSchedulePrefsController": [GSSchedulePrefsController class],
        @"GSArcPrefsController": [GSArcPrefsController class],
        @"GSShadowPrefsController": [GSShadowPrefsController class],
        @"GSKeyboardPrefsController": [GSKeyboardPrefsController class],
        @"GSNotificationPrefsController": [GSNotificationPrefsController class],
    };
    Class cls = pages[page];
    if (!cls) return;
    UIViewController *child = [[cls alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:child];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    child.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"返回" style:UIBarButtonItemStylePlain target:self action:@selector(duckDismiss:)];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)duckDismiss:(id)sender {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)resetAll:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重置所有设置"
                                                                   message:@"所有设置将恢复默认值，包括圆盘应用与顺序、键盘覆盖、阴影和横竖屏共享窗口布局。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"重置" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        CFArrayRef keys = CFPreferencesCopyKeyList(CFSTR("com.duck.splitview"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        if (keys) {
            NSMutableArray *remove = [NSMutableArray array];
            for (id key in (__bridge NSArray *)keys) {
                if ([key isKindOfClass:[NSString class]] && ![key hasPrefix:@"_"]) {
                    [remove addObject:key];
                }
            }
            CFRelease(keys);
            if (remove.count) {
                CFPreferencesSetMultiple(NULL, (__bridge CFArrayRef)remove, CFSTR("com.duck.splitview"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            }
        }
        CFPreferencesSynchronize(CFSTR("com.duck.splitview"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        notify_post("com.duck.splitview.layoutreset");
        notify_post("com.duck.splitview.settingschanged");
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
