// SPDX-License-Identifier: GPL-2.0-or-later
// How the LaTeX Panel's buttons are sized, for the panel and the settings alike: the cells of a group of words are
// as wide as their widest title needs, between the compiled panel's width and 180 points (or what the screen leaves
// for the group), with room in the corner of a button with other shapes for its chevron; a title that does not fit
// is set smaller (the symbols and accents, down to 9 points) or loses its middle. The Document page takes the cells
// of the Functions buttons as they are.
#import <Cocoa/Cocoa.h>

@class TSLaTeXPanelCatalog;

NS_ASSUME_NONNULL_BEGIN

/// The side of the corner of a button with other shapes, where its chevron is and a click opens their menu.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelVariantCorner;
/// The space between two buttons.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelCellSpacing;
/// The widest a button of words is made for its title: \subsubsection* and the longest words of the compiled panels fit.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelLongestWord;
/// The widest the titles TeXShop comes with make a page of words: a longer one loses its middle, so that the panel is
/// not wider than it need be. A title the user has given widens the page as before.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelWidestWordGroup;
/// The smallest size a title of a symbol or accent is set in before its middle is left out.
FOUNDATION_EXPORT const CGFloat TSLaTeXPanelSmallestTitleSize;
/// Posted (object nil) when the screen the panel and the settings measure by is found to be another one, or the same
/// screen with another size: after the panel is shown, hidden, closed or moved, or the screens change.
FOUNDATION_EXPORT NSNotificationName const TSLaTeXPanelReferenceScreenDidChangeNotification;
/// Posted (object nil) when panelOpen changes.
FOUNDATION_EXPORT NSNotificationName const TSLaTeXPanelOpenDidChangeNotification;

/// How the LaTeX Panel's window holds its two rows (a segmented control above a group of buttons) on a screen: each
/// group whole, or scrolled sideways in a place as wide as the screen allows; and when even that window is larger than
/// the screen, everything in one scroll view in a window the screen holds.
@interface TSLaTeXPanelFit : NSObject
- (instancetype)init NS_UNAVAILABLE;
/// The size of the window's content.
@property (readonly) NSSize contentSize;
/// Whether all of the content scrolls, in a document of `documentSize`; when not, `documentSize` is `contentSize`.
@property (readonly) BOOL scrollsWhole;
@property (readonly) NSSize documentSize;
/// For each row, whether its group scrolls sideways; the place of the group is then the width of the rows, less
/// than the group's, and as much higher as a scroller is.
@property (readonly, copy) NSArray<NSNumber *> *groupScrolls;
/// The width the rows are laid out in: the document's less its margins.
@property (readonly) CGFloat rowWidth;
@end

@interface TSLaTeXPanelLayout : NSObject

/// What a title asks of the width of a cell of a group of words: its width in `font` rounded up and 16 points, and 11
/// more when its button has other shapes (the corner of the chevron).
+ (CGFloat)candidateWidthOfTitle:(NSString *)title font:(NSFont *)font hasVariant:(BOOL)hasVariant;
/// The width of every cell of a group of words: the largest of `leastWidth`, `floorWidth` and the candidates (each
/// what a title shown asks, candidateWidthOfTitle:font:hasVariant:), at most the larger of `leastWidth` and 180 points;
/// then no wider than lets `columns` cells and their spacing fit in `maximumGroupWidth`, but never below `leastWidth`.
/// The floor is taken at most widestDefaultTitleWidthForColumns:.
/// The widest cell the titles TeXShop comes with ask for in a page of `columns` columns (TSLaTeXPanelWidestWordGroup):
/// the candidate of a button whose content is not changed is taken at most this.
+ (CGFloat)widestDefaultTitleWidthForColumns:(NSInteger)columns;
+ (CGFloat)cellWidthForCandidates:(NSArray<NSNumber *> *)candidates floorWidth:(CGFloat)floorWidth leastWidth:(CGFloat)leastWidth
						  columns:(NSInteger)columns maximumGroupWidth:(CGFloat)maximumGroupWidth;
/// The floor of the width of the cells of a group of words: what the short title (TitleBase) of every shape its buttons
/// come with asks (candidateWidthOfTitle:font:hasVariant: in the system font, the chevron's 11 points for a button that
/// comes with two shapes or more), chosen or not. Fixed by the catalog: the shapes chosen, removed or edited later do not
/// lower it. 0 for a group that is not of words, and for the Document page (it takes the cells of Functions).
+ (CGFloat)floorWidthOfGroup:(NSString *)group catalog:(TSLaTeXPanelCatalog *)catalog;
/// The width a title has in a cell: all of it, less the corner of the chevron for a button with other shapes.
+ (CGFloat)titleWidthInCellWidth:(CGFloat)cellWidth hasVariant:(BOOL)hasVariant;
/// The font of a title in a cell of fixed width: `font`, or smaller down to 9 points until the title fits.
+ (NSFont *)fontForTitle:(NSString *)title font:(NSFont *)font width:(CGFloat)width;
/// The width of a group of cells.
+ (CGFloat)groupWidthOfCellWidth:(CGFloat)cellWidth columns:(NSInteger)columns;

/// Labels a segment with `title` as `label` puts it (with a count of buttons, say), the end of the title left out when the
/// segments would be wider than `width` together; the whole title is then the segment's tooltip.
+ (void)labelSegment:(NSInteger)segment ofControl:(NSSegmentedControl *)control title:(NSString *)title width:(CGFloat)width
			   using:(NSString *(NS_NOESCAPE ^)(NSString *title))label;
/// The first `length` characters of a longer title and "…"; the title itself when it is not longer.
+ (NSString *)title:(NSString *)title shortenedToLength:(NSUInteger)length;

/// The space between the panel's edges and what it holds.
+ (CGFloat)panelMargin;
/// The panel's window, kept weakly while it is made (the panel sets it): the screen the panel and the settings measure by.
@property (class, nullable) NSWindow *panelWindow;
/// Whether the panel is shown, as the screen to measure by goes: set by the panel alone, YES while it is open (from
/// Window › LaTeX Panel… or a source window coming to the front, until a Preview comes to the front or it begins to
/// close), TeXShop is active and the panel is on the active Space; NO while TeXShop is inactive and AppKit hides it, or
/// while it is left on another Space, though it stays open. Never taken from its window being visible, as it still is
/// while it closes; covered by other windows, it is still shown. While NO, the panel is neither kept on a screen nor is
/// its place kept.
@property (class) BOOL panelShown;
/// Whether the panel is open on the screen now (not while a Preview in front has put it away, though it comes back
/// with a source window), as the panel sets it; TSLaTeXPanelOpenDidChangeNotification (object nil) is posted when it
/// changes. Settings › LaTeX Panel names its button Show LaTeX Panel or Hide LaTeX Panel by it.
@property (class) BOOL panelOpen;
/// The screen the panel and the settings measure by: the one the panel overlaps most while it is shown (panelShown);
/// else the one holding the place kept for it (`origin`, PanelOriginX and PanelOriginY); else the main screen.
+ (nullable NSScreen *)referenceScreenWithKeptOrigin:(NSPoint)origin;
/// Finds the screen to measure by again and, when it is not the one found last (or its size has changed since, or
/// none was found before), posts TSLaTeXPanelReferenceScreenDidChangeNotification and returns YES. Only the panel
/// asks, never while it is being laid out; the panel and the settings follow the notice, both laying out again by the
/// screen found.
+ (BOOL)checkReferenceScreenWithKeptOrigin:(NSPoint)origin;
/// The widest a group may be on a screen: its visible width less the panel's margins; unlimited without a screen.
+ (CGFloat)maximumGroupWidthOnScreen:(nullable NSScreen *)screen;
/// The cells of each group as the panel and the settings make them, from what the titles shown on the groups' buttons
/// ask (candidateWidthOfTitle:font:hasVariant:, by group) and the floors of the groups (floorWidthOfGroup:catalog:): the
/// size of a cell of each group by its name. The Document page takes the cells of the Functions buttons. `leastSizes`
/// are the compiled panel's cells.
+ (NSDictionary<NSString *, NSValue *> *)cellSizesForCandidates:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)candidates
														 floors:(NSDictionary<NSString *, NSNumber *> *)floors
													 leastSizes:(NSDictionary<NSString *, NSValue *> *)leastSizes
														columns:(NSDictionary<NSString *, NSNumber *> *)columns
											  maximumGroupWidth:(CGFloat)maximumGroupWidth;
/// The visible part of a screen, as the panel and the settings measure by it; for checks, the one set below.
+ (NSRect)visibleFrameOfScreen:(nullable NSScreen *)screen;
/// For checks: a visible frame used in place of any screen's (nil for the screens' own).
@property (class, nullable, copy) NSValue *visibleFrameForChecks;
/// The height a sideways scroller takes below a group.
+ (CGFloat)scrollerHeight;
/// How the panel fits a screen whose visible part is `visible` (NSZeroSize: no screen, no limit): `groups`, the
/// size of each row's group of buttons; `controls`, the width and height of what is above it (with what is beside
/// it); `spacing`, between them; `frame`, what the window's frame adds to its content. The rows are `margin` apart
/// and from the edges. First every group that is wider than the screen allows scrolls sideways; when that window
/// still is not inside `visible`, everything scrolls instead, in a window as large as `visible` holds.
+ (TSLaTeXPanelFit *)fitGroups:(NSArray<NSValue *> *)groups controls:(NSArray<NSValue *> *)controls spacing:(CGFloat)spacing
						margin:(CGFloat)margin frame:(NSSize)frame visible:(NSSize)visible;
/// The same, the content at least `leastContentWidth` wide when it is not larger than the screen (the width the user
/// has given the panel; the rows are as wide as the content less the margins).
+ (TSLaTeXPanelFit *)fitGroups:(NSArray<NSValue *> *)groups controls:(NSArray<NSValue *> *)controls spacing:(CGFloat)spacing
						margin:(CGFloat)margin frame:(NSSize)frame visible:(NSSize)visible leastContentWidth:(CGFloat)leastContentWidth;
/// Whether the panel's window is put inside the visible part of a screen: only when the screen is larger than the
/// window's frame alone in both directions (`frame`, what the frame adds to the content). Otherwise only its size follows
/// the screen.
+ (BOOL)placesWindowWithFrame:(NSSize)frame inVisible:(NSSize)visible;
/// The groups whose cells are as wide as their titles need (the Document page among them, which takes those of
/// Functions; Chemistry and Numbering of the in-house catalog too).
+ (NSSet<NSString *> *)groupsOfWords;

@end

#pragma mark Pictures

/// The keys of an entry of the generic icons (genericTemplateIcons, genericSymbolIcons).
FOUNDATION_EXPORT NSString *const TSLaTeXPanelIconNameKey;		// the picture's name: tpl-01, sf:doc.text
FOUNDATION_EXPORT NSString *const TSLaTeXPanelIconLabelKey;		// its name for people, as the list has it
FOUNDATION_EXPORT NSString *const TSLaTeXPanelIconCommandKey;	// a template's command, its boxes \B (none for a symbol)
FOUNDATION_EXPORT NSString *const TSLaTeXPanelIconFilterKey;	// a template's command to filter by, as \frac (none for a symbol)
FOUNDATION_EXPORT NSString *const TSLaTeXPanelIconSectionKey;	// the heading of the list it comes under

/// The pictures a button or a shape may name (TSLaTeXPanelFace pictureName, TSLaTeXPanelShape shownPictureName): those
/// of the application's asset catalog, the templates of the generic icons (tpl-01 to tpl-49, in black, drawn white in
/// dark appearance), and SF Symbols (sf:<name>, 17 points in a box 37 points high and at least 30 wide, in black or
/// white as the appearance). For the panel and the settings alike.
@interface TSLaTeXPanelPictures : NSObject
/// The picture of a name, drawn as the appearance it is drawn in asks; nil for no such picture.
+ (nullable NSImage *)pictureNamed:(nullable NSString *)name;
/// The folder of the generic icons: LaTeXPanel/GenericIcons of the application, unless set (for checks).
@property (class, copy, nullable) NSURL *genericIconsFolder;
/// The templates of the generic icons in the order of their list (templates.txt), each with its name, label, command,
/// filter and section.
@property (class, readonly, copy) NSArray<NSDictionary<NSString *, NSString *> *> *genericTemplateIcons;
/// The SF Symbols of the generic icons in the order of their list (sfsymbols.txt), each with its name (sf:<symbol>),
/// label and section.
@property (class, readonly, copy) NSArray<NSDictionary<NSString *, NSString *> *> *genericSymbolIcons;
/// Gives a menu item of a shape (the panel's and the settings' menus of a button's shapes alike) its title and what the
/// shape is for below it. A shape with a picture shows its picture there instead of its title, which VoiceOver still
/// reads, unless nothing tells what it is for; a menu with subtitles draws no image of an item, so the picture is put
/// in the title.
+ (void)setTitle:(NSString *)title picture:(nullable NSString *)name usage:(nullable NSString *)usage ofMenuItem:(NSMenuItem *)item;
/// The size a picture of the given size is shown at in those menus, its width to its height as in the picture: a
/// picture 37 points high (the symbols' height) is shown 24.7 points high, any other picture at the same scale, made
/// smaller still where it would be higher than that or wider than 80 points.
+ (NSSize)menuSizeOfPictureOfSize:(NSSize)size;
@end

NS_ASSUME_NONNULL_END
