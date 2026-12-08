// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSAdvancedFindTextView.h"
#import "TSStyledCopy.h"
#import "TSAdvancedFindHighlights.h"
#import "TSAdvancedFindPanelController.h"
#import "TSFindInterface.h"
#import "TSThemeSystemColor.h"

// FindMethodKey and ConvertLFKey of globals.m: the Find sources are built without the rest of TeXShop in the tests.
static NSString *const TSFindMethodKey = @"FindMethod";
static NSString *const TSConvertLFKey = @"ConvertLF";

TSAdvancedFindController *_Nullable TSAdvancedFindControllerForFindMethod(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults integerForKey:TSFindMethodKey] != TSFindMethodAdvancedPanel)
        return nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The text of a document has LF line endings unless ConvertLF is off; then its own line endings are kept.
        TSAdvancedFindController.sharedController.lineEndingHandler = ^NSString *(NSTextView *textView) {
            return [NSUserDefaults.standardUserDefaults boolForKey:TSConvertLFKey] ? @"\n" : nil;
        };
        [TSAdvancedFindController trackTargetTextViews];
    });
    return TSAdvancedFindPanelController.sharedPanelController.findController;
}

@implementation TSAdvancedFindLayoutManager {
    /// Drawing the glyphs where the text of a match shows: in matchTextColor.
    BOOL _drawingMatchText;
    /// The color the selected glyphs drawn now are given where the selection is drawn as a window of the theme's kind
    /// draws it, or nil.
    NSColor *_Nullable _inactiveSelectionTextColor;
}

- (void)drawBackgroundForGlyphRange:(NSRange)glyphsToShow atPoint:(NSPoint)origin
{
    _inactiveSelectionAppearance = nil;
    [super drawBackgroundForGlyphRange:glyphsToShow atPoint:origin];
    [TSAdvancedFindHighlights drawInLayoutManager:self forGlyphRange:glyphsToShow atPoint:origin];
}

// The selection of a view that is not the one in use is drawn as a window of its theme's kind draws it
// (TSThemeFillBackground), by the text color the theme gave the view: its gray here, its selected text color in
// -drawGlyphsForGlyphRange:atPoint:.
- (void)fillBackgroundRectArray:(const NSRect *)rectArray count:(NSUInteger)rectCount forCharacterRange:(NSRange)charRange color:(NSColor *)color
{
    NSTextView *view = self.firstTextView;
    NSColor *_Nullable themeText = [view isKindOfClass:TSAdvancedFindTextView.class] ? ((TSAdvancedFindTextView *)view).themeTextColor : nil;
    NSAppearance *_Nullable appearance = TSThemeFillBackground(view, themeText, color, ^(NSColor *ground) {
        [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:ground];
    });
    if (appearance != nil)
        _inactiveSelectionAppearance = appearance;
}

- (void)drawGlyphsForGlyphRange:(NSRange)glyphsToShow atPoint:(NSPoint)origin
{
    NSTextView *view = self.firstTextView;
    NSColor *_Nullable selectedText = TSThemeInactiveSelectedTextColor(view, _inactiveSelectionAppearance);
    [TSAdvancedFindHighlights drawGlyphsInLayoutManager:self forGlyphRange:glyphsToShow drawing:^(NSRange glyphs, BOOL matchText) {
        self->_drawingMatchText = matchText;
        if (selectedText == nil)
            [super drawGlyphsForGlyphRange:glyphs atPoint:origin];
        else
            TSThemeDrawBySelection(self, view, glyphs, ^(NSRange part, BOOL selected) {
                self->_inactiveSelectionTextColor = selected ? selectedText : nil;
                [super drawGlyphsForGlyphRange:part atPoint:origin];
            });
        self->_inactiveSelectionTextColor = nil;
        self->_drawingMatchText = NO;
    }];
}

- (void)showCGGlyphs:(const CGGlyph *)glyphs positions:(const CGPoint *)positions count:(NSInteger)glyphCount font:(NSFont *)font
          textMatrix:(CGAffineTransform)textMatrix attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes inContext:(CGContextRef)context
{
    if (_drawingMatchText)
        CGContextSetFillColorWithColor(context, TSAdvancedFindHighlights.matchTextColor.CGColor);
    else if (_inactiveSelectionTextColor != nil)
        CGContextSetFillColorWithColor(context, _inactiveSelectionTextColor.CGColor);
    [super showCGGlyphs:glyphs positions:positions count:glyphCount font:font textMatrix:textMatrix attributes:attributes inContext:context];
}

+ (void)installInTextView:(NSTextView *)textView
{
    NSLayoutManager *old = textView.layoutManager;
    if (!old || [old conformsToProtocol:@protocol(TSAdvancedFindHighlightDrawing)])
        return;
    TSAdvancedFindLayoutManager *layout = [self new];
    layout.allowsNonContiguousLayout = old.allowsNonContiguousLayout;
    layout.backgroundLayoutEnabled = old.backgroundLayoutEnabled;
    layout.showsInvisibleCharacters = old.showsInvisibleCharacters;
    layout.showsControlCharacters = old.showsControlCharacters;
    layout.usesFontLeading = old.usesFontLeading;
    layout.delegate = old.delegate;
    // Moves the text storage and every text container of the old layout manager over to the new one.
    [textView.textContainer replaceLayoutManager:layout];
}

@end

@implementation TSAdvancedFindController (TextViews)

static __weak NSTextView *TSTestTargetTextView;
static __weak NSTextView *TSLastTargetTextView;
/// The text view of the row of Find All chosen last, until a window with a find target becomes key.
static __weak NSTextView *TSChosenTextView;

+ (nullable NSTextView *)testTargetTextView
{
    return TSTestTargetTextView;
}

+ (void)setTestTargetTextView:(nullable NSTextView *)textView
{
    TSTestTargetTextView = textView;
}

/// The window's first responder if it is a text view whose find menu goes to the panel (not the panel's own fields).
static NSTextView *_Nullable TSFocusedTarget(NSWindow *_Nullable window)
{
    NSResponder *responder = window.firstResponder;
    return [responder conformsToProtocol:@protocol(TSAdvancedFindTarget)] ? (NSTextView *)responder : nil;
}

+ (void)trackTargetTextViews
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^note)(NSNotification *) = ^(NSNotification *notification) {
            NSWindow *window = notification.object;
            if ([window isKindOfClass:[NSWindow class]])
                [TSAdvancedFindController noteKeyWindowChange:window];
        };
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:nil usingBlock:note];
        [center addObserverForName:NSWindowDidResignKeyNotification object:nil queue:nil usingBlock:note];
        [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSWindow *window = notification.object;
            if ([window isKindOfClass:[NSWindow class]])
                [TSAdvancedFindController noteWindowWillClose:window];
        }];
    });
}

/// A window with a focused find target leaves it as the last target. A window that can be main but has none (the
/// preview, the document with the focus in its PDF) clears it, as the main window's first responder did before. A
/// panel without one (the Advanced Find panel, the Experiment preview) leaves it as it is.
+ (void)noteKeyWindowChange:(NSWindow *)window
{
    NSTextView *target = TSFocusedTarget(window);
    if (target) {
        TSLastTargetTextView = target;
        TSChosenTextView = nil;
    } else if (window.canBecomeMainWindow) {
        TSLastTargetTextView = nil;
        TSChosenTextView = nil;
    }
}

/// Closing the window of the text view of a row ends the hold on it: the panel goes back to the usual target.
+ (void)noteWindowWillClose:(NSWindow *)window
{
    NSTextView *chosen = TSChosenTextView;
    if (chosen && chosen.window == window)
        TSChosenTextView = nil;
}

+ (void)noteChosenTextView:(NSTextView *)textView
{
    NSWindow *window = textView.window;
    if (window.firstResponder != textView && textView.acceptsFirstResponder)
        [window makeFirstResponder:textView];
    TSChosenTextView = textView; // the last target stays: it is what the panel goes back to when this window closes
}

+ (nullable NSTextView *)lastTargetTextView
{
    return TSLastTargetTextView;
}

+ (nullable NSTextView *)targetTextView
{
    if (TSTestTargetTextView)
        return TSTestTargetTextView;
    NSTextView *key = TSFocusedTarget(NSApp.keyWindow);
    if (key)
        return key;
    // After a row of Find All: its text view, or none when it left its window; never another document (a row of a
    // log in a window closed since must not send Replace to the main window).
    NSTextView *chosen = TSChosenTextView;
    if (chosen)
        return chosen.window ? chosen : nil;
    NSTextView *last = TSLastTargetTextView;
    if (last.window.isVisible)
        return last;
    NSResponder *responder = NSApp.mainWindow.firstResponder;
    return [responder isKindOfClass:[NSTextView class]] ? (NSTextView *)responder : nil;
}

- (void)performFindPanelAction:(id)sender inTextView:(NSTextView *)textView
{
    NSInteger tag = [sender respondsToSelector:@selector(tag)] ? [sender tag] : 0;
    [self performAction:(TSAdvancedFindAction)tag inTextView:textView];
}

- (BOOL)validateFindMenuItem:(NSMenuItem *)item inTextView:(NSTextView *)textView
{
    return [self validateAction:(TSAdvancedFindAction)item.tag forTextView:textView];
}

@end

@implementation TSAdvancedFindTextView

/// Made in code; -initWithFrame: (the Experiment output) comes here too. Asking for the layout manager of Apple's text
/// system makes it the TextKit 1 one that TeXShop uses everywhere.
- (instancetype)initWithFrame:(NSRect)frame textContainer:(nullable NSTextContainer *)container
{
    if ((self = [super initWithFrame:frame textContainer:container]))
        [TSAdvancedFindLayoutManager installInTextView:self];
    return self;
}

- (void)awakeFromNib
{
    [super awakeFromNib];
    [TSAdvancedFindLayoutManager installInTextView:self]; // from a nib (the console, the log): the text system is complete now
    // Replace All holds the clip still (#72). The console and the log take no replacing: their clips go on
    // following new output while a document's Replace All holds its own.
    if (!self.refusesReplacing)
        TSAdvancedFindHoldScrollsOf(self);
}

// The theme's text color is the one the view is given; -textColor answers the color of the first character, which in
// the console may be the red of an error.
- (void)setTextColor:(nullable NSColor *)textColor
{
    _themeTextColor = textColor;
    [super setTextColor:textColor];
}

- (nullable TSAdvancedFindController *)findController
{
    return TSAdvancedFindControllerForFindMethod();
}

- (void)performFindPanelAction:(id)sender
{
    TSAdvancedFindController *controller = self.findController;
    if (controller)
        [controller performFindPanelAction:sender inTextView:self];
    else
        [super performFindPanelAction:sender];
}

- (void)performTextFinderAction:(id)sender
{
    TSAdvancedFindController *controller = self.findController;
    if (controller)
        [controller performFindPanelAction:sender inTextView:self];
    else
        [super performTextFinderAction:sender];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    // Copy with Style, for the subclasses that have it (the Experiment source): only where typing goes, with text selected.
    if (TSStyledCopyAction(item.action, NULL, NULL))
        return TSStyledCopyCanCopy(self);
    TSAdvancedFindController *controller = self.findController;
    if (controller && (item.action == @selector(performFindPanelAction:) || item.action == @selector(performTextFinderAction:)))
        return [controller validateFindMenuItem:item inTextView:self];
    return [super validateMenuItem:item];
}

@end

#pragma mark Holding the clip still during Replace All (#72)

/// AppKit scrolls the clip while a replacement is laid out: through `scrollToPoint:` (also from
/// `-[NSScrollView scrollClipView:toPoint:]`), and, when the document's frame narrows, by pulling the origin back into
/// the frame. Every one of those asks `constrainBoundsRect:` where the origin may go, and then applies the answer
/// without passing through the subclass again (measured on macOS 27.2). While a hold is in force, this clip view
/// answers with the origin where it is.
static NSInteger TSScrollHoldCount;
static BOOL TSScrollHoldAllows;

static BOOL TSClipHeld(void)
{
    return TSScrollHoldCount > 0 && !TSScrollHoldAllows;
}

NSInteger TSAdvancedFindScrollHolds(void)
{
    return TSScrollHoldCount;
}

void TSAdvancedFindChangeScrollHolds(NSInteger change)
{
    TSScrollHoldCount = MAX(0, TSScrollHoldCount + change);
}

BOOL TSAdvancedFindAllowHeldScrolls(BOOL allow)
{
    BOOL was = TSScrollHoldAllows;
    TSScrollHoldAllows = allow;
    return was;
}

@interface TSAdvancedFindHoldingClipView : NSClipView
@end

@implementation TSAdvancedFindHoldingClipView
// The clip view keeps its origin inside the document's frame through this. When the frame narrows, it is
// what pulls the origin to the left edge; while held, the origin stays where it is.
- (NSRect)constrainBoundsRect:(NSRect)proposedBounds
{
    NSRect rect = [super constrainBoundsRect:proposedBounds];
    if (TSClipHeld())
        rect.origin = self.bounds.origin;
    return rect;
}
@end

void TSAdvancedFindHoldScrollsOf(NSTextView *textView)
{
    NSScrollView *scroll = textView.enclosingScrollView;
    NSClipView *old = scroll.contentView;
    if (!scroll || old.documentView != textView || [old isKindOfClass:[TSAdvancedFindHoldingClipView class]])
        return;
    TSAdvancedFindHoldingClipView *clip = [[TSAdvancedFindHoldingClipView alloc] initWithFrame:old.frame];
    clip.drawsBackground = old.drawsBackground;
    clip.backgroundColor = old.backgroundColor;
    clip.automaticallyAdjustsContentInsets = old.automaticallyAdjustsContentInsets;
    clip.contentInsets = old.contentInsets;
    clip.postsBoundsChangedNotifications = old.postsBoundsChangedNotifications;
    clip.postsFrameChangedNotifications = old.postsFrameChangedNotifications;
    clip.appearance = old.appearance;
    clip.identifier = old.identifier;
    NSPoint origin = old.bounds.origin;
    scroll.contentView = clip;
    scroll.documentView = textView;
    [clip scrollToPoint:origin];
    [scroll reflectScrolledClipView:clip];
}
