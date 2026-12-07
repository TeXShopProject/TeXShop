// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
@class TSAdvancedFindFieldStyle;
NS_ASSUME_NONNULL_BEGIN

/// Settings › Themes: a look at a theme without choosing it for a window. A popover beside the theme's row shows a
/// short LaTeX source as a source window shows it with the theme: the text, background and selection colors, the
/// syntax colors and the line with the insertion point, in the source font. The preview reads no settings and no
/// theme files: it is given the theme's colors and how the source shows them.
@interface TSSettingsThemePreview : NSObject <NSPopoverDelegate>

/// The source shown, the same for every theme and in every language.
@property (class, readonly, copy) NSString *sampleText;
/// In sampleText: the line shown as the one with the insertion point (without its line break), and the word shown as
/// selected.
@property (class, readonly) NSRange sampleCurrentLineRange;
@property (class, readonly) NSRange sampleSelectedRange;

/// A view of the sample in a theme's colors, as large as the sample with its margins: it does not scroll, and its
/// text cannot be edited or selected. `colors` is the theme (a dictionary of Themes/*.plist) and `style` how the
/// source shows it: the font (at 10 to 14 points here), the text, background and selection colors, and the syntax
/// colors, none when syntax coloring is off. The view has the light or dark appearance of the theme's background.
+ (NSTextView *)sampleViewWithColors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style
               highlightsCurrentLine:(BOOL)highlightsCurrentLine;

/// The theme whose sample is shown; nil while none is.
@property (readonly, copy, nullable) NSString *shownTitle;
/// The popover of the sample shown; nil while none is.
@property (readonly, strong, nullable) NSPopover *popover;
/// Puts the popover on screen beside `rect` of `view`. Nil: NSPopover does. A test gives its own, which notes what
/// was asked and shows nothing.
@property (copy, nullable) void (^presenter)(NSPopover *popover, NSRect rect, NSView *view, NSRectEdge edge);

/// Shows the sample of the theme `title` at the trailing side of `rect` in `view`, in place of the sample shown, if
/// any. The sample of the same theme only moves to `rect`. A view that is in no window shows nothing.
- (void)showTitle:(NSString *)title colors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style
    highlightsCurrentLine:(BOOL)highlightsCurrentLine relativeToRect:(NSRect)rect ofView:(NSView *)view;
- (void)close;

/// Whether the sample of `title` was closed by the press of the mouse button that `event` (the press or its release)
/// belongs to: a press outside the popover closes it before the click reaches what was pressed.
- (BOOL)closedTitle:(NSString *)title atPressOfEvent:(nullable NSEvent *)event;

@end

NS_ASSUME_NONNULL_END
