// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSPrefPaneLayout.h"
#import <QuartzCore/QuartzCore.h>

@implementation TSSettingsLabel
- (void)setEnabled:(BOOL)enabled
{
    [super setEnabled:enabled];
    self.textColor = enabled ? (self.enabledTextColor ?: NSColor.labelColor) : NSColor.disabledControlTextColor;
}
- (void)setEnabledTextColor:(NSColor *)color
{
    _enabledTextColor = color;
    self.textColor = self.enabled ? color : NSColor.disabledControlTextColor;
}
@end

@interface TSSettingsIconView ()
@property (copy) NSString *symbolName;
@property (strong) NSColor *tileColor;
@end
@implementation TSSettingsIconView

- (instancetype)initWithSymbolName:(NSString *)symbolName color:(NSColor *)tileColor size:(CGFloat)size
{
    self = [super initWithFrame:NSMakeRect(0, 0, size, size)];
    if (self == nil) { return nil; }
    _symbolName = [symbolName copy];
    _tileColor = tileColor;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:size],
        [self.heightAnchor constraintEqualToConstant:size],
    ]];
    self.accessibilityElement = NO; // The adjacent label names this decorative icon.
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;
    CGFloat side = NSWidth(bounds);
    if (side <= 0) { return; }
    NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:side * 0.24 yRadius:side * 0.24];
    NSColor *top = [self.tileColor blendedColorWithFraction:0.18 ofColor:NSColor.whiteColor] ?: self.tileColor;
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:top endingColor:self.tileColor];
    if (gradient != nil) {
        [gradient drawInBezierPath:tile angle:90];
    } else {
        [self.tileColor setFill];
        [tile fill];
    }

    NSImage *symbol = [NSImage imageWithSystemSymbolName:self.symbolName accessibilityDescription:nil];
    if (symbol == nil) { return; } // Preserve the tile on an OS without this symbol.
    NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:side * 0.5 weight:NSFontWeightMedium];
    NSImageSymbolConfiguration *white = [NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor]];
    NSImage *configured = [symbol imageWithSymbolConfiguration:[size configurationByApplyingConfiguration:white]];
    if (configured == nil) { return; }
    NSSize natural = configured.size;
    if (natural.width <= 0 || natural.height <= 0) { return; }
    CGFloat maxSide = side * 0.66;
    CGFloat scale = MIN(1.0, MIN(maxSide / natural.width, maxSide / natural.height));
    NSSize drawn = NSMakeSize(natural.width * scale, natural.height * scale);
    NSRect target = NSMakeRect(NSMidX(bounds) - drawn.width / 2, NSMidY(bounds) - drawn.height / 2, drawn.width, drawn.height);
    [configured drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@end

// The original button/cell remains the persistence endpoint and retains its outlets.
// Only its visible presentation changes; programmatic updates also reach the switch.
// The title of the row comes from the catalog; the button's own title names the switch
// for accessibility.
@interface TSSettingsSwitchPresentation : NSView
@property (strong) NSButton *source;
@property (strong) NSSwitch *toggle;
- (instancetype)initWithButton:(NSButton *)button;
@end
@implementation TSSettingsSwitchPresentation
- (instancetype)initWithButton:(NSButton *)button
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) return nil;
    _source = button;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.identifier = [@"presentation." stringByAppendingString:button.identifier ?: @""];
    _toggle = [NSSwitch new]; _toggle.controlSize = NSControlSizeSmall; _toggle.translatesAutoresizingMaskIntoConstraints = NO;
    _toggle.target = self; _toggle.action = @selector(changed:);
    _toggle.identifier = [@"toggle." stringByAppendingString:button.identifier ?: @""];
    button.hidden = YES; button.accessibilityElement = NO;
    [self addSubview:button]; [self addSubview:_toggle];
    [self setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[[_toggle.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [_toggle.trailingAnchor constraintEqualToAnchor:self.trailingAnchor], [_toggle.topAnchor constraintEqualToAnchor:self.topAnchor], [_toggle.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]]];
    [button setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [button setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [NSLayoutConstraint activateConstraints:@[[button.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [button.widthAnchor constraintEqualToConstant:0], [button.topAnchor constraintEqualToAnchor:self.topAnchor], [button.heightAnchor constraintEqualToConstant:0]]];
    for (NSString *key in @[@"state", @"enabled", @"title"]) [button.cell addObserver:self forKeyPath:key options:0 context:NULL];
    [button addObserver:self forKeyPath:@"toolTip" options:0 context:NULL];
    [self synchronize];
    return self;
}
- (NSSize)intrinsicContentSize
{
    return self.toggle.intrinsicContentSize;
}
- (void)dealloc
{
    for (NSString *key in @[@"state", @"enabled", @"title"]) [self.source.cell removeObserver:self forKeyPath:key];
    [self.source removeObserver:self forKeyPath:@"toolTip"];
}
- (void)synchronize
{
    self.toggle.state = self.source.state; self.toggle.enabled = self.source.enabled;
    self.toggle.accessibilityLabel = self.source.title;
    self.toggle.toolTip = self.source.toolTip;
    [self invalidateIntrinsicContentSize];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context { [self synchronize]; }
- (void)changed:(NSSwitch *)sender
{
    if (!self.source.enabled) { [self synchronize]; return; }
    self.source.state = sender.state;
    [self.source sendAction:self.source.action to:self.source.target];
    [self synchronize];
}
@end

// Radio matrices remain the action/value endpoints. The visible choice is compact.
@interface TSSettingsChoicePresentation : NSView
@property (strong) NSMatrix *source;
@property (strong) NSPopUpButton *popup;
- (instancetype)initWithMatrix:(NSMatrix *)matrix;
@end
@implementation TSSettingsChoicePresentation
- (instancetype)initWithMatrix:(NSMatrix *)matrix
{
    self = [super initWithFrame:NSZeroRect]; if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.identifier = [@"presentation." stringByAppendingString:matrix.identifier ?: @""];
    _source = matrix; matrix.hidden = YES; matrix.accessibilityElement = NO;
    matrix.translatesAutoresizingMaskIntoConstraints = NO;
    [matrix removeConstraints:matrix.constraints];
    _popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _popup.translatesAutoresizingMaskIntoConstraints = NO;
    _popup.identifier = [@"choice." stringByAppendingString:matrix.identifier ?: @""];
    _popup.target = self; _popup.action = @selector(changed:); _popup.autoenablesItems = NO;
    for (NSCell *cell in matrix.cells) {
        [_popup addItemWithTitle:cell.title]; _popup.lastItem.tag = cell.tag;
        for (NSString *key in @[@"state", @"enabled", @"title"]) [cell addObserver:self forKeyPath:key options:0 context:NULL];
    }
    [matrix addObserver:self forKeyPath:@"enabled" options:0 context:NULL];
    [self addSubview:matrix]; [self addSubview:_popup];
    for (NSView *view in self.subviews) {
        [NSLayoutConstraint activateConstraints:@[[view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],[view.topAnchor constraintEqualToAnchor:self.topAnchor]]];
        if (view == _popup) [NSLayoutConstraint activateConstraints:@[[view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],[view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]]];
        else {
            [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
            [NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:0],[view.heightAnchor constraintEqualToConstant:0]]];
        }
    }
    [self setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self synchronize]; return self;
}
- (void)dealloc
{
    for (NSCell *cell in self.source.cells) for (NSString *key in @[@"state", @"enabled", @"title"]) [cell removeObserver:self forKeyPath:key];
    [self.source removeObserver:self forKeyPath:@"enabled"];
}
- (NSSize)intrinsicContentSize { return self.popup.intrinsicContentSize; }
- (void)synchronize
{
    NSArray<NSCell *> *cells = self.source.cells;
    for (NSUInteger i = 0; i < cells.count; i++) {
        NSMenuItem *item = [self.popup itemAtIndex:i]; item.title = cells[i].title; item.enabled = cells[i].enabled;
        if (cells[i].state == NSControlStateValueOn) [self.popup selectItemAtIndex:i];
    }
    self.popup.enabled = self.source.enabled;
    self.popup.toolTip = self.source.toolTip;
    [self invalidateIntrinsicContentSize];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context { [self synchronize]; }
- (void)changed:(NSPopUpButton *)sender
{
    NSInteger index = sender.indexOfSelectedItem;
    NSArray<NSCell *> *cells = self.source.cells;
    if (!self.source.enabled || index < 0 || index >= (NSInteger)cells.count || !cells[index].enabled) { [self synchronize]; return; }
    NSInteger row = 0, column = 0;
    [self.source getRow:&row column:&column ofCell:cells[index]];
    [self.source selectCellAtRow:row column:column];
    [self.source sendAction:self.source.action to:self.source.target];
    [self synchronize];
}
@end

@interface TSSettingsRadioPresentation : NSView
@property (copy) NSArray<NSButton *> *buttons;
@property (strong) NSPopUpButton *popup;
- (instancetype)initWithButtons:(NSArray<NSButton *> *)buttons;
@end
@implementation TSSettingsRadioPresentation
- (instancetype)initWithButtons:(NSArray<NSButton *> *)buttons
{
    self = [super initWithFrame:NSZeroRect]; if (!self) return nil;
    _buttons = [buttons copy]; self.translatesAutoresizingMaskIntoConstraints = NO;
    _popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; _popup.translatesAutoresizingMaskIntoConstraints = NO;
    _popup.identifier = [@"choice." stringByAppendingString:buttons.firstObject.identifier ?: @""];
    _popup.target = self; _popup.action = @selector(changed:); _popup.autoenablesItems = NO;
    for (NSButton *button in buttons) {
        [_popup addItemWithTitle:button.title]; button.hidden = YES; button.accessibilityElement = NO;
        [button removeConstraints:button.constraints]; button.translatesAutoresizingMaskIntoConstraints = NO;
        for (NSString *key in @[@"state", @"enabled", @"title"]) [button.cell addObserver:self forKeyPath:key options:0 context:NULL];
        [self addSubview:button];
    }
    [self addSubview:_popup];
    for (NSView *view in self.subviews) {
        [NSLayoutConstraint activateConstraints:@[[view.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],[view.topAnchor constraintEqualToAnchor:self.topAnchor]]];
        if (view == _popup) [NSLayoutConstraint activateConstraints:@[[view.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],[view.bottomAnchor constraintEqualToAnchor:self.bottomAnchor]]];
        else {
            [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
            [NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:0],[view.heightAnchor constraintEqualToConstant:0]]];
        }
    }
    [self setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self synchronize]; return self;
}
- (void)dealloc { for(NSButton *button in self.buttons) for(NSString *key in @[@"state",@"enabled",@"title"]) [button.cell removeObserver:self forKeyPath:key]; }
- (NSSize)intrinsicContentSize { return self.popup.intrinsicContentSize; }
- (void)synchronize
{
    BOOL enabled = NO;
    for(NSUInteger i=0;i<self.buttons.count;i++) {
        NSButton *button=self.buttons[i]; NSMenuItem *item=[self.popup itemAtIndex:i]; item.title=button.title; item.enabled=button.enabled;
        enabled |= button.enabled; if(button.state==NSControlStateValueOn)[self.popup selectItemAtIndex:i];
    }
    self.popup.enabled=enabled; [self invalidateIntrinsicContentSize];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context { [self synchronize]; }
- (void)changed:(NSPopUpButton *)sender
{
    NSInteger index=sender.indexOfSelectedItem; if(index<0 || index>=(NSInteger)self.buttons.count || !self.buttons[index].enabled){[self synchronize];return;}
    NSButton *selected=self.buttons[index]; for(NSButton *button in self.buttons)button.state=button==selected?NSControlStateValueOn:NSControlStateValueOff;
    [selected sendAction:selected.action to:selected.target]; [self synchronize];
}
@end

static NSColor *TSSettingsCardColor(void)
{
    return [NSColor colorWithName:@"SettingsCardFill" dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        return [NSColor colorWithWhite:dark ? 1 : 0 alpha:dark ? 0.055 : 0.04];
    }];
}
@interface TSSettingsCardBackdrop : NSView
@property (weak) NSStackView *stack;
@end
@implementation TSSettingsCardBackdrop
- (BOOL)isAccessibilityElement { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (instancetype)initWithFrame:(NSRect)frame
{
    self=[super initWithFrame:frame];if(self){self.wantsLayer=YES;self.layer.cornerCurve=@"continuous";}return self;
}
- (void)viewWillDraw
{
    [super viewWillDraw];
    self.layer.backgroundColor=TSSettingsCardColor().CGColor;
    self.layer.cornerRadius=[TSSettingsGroupStyle cornerRadiusForMajorVersion:NSProcessInfo.processInfo.operatingSystemVersion.majorVersion];
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];self.needsDisplay=YES; }
- (void)drawRect:(NSRect)dirtyRect
{
    [NSColor.separatorColor setStroke];
    NSArray<NSView *> *rows = self.stack.arrangedSubviews;
    for (NSUInteger i = 1; i < rows.count; i++) {
        NSView *row = rows[i];
        if (![row.identifier hasPrefix:@"row."] || ![rows[i-1].identifier hasPrefix:@"row."]) continue;
        NSRect rect = [row convertRect:row.bounds toView:self];
        CGFloat y = NSMaxY(rect);
        if (y <= 1 || y >= NSHeight(self.bounds)-1) continue;
        NSBezierPath *line = [NSBezierPath bezierPath]; line.lineWidth = 0.5;
        [line moveToPoint:NSMakePoint(12, y)]; [line lineToPoint:NSMakePoint(NSWidth(self.bounds)-12, y)]; [line stroke];
    }
}
@end

@implementation TSSettingsGroupView
- (instancetype)initWithFrame:(NSRect)frame
{
    self=[super initWithFrame:frame]; if(!self)return nil;
    _title=@""; _contentView=[NSView new]; _contentView.translatesAutoresizingMaskIntoConstraints=NO;
    self.translatesAutoresizingMaskIntoConstraints=NO;
    [self addSubview:_contentView];self.accessibilityRole=NSAccessibilityGroupRole;
    return self;
}
@end

@implementation TSSettingsGroupStyle
+ (CGFloat)cornerRadiusForMajorVersion:(NSInteger)version { return version >= 26 ? 12 : 10; }
@end
@interface TSSettingsCatalogRow : NSView
@property (strong) NSTextField *rowName, *rowDetail;
@property (strong) NSView *rowAccessory;
@property (strong) NSLayoutConstraint *narrowLabel, *wideLabel, *centerAccessory, *titleAccessory;
@property BOOL expandedAccessory, fullDescription;
@property CGFloat leadingInset;
@end
@implementation TSSettingsCatalogRow
- (void)layout {
    if (self.rowDetail != nil && NSWidth(self.bounds) > 0) {
        CGFloat available = self.expandedAccessory ? 170 : NSWidth(self.bounds)-self.leadingInset-12-16-self.rowAccessory.fittingSize.width;
        CGFloat width = [self.rowDetail.stringValue sizeWithAttributes:@{NSFontAttributeName:self.rowDetail.font ?: [NSFont systemFontOfSize:NSFont.smallSystemFontSize]}].width;
        BOOL full = !self.expandedAccessory && width > available;
        if (full != self.fullDescription) {
            self.fullDescription=full;
            ((NSStackView *)self.rowName.superview).spacing=full?8:2;
            [NSLayoutConstraint deactivateConstraints:full ? @[self.narrowLabel,self.centerAccessory] : @[self.wideLabel,self.titleAccessory]];
            [NSLayoutConstraint activateConstraints:full ? @[self.wideLabel,self.titleAccessory] : @[self.narrowLabel,self.centerAccessory]];
        }
    }
    [super layout];
}
@end
// Opacity is entered as a whole percentage, as in the standard color panel.
// Surrounding spaces and full-width digits follow the other numeric fields.
// Decimals are refused; integers outside the range are clamped.
@implementation TSOpacityFormatter
- (instancetype)init
{
    self = [super init];
    if (self != nil) _rejectionHandler = ^{ NSBeep(); };
    return self;
}
+ (nullable NSString *)normalizedDigits:(NSString *)string
{
    NSString *normalized = [string.precomposedStringWithCompatibilityMapping stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSCharacterSet *other = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
    NSString *magnitude = [normalized hasPrefix:@"-"] ? [normalized substringFromIndex:1] : normalized;
    return [magnitude rangeOfCharacterFromSet:other].location == NSNotFound ? normalized : nil;
}
- (nullable NSString *)stringForObjectValue:(nullable id)value
{
    if (![value isKindOfClass:NSNumber.class]) return nil;
    double percent = MIN(100, MAX(0, [value doubleValue]));
    return [NSString stringWithFormat:@"%ld", lround(percent)];
}
- (BOOL)getObjectValue:(out id _Nullable *)value forString:(NSString *)string errorDescription:(out NSString * _Nullable *)error
{
    NSString *digits = [TSOpacityFormatter normalizedDigits:string];
    if (digits.length == 0 || [digits isEqual:@"-"]) {
        if (error != NULL) *error = @"Opacity must be a whole number from 0 to 100.";
        return NO;
    }
    // Long digit strings are clamped without overflowing the integer conversion.
    NSInteger percent = 0;
    if (![digits hasPrefix:@"-"]) for (NSUInteger i = 0; i < digits.length; i++)
        percent = MIN(100, percent * 10 + [digits characterAtIndex:i] - '0');
    if (value != NULL) *value = @(percent);
    return YES;
}
- (BOOL)isPartialStringValid:(NSString * _Nonnull *)partial proposedSelectedRange:(NSRangePointer)selection
              originalString:(NSString *)original originalSelectedRange:(NSRange)originalSelection
            errorDescription:(NSString * _Nullable *)error
{
    // Keep the complete edit, including invalid characters. Dropping a decimal
    // separator while typing would silently turn 65.5 into 655 at commit time.
    NSString *digits = [*partial precomposedStringWithCompatibilityMapping];
    if (![digits isEqualToString:*partial]) {
        *partial = digits;
        if (selection != NULL) *selection = NSMakeRange(digits.length, 0);
        return NO;
    }
    return YES;
}
@end

// Retain the existing well/action as the theme persistence boundary. The slider
// and the numeric field forward one action each, preserving RGB and every
// existing save/error behavior.
// The stepper beside a whole-number field. A click changes the field by one
// within the range its formatter carries (the field's formatter limits the
// value otherwise, as for opacity), then sends the field's own action,
// so the value is checked, stored and announced as if it had been typed. The
// stepper's own value only gives the direction and returns to 1 each time.
@interface TSSettingsIntegerStepper : NSStepper
@property (weak) NSTextField *field;
@end
@implementation TSSettingsIntegerStepper
- (instancetype)initWithField:(NSTextField *)field
{
    self=[super initWithFrame:NSZeroRect];
    if(self==nil)return nil;
    _field=field;
    self.translatesAutoresizingMaskIntoConstraints=NO;
    self.minValue=0;self.maxValue=2;self.increment=1;self.integerValue=1;
    self.valueWraps=NO;self.autorepeat=YES;
    self.target=self;self.action=@selector(stepped:);
    self.identifier=[(field.identifier ?: @"settings.integer") stringByAppendingString:@".stepper"];
    self.accessibilityLabel=field.accessibilityLabel;
    return self;
}
- (id)accessibilityValue {return self.field.stringValue;}
- (void)stepped:(id)sender
{
    NSInteger direction=self.integerValue-1;
    self.integerValue=1;
    NSTextField *field=self.field;
    if(direction==0 || field==nil || !field.enabled)return;
    // Typing in progress is checked and stored first; an invalid entry keeps
    // its warning and the stepper changes nothing.
    id<NSTextFieldDelegate> delegate=field.delegate;
    NSText *editor=field.currentEditor;
    if(editor!=nil){
        if([delegate respondsToSelector:@selector(control:textShouldEndEditing:)] && ![delegate control:field textShouldEndEditing:editor])return;
        [field.window makeFirstResponder:nil];
    }
    NSNumberFormatter *formatter=[field.formatter isKindOfClass:NSNumberFormatter.class]?(NSNumberFormatter *)field.formatter:nil;
    NSInteger current=field.integerValue,value=current+direction;
    if(formatter.minimum!=nil)value=MAX(value,formatter.minimum.integerValue);
    if(formatter.maximum!=nil)value=MIN(value,formatter.maximum.integerValue);
    if(value==current)return;
    field.stringValue=[NSString stringWithFormat:@"%ld",(long)value];
    if([delegate respondsToSelector:@selector(controlTextDidChange:)])
        [delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
    [field sendAction:field.action to:field.target];
}
@end
@interface TSSettingsOpacityPresentation : NSStackView <NSTextFieldDelegate>
@property (strong) NSColorWell *source;
@property (strong) NSSlider *slider;
@property (strong) NSTextField *field;
@property (strong) NSTextField *unit;
@property (strong) NSStepper *stepper;
@property BOOL fieldWasEdited;
- (instancetype)initWithWell:(NSColorWell *)well;
@end
@implementation TSSettingsOpacityPresentation
- (instancetype)initWithWell:(NSColorWell *)well {
    self=[super initWithFrame:NSZeroRect];if(!self)return nil;
    self.translatesAutoresizingMaskIntoConstraints=NO;
    self.orientation=NSUserInterfaceLayoutOrientationHorizontal;self.alignment=NSLayoutAttributeCenterY;self.spacing=4;
    _source=well;well.hidden=YES;well.accessibilityElement=NO;
    [well removeConstraints:well.constraints];well.translatesAutoresizingMaskIntoConstraints=NO;[self addSubview:well];
    [NSLayoutConstraint activateConstraints:@[[well.widthAnchor constraintEqualToConstant:0],[well.heightAnchor constraintEqualToConstant:0],[well.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],[well.topAnchor constraintEqualToAnchor:self.topAnchor]]];
    _slider=[NSSlider sliderWithValue:100 minValue:0 maxValue:100 target:self action:@selector(changed:)];
    _slider.controlSize=NSControlSizeSmall;_slider.continuous=NO;
    _slider.identifier=[@"opacity." stringByAppendingString:well.identifier ?: @""];
    _slider.accessibilityLabel=well.accessibilityLabel;
    _field=[NSTextField textFieldWithString:@"100"];
    _field.controlSize=NSControlSizeSmall;
    _field.font=[NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];_field.alignment=NSTextAlignmentRight;
    _field.formatter=[TSOpacityFormatter new];
    _field.delegate=self;_field.target=self;_field.action=@selector(fieldChanged:);
    _field.cell.sendsActionOnEndEditing=YES;
    _field.identifier=[@"opacity-value." stringByAppendingString:well.identifier ?: @""];
    _field.accessibilityIdentifier=@"settings.user-data";
    _field.accessibilityLabel=well.accessibilityLabel;
    _unit=[NSTextField labelWithString:@"%"];
    _unit.font=[NSFont systemFontOfSize:NSFont.smallSystemFontSize];_unit.accessibilityElement=NO;
    // The unit belongs to the value, like the former percentage label: it is not a searchable setting name.
    _unit.accessibilityIdentifier=@"settings.user-data";
    _stepper=[[TSSettingsIntegerStepper alloc]initWithField:_field];_stepper.controlSize=NSControlSizeSmall;
    [self addArrangedSubview:_slider];[self addArrangedSubview:_field];[self addArrangedSubview:_stepper];[self addArrangedSubview:_unit];
    [self setCustomSpacing:6 afterView:_slider];[self setCustomSpacing:4 afterView:_field];[self setCustomSpacing:2 afterView:_stepper];
    [_slider.widthAnchor constraintEqualToConstant:60].active=YES;[_field.widthAnchor constraintEqualToConstant:36].active=YES;
    for(NSString *key in @[@"color",@"enabled"])[well addObserver:self forKeyPath:key options:0 context:NULL];
    [self synchronize];return self;
}
- (void)dealloc {for(NSString *key in @[@"color",@"enabled"])[self.source removeObserver:self forKeyPath:key];}
- (void)synchronize {
    self.fieldWasEdited=NO;
    double percent=self.source.color.alphaComponent*100;
    BOOL enabled=self.source.enabled;
    self.slider.doubleValue=percent;
    self.slider.enabled=enabled;self.field.enabled=enabled;self.stepper.enabled=enabled;
    self.field.objectValue=@(percent);
    NSText *editor=self.field.currentEditor;
    if(editor!=nil)editor.string=self.field.stringValue;
    NSNumberFormatter *formatter=[NSNumberFormatter new];
    formatter.numberStyle=NSNumberFormatterPercentStyle;
    formatter.maximumFractionDigits=0;
    formatter.locale=NSLocale.currentLocale;
    NSString *spoken=[formatter stringFromNumber:@(percent/100.0)] ?: @"";
    self.slider.accessibilityValue=spoken;
    self.unit.textColor=enabled?NSColor.secondaryLabelColor:NSColor.disabledControlTextColor;
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {[self synchronize];}
- (void)applyPercent:(double)percent {
    if(!self.source.enabled){[self synchronize];return;}
    self.source.color=[self.source.color colorWithAlphaComponent:MIN(100,MAX(0,percent))/100.0];
    [self.source sendAction:self.source.action to:self.source.target];
    [self synchronize];
}
- (void)changed:(NSSlider *)sender {[self applyPercent:sender.doubleValue];}
- (void)controlTextDidBeginEditing:(NSNotification *)note { self.fieldWasEdited=NO; }
- (void)controlTextDidChange:(NSNotification *)note { self.fieldWasEdited=YES; }
// A field that was only passed through keeps the stored fractional value.
- (void)fieldChanged:(NSTextField *)sender {
    id value=sender.objectValue;
    if(![value isKindOfClass:NSNumber.class] || !self.source.enabled){[self synchronize];return;}
    double entered=[value doubleValue];
    if(!self.fieldWasEdited || entered==self.slider.doubleValue){[self synchronize];return;}
    [self applyPercent:entered];
}
// Empty input cannot be formatted: refuse it and show the stored value again.
- (BOOL)control:(NSControl *)control didFailToFormatString:(NSString *)string errorDescription:(nullable NSString *)error {
    TSOpacityFormatter *formatter=(TSOpacityFormatter *)self.field.formatter;
    if(formatter.rejectionHandler!=nil)formatter.rejectionHandler();
    [self synchronize];
    return YES;
}
@end
@implementation TSPrefPaneLayout
+ (NSView *)stepperForIntegerField:(NSTextField *)field {return [[TSSettingsIntegerStepper alloc]initWithField:field];}
+ (NSView *)opacityForColorWell:(NSColorWell *)well {return [[TSSettingsOpacityPresentation alloc]initWithWell:well];}
+ (NSView *)switchForButton:(NSButton *)button
{
    return [[TSSettingsSwitchPresentation alloc] initWithButton:button];
}
+ (NSView *)choiceForControls:(NSArray<NSView *> *)controls
{
    if (controls.count > 1) return [[TSSettingsRadioPresentation alloc] initWithButtons:(NSArray<NSButton *> *)controls];
    NSView *control = controls.firstObject;
    if ([control isKindOfClass:NSMatrix.class]) return [[TSSettingsChoicePresentation alloc] initWithMatrix:(NSMatrix *)control];
    return control;
}
+ (NSTextField *)catalogLabel:(NSString *)text secondary:(BOOL)secondary
{
    TSSettingsLabel *label = [TSSettingsLabel wrappingLabelWithString:text];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont systemFontOfSize:secondary ? NSFont.smallSystemFontSize : NSFont.systemFontSize];
    label.enabledTextColor = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    [label setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}
// Keep short descriptions beside the accessory and wrap long ones below it.
+ (NSView *)catalogRowWithTitle:(NSString *)title note:(NSString *)note accessory:(NSView *)accessory expands:(BOOL)expands indent:(NSUInteger)indent
{
    TSSettingsCatalogRow *view = [TSSettingsCatalogRow new]; view.translatesAutoresizingMaskIntoConstraints = NO;
    view.expandedAccessory=expands;view.leadingInset=12+24*indent;view.rowAccessory=accessory;
    NSTextField *name = [self catalogLabel:title secondary:NO]; name.identifier = @"label.catalog-row";view.rowName=name;
    NSStackView *label = [self stackWithViews:@[name] orientation:NSUserInterfaceLayoutOrientationVertical];
    label.identifier = @"label.catalog-stack"; label.spacing = 2;
    label.distribution = NSStackViewDistributionFill;
    [label setHuggingPriority:750 forOrientation:NSLayoutConstraintOrientationVertical];
    [label setHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    if (note.length) {
        NSTextField *detail = [self catalogLabel:note secondary:YES]; detail.identifier = @"note.catalog-row";
        [label addArrangedSubview:detail];view.rowDetail=detail;
    }
    for (NSView *child in label.arrangedSubviews) if(child!=name)[child.widthAnchor constraintEqualToAnchor:label.widthAnchor].active = YES;
    view.narrowLabel=[name.widthAnchor constraintEqualToAnchor:label.widthAnchor];view.narrowLabel.active=YES;
    view.wideLabel=[label.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12];
    view.centerAccessory=[accessory.centerYAnchor constraintEqualToAnchor:view.centerYAnchor];
    view.titleAccessory=[accessory.centerYAnchor constraintEqualToAnchor:name.centerYAnchor];
    [label setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view addSubview:label]; [view addSubview:accessory]; accessory.translatesAutoresizingMaskIntoConstraints = NO;
    view.centerAccessory.active=YES;
    [accessory setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:12+24*indent],
        [label.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:view.topAnchor constant:9],
        [label.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-9],
        [accessory.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12],
        [accessory.topAnchor constraintGreaterThanOrEqualToAnchor:view.topAnchor constant:6],
        [accessory.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-6],
        [accessory.leadingAnchor constraintEqualToAnchor:name.trailingAnchor constant:16],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
    if (expands) {
        [name.widthAnchor constraintEqualToConstant:170].active = YES;
        [accessory setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    } else {
        [accessory setContentHuggingPriority:752 forOrientation:NSLayoutConstraintOrientationHorizontal];
        if ([accessory isKindOfClass:NSStackView.class])
            [(NSStackView *)accessory setHuggingPriority:752 forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    NSLayoutConstraint *fit = [view.heightAnchor constraintEqualToConstant:38]; fit.priority=249; fit.active=YES;
    return view;
}
+ (NSView *)catalogContent:(NSView *)content trailing:(BOOL)trailing indent:(NSUInteger)indent
{
    NSView *view = [NSView new]; view.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:content]; content.translatesAutoresizingMaskIntoConstraints = NO;
    CGFloat pad = trailing ? 7 : 10;
    BOOL fills = [content.identifier isEqual:@"label.catalog-stack"] || [content.layoutGuides indexOfObjectPassingTest:^BOOL(NSLayoutGuide *guide, NSUInteger i, BOOL *stop) { return [guide.identifier isEqual:TSEvenColumnsGuide]; }] != NSNotFound;
    [NSLayoutConstraint activateConstraints:@[
        trailing ? [content.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12] : [content.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:12+24*indent],
        fills ? [content.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12] : (trailing ? [content.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:12] : [content.trailingAnchor constraintLessThanOrEqualToAnchor:view.trailingAnchor constant:-12]),
        [content.topAnchor constraintEqualToAnchor:view.topAnchor constant:pad],
        [content.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-pad],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
    return view;
}
// A button that belongs to a row stays at the right end of the row's first
// line. When the line is too narrow for both, the title of a button in that
// line wraps beside it, so neither is cut off and the button never moves.
+ (NSView *)catalogContent:(NSView *)content button:(NSButton *)button line:(NSView *)line indent:(NSUInteger)indent
{
    NSView *view = [NSView new]; view.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:content]; [view addSubview:button];
    content.translatesAutoresizingMaskIntoConstraints = NO; button.translatesAutoresizingMaskIntoConstraints = NO;
    if ([line isKindOfClass:NSButton.class]) {
        NSButton *title = (NSButton *)line;
        title.cell.wraps = YES; title.cell.lineBreakMode = NSLineBreakByWordWrapping; title.usesSingleLineMode = NO;
        [title setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    [button setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [button setContentHuggingPriority:752 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:12+24*indent],
        [content.trailingAnchor constraintEqualToAnchor:button.leadingAnchor constant:-16],
        [content.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:view.topAnchor constant:10],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-10],
        [button.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12],
        [button.firstBaselineAnchor constraintEqualToAnchor:line.firstBaselineAnchor],
        [button.topAnchor constraintGreaterThanOrEqualToAnchor:view.topAnchor constant:6],
        [button.bottomAnchor constraintLessThanOrEqualToAnchor:view.bottomAnchor constant:-6],
        [view.heightAnchor constraintGreaterThanOrEqualToConstant:38]]];
    NSLayoutConstraint *fit = [view.heightAnchor constraintEqualToConstant:38]; fit.priority = 249; fit.active = YES;
    return view;
}
+ (NSStackView *)stackWithViews:(NSArray<NSView *> *)views orientation:(NSUserInterfaceLayoutOrientation)orientation
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = orientation;
    if (orientation == NSUserInterfaceLayoutOrientationHorizontal) stack.distribution = NSStackViewDistributionFill;
    stack.alignment = orientation == NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
    stack.spacing = orientation == NSUserInterfaceLayoutOrientationVertical ? 0 : 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.detachesHiddenViews = YES;
    return stack;
}
+ (nullable NSImage *)warningSymbolImageForFont:(NSFont *)font
{
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle.fill" accessibilityDescription:nil];
    NSImageSymbolConfiguration *configuration = [[NSImageSymbolConfiguration configurationWithPointSize:font.pointSize weight:NSFontWeightRegular]
        configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationPreferringMulticolor]];
    return [symbol imageWithSymbolConfiguration:configuration];
}
+ (NSImageView *)warningSymbolForFont:(NSFont *)font
{
    NSImageView *icon = [NSImageView new];
    icon.image = [self warningSymbolImageForFont:font];
    icon.identifier = @"settings.warning-symbol.multicolor"; icon.accessibilityElement = NO;
    return icon;
}
+ (NSTextField *)heading:(NSString *)title identifier:(NSString *)identifier
{
    NSTextField *heading = [NSTextField wrappingLabelWithString:title];
    heading.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    heading.identifier = identifier;
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    return heading;
}
+ (void)attachRows:(NSArray<NSView *> *)rows toView:(NSView *)view
{
    NSStackView *stack = [self stackWithViews:rows orientation:NSUserInterfaceLayoutOrientationVertical];
    [view addSubview:stack]; view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor]]];
    for (NSView *row in rows) [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
}
 + (NSView *)categoryHeaderWithTitle:(NSString *)title summary:(NSString *)summary symbol:(NSString *)symbol color:(NSColor *)color
{
    TSSettingsCardBackdrop *header = [TSSettingsCardBackdrop new]; header.translatesAutoresizingMaskIntoConstraints=NO;
    header.identifier = @"category.header";
    TSSettingsIconView *tile = [[TSSettingsIconView alloc] initWithSymbolName:symbol color:color size:44];
    NSTextField *name = [self heading:title identifier:@"category.title"];
    name.font = [NSFont boldSystemFontOfSize:15];
    NSTextField *description = [NSTextField wrappingLabelWithString:summary];
    description.identifier = @"category.description"; description.translatesAutoresizingMaskIntoConstraints = NO;
    description.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize]; description.textColor = NSColor.secondaryLabelColor;
    for (NSView *child in @[tile,name,description]) [header addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [tile.widthAnchor constraintEqualToConstant:44], [tile.heightAnchor constraintEqualToConstant:44],
        [tile.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:14],
        [tile.topAnchor constraintEqualToAnchor:header.topAnchor constant:14],
        [tile.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-14],
        [name.leadingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:12],
        [name.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-14],
        [name.topAnchor constraintEqualToAnchor:tile.topAnchor constant:3],
        [description.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
        [description.trailingAnchor constraintEqualToAnchor:name.trailingAnchor],
        [description.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:3],
        [description.bottomAnchor constraintLessThanOrEqualToAnchor:header.bottomAnchor constant:-14]]];
    NSLayoutConstraint *height = [header.heightAnchor constraintEqualToConstant:74]; height.priority = 249; height.active = YES;
    return header;
}
 + (void)decorateGroupsInView:(NSView *)view
{
    for (NSView *child in [view.subviews copy]) [self decorateGroupsInView:child];
    if (![view isKindOfClass:NSBox.class] && ![view isKindOfClass:TSSettingsGroupView.class]) return;
    id box = view;
    NSView *contentView=[box contentView];
    NSStackView *stack = [contentView.subviews.firstObject isKindOfClass:NSStackView.class] ? (NSStackView *)contentView.subviews.firstObject : nil;
    if (stack == nil || stack.arrangedSubviews.count == 0) return;
    NSView *heading = stack.arrangedSubviews.firstObject;
    BOOL hasHeading = [heading.identifier hasPrefix:@"heading."];
    if (hasHeading) [stack setCustomSpacing:6 afterView:heading];
    // A single choice is one labelled row, as in the reference panel.
    if (hasHeading && ![view.identifier hasPrefix:@"group."] && stack.arrangedSubviews.count == 2) {
        NSView *row = stack.arrangedSubviews[1];
        NSStackView *body = [row.subviews.firstObject isKindOfClass:NSStackView.class] ? (NSStackView *)row.subviews.firstObject : nil;
        if (body.arrangedSubviews.count == 1 && ([body.arrangedSubviews.firstObject isKindOfClass:NSPopUpButton.class] || [body.arrangedSubviews.firstObject isKindOfClass:TSSettingsChoicePresentation.class])) {
            NSTextField *label = [NSTextField wrappingLabelWithString:((NSTextField *)heading).stringValue];
            label.translatesAutoresizingMaskIntoConstraints = NO;
            [label setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [label setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
            [body insertArrangedSubview:label atIndex:0];
            heading.hidden = YES;
        }
    }
    if ([box isKindOfClass:NSBox.class]) ((NSBox *)box).transparent = YES;
    TSSettingsCardBackdrop *backdrop = [TSSettingsCardBackdrop new];
    backdrop.identifier = @"card.background"; backdrop.stack = stack;
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:backdrop positioned:NSWindowBelow relativeTo:contentView];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:hasHeading && stack.arrangedSubviews.count > 1 ? stack.arrangedSubviews[1].topAnchor : view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:view.bottomAnchor]]];
}
@end
