// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSSourceStatusBar.m
 */

#import "TSSourceStatusBar.h"
#import <stdatomic.h>

NSNotificationName const TSSourceStatusBarShownDidChangeNotification = @"TSSourceStatusBarShownDidChangeNotification";
static NSString *const TSShowStatusBarKey = @"ShowStatusBar";

// The space between two items, and before the file size.
static const CGFloat TSItemGap = 10;
static const CGFloat TSSizeGap = 16;

// One count, which a newer one cancels.
@interface TSStatusBarJob : NSObject
{
@public
    atomic_bool cancelled;
}
@end

@implementation TSStatusBarJob
@end

@interface TSSourceStatusBar ()
@property (nonatomic, weak) NSTextStorage *textStorage;
@property (nonatomic, copy) NSArray<NSTextView *> *textViews;
@property (nonatomic, copy) NSTextView *_Nullable (^activeTextView)(void);
@property (nonatomic, weak) NSView *sourceView;
@property (nonatomic, readwrite) TSStatusBarCounts counts;
@property (nonatomic, readwrite, nullable) NSNumber *fileSize;
@property (nonatomic, strong, nullable) TSStatusBarJob *job;
@property (nonatomic) dispatch_queue_t queue;
@property (nonatomic) BOOL contentNeedsCount, waiting, stopped;
@property (nonatomic) NSUInteger contentVersion;
@property (nonatomic, strong) NSButton *button;
@property (nonatomic, strong) NSPopUpButton *popUp;
@property (nonatomic, readwrite, nullable) NSString *encodingTitle;
@property (nonatomic) NSStringEncoding encoding;
@end

@implementation TSSourceStatusBar

#pragma mark Showing

+ (BOOL)shown
{
    // On unless it was turned off, also before the factory defaults are registered.
    id value = [NSUserDefaults.standardUserDefaults objectForKey:TSShowStatusBarKey];
    return value == nil || [NSUserDefaults.standardUserDefaults boolForKey:TSShowStatusBarKey];
}

+ (void)setShown:(BOOL)shown
{
    [NSUserDefaults.standardUserDefaults setBool:shown forKey:TSShowStatusBarKey];
    [NSNotificationCenter.defaultCenter postNotificationName:TSSourceStatusBarShownDidChangeNotification object:nil];
}

+ (CGFloat)barHeight
{
    if (@available(macOS 26.0, *))
        return 28;
    return 22;
}

static CGFloat TSEdgePadding(void)
{
    // Keeps the text clear of the larger rounded corners of the windows of macOS 26 and later.
    if (@available(macOS 26.0, *))
        return 16;
    return 12;
}

static NSFont *TSBarFont(void);

#pragma mark Making

- (instancetype)initWithTextStorage:(NSTextStorage *)textStorage textViews:(NSArray<NSTextView *> *)textViews
                     activeTextView:(NSTextView *_Nullable (^)(void))activeTextView
{
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 400, TSSourceStatusBar.barHeight)])) {
        _textStorage = textStorage;
        _textViews = [textViews copy];
        _activeTextView = [activeTextView copy];
        _counts = TSStatusBarCountsUnknown();
        _contentNeedsCount = YES;
        _queue = dispatch_queue_create("TeXShop.statusBar", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        self.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
        self.accessibilityElement = YES;
        self.accessibilityRole = NSAccessibilityGroupRole;
        self.accessibilityLabel = NSLocalizedString(@"Status Bar", @"accessibility label of the status bar under the source");
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(textStorageDidProcessEditing:) name:NSTextStorageDidProcessEditingNotification object:textStorage];
        for (NSTextView *view in textViews)
            [center addObserver:self selector:@selector(textViewDidChangeSelection:) name:NSTextViewDidChangeSelectionNotification object:view];
        [center addObserver:self selector:@selector(shownDidChange:) name:TSSourceStatusBarShownDidChangeNotification object:nil];
        // Text Statistics…, a borderless button at the right, as the controls of CotEditor's status bar.
        _button = [NSButton buttonWithTitle:NSLocalizedString(@"Text Statistics…", @"status bar: the button that opens Text Statistics")
                                     target:self action:@selector(openStatistics:)];
        _button.bordered = NO;
        _button.showsBorderOnlyWhileMouseInside = YES;
        _button.font = TSBarFont();
        _button.controlSize = NSControlSizeSmall;
        _button.contentTintColor = NSColor.labelColor;
        [_button sizeToFit];
        [self addSubview:_button];
        // The encoding, a borderless pop-up button like the button (Issue #90). It is left out until it has a title.
        _popUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        _popUp.bordered = NO;
        _popUp.showsBorderOnlyWhileMouseInside = YES;
        _popUp.font = TSBarFont();
        _popUp.controlSize = NSControlSizeSmall;
        _popUp.target = self;
        _popUp.action = @selector(encodingChosen:);
        _popUp.hidden = YES;
        _popUp.accessibilityLabel = NSLocalizedString(@"Text Encoding", @"status bar: accessibility label of the encoding pop-up button, title of its menu");
        [self addSubview:_popUp];
    }
    return self;
}

#pragma mark Encoding

- (void)setEncoding:(NSStringEncoding)encoding title:(NSString *)title listed:(BOOL)listed enabled:(BOOL)enabled
{
    NSPopUpButton *popUp = self.popUp;
    if (popUp.numberOfItems == 0 && self.encodingMenu)
        for (NSMenuItem *item in self.encodingMenu())
            [popUp.menu addItem:item];
    // An encoding not in the menu is shown by a hidden item, which is not checked where it can be seen.
    NSMenuItem *extra = [popUp.menu itemWithTag:-1];
    if (extra)
        [popUp.menu removeItem:extra];
    NSInteger index = listed ? [popUp indexOfItemWithTag:(NSInteger)encoding] : -1;
    if (index < 0) {
        extra = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
        extra.tag = -1;
        extra.hidden = YES;
        [popUp.menu addItem:extra];
        index = popUp.numberOfItems - 1;
    }
    [popUp selectItemAtIndex:index];
    popUp.enabled = enabled;
    [self sizePopUpToTitle:popUp.titleOfSelectedItem ?: title];
    self.encoding = encoding;
    self.encodingTitle = popUp.titleOfSelectedItem ?: title;
    self.needsDisplay = YES;
    [self updateAccessibility];
    [self updateToolTip];
    [self placeButton];
}

// As wide as the encoding shown, not as the longest name in the menu, as CotEditor's.
- (void)sizePopUpToTitle:(NSString *)title
{
    NSPopUpButton *popUp = self.popUp;
    // The size Auto Layout gives a pop-up button that holds only this title: the title and the arrows.
    NSPopUpButton *measure = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    measure.bordered = NO;
    measure.controlSize = popUp.controlSize;
    measure.font = popUp.font;
    [measure addItemWithTitle:title];
    NSSize size = measure.intrinsicContentSize;
    [popUp setFrameSize:NSMakeSize(ceil(size.width), ceil(size.height))];
}

- (void)encodingChosen:(NSPopUpButton *)sender
{
    NSInteger tag = sender.selectedTag;
    // The button shows what the document says; the document tells it once the encoding has changed.
    NSInteger index = [sender indexOfItemWithTag:(NSInteger)self.encoding];
    if (index < 0)
        index = [sender indexOfItemWithTag:-1];
    if (index >= 0)
        [sender selectItemAtIndex:index];
    if (tag < 0 || (NSStringEncoding)tag == self.encoding || !self.chooseEncoding)
        return;
    void (^choose)(NSStringEncoding) = self.chooseEncoding;
    // After the menu has closed, so that sheets come on a window that is not tracking a menu.
    dispatch_async(dispatch_get_main_queue(), ^{ choose((NSStringEncoding)tag); });
}

- (nullable NSPopUpButton *)encodingPopUp
{
    return self.superview && !self.popUp.hidden ? self.popUp : nil;
}

- (void)openStatistics:(id)sender
{
    if (self.showStatistics)
        self.showStatistics(self.button);
}

- (nullable NSButton *)statisticsButton
{
    return self.superview && !self.button.hidden ? self.button : nil;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)stop
{
    self.stopped = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startCount) object:nil];
    [self cancelJob];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    self.waiting = NO;
}

#pragma mark Placing

- (void)placeBelowView:(NSView *)sourceView
{
    NSView *parent = sourceView.superview;
    self.sourceView = sourceView;
    if (!parent)
        return;
    if (!TSSourceStatusBar.shown || self.stopped) {
        [self removeFromSuperview];
        sourceView.frame = parent.bounds;
        return;
    }
    NSRect bar, source;
    BOOL flipped = parent.isFlipped;
    NSDivideRect(parent.bounds, &bar, &source, TSSourceStatusBar.barHeight, flipped ? NSMaxYEdge : NSMinYEdge);
    self.autoresizingMask = NSViewWidthSizable | (flipped ? NSViewMinYMargin : NSViewMaxYMargin);
    if (self.superview != parent) {
        [self removeFromSuperview];
        [parent addSubview:self positioned:NSWindowAbove relativeTo:sourceView];
    }
    self.frame = bar;
    sourceView.frame = source;
    self.needsDisplay = YES;
    [self invalidateContent];
    if (self.updateEncoding)
        self.updateEncoding();
}

- (void)shownDidChange:(NSNotification *)notification
{
    NSView *source = self.sourceView;
    if (source)
        [self placeBelowView:source];
}

#pragma mark Watching

- (void)textStorageDidProcessEditing:(NSNotification *)notification
{
    // Coloring changes only attributes; the numbers stay.
    if (!(self.textStorage.editedMask & NSTextStorageEditedCharacters))
        return;
    [self invalidateContent];
}

- (void)textViewDidChangeSelection:(NSNotification *)notification
{
    [self selectionDidChange];
}

- (void)selectionDidChange
{
    [self schedule];
}

- (void)invalidateContent
{
    self.contentNeedsCount = YES;
    self.contentVersion++;
    [self schedule];
}

- (BOOL)isCounting
{
    return self.waiting || self.job != nil;
}

#pragma mark Counting

// Waits a short moment so that a run of keystrokes or of selection changes is counted once; longer for a long text.
- (void)schedule
{
    if (self.stopped || !self.superview)
        return;
    NSUInteger length = self.textStorage.length;
    NSTimeInterval delay = length >= 1000000 ? 0.25 : length >= 200000 ? 0.1 : 0.03;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startCount) object:nil];
    [self performSelector:@selector(startCount) withObject:nil afterDelay:delay inModes:@[NSRunLoopCommonModes]];
    self.waiting = YES;
}

- (void)cancelJob
{
    if (self.job)
        atomic_store(&self.job->cancelled, true);
    self.job = nil;
}

- (NSArray<NSValue *> *)currentRanges
{
    NSTextView *view = self.activeTextView ? self.activeTextView() : nil;
    if (!view || view.textStorage != self.textStorage)
        view = self.textViews.firstObject;
    return view.selectedRanges ?: @[[NSValue valueWithRange:NSMakeRange(0, 0)]];
}

- (void)startCount
{
    self.waiting = NO;
    NSTextStorage *storage = self.textStorage;
    if (self.stopped || !storage || !self.superview)
        return;
    [self cancelJob];
    TSStatusBarJob *job = [TSStatusBarJob new];
    self.job = job;
    // A copy of the text, so that typing goes on while the copy is counted.
    NSString *text = [storage.string copy];
    NSArray<NSValue *> *ranges = [self currentRanges];
    BOOL content = self.contentNeedsCount;
    NSUInteger version = self.contentVersion;
    TSStatusBarCounts start = self.counts;
    __weak TSSourceStatusBar *weakSelf = self;
    dispatch_async(self.queue, ^{
        TSStatusBarCounts counts = start;
        BOOL done = TSStatusBarCount(text, ranges, content, YES, &counts, ^BOOL{ return atomic_load(&job->cancelled); });
        if (!done)
            return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf finishJob:job counts:counts content:content version:version];
        });
    });
}

- (void)finishJob:(TSStatusBarJob *)job counts:(TSStatusBarCounts)counts content:(BOOL)content version:(NSUInteger)version
{
    if (atomic_load(&job->cancelled) || job != self.job)
        return;
    self.job = nil;
    [self applyCounts:counts content:content version:version];
}

- (void)applyCounts:(TSStatusBarCounts)counts content:(BOOL)content version:(NSUInteger)version
{
    TSStatusBarCounts shown = self.counts;
    if (content) {
        shown.lines = counts.lines;
        shown.characters = counts.characters;
        shown.words = counts.words;
        if (version == self.contentVersion)
            self.contentNeedsCount = NO;
    }
    shown.selectedLines = counts.selectedLines;
    shown.selectedCharacters = counts.selectedCharacters;
    shown.selectedWords = counts.selectedWords;
    shown.location = counts.location;
    shown.line = counts.line;
    shown.column = counts.column;
    self.counts = shown;
    self.needsDisplay = YES;
    [self updateAccessibility];
    [self updateToolTip];
    [self placeButton];
}

- (void)countNow
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startCount) object:nil];
    self.waiting = NO;
    [self cancelJob];
    NSTextStorage *storage = self.textStorage;
    if (!storage)
        return;
    TSStatusBarCounts counts = self.counts;
    TSStatusBarCount([storage.string copy], [self currentRanges], YES, YES, &counts, nil);
    [self applyCounts:counts content:YES version:self.contentVersion];
}

#pragma mark File size

- (void)fileDidChangeAtURL:(NSURL *)fileURL
{
    NSNumber *size = nil;
    NSString *path = fileURL.isFileURL ? fileURL.path : nil;
    if (path) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
        size = attributes[NSFileSize];
    }
    self.fileSize = size;
    self.needsDisplay = YES;
    [self updateAccessibility];
    [self updateToolTip];
    [self placeButton];
}

#pragma mark Drawing

static NSString *TSFormatNumber(NSUInteger value)
{
    return TSStatusBarFormattedNumber(value);
}

// "1,234", followed by " (56)" when the selection holds some; empty while not counted.
static NSString *TSCountValue(NSUInteger whole, NSUInteger selected)
{
    if (whole == NSNotFound)
        return @"";
    NSString *value = TSFormatNumber(whole);
    if (selected != NSNotFound && selected > 0)
        value = [NSString stringWithFormat:@"%@ (%@)", value, TSFormatNumber(selected)];
    return value;
}

static NSString *TSPositionValue(NSUInteger value)
{
    return value == NSNotFound ? @"" : TSFormatNumber(value);
}

static NSFont *TSBarFont(void)
{
    return [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
}

// The label in the secondary color and the value in the primary one, as "Lines: 12".
static NSAttributedString *TSItem(NSString *label, NSString *value)
{
    NSString *format = NSLocalizedString(@"%1$@: %2$@", @"status bar item: a label and its number");
    NSDictionary *labelAttributes = @{NSFontAttributeName: TSBarFont(), NSForegroundColorAttributeName: NSColor.secondaryLabelColor};
    NSDictionary *valueAttributes = @{NSFontAttributeName: TSBarFont(), NSForegroundColorAttributeName: NSColor.labelColor};
    NSMutableAttributedString *item = [NSMutableAttributedString new];
    NSScanner *scanner = [NSScanner scannerWithString:format];
    scanner.charactersToBeSkipped = nil;
    while (!scanner.atEnd) {
        NSString *text = nil;
        if ([scanner scanUpToString:@"%" intoString:&text])
            [item appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:labelAttributes]];
        if ([scanner scanString:@"%1$@" intoString:NULL])
            [item appendAttributedString:[[NSAttributedString alloc] initWithString:label attributes:labelAttributes]];
        else if ([scanner scanString:@"%2$@" intoString:NULL])
            [item appendAttributedString:[[NSAttributedString alloc] initWithString:value attributes:valueAttributes]];
        else if ([scanner scanString:@"%" intoString:NULL])
            [item appendAttributedString:[[NSAttributedString alloc] initWithString:@"%" attributes:labelAttributes]];
    }
    return item;
}

- (NSArray<NSAttributedString *> *)items
{
    TSStatusBarCounts c = self.counts;
    return @[
        TSItem(NSLocalizedString(@"Lines", @"status bar: the number of lines"), TSCountValue(c.lines, c.selectedLines)),
        TSItem(NSLocalizedString(@"Characters", @"status bar: the number of characters"), TSCountValue(c.characters, c.selectedCharacters)),
        TSItem(NSLocalizedString(@"Words", @"status bar: the number of words"), TSCountValue(c.words, c.selectedWords)),
        TSItem(NSLocalizedString(@"Location", @"status bar: the characters before the insertion point"), TSPositionValue(c.location)),
        TSItem(NSLocalizedString(@"Line", @"status bar: the line of the insertion point"), TSPositionValue(c.line)),
        TSItem(NSLocalizedString(@"Column", @"status bar: the column of the insertion point"), TSPositionValue(c.column)),
    ];
}

- (nullable NSAttributedString *)fileSizeItem
{
    if (!self.fileSize)
        return nil;
    NSString *size = [NSByteCountFormatter stringFromByteCount:self.fileSize.longLongValue countStyle:NSByteCountFormatterCountStyleFile];
    return [[NSAttributedString alloc] initWithString:size attributes:@{NSFontAttributeName: TSBarFont(), NSForegroundColorAttributeName: NSColor.labelColor}];
}

// The items that fit, from the left, and whether the file size fits at the right. An item that does not fit whole is
// left out, with all after it, rather than cut.
- (NSArray<NSAttributedString *> *)fittingItems:(NSAttributedString *_Nullable *_Nullable)fileSize
{
    return [self fittingItems:fileSize buttonX:NULL popUpX:NULL];
}

// From the right: the file size, the encoding, the button, then the items from the left; each that does not fit is
// left out.
- (NSArray<NSAttributedString *> *)fittingItems:(NSAttributedString *_Nullable *_Nullable)fileSize buttonX:(CGFloat *)buttonX
                                         popUpX:(CGFloat *)popUpX
{
    CGFloat padding = TSEdgePadding();
    CGFloat room = NSWidth(self.bounds) - 2 * padding;
    CGFloat right = NSWidth(self.bounds) - padding;
    NSAttributedString *size = [self fileSizeItem];
    if (size) {
        if (ceil(size.size.width) <= room) {
            room -= ceil(size.size.width) + TSSizeGap;
            right -= ceil(size.size.width) + TSSizeGap;
        } else
            size = nil;
    }
    if (fileSize)
        *fileSize = size;
    // The encoding comes before the file size while there is room for it (Issue #90).
    CGFloat popUp = self.encodingTitle ? ceil(NSWidth(self.popUp.frame)) : 0;
    BOOL popUpFits = self.encodingTitle && popUp + TSSizeGap <= room;
    if (popUpFits) {
        room -= popUp + TSSizeGap;
        right -= popUp + TSSizeGap;
    }
    if (popUpX)
        *popUpX = popUpFits ? right + TSSizeGap : -1;
    // The button keeps its place before them while there is room for it.
    CGFloat button = ceil(NSWidth(self.button.frame));
    BOOL buttonFits = button + TSSizeGap <= room;
    if (buttonFits)
        room -= button + TSSizeGap;
    if (buttonX)
        *buttonX = buttonFits ? right - button : -1;
    NSMutableArray<NSAttributedString *> *fitting = [NSMutableArray array];
    CGFloat used = 0;
    for (NSAttributedString *item in [self items]) {
        CGFloat width = ceil(item.size.width) + (fitting.count ? TSItemGap : 0);
        if (used + width > room)
            break;
        used += width;
        [fitting addObject:item];
    }
    return fitting;
}

- (NSArray<NSString *> *)visibleItems
{
    return [[self fittingItems:NULL] valueForKey:@"string"];
}

- (NSArray<NSString *> *)allItems
{
    return [[self items] valueForKey:@"string"];
}

- (nullable NSString *)visibleFileSize
{
    NSAttributedString *size = nil;
    [self fittingItems:&size];
    return size.string;
}

- (BOOL)isOpaque
{
    return NO;
}

- (void)drawRect:(NSRect)dirtyRect
{
    NSRect bounds = self.bounds;
    // A hairline between the text and the bar.
    CGFloat scale = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 2;
    CGFloat line = 1 / scale;
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(self.isFlipped ? NSMakeRect(0, 0, NSWidth(bounds), line)
                                            : NSMakeRect(0, NSMaxY(bounds) - line, NSWidth(bounds), line), NSCompositingOperationSourceOver);
    NSAttributedString *size = nil;
    NSArray<NSAttributedString *> *items = [self fittingItems:&size];
    CGFloat height = ceil(TSBarFont().boundingRectForFont.size.height);
    CGFloat y = floor((NSHeight(bounds) - line - height) / 2) + (self.isFlipped ? line : 0);
    CGFloat x = TSEdgePadding();
    for (NSAttributedString *item in items) {
        [item drawAtPoint:NSMakePoint(x, y)];
        x += ceil(item.size.width) + TSItemGap;
    }
    if (size)
        [size drawAtPoint:NSMakePoint(NSMaxX(bounds) - TSEdgePadding() - ceil(size.size.width), y)];
}

- (void)setFrameSize:(NSSize)newSize
{
    [super setFrameSize:newSize];
    self.needsDisplay = YES;
    [self updateToolTip];
    [self placeButton];
}

// The button and the encoding sit before the file size, centered on the text's line; each goes when there is no room
// for it.
- (void)placeButton
{
    CGFloat x = -1, popUpX = -1;
    [self fittingItems:NULL buttonX:&x popUpX:&popUpX];
    [self placeControl:self.button atX:x];
    [self placeControl:self.popUp atX:popUpX];
}

- (void)placeControl:(NSControl *)control atX:(CGFloat)x
{
    control.hidden = x < 0;
    if (x < 0)
        return;
    NSRect frame = control.frame;
    CGFloat scale = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 2;
    CGFloat line = 1 / scale;
    frame.origin = NSMakePoint(x, floor((NSHeight(self.bounds) - line - NSHeight(frame)) / 2) + (self.isFlipped ? line : 0));
    control.frame = frame;
}

- (BOOL)encodingIsLeftOut
{
    CGFloat x = -1;
    [self fittingItems:NULL buttonX:NULL popUpX:&x];
    return self.encodingTitle && x < 0;
}

// When the bar is too narrow for every item, its tool tip lists them all, and the encoding last when it is left out.
- (void)updateToolTip
{
    NSArray<NSString *> *all = self.allItems;
    BOOL encodingLeftOut = [self encodingIsLeftOut];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (self.visibleItems.count < all.count)
        [lines addObjectsFromArray:all];
    if (encodingLeftOut)
        [lines addObject:self.encodingTitle];
    NSString *tip = lines.count ? [lines componentsJoinedByString:@"\n"] : nil;
    if (tip != self.toolTip && ![tip isEqual:self.toolTip])
        self.toolTip = tip;
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)viewDidChangeBackingProperties
{
    [super viewDidChangeBackingProperties];
    self.needsDisplay = YES;
}

- (void)updateAccessibility
{
    NSMutableArray<NSString *> *parts = [[self allItems] mutableCopy];
    if (self.encodingTitle)
        [parts addObject:self.encodingTitle];
    NSString *size = [self fileSizeItem].string;
    if (size)
        [parts addObject:size];
    self.accessibilityValue = [parts componentsJoinedByString:@", "];
}

@end
