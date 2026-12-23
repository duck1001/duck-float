#import <UIKit/UIKit.h>

@interface GSShadowPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

@interface GSKeyboardPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

@interface GSNotificationPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end
