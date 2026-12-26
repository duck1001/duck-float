#import "GraceSplitListController.h"
#include <CoreFoundation/CoreFoundation.h>
#include <notify.h>
#import "GSArcPrefsController.h"
#import "GSFeaturePrefsController.h"
#import "GSDuckGuideController.h"

@implementation GraceSplitListController

- (NSString *)plistName {
    return @"GraceSplit";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.title = @"Duck 浮窗";
    [self reloadSpecifiers];
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specifiers = [[self loadSpecifiersFromPlistName:[self plistName] target:self] mutableCopy];
        [self applyIconsToSpecifiers:specifiers];
        _specifiers = specifiers;
        [self gs_applyDependencies];
    }
    return _specifiers;
}

// UIKit screens are not PSViewControllers. Never pass one to controllerForSpecifier:.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    NSString *page = [spec propertyForKey:@"duckPage"];
    if (!page) { [super tableView:tableView didSelectRowAtIndexPath:indexPath]; return; }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.presentedViewController || !self.view.window) return;
    NSDictionary *pages = @{
        @"GSArcPrefsController": [GSArcPrefsController class],
        @"GSShadowPrefsController": [GSShadowPrefsController class],
        @"GSKeyboardPrefsController": [GSKeyboardPrefsController class],
        @"GSNotificationPrefsController": [GSNotificationPrefsController class],
        @"GSDuckGuideController": [GSDuckGuideController class],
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

- (BOOL)gs_switchOn:(NSString *)key {
    for (PSSpecifier *specifier in _specifiers) {
        if ([[specifier propertyForKey:@"key"] isEqualToString:key]) {
            id value = [self readPreferenceValue:specifier];
            if (!value) {
                value = [specifier propertyForKey:@"default"];
            }
            return [value boolValue];
        }
    }
    return YES;
}

- (NSArray *)gs_applyDependencies {
    BOOL enabled = [self gs_switchOn:@"enabled"];
    BOOL classic = [self gs_switchOn:@"duckClassic"];
    BOOL center = [self gs_switchOn:@"duckCenter"];
    NSMutableArray *changed = [NSMutableArray array];
    for (PSSpecifier *specifier in _specifiers) {
        NSString *key = [specifier propertyForKey:@"key"];
        if (!key.length || [key isEqualToString:@"enabled"] || ![specifier propertyForKey:@"defaults"]) {
            continue;
        }
        NSString *parent = [specifier propertyForKey:@"gsParent"];
        BOOL on = enabled && (!parent || [self gs_switchOn:parent]);
        if (classic && [[specifier propertyForKey:@"duckGesture"] boolValue]) on = NO;
        if (center && [[specifier propertyForKey:@"duckNeedsFree"] boolValue]) on = NO;
        id current = [specifier propertyForKey:PSEnabledKey];
        if (!current || [current boolValue] != on) {
            [specifier setProperty:@(on) forKey:PSEnabledKey];
            [changed addObject:specifier];
        }
    }
    return changed;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    for (PSSpecifier *changed in [self gs_applyDependencies]) {
        [self reloadSpecifier:changed animated:YES];
    }
}

- (void)resetAll:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重置所有设置"
                                                                   message:@"所有设置将恢复默认值，包括圆盘应用与顺序、键盘覆盖、阴影和各 App 的窗口布局。"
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
        notify_post("com.duck.splitview.settingschanged");
        [self reloadSpecifiers];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
