// SPDX-License-Identifier: GPL-2.0-or-later
// TSConsoleButtonRow.h
//
// The row of buttons along the top of a console: the console of a document
// (Goto Error, the Finder button, Abort, Trash Aux Files) and the Experiment
// console (Stop Experiment).
//
// On macOS 26 and later the buttons are rounded Liquid Glass buttons as large as
// the row of the nib allows: the row keeps the height of the square bars, the
// buttons stand 3 points inside it at the top and the bottom, as clear of the
// title bar as of the output, 2 points from the sides and 4 points apart, so the
// output keeps its height. One group starts at the left edge, the other at the
// right edge. A button is as wide as the English bar of its command, or as its
// title if that is wider; when the window is narrower than that, the buttons give
// up the extra width, down to their titles, so the window can still be made as
// narrow as before. On earlier systems the buttons stay the square bars of the nib.

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

// The button at each edge gives up, at the smallest width, the point by which the sides grew from 1 to 2
// points, so the window can still be made as narrow as before; its title keeps the button's own margins.
static const CGFloat TSConsoleGlassEdgeGiveBack = 1;
static const CGFloat TSConsoleGlassInset = 2, TSConsoleGlassTopInset = 3, TSConsoleGlassBottomInset = 3, TSConsoleGlassSpacing = 4, TSConsoleGlassGroupGap = 12;

static inline BOOL TSConsoleUsesGlassButtons(void)
{
    if (@available(macOS 26.0, *)) return YES;
    return NO;
}

// The Finder button: ".log" and then the Finder, which selects the log file in the
// Finder. The Finder is the one-color symbol of Show in Finder on macOS 26 and
// later, the color icon of the application before.
static inline void TSConfigureConsoleFinderButton(NSButton *finder)
{
    NSImage *image = nil;
    if (TSConsoleUsesGlassButtons()) {
        NSImage *symbol = [NSImage imageWithSystemSymbolName:@"finder" accessibilityDescription:nil];
        image = [symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightRegular]];
    }
    if (image == nil) {
        image = [[[NSWorkspace sharedWorkspace] iconForFile:@"/System/Library/CoreServices/Finder.app"] copy];
        image.size = NSMakeSize(18, 18);
    }
    finder.image = image;
    finder.title = @".log";
    finder.imagePosition = NSImageTrailing;
    finder.imageHugsTitle = YES;
    finder.imageScaling = NSImageScaleNone;
}

// The width of the English bar of a command in the console of a document (Base
// TSDocument.nib), which its Liquid Glass button keeps when there is room.
static inline CGFloat TSConsoleBarWidth(NSButton *button)
{
    SEL selector = button.action;
    if (selector == NULL) return 0;
    NSString *action = NSStringFromSelector(selector);
    if ([action isEqual:@"doError:"]) return 123;
    if ([action isEqual:@"abort:"]) return 78;
    if ([action isEqual:@"trashAUXFiles:"]) return 142;
    // Abort and Trash Aux Files as one button keeps the width of the two.
    if ([action isEqual:@"abortAndTrashAUXFiles:"]) return 78 + TSConsoleGlassSpacing + 142;
    return 0;
}

// The row of a console's content view, kept on the view: "leading" and "trailing" (from right
// to left), "least" and "wanted" (the widths of their titles and of their bars, leading then
// trailing) and "height"; and to lay it out again (TSLayoutConsoleGlassRowAgain), "allLeading" and
// "allTrailing" (hidden buttons too), "rowHeight" (the row of the bars) and "nibMinimum" (the
// smallest width of the window before the row was laid out).
// The keys under which a view keeps its row and its observer, and the observer its view. This header is
// included by more than one source file, and a static variable would be a different key in each: a
// selector is the same in the whole process, so the row laid out from one file is found from another.
#define TSConsoleGlassRowKey ((const void *)sel_registerName("TSConsoleGlassRow"))
#define TSConsoleGlassHostKey ((const void *)sel_registerName("TSConsoleGlassHost"))
#define TSConsoleGlassObserverKey ((const void *)sel_registerName("TSConsoleGlassObserver"))

// Places the buttons of the row of host for its width now.
static inline void TSPlaceConsoleGlassRow(NSView *host)
{
    NSDictionary *row = objc_getAssociatedObject(host, TSConsoleGlassRowKey);
    if (row == nil) return;
    NSArray<NSButton *> *rowLeading = row[@"leading"], *rowTrailing = row[@"trailing"];
    NSArray<NSNumber *> *rowLeast = row[@"least"], *rowWanted = row[@"wanted"];
    CGFloat rowHeight = [row[@"height"] doubleValue];
    NSArray<NSButton *> *buttons = [rowLeading arrayByAddingObjectsFromArray:rowTrailing];
    CGFloat fixed = TSConsoleGlassInset * 2, least = 0, wanted = 0;
    for (NSUInteger i = 0; i < buttons.count; i++) { least += rowLeast[i].doubleValue; wanted += rowWanted[i].doubleValue; }
    if (rowLeading.count > 1) fixed += (rowLeading.count - 1) * TSConsoleGlassSpacing;
    if (rowTrailing.count > 1) fixed += (rowTrailing.count - 1) * TSConsoleGlassSpacing;
    if (rowLeading.count && rowTrailing.count) fixed += TSConsoleGlassGroupGap;
    // Between the titles' widths and the bars' widths, as far as the window allows.
    CGFloat share = wanted > least ? MAX(0, MIN(1, (NSWidth(host.bounds) - fixed - least) / (wanted - least))) : 1;
    NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        CGFloat low = rowLeast[i].doubleValue, high = rowWanted[i].doubleValue;
        [widths addObject:@(floor(low + (high - low) * share))];
    }
    CGFloat y = NSHeight(host.bounds) - TSConsoleGlassTopInset - rowHeight;
    CGFloat x = TSConsoleGlassInset;
    NSUInteger i = 0;
    for (NSButton *button in rowLeading) {
        CGFloat width = widths[i++].doubleValue;
        button.frame = NSMakeRect(x, y, width, rowHeight);
        button.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
        x += width + TSConsoleGlassSpacing;
    }
    x = NSWidth(host.bounds) - TSConsoleGlassInset;
    for (NSButton *button in rowTrailing) {
        CGFloat width = widths[i++].doubleValue;
        x -= width;
        button.frame = NSMakeRect(x, y, width, rowHeight);
        button.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
        x -= TSConsoleGlassSpacing;
    }
}

// The class of the object that places the row again when its view changes size: made once at run time,
// so that this header needs no source file of its own.
static inline Class TSConsoleGlassObserverClass(void)
{
    static Class observerClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *name = "TSConsoleGlassRowObserver";
        observerClass = objc_getClass(name);
        if (observerClass) return;
        observerClass = objc_allocateClassPair(NSObject.class, name, 0);
        IMP place = imp_implementationWithBlock(^(id observer, NSNotification *note) {
            NSView *host = objc_getAssociatedObject(observer, TSConsoleGlassHostKey);
            if (host) TSPlaceConsoleGlassRow(host);
        });
        class_addMethod(observerClass, sel_registerName("placeConsoleRow:"), place, "v@:@");
        objc_registerClassPair(observerClass);
    });
    return observerClass;
}

// Lays out leading (left to right) and trailingRightToLeft as Liquid Glass buttons in the
// top rowHeight points of host and places them again whenever host changes its size. The
// window cannot be made narrower than the titles of the two groups with
// TSConsoleGlassGroupGap between them, nor narrower than it could before.
API_AVAILABLE(macos(26.0))
static inline void TSLayoutConsoleGlassButtons(NSView *host, NSArray<NSButton *> *leading, NSArray<NSButton *> *trailingRightToLeft, CGFloat rowHeight)
{
    NSMutableArray<NSNumber *> *least = [NSMutableArray array], *wanted = [NSMutableArray array];
    CGFloat needed = TSConsoleGlassInset * 2;
    for (NSButton *button in [leading arrayByAddingObjectsFromArray:trailingRightToLeft]) {
        button.bezelStyle = NSBezelStyleGlass;
        button.borderShape = NSControlBorderShapeRoundedRectangle;
        button.bordered = YES;
        button.controlSize = NSControlSizeRegular;
        CGFloat title = ceil(button.fittingSize.width);
        BOOL edge = button == leading.firstObject || button == trailingRightToLeft.firstObject;
        CGFloat smallest = title - (edge ? TSConsoleGlassEdgeGiveBack : 0);
        [least addObject:@(smallest)];
        [wanted addObject:@(MAX(title, TSConsoleBarWidth(button)))];
        needed += smallest;
    }
    if (leading.count > 1) needed += (leading.count - 1) * TSConsoleGlassSpacing;
    if (trailingRightToLeft.count > 1) needed += (trailingRightToLeft.count - 1) * TSConsoleGlassSpacing;
    if (leading.count && trailingRightToLeft.count) needed += TSConsoleGlassGroupGap;
    NSDictionary *previous = objc_getAssociatedObject(host, TSConsoleGlassRowKey);
    BOOL first = previous == nil;
    NSWindow *window = host.window;
    BOOL ownsWindow = window && host == window.contentView;
    id nibMinimum = previous[@"nibMinimum"] ?: (ownsWindow ? @(window.contentMinSize.width) : @0);
    objc_setAssociatedObject(host, TSConsoleGlassRowKey, @{@"leading": leading, @"trailing": trailingRightToLeft, @"least": least, @"wanted": wanted,
                                                           @"height": @(rowHeight - TSConsoleGlassTopInset - TSConsoleGlassBottomInset),
                                                           @"allLeading": previous[@"allLeading"] ?: leading, @"allTrailing": previous[@"allTrailing"] ?: trailingRightToLeft,
                                                           @"rowHeight": @(rowHeight), @"nibMinimum": nibMinimum}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (first) {
        // The view keeps the observer, and the observer is registered by selector, which the notification
        // center lets go of by itself when the observer is freed: so the registration ends with the view.
        id observer = [TSConsoleGlassObserverClass() new];
        objc_setAssociatedObject(observer, TSConsoleGlassHostKey, host, OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(host, TSConsoleGlassObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        host.postsFrameChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:observer selector:sel_registerName("placeConsoleRow:") name:NSViewFrameDidChangeNotification object:host];
    }
    if (ownsWindow) {
        NSSize minimum = window.contentMinSize, maximum = window.contentMaxSize;
        window.contentMinSize = NSMakeSize(MAX([nibMinimum doubleValue], needed), minimum.height);
        if (maximum.width < window.contentMinSize.width) window.contentMaxSize = NSMakeSize(window.contentMinSize.width, maximum.height);
        NSSize size = host.bounds.size;
        if (size.width < needed) [window setContentSize:NSMakeSize(needed, size.height)];
    }
    TSPlaceConsoleGlassRow(host);
}

// The console of a document, loaded from TSDocument.nib in any language, with the
// Finder button already added right of Goto Error: on macOS 26 and later the buttons
// along its top edge become Liquid Glass buttons in the row of the bars, those held
// to the left edge leading and those held to the right edge trailing.
static inline void TSLayoutConsoleButtonRow(NSWindow *console)
{
    if (!TSConsoleUsesGlassButtons()) return;
    if (@available(macOS 26.0, *)) {
        NSView *host = console.contentView;
        NSMutableArray<NSButton *> *leading = [NSMutableArray array], *trailing = [NSMutableArray array];
        CGFloat top = NSHeight(host.bounds), rowBottom = top;
        for (NSView *view in host.subviews) {
            if (![view isKindOfClass:NSButton.class] || [view isKindOfClass:NSPopUpButton.class] || view.hidden) continue;
            NSButton *button = (NSButton *)view;
            if (fabs(NSMaxY(button.frame) - top) > 1.5) continue;
            rowBottom = MIN(rowBottom, NSMinY(button.frame));
            NSAutoresizingMaskOptions mask = button.autoresizingMask & (NSViewMinXMargin | NSViewMaxXMargin);
            BOOL right = mask == NSViewMinXMargin || (mask != NSViewMaxXMargin && NSMidX(button.frame) >= NSMidX(host.bounds));
            [(right ? trailing : leading) addObject:button];
        }
        // The bars reach a point above the window: the row is what shows of them.
        CGFloat rowHeight = top - rowBottom;
        if (rowHeight <= 0) return;
        [leading sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) { return NSMinX(a.frame) < NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
        [trailing sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) { return NSMinX(a.frame) > NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
        TSLayoutConsoleGlassButtons(host, leading, trailing, rowHeight);
    }
}

// Adds the Finder button right of Goto Error (the button whose action is gotoAction) in the
// console of a document, once: ".log" and the Finder, with title as its help tag and VoiceOver
// name. On macOS 26 and later the row then becomes Liquid Glass buttons; on earlier systems the
// Finder button is a square bar like its neighbours, which overlap by one point, and the window
// grows by its width.
static inline NSButton *TSAddConsoleFinderButton(NSWindow *console, id target, SEL action, SEL gotoAction, NSString *title)
{
    NSView *host = console.contentView;
    NSButton *gotoError = nil;
    for (NSView *view in host.subviews) {
        if (![view isKindOfClass:NSButton.class]) continue;
        NSButton *button = (NSButton *)view;
        if (button.action == action) return button;
        if (button.action == gotoAction) gotoError = button;
    }
    if (gotoError == nil) return nil;
    NSButton *finder = [NSButton buttonWithTitle:@".log" target:target action:action];
    finder.buttonType = NSButtonTypeMomentaryPushIn;
    finder.bezelStyle = gotoError.bezelStyle;
    finder.bordered = YES;
    finder.font = gotoError.font;
    TSConfigureConsoleFinderButton(finder);
    finder.toolTip = title;
    finder.accessibilityLabel = title;
    CGFloat width = MAX(NSHeight(gotoError.frame) + 8, ceil(finder.fittingSize.width));
    finder.frame = NSMakeRect(NSMaxX(gotoError.frame) - 1, NSMinY(gotoError.frame), width, NSHeight(gotoError.frame));
    finder.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    [host addSubview:finder positioned:NSWindowAbove relativeTo:gotoError];
    if (TSConsoleUsesGlassButtons()) {
        TSLayoutConsoleButtonRow(console);
        return finder;
    }
    NSSize minimum = console.minSize;
    minimum.width += width - 1;
    console.minSize = minimum;
    if (NSWidth(console.frame) < minimum.width) {
        NSRect frame = console.frame;
        frame.size.width = minimum.width;
        [console setFrame:frame display:NO];
    }
    return finder;
}

// Lays out the row of host again with the buttons of its row that are not hidden now, after one has
// been hidden or shown or has changed its title.
API_AVAILABLE(macos(26.0))
static inline void TSLayoutConsoleGlassRowAgain(NSView *host)
{
    NSDictionary *row = objc_getAssociatedObject(host, TSConsoleGlassRowKey);
    if (row == nil) return;
    NSPredicate *shown = [NSPredicate predicateWithBlock:^BOOL(NSButton *button, NSDictionary *bindings) { return !button.hidden; }];
    TSLayoutConsoleGlassButtons(host, [row[@"allLeading"] filteredArrayUsingPredicate:shown], [row[@"allTrailing"] filteredArrayUsingPredicate:shown], [row[@"rowHeight"] doubleValue]);
}

// Enables or disables the buttons of the console whose action is action.
static inline void TSSetConsoleButtonEnabled(NSWindow *console, SEL action, BOOL enabled)
{
    for (NSView *view in console.contentView.subviews)
        if ([view isKindOfClass:NSButton.class] && ((NSButton *)view).action == action)
            ((NSButton *)view).enabled = enabled;
}

#define TSConsoleAbortTitleKey ((const void *)sel_registerName("TSConsoleAbortTitle"))

// Abort and Trash Aux Files of the console of a document as one button (combined) or as two, the
// buttons whose actions are abortAction and trashAction, once the row is laid out. The one button is
// the Abort button, titled combinedTitle, whose action is combinedAction; Trash Aux Files is hidden.
// On macOS 26 and later the row is laid out again, the one button as wide as the two; on earlier
// systems the bar of Abort covers the bar of Trash Aux Files. Called again, it changes the row at once.
static inline void TSSetConsoleAbortTrashCombined(NSWindow *console, BOOL combined, NSString *combinedTitle, SEL abortAction, SEL trashAction, SEL combinedAction)
{
    NSView *host = console.contentView;
    NSButton *abort = nil, *trash = nil;
    for (NSView *view in host.subviews) {
        if (![view isKindOfClass:NSButton.class]) continue;
        NSButton *button = (NSButton *)view;
        if (button.action == abortAction || button.action == combinedAction) abort = button;
        else if (button.action == trashAction) trash = button;
    }
    if (abort == nil || trash == nil || (abort.action == combinedAction) == combined) return;
    if (combined) {
        // The title of the nib and the width of its bar, for when the buttons part again.
        objc_setAssociatedObject(abort, TSConsoleAbortTitleKey, @{@"title": abort.title, @"width": @(NSWidth(abort.frame))}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        abort.title = combinedTitle;
        abort.action = combinedAction;
        if (!TSConsoleUsesGlassButtons()) abort.frame = NSUnionRect(abort.frame, trash.frame);
        trash.hidden = YES;
    } else {
        NSDictionary *saved = objc_getAssociatedObject(abort, TSConsoleAbortTitleKey);
        abort.title = saved[@"title"] ?: abort.title;
        abort.action = abortAction;
        if (!TSConsoleUsesGlassButtons() && saved) {
            NSRect frame = abort.frame;
            frame.size.width = [saved[@"width"] doubleValue];
            abort.frame = frame;
        }
        trash.hidden = NO;
    }
    if (@available(macOS 26.0, *)) TSLayoutConsoleGlassRowAgain(host);
}
