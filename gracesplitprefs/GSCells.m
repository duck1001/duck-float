#import "GSCells.h"
#import <math.h>

@implementation GSSwitchCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.detailTextLabel.numberOfLines = 0;
        self.detailTextLabel.font = [UIFont systemFontOfSize:13];
        self.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.detailTextLabel.text = [specifier propertyForKey:@"subtitle"];
}

@end

@implementation GSLinkListCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.detailTextLabel.numberOfLines = 0;
        self.detailTextLabel.font = [UIFont systemFontOfSize:13];
        self.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        _valueLabel = [UILabel new];
        _valueLabel.font = [UIFont systemFontOfSize:17];
        _valueLabel.textColor = [UIColor secondaryLabelColor];
        UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold];
        _chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:configuration]];
        _chevron.tintColor = [UIColor tertiaryLabelColor];
        _accessory = [UIView new];
        [_accessory addSubview:_valueLabel];
        [_accessory addSubview:_chevron];
    }
    return self;
}

- (void)gs_apply {
    PSSpecifier *specifier = self.specifier;
    self.detailTextLabel.text = [specifier propertyForKey:@"subtitle"];
    id value = [specifier performGetter];
    id title = value ? [specifier titleDictionary][value] : nil;
    if (![title isKindOfClass:[NSString class]]) {
        title = @"";
    }
    _valueLabel.text = title;
    [_valueLabel sizeToFit];
    CGSize labelSize = _valueLabel.bounds.size;
    CGSize chevronSize = _chevron.bounds.size;
    CGFloat height = MAX(labelSize.height, chevronSize.height);
    _accessory.frame = CGRectMake(0, 0, labelSize.width + 8 + chevronSize.width, height);
    _valueLabel.frame = CGRectMake(0, (height - labelSize.height) * 0.5, labelSize.width, labelSize.height);
    _chevron.frame = CGRectMake(labelSize.width + 8, (height - chevronSize.height) * 0.5, chevronSize.width, chevronSize.height);
    self.accessoryView = _accessory;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    [self gs_apply];
}

- (void)setValue:(id)value {
    [super setValue:value];
    [self gs_apply];
}

@end

@implementation GSSegmentCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier specifier:(PSSpecifier *)specifier {
    self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier specifier:specifier];
    if (self) {
        self.detailTextLabel.numberOfLines = 0;
        self.detailTextLabel.font = [UIFont systemFontOfSize:13];
        self.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _seg = [UISegmentedControl new];
        [_seg addTarget:self action:@selector(gs_changed) forControlEvents:UIControlEventValueChanged];
    }
    return self;
}

- (void)gs_apply {
    PSSpecifier *specifier = self.specifier;
    self.detailTextLabel.text = [specifier propertyForKey:@"subtitle"];
    NSArray *titles = [specifier propertyForKey:@"validTitles"];
    NSArray *values = [specifier propertyForKey:@"validValues"];
    if ((NSUInteger)_seg.numberOfSegments != titles.count) {
        [_seg removeAllSegments];
        [titles enumerateObjectsUsingBlock:^(id title, NSUInteger index, BOOL *stop) {
            [self->_seg insertSegmentWithTitle:title atIndex:index animated:NO];
        }];
        [_seg sizeToFit];
    }
    id value = [specifier performGetter];
    if (!value) {
        value = [specifier propertyForKey:@"default"];
    }
    NSInteger selected = -1;
    for (NSUInteger i = 0; i < values.count; i++) {
        if ([value isKindOfClass:[NSNumber class]] && fabs([values[i] doubleValue] - [value doubleValue]) < 1e-6) {
            selected = (NSInteger)i;
            break;
        }
    }
    _seg.selectedSegmentIndex = selected;
    id enabled = [specifier propertyForKey:PSEnabledKey];
    _seg.enabled = enabled ? [enabled boolValue] : YES;
    self.accessoryView = _seg;
}

- (void)gs_changed {
    PSSpecifier *specifier = self.specifier;
    NSArray *values = [specifier propertyForKey:@"validValues"];
    NSInteger index = _seg.selectedSegmentIndex;
    if (index >= 0 && index < (NSInteger)values.count) {
        [specifier performSetterWithValue:values[index]];
    }
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    [self gs_apply];
}

- (void)setCellEnabled:(BOOL)enabled {
    [super setCellEnabled:enabled];
    _seg.enabled = enabled;
}

@end
