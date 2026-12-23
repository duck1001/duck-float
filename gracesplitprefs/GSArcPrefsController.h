#import <UIKit/UIKit.h>

/* PSLinkCell: detail = GSArcPrefsController. No shared tweak symbols or
 * Preferences private superclass is required by this self-contained screen. */
@interface GSArcPrefsController : UITableViewController
- (instancetype)initWithSpecifier:(id)specifier;
@property (nonatomic, strong) id specifier;
@end
