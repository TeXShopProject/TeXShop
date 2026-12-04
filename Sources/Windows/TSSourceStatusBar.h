// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSSourceStatusBar.h
 *
 * The status bar under the source of a document, in the source window and in the source
 * side of the window that shows both. From the left it shows the lines, characters and words
 * of the whole text, each followed by the number in the selection in parentheses when the
 * selection holds some, then the location, line and column of the insertion point; at the
 * right it shows the size of the saved file, and before it the encoding the source is saved in, in a pop-up button. The numbers follow the text view being typed in.
 *
 * Source > Show Status Bar shows or hides the bars of all documents at once; the choice is kept
 * in the defaults (ShowStatusBar, on by default). The numbers are counted on a background queue,
 * a short moment after the text or the selection stops changing (longer for a long text), so
 * typing in a large document does not wait for them.
 */

#import <Cocoa/Cocoa.h>
#import "TSStatusBarCounting.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted when the status bars are shown or hidden.
extern NSNotificationName const TSSourceStatusBarShownDidChangeNotification;

@interface TSSourceStatusBar : NSView

/// Whether the status bars are shown (the ShowStatusBar default).
@property (class, nonatomic) BOOL shown;
/// The height of the bar: taller on macOS 26 and later, whose windows have larger corners.
@property (class, nonatomic, readonly) CGFloat barHeight;

/// A bar for the text of `textStorage`, shown in `textViews` (the parts of the source). `activeTextView` gives the part
/// being typed in; the selection and the insertion point are taken from it.
- (instancetype)initWithTextStorage:(NSTextStorage *)textStorage textViews:(NSArray<NSTextView *> *)textViews
                     activeTextView:(NSTextView *_Nullable (^)(void))activeTextView NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// Puts the bar at the bottom of the superview of `sourceView` and `sourceView` above it, or, while the bars are
/// hidden, takes the bar away and gives `sourceView` the whole superview. Called again whenever `sourceView` moves
/// to another window.
- (void)placeBelowView:(NSView *)sourceView;
/// The text view being typed in changed, or its selection changed in a way the text views do not announce.
- (void)selectionDidChange;
/// The document was read or saved: the size of the file at `fileURL` is read again. nil for a document never saved.
- (void)fileDidChangeAtURL:(nullable NSURL *)fileURL;
/// Stops counting and watching; the document is closing.
- (void)stop;

/// The button that opens Text Statistics, at the right before the file size. Its action calls `showStatistics` with the
/// button. It is left out, with the items, when the bar is too narrow; it is nil then (and while the bar is hidden).
@property (nonatomic, readonly, nullable) NSButton *statisticsButton;
@property (nonatomic, copy, nullable) void (^showStatistics)(NSView *anchor);

/// The encoding pop-up button, between the button and the file size (Issue #90). `title` is the name of `encoding`;
/// `listed` tells whether it is in the menu, where it is then checked; `enabled` is NO when it cannot be chosen.
- (void)setEncoding:(NSStringEncoding)encoding title:(NSString *)title listed:(BOOL)listed enabled:(BOOL)enabled;
/// The items of the encoding menu, asked for once, when the pop-up button is first given an encoding.
@property (nonatomic, copy, nullable) NSArray<NSMenuItem *> *(^encodingMenu)(void);
/// Called with the encoding chosen in the pop-up button; the button keeps showing the encoding it was given.
@property (nonatomic, copy, nullable) void (^chooseEncoding)(NSStringEncoding encoding);
/// Called when the bar is put in a window, shown again or moved, so that the encoding is found again.
@property (nonatomic, copy, nullable) void (^updateEncoding)(void);
/// The title of the encoding pop-up button (nil before it is given one), and the button while it is shown (nil while it
/// is left out for want of room, and while the bar is hidden). For the tests.
@property (nonatomic, readonly, nullable) NSString *encodingTitle;
@property (nonatomic, readonly, nullable) NSPopUpButton *encodingPopUp;

/// The numbers shown, NSNotFound for those not counted yet.
@property (nonatomic, readonly) TSStatusBarCounts counts;
/// The size of the file, or nil when the document has no saved file.
@property (nonatomic, readonly, nullable) NSNumber *fileSize;
/// The items as they are drawn now, in order, and the file size text (nil when not shown). For the tests.
@property (nonatomic, readonly) NSArray<NSString *> *visibleItems;
@property (nonatomic, readonly, nullable) NSString *visibleFileSize;
/// The text of every item, whether or not it fits.
@property (nonatomic, readonly) NSArray<NSString *> *allItems;
/// Counts now, on the calling thread, instead of waiting for the background queue. For the tests.
- (void)countNow;
/// YES while a count is waiting or running.
@property (nonatomic, readonly, getter=isCounting) BOOL counting;

@end

NS_ASSUME_NONNULL_END
