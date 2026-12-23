#import "GraceSplitListController.h"
#include <CoreFoundation/CoreFoundation.h>
#include <notify.h>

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
        NSMutableArray *specifiers = [NSMutableArray array];
        for (PSSpecifier *specifier in [self loadSpecifiersFromPlistName:[self plistName] target:self]) {
            if (![[specifier propertyForKey:@"key"] isEqualToString:@"log"]) {
                [specifiers addObject:specifier];
            }
        }

        UIWindow *window = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow || !window) {
                    window = candidate;
                }
            }
        }
        if (window) {
            UIEdgeInsets insets = window.safeAreaInsets;
            CGFloat largest = insets.right;
            if (largest <= insets.left) {
                largest = insets.left;
            }
            if (largest <= insets.top) {
                largest = insets.top;
            }
            if (largest != largest || (largest > 0 && largest <= 52)) {
                NSIndexSet *indexes = [specifiers indexesOfObjectsPassingTest:^BOOL(PSSpecifier *specifier, NSUInteger idx, BOOL *stop) {
                    return [[specifier propertyForKey:@"gsIslandOnly"] boolValue];
                }];
                [specifiers removeObjectsAtIndexes:indexes];
            }
        }

        PSSpecifier *lastGroup = nil;
        for (PSSpecifier *specifier in specifiers) {
            if (specifier.cellType == 0) {
                lastGroup = specifier;
            }
        }
        NSString *footer = @"Duck 浮窗\n版本：0.0.1\n基于 GraceSplit 源码修改，保留原作者署名。\n开发版：未编译、未实机验证。";
        [lastGroup setProperty:footer forKey:@"footerText"];
        [self applyIconsToSpecifiers:specifiers];
        _specifiers = specifiers;
        [self gs_applyDependencies];
    }
    return _specifiers;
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
    BOOL floatOnly = [self gs_switchOn:@"floatOnly"];
    NSMutableArray *changed = [NSMutableArray array];
    for (PSSpecifier *specifier in _specifiers) {
        NSString *key = [specifier propertyForKey:@"key"];
        if (!key.length || [key isEqualToString:@"enabled"] || ![specifier propertyForKey:@"defaults"]) {
            continue;
        }
        NSString *parent = [specifier propertyForKey:@"gsParent"];
        BOOL on = enabled && (!parent || [self gs_switchOn:parent]);
        if (floatOnly &&
            [@[@"bannerPair", @"bannerOnTop", @"breakOnClose", @"landscapeIsland",
               @"compactKeyboard", @"kbToolbar", @"kbSpaceMic", @"kbWxGlobe", @"kbDockHeight"] containsObject:key]) on = NO;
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
