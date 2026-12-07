// SPDX-License-Identifier: GPL-2.0-or-later
// Character Info. The first version of this popover (2014) was based on CEGlyphPopoverController
// by 1024jp (GPL-2.0-or-later). The file was written anew for TeXShop 6.00 in 2026.
/*
 * TSGlyphPopoverController.h
 *
 * The popover of Source › Character Info: what Unicode says about the selected character,
 * or the numbers and code points of a longer selection.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSGlyphPopoverController : NSViewController
/// Character Info for the characters of `ranges` in `text` (the selected ranges of a text view), counted as the
/// status bar counts the selection, with the code points of every range; nil when the ranges hold no character.
- (nullable instancetype)initWithText:(NSString *)text ranges:(NSArray<NSValue *> *)ranges;
/// Character Info for the characters of `range` in `text`.
- (nullable instancetype)initWithText:(NSString *)text range:(NSRange)range;
/// Character Info for the whole string.
- (nullable instancetype)initWithCharacter:(NSString *)singleString;
- (void)showPopoverRelativeToRect:(NSRect)positioningRect ofView:(NSView *)parentView;
@end

NS_ASSUME_NONNULL_END
