// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsThemePreview.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSSyntaxColorScheme.h"
#import "TSSyntaxHighlighter.h"
#import "TSSyntaxTeXScanner.h"
#import "TSThemeSystemColor.h"
#import "TSThemeAlpha.h"
#import "TSColorSupport.h"
#import "TSLayoutManager.h"
#import "TSReverseSyncMark.h"
#import "TSFontSupport.h"

static NSString *const TSThemePreviewSample =
    @"% A comment\n"
    @"\\documentclass[11pt]{article}\n"
    @"\\ExplSyntaxOn \\tl_new:N \\l_my_tl \\ExplSyntaxOff\n"
    @"\\begin{document}\n"
    @"\\section{Theme colors}\n"
    @"Math $(a + b)^2$ and fullwidth \uFF21\uFF22\uFF23.\n"
    @"The current line, \\emph{enclosed in braces}.\n"
    @"The selection and the SyncTeX target.\n"
    @"\tIndex\\index{entry}, footnote\\footnote{Text.}\n"
    @"\\end{document}";
// What each highlight is on says what it is. The insertion point stands after the brace that closes the argument of
// \emph: that line is the current line, and the brace, the one it matches and what they enclose are shown as a source
// shows them when the insertion point moves past a brace.
static NSString *const TSThemePreviewCurrentLine = @"The current line, \\emph{enclosed in braces}.";
static NSString *const TSThemePreviewEnclosed = @"{enclosed in braces}";
static NSString *const TSThemePreviewSelectedWord = @"selection";
static NSString *const TSThemePreviewSyncTarget = @"SyncTeX target";
static NSString *const TSThemePreviewTab = @"\t";

/// The space between the sample and the edges of the popover.
static const NSSize TSThemePreviewInset = {12, 10};

@interface TSSettingsThemePreview ()
@property (readwrite, copy, nullable) NSString *shownTitle;
@property (readwrite, strong, nullable) NSPopover *popover;
@property (readwrite, strong, nullable) NSTextView *shownSample;
/// The theme whose sample a press of the mouse button closed, and the number that press shares with its release.
@property (copy, nullable) NSString *pressClosedTitle;
@property NSInteger pressEventNumber;
@end

@implementation TSSettingsThemePreview

+ (NSString *)sampleText
{
    return TSThemePreviewSample;
}

+ (NSString *)sampleTextWithTeXCharacter:(unichar)character
{
    if (character == '\\') return TSThemePreviewSample;
    return [TSThemePreviewSample stringByReplacingOccurrencesOfString:@"\\" withString:[NSString stringWithCharacters:&character length:1]];
}

+ (CGFloat)largestFontSize
{
    return 24;
}

+ (NSRange)sampleCurrentLineRange
{
    return [TSThemePreviewSample rangeOfString:TSThemePreviewCurrentLine];
}

+ (NSRange)sampleEnclosedRange
{
    return [TSThemePreviewSample rangeOfString:TSThemePreviewEnclosed];
}

+ (NSRange)sampleSelectedRange
{
    return [TSThemePreviewSample rangeOfString:TSThemePreviewSelectedWord];
}

+ (NSRange)sampleSyncRange
{
    return [TSThemePreviewSample rangeOfString:TSThemePreviewSyncTarget];
}

+ (NSRange)sampleTabRange
{
    return [TSThemePreviewSample rangeOfString:TSThemePreviewTab];
}

+ (NSTextView *)sampleViewWithColors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style
{
    // The source font at its own size, which changes how a theme looks, up to a size at which the sample still reads
    // as a whole.
    NSFont *source = style.font ?: TSDefaultDocumentFont(TSDefaultDocumentFontSize);
    CGFloat largest = self.largestFontSize;
    NSFont *font = source.pointSize > largest ? [NSFont fontWithDescriptor:source.fontDescriptor size:largest] ?: source : source;
    NSColor *textColor = style.textColor ?: NSColor.textColor;
    NSAppearance *_Nullable appearance = style.fieldAppearance;
    BOOL dark = NO;
    if (appearance != nil) {
        NSAppearance *known = appearance;
        dark = TSAdvancedFindAppearanceIsDark(known);
    }

    // The commands begin as the source has them and as its scanner, which is given the same character, reads them.
    NSString *text = [self sampleTextWithTeXCharacter:style.texOptions.texCharacter];
    // TextKit 1, as the source: syntax coloring is temporary attributes of the layout manager. The lines are not
    // wrapped, and the view is as large as they are.
    NSTextStorage *storage = [[NSTextStorage alloc] initWithString:text
                                                        attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: textColor}];
    // The source's layout manager, which draws the marker of the tab in the theme's color for invisible characters,
    // whatever the settings for them, in the kind they choose.
    TSLayoutManager *layout = [TSLayoutManager new];
    layout.alwaysShowsTabMarker = YES;
    layout.invisibleCharacterColor = [[TSColorSupport sharedInstance] opaqueColorForKey:@"EditorInvisibleChar" fromDictionary:colors isWindowDark:dark];
    [storage addLayoutManager:layout];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)];
    container.widthTracksTextView = NO;
    container.heightTracksTextView = NO;
    [layout addTextContainer:container];
    [layout ensureLayoutForTextContainer:container];
    NSRect used = [layout usedRectForTextContainer:container];
    NSSize size = NSMakeSize(ceil(NSMaxX(used) + container.lineFragmentPadding) + 2 * TSThemePreviewInset.width,
                             ceil(NSMaxY(used)) + 2 * TSThemePreviewInset.height);

    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height) textContainer:container];
    view.editable = NO;
    view.selectable = NO;
    view.horizontallyResizable = NO;
    view.verticallyResizable = NO;
    view.textContainerInset = TSThemePreviewInset;
    view.drawsBackground = YES;
    view.backgroundColor = style.backgroundColor ?: NSColor.textBackgroundColor;
    view.appearance = appearance;
    // A theme gives the windows of sources an opacity: text and background alike let through what is behind them.
    view.alphaValue = TSThemeWindowAlpha(colors, TSThemeSourceAlphaKey);

    // The colors of commands, comments, $ and brackets, and of the arguments of \index and \footnote.
    TSSyntaxColorScheme *_Nullable scheme = style.scheme;
    if (scheme != nil) {
        TSSyntaxTeXScanner *scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:style.texOptions];
        [[[TSSyntaxHighlighter alloc] initWithTextView:view scanner:scanner scheme:scheme] highlightWholeText];
    }
    // The line with the insertion point has its background with syntax coloring off, too.
    TSSyntaxColorScheme *lineScheme = scheme ?: [[TSSyntaxColorScheme alloc] initWithTheme:colors dark:dark];
    NSRange line = self.sampleCurrentLineRange;
    if (line.location != NSNotFound && lineScheme.activeLineAttributes.count > 0)
        [layout addTemporaryAttributes:lineScheme.activeLineAttributes forCharacterRange:line];
    // The braces matched at the insertion point and what they enclose, braces included, with syntax coloring on, as
    // -[TSDocument highlightBracesAt:] and -highlightContent: show them.
    NSRange enclosed = self.sampleEnclosedRange;
    if (scheme != nil && enclosed.location != NSNotFound && enclosed.length >= 2) {
        TSSyntaxColorScheme *known = scheme;
        if (known.contentHighlightAttributes.count > 0)
            [layout addTemporaryAttributes:known.contentHighlightAttributes forCharacterRange:enclosed];
        if (known.braceHighlightAttributes.count > 0) {
            [layout addTemporaryAttributes:known.braceHighlightAttributes forCharacterRange:NSMakeRange(enclosed.location, 1)];
            [layout addTemporaryAttributes:known.braceHighlightAttributes forCharacterRange:NSMakeRange(NSMaxRange(enclosed) - 1, 1)];
        }
    }
    // The text the reverse sync went to, marked as the source marks it (-[TSDocument applyReverseSyncColorToTextView:]):
    // on the theme's color for it, in black or white, underlined where the mark hardly differs from the background or
    // from the highlight of the active line, which the source's mark is on.
    NSRange synced = self.sampleSyncRange;
    if (synced.location != NSNotFound) {
        TSColorSupport *support = [TSColorSupport sharedInstance];
        NSColor *mark = [support opaqueColorForKey:@"EditorReverseSync" fromDictionary:colors isWindowDark:dark];
        NSColor *markText = TSReverseSyncMarkTextColor(mark, [support opaqueColorForKey:@"EditorText" fromDictionary:colors isWindowDark:dark]);
        NSMutableDictionary<NSAttributedStringKey, id> *marked = [@{NSBackgroundColorAttributeName: mark, NSForegroundColorAttributeName: markText} mutableCopy];
        if (TSReverseSyncMarkIsNear(mark, [support opaqueColorForKey:@"EditorBackground" fromDictionary:colors isWindowDark:dark])
            || TSReverseSyncMarkIsNear(mark, lineScheme.activeLineAttributes[NSBackgroundColorAttributeName])) {
            marked[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleThick);
            marked[NSUnderlineColorAttributeName] = markText;
        }
        [layout addTemporaryAttributes:marked forCharacterRange:synced];
    }
    // The selected word: the selection color as a background of the text, since a selection itself is drawn gray in a
    // view that does not have the keyboard. Under the system's color the text has the system's selected text color.
    NSRange selected = self.sampleSelectedRange;
    if (selected.location != NSNotFound) {
        TSThemeSetSelectionColor(view, style.selectionColor);
        NSMutableDictionary<NSAttributedStringKey, id> *selection = [NSMutableDictionary dictionary];
        for (NSAttributedStringKey key in @[NSBackgroundColorAttributeName, NSForegroundColorAttributeName]) {
            id _Nullable value = view.selectedTextAttributes[key];
            if (value != nil) selection[key] = value;
        }
        [layout addTemporaryAttributes:selection forCharacterRange:selected];
    }
    return view;
}

#pragma mark Popover

// The room the popover leaves around itself: its arrow and edges, and a little of the screen beyond them.
static const CGFloat TSThemePreviewScreenMargin = 32;

+ (NSSize)popoverSizeForSampleSize:(NSSize)size besideRect:(NSRect)anchor inScreenFrame:(NSRect)visible
{
    CGFloat width = MAX(NSMaxX(visible) - NSMaxX(anchor), NSMinX(anchor) - NSMinX(visible)) - TSThemePreviewScreenMargin;
    CGFloat height = NSHeight(visible) - TSThemePreviewScreenMargin;
    return NSMakeSize(MIN(size.width, MAX(width, 160)), MIN(size.height, MAX(height, 120)));
}

+ (NSSize)popoverSizeForSampleSize:(NSSize)size room:(NSSize)room scrollerStyle:(NSScrollerStyle)style
                horizontalScroller:(BOOL *)horizontal verticalScroller:(BOOL *)vertical
{
    BOOL across = size.width > room.width, down = size.height > room.height;
    NSSize shown = NSMakeSize(MIN(size.width, room.width), MIN(size.height, room.height)), popover = shown;
    // Twice: a scroller that makes the popover too large for its room makes the other direction scroll, which may
    // need the room of its own scroller.
    for (NSUInteger pass = 0; pass < 2 && (across || down); pass++) {
        NSSize frame = [NSScrollView frameSizeForContentSize:shown horizontalScrollerClass:across ? NSScroller.class : nil
                                       verticalScrollerClass:down ? NSScroller.class : nil borderType:NSNoBorder
                                                 controlSize:NSControlSizeRegular scrollerStyle:style];
        across = across || frame.width > room.width;
        down = down || frame.height > room.height;
        popover = NSMakeSize(MIN(frame.width, room.width), MIN(frame.height, room.height));
    }
    *horizontal = across;
    *vertical = down;
    return popover;
}

- (void)showTitle:(NSString *)title colors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style
   relativeToRect:(NSRect)rect ofView:(NSView *)view
{
    NSWindow *_Nullable shownIn = view.window;
    if (shownIn == nil) {
        [self close];
        return;
    }
    NSWindow *window = shownIn;
    self.pressClosedTitle = nil;
    NSPopover *popover = self.popover ?: [NSPopover new];
    NSTextView *sample = [TSSettingsThemePreview sampleViewWithColors:colors style:style];
    // The sample at its size, or as much of it as there is room for on the screen, where it scrolls: a large source
    // font may make it larger than the screen.
    NSScreen *_Nullable screen = window.screen ?: NSScreen.mainScreen;
    NSRect anchor = [window convertRectToScreen:[view convertRect:rect toView:nil]];
    NSSize full = sample.frame.size;
    NSSize room = screen == nil ? full : [TSSettingsThemePreview popoverSizeForSampleSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)
                                                                               besideRect:anchor inScreenFrame:screen.visibleFrame];
    NSScrollerStyle scrollerStyle = NSScroller.preferredScrollerStyle;
    BOOL across = NO, down = NO;
    NSSize size = [TSSettingsThemePreview popoverSizeForSampleSize:full room:room scrollerStyle:scrollerStyle
                                                horizontalScroller:&across verticalScroller:&down];
    // The sample stands in a view of that size, with layers, so that its opacity lets the popover show through.
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    content.wantsLayer = YES;
    if (!across && !down) {
        [content addSubview:sample];
    } else {
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:content.bounds];
        scroll.drawsBackground = NO;
        scroll.scrollerStyle = scrollerStyle;
        scroll.hasHorizontalScroller = across;
        scroll.hasVerticalScroller = down;
        scroll.autohidesScrollers = NO;
        scroll.documentView = sample;
        [content addSubview:scroll];
    }
    NSViewController *controller = [NSViewController new];
    controller.view = content;
    popover.behavior = NSPopoverBehaviorTransient;
    popover.delegate = self;
    popover.appearance = sample.appearance;
    popover.contentViewController = controller;
    popover.contentSize = size;
    self.shownSample = sample;
    self.popover = popover;
    self.shownTitle = title;
    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];
}

- (void)moveRelativeToRect:(NSRect)rect ofView:(NSView *)view
{
    NSPopover *_Nullable shown = self.popover;
    if (shown == nil || self.shownTitle == nil) return;
    NSPopover *popover = shown;
    if (view.window == nil) return;
    // Shown again, a popover that is shown moves to the rect given and keeps its content.
    [popover showRelativeToRect:rect ofView:view preferredEdge:NSRectEdgeMaxX];
}

- (void)close
{
    NSPopover *_Nullable popover = self.popover;
    [self forgetSample];
    [popover close];
}

- (void)forgetSample
{
    self.popover = nil;
    self.shownTitle = nil;
    self.shownSample = nil;
}

/// The popover closes by itself at a click outside it, at Escape while it has the keyboard, and when the application
/// or the window is left.
- (void)popoverWillClose:(NSNotification *)notification
{
    NSPopover *_Nullable popover = self.popover;
    if (popover == nil || notification.object != popover) return;
    NSEvent *_Nullable event = NSApp.currentEvent;
    if (event != nil && event.type == NSEventTypeLeftMouseDown) {
        self.pressClosedTitle = self.shownTitle;
        self.pressEventNumber = event.eventNumber;
    }
    [self forgetSample];
}

- (BOOL)closedTitle:(NSString *)title atPressOfEvent:(nullable NSEvent *)event
{
    NSString *_Nullable closed = self.pressClosedTitle;
    if (closed == nil || event == nil) return NO;
    if (event.type != NSEventTypeLeftMouseDown && event.type != NSEventTypeLeftMouseUp) return NO;
    return event.eventNumber == self.pressEventNumber && [closed isEqualToString:title];
}

@end
