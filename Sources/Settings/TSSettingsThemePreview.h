// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
@class TSAdvancedFindFieldStyle;
NS_ASSUME_NONNULL_BEGIN

/// Settings › Themes: a look at a theme without choosing it for a window. A popover beside the theme's row shows a
/// short LaTeX source as a source window shows it with the theme: the text, background and selection colors, the
/// syntax colors and the line with the insertion point, in the source font, at the opacity the theme gives source
/// windows. The preview reads no settings and no theme files: it is given the theme's colors and how the source shows
/// them.
@interface TSSettingsThemePreview : NSObject <NSPopoverDelegate>

/// The source shown, the same for every theme and in every language.
@property (class, readonly, copy) NSString *sampleText;
/// The same as a source has it whose commands begin with `character`: a backslash, or a yen sign with the Japanese
/// encodings that have one in its place.
+ (NSString *)sampleTextWithTeXCharacter:(unichar)character;
/// The largest size of the sample's font: a larger source font is shown at this size.
@property (class, readonly) CGFloat largestFontSize;
/// In either text: the line shown as the one with the insertion point (without its line break), the braces shown as
/// matched at the insertion point with what they enclose (braces included), the word shown as selected, the words
/// shown as where a reverse sync went, and the tab shown with its marker. Each says what it shows.
@property (class, readonly) NSRange sampleCurrentLineRange;
@property (class, readonly) NSRange sampleEnclosedRange;
@property (class, readonly) NSRange sampleSelectedRange;
@property (class, readonly) NSRange sampleSyncRange;
@property (class, readonly) NSRange sampleTabRange;

/// The size of the popover for a sample of `size` beside `anchor` (in screen coordinates) on a screen whose visible
/// frame is `visible`: the sample's own size, or as much of it as there is room for on the wider side of the anchor
/// and in the height of the screen. A sample larger than that scrolls in the directions it is larger.
+ (NSSize)popoverSizeForSampleSize:(NSSize)size besideRect:(NSRect)anchor inScreenFrame:(NSRect)visible;
/// The size of the popover for a sample of `size` with `room` for it, and the scrollers it then needs: scrollers that
/// take room from what they show (legacy ones) make the popover larger by their size where there is room, and where
/// there is none the other direction scrolls too.
+ (NSSize)popoverSizeForSampleSize:(NSSize)size room:(NSSize)room scrollerStyle:(NSScrollerStyle)style
                horizontalScroller:(BOOL *)horizontal verticalScroller:(BOOL *)vertical;

/// A view of the sample in a theme's colors, as large as the sample with its margins: it does not scroll, and its
/// text cannot be edited or selected. `colors` is the theme (a dictionary of Themes/*.plist) and `style` how the
/// source shows it: the font (at its own size, up to largestFontSize), the text, background and selection colors, the
/// syntax colors, none when the style has none, and the character that commands begin with. The view has the light or
/// dark appearance of the theme's background, and the opacity the theme gives the windows of sources (SourceAlpha).
/// The line with the insertion point has its color, and with syntax colors, the braces matched at the insertion point
/// have theirs, and what they enclose is on its background. The text a reverse sync went to is marked as the source
/// marks it, and the tab has its marker in the theme's color for invisible characters, whatever the settings for them.
+ (NSTextView *)sampleViewWithColors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style;

/// The theme whose sample is shown; nil while none is.
@property (readonly, copy, nullable) NSString *shownTitle;
/// The popover of the sample shown; nil while none is.
@property (readonly, strong, nullable) NSPopover *popover;
/// The view of the sample shown, in the popover; nil while none is.
@property (readonly, strong, nullable) NSTextView *shownSample;

/// Shows the sample of the theme `title` at the trailing side of `rect` in `view`, in place of the sample shown, if
/// any, in the same popover. The sample is made anew from `colors` each time it is asked for: a sample that is to stay
/// as it is is not asked for again. A view that is in no window shows nothing.
- (void)showTitle:(NSString *)title colors:(NSDictionary<NSString *, id> *)colors style:(TSAdvancedFindFieldStyle *)style
   relativeToRect:(NSRect)rect ofView:(NSView *)view;
/// Moves the sample shown, as it is, to the trailing side of `rect` in `view`: the row it stands beside has moved.
/// Nothing happens while no sample is shown.
- (void)moveRelativeToRect:(NSRect)rect ofView:(NSView *)view;
- (void)close;

/// Whether the sample of `title` was closed by the press of the mouse button that `event` (the press or its release)
/// belongs to: a press outside the popover closes it before the click reaches what was pressed.
- (BOOL)closedTitle:(NSString *)title atPressOfEvent:(nullable NSEvent *)event;

@end

NS_ASSUME_NONNULL_END
