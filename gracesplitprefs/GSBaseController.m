#import "GSBaseController.h"

@implementation GSBaseController

- (NSString *)plistName {
    return nil;
}

- (void)applyIconsToSpecifiers:(NSArray *)specifiers {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular];
    for (PSSpecifier *specifier in specifiers) {
        NSString *symbol = [specifier propertyForKey:@"sfSymbol"];
        if (!symbol) {
            continue;
        }
        UIColor *tint = [specifier propertyForKey:@"sfTintColor"];
        if (!tint) {
            tint = [UIColor systemBlueColor];
        }
        UIImage *image = [[UIImage systemImageNamed:symbol withConfiguration:configuration] imageWithTintColor:tint renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (!image) {
            continue;
        }
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.opaque = NO;
        CGSize size = CGSizeMake(29, 29);
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *icon = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGSize imageSize = image.size;
            CGFloat scale = MIN(size.width / imageSize.width, size.height / imageSize.height);
            if (scale > 1) {
                scale = 1;
            }
            CGRect rect = CGRectMake((size.width - imageSize.width * scale) * 0.5,
                                     (size.height - imageSize.height * scale) * 0.5,
                                     imageSize.width * scale,
                                     imageSize.height * scale);
            [image drawInRect:rect];
        }];
        [specifier setProperty:icon forKey:PSIconImageKey];
    }
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:[self plistName] target:self];
        [self applyIconsToSpecifiers:_specifiers];
    }
    return _specifiers;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *specifier = [self specifierAtIndexPath:indexPath];
    if (![specifier propertyForKey:@"subtitle"]) {
        return [super tableView:tableView heightForRowAtIndexPath:indexPath];
    }
    return UITableViewAutomaticDimension;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *specifier = [self specifierAtIndexPath:indexPath];
    UIColor *color = nil;
    if ([[specifier propertyForKey:@"isDestructive"] boolValue]) {
        color = [UIColor systemRedColor];
    } else {
        color = [specifier propertyForKey:@"titleColor"];
        if (!color) {
            return cell;
        }
    }
    cell.textLabel.textColor = color;
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *specifier = [self specifierAtIndexPath:indexPath];
    return [specifier propertyForKey:@"subtitle"] ? 72 : 44;
}

@end
