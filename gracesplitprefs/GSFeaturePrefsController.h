#import <UIKit/UIKit.h>

@interface GSFunctionsPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
@end

@interface GSFloatPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

@interface GSOpenPrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

@interface GSGesturePrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

@interface GSSchedulePrefsController : UITableViewController
@property (nonatomic, strong) id specifier;
- (instancetype)initWithSpecifier:(id)specifier;
@end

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
