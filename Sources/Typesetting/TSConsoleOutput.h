/*
 * TeXShop - TeX editor for Mac OS
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 */

#import <Cocoa/Cocoa.h>
#include <fcntl.h>

// Console output stays selectable while TeX runs, so that it can be copied.

static inline BOOL TSConsoleHasSelection(NSTextView *view)
{
    for (NSValue *value in view.selectedRanges)
        if (value.rangeValue.length > 0)
            return YES;
    return NO;
}

// Appends at the end, never in place of the selection, so new output cannot
// overwrite text being copied. While text is selected the selection is kept
// and the view does not scroll; otherwise the view follows the output.
// Call on the main thread.
static inline void TSAppendConsoleOutput(NSTextView *view, NSString *text, NSColor *color)
{
    if (text.length == 0)
        return;
    NSArray<NSValue *> *selection = view.selectedRanges;
    BOOL selecting = TSConsoleHasSelection(view);
    NSRange appended = NSMakeRange(view.string.length, text.length);
    [view replaceCharactersInRange:NSMakeRange(appended.location, 0) withString:text];
    if (color != nil)
        [view setTextColor:color range:appended];
    if (selecting)
        [view setSelectedRanges:selection];
    else {
        [view setSelectedRange:NSMakeRange(NSMaxRange(appended), 0)];
        [view scrollRangeToVisible:NSMakeRange(NSMaxRange(appended), 0)];
    }
}

// Writes console input to a process. A process that has quit, or closed its
// input, makes the write fail instead of stopping TeXShop with SIGPIPE; so does
// a handle that has been closed here. Nothing is written unless SIGPIPE is off.
static inline BOOL TSWriteConsoleInput(NSFileHandle *handle, NSData *data, NSError **error)
{
    if (handle == nil || data == nil)
        return NO;
    @try {
        if (fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1) == -1) {
            if (error)
                *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            return NO;
        }
        return [handle writeData:data error:error];
    } @catch (NSException *exception) {
        return NO;
    }
}

// The keys of the placeholder, such as ↩⃣ and s⃣ (a character and U+20E3), are
// drawn at ten elevenths of the size of its text. At the full size the frame of
// ↩⃣ rises above the area the field editor draws in, and its top edge was cut off
// while the empty field had the keyboard. All keys get the smaller size, so that
// their frames stay alike.
//
// The font places the frame around the middle of its character, so the frames of
// ↩⃣, s⃣ and i⃣ would be at different heights. Each key is moved up or down so that
// its frame is centred on the capital letters of the text, whatever the font is.
static inline CGFloat TSConsoleKeyBaselineOffset(NSString *key, NSFont *keyFont, NSFont *textFont)
{
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:key attributes:@{NSFontAttributeName: keyFont}];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    if (line == NULL)
        return 0;
    // The frame encloses the character, so the outline of the line is that of the frame.
    CGRect frame = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CFRelease(line);
    return CGRectIsEmpty(frame) ? 0 : textFont.capHeight / 2 - CGRectGetMidY(frame);
}

static inline NSAttributedString *TSConsolePlaceholderWithSmallerKeys(NSString *placeholder, NSFont *font)
{
    if (placeholder.length == 0 || [placeholder rangeOfString:@"\u20E3"].location == NSNotFound)
        return nil;
    NSFont *textFont = font ?: [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    NSFont *keyFont = [NSFont fontWithDescriptor:textFont.fontDescriptor size:textFont.pointSize * 10.0 / 11.0] ?: textFont;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:placeholder
        attributes:@{NSFontAttributeName: textFont, NSForegroundColorAttributeName: NSColor.placeholderTextColor}];
    [placeholder enumerateSubstringsInRange:NSMakeRange(0, placeholder.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *character, NSRange range, NSRange enclosingRange, BOOL *stop) {
            if ([character rangeOfString:@"\u20E3"].location != NSNotFound)
                [text addAttributes:@{NSFontAttributeName: keyFont,
                    NSBaselineOffsetAttributeName: @(TSConsoleKeyBaselineOffset(character, keyFont, textFont))} range:range];
        }];
    return text;
}

// The moved keys make their line taller. Where the field has just the room for two
// lines, the lines keep the height they have without the moves, so that a wrapped
// placeholder keeps its second line. Larger text shows one line in any case, and
// the taller line leaves room for the top edges of the keys.
static inline void TSShowConsolePlaceholder(NSTextField *field, NSAttributedString *placeholder)
{
    NSMutableAttributedString *text = [placeholder mutableCopy];
    NSRange whole = NSMakeRange(0, text.length);
    [text removeAttribute:NSBaselineOffsetAttributeName range:whole];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.maximumLineHeight = text.size.height;
    text = [placeholder mutableCopy];
    [text addAttribute:NSParagraphStyleAttributeName value:style range:whole];
    field.placeholderAttributedString = text;
    CGFloat oneLine = [field.cell cellSizeForBounds:NSMakeRect(0, 0, 10000, 10000)].height;
    if (oneLine + style.maximumLineHeight > NSHeight(field.bounds))
        field.placeholderAttributedString = placeholder;
}

// Moving the focus away from the input field, for example to select output,
// must not send TeX an empty line. Return and Enter still send the field,
// including an empty response.
static inline void TSConfigureConsoleInput(NSTextField *field)
{
    [(NSTextFieldCell *)field.cell setSendsActionOnEndEditing:NO];
    NSAttributedString *placeholder = TSConsolePlaceholderWithSmallerKeys(field.placeholderString, field.font);
    if (placeholder != nil)
        TSShowConsolePlaceholder(field, placeholder);
}

// Return in the console output answers TeX as Return in an empty input field
// does, so that output can be clicked and read while TeX waits. An unmodified
// Return or Enter in the output text view sends an empty line when the console
// can send input, then moves the focus to the input field and keeps what has
// been typed there, unsent. Return with Shift, Control, Option or Command, and
// Return while the console cannot send, are left to AppKit. Make an instance the
// delegate of the output text view and keep a strong reference to it. The
// sendEmptyLine block reports its own failure, as the input field does.
@interface TSConsoleOutputReturn : NSObject <NSTextViewDelegate>
- (instancetype)initWithInputField:(NSTextField *)field
                           canSend:(BOOL (^)(void))canSend
                     sendEmptyLine:(BOOL (^)(void))sendEmptyLine;
@end
