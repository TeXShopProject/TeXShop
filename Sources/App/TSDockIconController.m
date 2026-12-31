// Dock choices appear in General.
// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSDockIconController.h"
#import "TSPrefPaneLayout.h"
#import "TSDockIcon.h"

/// A small round button, whose background follows the appearance.
@interface TSDockIconColorButton : NSButton
@end
@implementation TSDockIconColorButton
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor.labelColor colorWithAlphaComponent:0.12] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:self.bounds] fill];
    [super drawRect:dirtyRect];
}
@end

@interface TSDockIconController ()
@property (strong) NSBundle *bundle;
@property (strong) NSUserDefaults *defaults;
@property (copy) NSString *selection;
@property (copy) NSString *color;
@property (weak) NSButton *colorButton;
@property (strong) id activationObserver;
@property (strong) NSTimer *styleTimer;
@property (copy) NSData *styleSample;
@property (strong) NSMutableArray<NSButton *> *buttons;
@end
static void *TSDockIconAppearanceContext = &TSDockIconAppearanceContext;

@implementation TSDockIconController
+ (instancetype)sharedController {
    static TSDockIconController *controller;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ controller = [[self alloc] initWithBundle:NSBundle.mainBundle defaults:NSUserDefaults.standardUserDefaults]; });
    return controller;
}
- (instancetype)initWithBundle:(NSBundle *)bundle defaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) { _bundle = bundle; _defaults = defaults; _buttons = [NSMutableArray array]; }
    return self;
}
- (NSString *)text:(NSString *)key {
    return [self.bundle localizedStringForKey:key value:key table:@"SettingsDock"];
}
- (void)dealloc {
    [self stopFollowingIconStyle];
}
- (void)restoreSavedIcon {
    self.selection = TSDockIconName([self.defaults stringForKey:TSDockIconKey]);
    self.color = TSDockIconColorName([self.defaults stringForKey:TSDockIconColorKey]);
    [self updatePreview];
}
/// macOS draws its own icon of TeXShop in the icon style of System Settings; a color drawn in the Dock tile has to be drawn again.
- (BOOL)drawsColor {
    return [self.selection isEqualToString:@"current"] && TSDockIconColorPath(self.bundle, self.color) != nil;
}
- (void)followIconStyle {
    if (self.activationObserver != nil) return;
    [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:TSDockIconAppearanceContext];
    // macOS does not announce a new icon style: look for one while System Settings is in front, and draw again whenever another application is.
    __weak typeof(self) weakSelf = self;
    self.activationObserver = [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
        [weakSelf watchIconStyleIn:notification.userInfo[NSWorkspaceApplicationKey]];
        [weakSelf drawAgainInIconStyle];
    }];
    [self watchIconStyleIn:NSWorkspace.sharedWorkspace.frontmostApplication];
}
- (void)watchIconStyleIn:(NSRunningApplication *)application {
    [self.styleTimer invalidate];
    self.styleTimer = nil;
    if (![application.bundleIdentifier isEqualToString:@"com.apple.systempreferences"]) return;
    self.styleSample = [self currentStyleSample];
    __weak typeof(self) weakSelf = self;
    self.styleTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { [weakSelf lookForNewIconStyle]; }];
    self.styleTimer.tolerance = 0.05;
}
/// The chosen color and the icon of TeXShop itself, which decide together what the Dock shows: macOS may have one of them ready later.
- (NSData *)currentStyleSample {
    NSMutableData *sample = [NSMutableData data];
    for (NSString *color in @[self.color ?: TSDockIconColors()[0], TSDockIconColors()[0]]) {
        NSData *picture = TSDockIconColorSample(self.bundle, color).TIFFRepresentation;
        if (picture) [sample appendData:picture];
    }
    return sample;
}
- (void)lookForNewIconStyle {
    NSData *sample = [self currentStyleSample];
    if ([sample isEqualToData:self.styleSample]) return;
    self.styleSample = sample;
    [self drawAgainInIconStyle];
}
- (void)stopFollowingIconStyle {
    if (self.activationObserver == nil) return;
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:TSDockIconAppearanceContext];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self.activationObserver];
    self.activationObserver = nil;
    [self.styleTimer invalidate];
    self.styleTimer = nil;
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context != TSDockIconAppearanceContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf drawAgainInIconStyle]; });
}
- (void)drawAgainInIconStyle {
    if ([self drawsColor]) [self drawDockIcon];
    [self updateColorButton];
    if (self.colorButton.window.visible) [self prepareColors];
}
- (void)drawDockIcon {
    TSApplyDockIcon(NSApp.dockTile, self.bundle, self.selection, self.color);
}
- (void)updatePreview {
    for (NSButton *button in self.buttons) {
        button.state = [TSDockIconNames()[button.tag] isEqualToString:self.selection] ? NSControlStateValueOn : NSControlStateValueOff;
        button.layer.borderWidth = button.state == NSControlStateValueOn ? 3 : 0;
        button.layer.borderColor = NSColor.controlAccentColor.CGColor;
    }
    [self updateColorButton];
    // The icon in Settings follows the icon style too, whichever icon is chosen.
    if ([self drawsColor] || self.colorButton != nil) [self followIconStyle]; else [self stopFollowingIconStyle];
    [self drawDockIcon];
}
/// The current icon shows the color chosen for it.
- (void)updateColorButton {
    NSUInteger current = [TSDockIconNames() indexOfObject:@"current"], color = [TSDockIconColors() indexOfObject:self.color ?: @""];
    if (self.colorButton == nil || current >= self.buttons.count) return;
    if (color == NSNotFound) color = 0;
    NSButton *button = self.buttons[current];
    button.image = [self image:TSDockIconColorSample(self.bundle, TSDockIconColors()[color]) side:52];
    NSString *label = [self text:color == 0 ? TSDockIconTitles()[current] : TSDockIconColorTitles()[color]];
    button.accessibilityLabel = label;
    button.toolTip = [NSString stringWithFormat:@"%@ — %@", label, [self text:TSDockIconVersions()[current]]];
}
/// A picture that cannot be read (a damaged copy of TeXShop) leaves an empty place, not a Settings that cannot open.
- (NSImage *)image:(NSImage *)artwork side:(CGFloat)side {
    NSImage *image = [artwork copy] ?: [[NSImage alloc] initWithSize:NSMakeSize(side, side)];
    image.size = NSMakeSize(side, side);
    return image;
}
- (NSMenu *)colorMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:[self text:@"Icon Color"]];
    NSArray<NSString *> *colors = TSDockIconColors(), *titles = TSDockIconColorTitles();
    for (NSUInteger index = 0; index < colors.count; index++) {
        NSMenuItem *item = [menu addItemWithTitle:[self text:titles[index]] action:@selector(chooseColor:) keyEquivalent:@""];
        item.target = self;
        item.tag = (NSInteger)index;
        item.image = [self image:TSDockIconColorSample(self.bundle, colors[index]) side:32];
        if (@available(macOS 27.0, *)) item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
        item.state = [self.selection isEqualToString:@"current"] && [colors[index] isEqualToString:self.color] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return menu;
}
/// macOS takes a moment to draw an icon for the first time in a style. Done before the menu opens; macOS keeps the icons.
- (void)prepareColors {
    NSBundle *bundle = self.bundle;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSString *color in TSDockIconColors()) @autoreleasepool { (void)TSDockIconColorSample(bundle, color); }
    });
}
- (void)showColors:(NSButton *)sender {
    CGFloat below = sender.flipped ? NSMaxY(sender.bounds) + 4 : NSMinY(sender.bounds) - 4;
    [[self colorMenu] popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(sender.bounds), below) inView:sender];
}
- (void)chooseColor:(NSMenuItem *)sender {
    if (sender.tag < 0 || (NSUInteger)sender.tag >= TSDockIconColors().count) return;
    self.color = TSDockIconColors()[sender.tag];
    self.selection = @"current";
    [self.defaults setObject:self.color forKey:TSDockIconColorKey];
    [self.defaults setObject:self.selection forKey:TSDockIconKey];
    [self updatePreview];
}
/// The icon stays centered above its years, as the other icons; the button of its colors is to its right.
- (NSView *)lineWithIcon:(NSButton *)icon colorButton:(NSButton *)colorButton {
    NSView *line = [[NSView alloc] initWithFrame:NSZeroRect];
    for (NSView *view in @[icon, colorButton]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [line addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:line.centerXAnchor],
        [icon.topAnchor constraintEqualToAnchor:line.topAnchor],
        [icon.bottomAnchor constraintEqualToAnchor:line.bottomAnchor],
        [colorButton.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:2],
        [colorButton.trailingAnchor constraintEqualToAnchor:line.trailingAnchor],
        [colorButton.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
    ]];
    return line;
}
- (NSButton *)makeColorButton {
    NSString *label = [self text:@"Icon Color"];
    NSImage *chevron = [[NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:label] imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightBold]];
    NSButton *button = [TSDockIconColorButton buttonWithImage:chevron ?: [[NSImage alloc] initWithSize:NSMakeSize(12, 12)] target:self action:@selector(showColors:)];
    button.identifier = @"dock.color";
    button.bordered = NO;
    button.toolTip = label;
    button.accessibilityLabel = label;
    button.accessibilityRole = NSAccessibilityMenuButtonRole;
    [button.widthAnchor constraintEqualToConstant:18].active = YES;
    [button.heightAnchor constraintEqualToConstant:18].active = YES;
    return button;
}
- (void)chooseIcon:(NSButton *)sender {
    if (sender.tag < 0 || (NSUInteger)sender.tag >= TSDockIconNames().count) return;
    self.selection = TSDockIconNames()[sender.tag];
    [self.defaults setObject:self.selection forKey:TSDockIconKey];
    [self updatePreview];
}
- (void)installInPreferencesPane:(NSView *)pane {
    if (pane == nil || self.buttons.count != 0) return;
    NSStackView *body = [pane.subviews.firstObject isKindOfClass:NSStackView.class] ? (NSStackView *)pane.subviews.firstObject : nil;
    if (body == nil) return;
    TSSettingsGroupView *group = nil;
    for (NSView *candidate in body.arrangedSubviews) if ([candidate.identifier isEqual:@"group.general.6"]) group=(TSSettingsGroupView *)candidate;
    if (group == nil) return;
    NSMutableArray<NSView *> *options = [NSMutableArray array];
    NSArray<NSString *> *titles = TSDockIconTitles();
    NSArray<NSString *> *details = TSDockIconVersions();
    NSArray<NSString *> *years = TSDockIconYears();
    for (NSInteger index = 0; index < (NSInteger)titles.count; index++) {
        NSString *label = [self text:titles[index]];
        NSString *tip = [NSString stringWithFormat:@"%@ — %@", label, [self text:details[index]]];
        NSImage *artwork=[self image:TSDockIconImage(self.bundle,TSDockIconNames()[index]) side:52];
        NSButton *button=[NSButton buttonWithImage:artwork target:self action:@selector(chooseIcon:)];
        button.tag=index;button.bordered=NO;button.imageScaling=NSImageScaleNone;
        button.accessibilityLabel=label;button.accessibilityRole=NSAccessibilityRadioButtonRole;button.toolTip=tip;
        button.translatesAutoresizingMaskIntoConstraints=NO;button.wantsLayer=YES;button.layer.cornerRadius=12;
        [button.widthAnchor constraintEqualToConstant:64].active=YES;[button.heightAnchor constraintEqualToConstant:64].active=YES;
        [self.buttons addObject:button];
        NSTextField *caption = [NSTextField labelWithString:years[index]];
        caption.identifier = @"dock.years";
        caption.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        caption.textColor = NSColor.secondaryLabelColor;
        NSView *icon = button;
        if ([TSDockIconNames()[index] isEqualToString:@"current"] && TSDockIconColorPath(self.bundle, TSDockIconColors().lastObject) != nil) {
            NSButton *colorButton = [self makeColorButton];
            self.colorButton = colorButton;
            [self prepareColors];
            icon = [self lineWithIcon:button colorButton:colorButton];
        }
        NSStackView *option = [NSStackView stackViewWithViews:@[icon, caption]];
        option.spacing = 4;
        option.orientation = NSUserInterfaceLayoutOrientationVertical;
        option.alignment = NSLayoutAttributeCenterX;
        NSLayoutConstraint *fittingHeight = [option.heightAnchor constraintEqualToConstant:0];
        fittingHeight.priority = 249; fittingHeight.active = YES;
        [options addObject:option];
    }
    NSStackView *choices = [NSStackView stackViewWithViews:options];
    choices.distribution = NSStackViewDistributionFillEqually;
    choices.alignment = NSLayoutAttributeTop;
    choices.spacing = 6;
    NSStackView *stack=[TSPrefPaneLayout stackWithViews:@[choices] orientation:NSUserInterfaceLayoutOrientationVertical];
    [choices.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active=YES;
    NSView *row=[TSPrefPaneLayout catalogContent:stack trailing:NO indent:0];row.identifier=@"DockIconChoices";
    [stack.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12].active=YES;
    NSStackView *rows=(NSStackView *)group.contentView.subviews.firstObject;
    [rows addArrangedSubview:row];[row.widthAnchor constraintEqualToAnchor:rows.widthAnchor].active=YES;
    // The backdrop was created while the dock group had only a heading.
    for(NSView *background in group.subviews)if([background.identifier isEqual:@"card.background"])
        for(NSLayoutConstraint *constraint in group.constraints.copy)if(constraint.firstItem==background && constraint.firstAttribute==NSLayoutAttributeTop){constraint.active=NO;[background.topAnchor constraintEqualToAnchor:row.topAnchor].active=YES;}
}
@end
