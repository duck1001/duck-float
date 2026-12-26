#import <UIKit/UIKit.h>

@interface GSArcPrefsController : UITableViewController
- (instancetype)initWithSpecifier:(id)specifier;
@property (nonatomic, strong) id specifier;
@end
