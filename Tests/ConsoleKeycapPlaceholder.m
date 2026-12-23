// The keys in the placeholder of the console's input field (↩⃣ s⃣ x⃣ i⃣) are drawn
// smaller than its text, so that the top edge of ↩⃣ is not cut off once the empty
// field has the keyboard. Their frames are at one height, whatever the font.
// No window is shown.
// Usage: ConsoleKeycapPlaceholder <file of lines "language<TAB>width<TAB>placeholder<TAB>nib">
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSConsoleOutput.h"

// Stands for the document as the owner of its nib; only the input field is kept.
@interface NibOwner : NSObject
@property (strong) NSTextField *texCommand;
@end
@implementation NibOwner
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {}
@end

static int failures, checked;
static void Require(NSString *name, BOOL condition)
{
    if (!condition) { printf("FAIL %s\n", name.UTF8String); failures++; }
}

static NSBitmapImageRep *Snapshot(NSView *view)
{
    [view displayIfNeeded];
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}

// The largest difference of a colour channel, out of 255, between the two pictures
// in the band of the field from its top edge down 4 points.
static NSInteger TopBandDifference(NSBitmapImageRep *a, NSBitmapImageRep *b, NSRect field, NSRect bounds)
{
    CGFloat scale = a.pixelsHigh / NSHeight(bounds);
    NSInteger top = (NSInteger)floor((NSHeight(bounds) - NSMaxY(field)) * scale);
    NSInteger bottom = (NSInteger)ceil((NSHeight(bounds) - NSMaxY(field) + 4) * scale);
    NSInteger left = (NSInteger)floor(NSMinX(field) * scale), right = (NSInteger)ceil(NSMaxX(field) * scale);
    NSInteger worst = 0;
    for (NSInteger y = MAX(top, 0); y < MIN(bottom, a.pixelsHigh); y++)
        for (NSInteger x = MAX(left, 0); x < MIN(right, a.pixelsWide); x++) {
            NSColor *p = [[a colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            NSColor *q = [[b colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            NSInteger d = (NSInteger)lround(255 * MAX(MAX(fabs(p.redComponent - q.redComponent), fabs(p.greenComponent - q.greenComponent)), fabs(p.blueComponent - q.blueComponent)));
            worst = MAX(worst, d);
        }
    return worst;
}

static void CheckField(NSString *language, CGFloat width, NSString *placeholder, NSAppearanceName appearance)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width + 40, 46) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.appearance = [NSAppearance appearanceNamed:appearance];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 5, width, 36)];
    NSTextFieldCell *cell = field.cell;
    cell.controlSize = NSControlSizeSmall; cell.wraps = YES; cell.lineBreakMode = NSLineBreakByWordWrapping;
    cell.bezeled = YES; cell.bezelStyle = NSTextFieldRoundedBezel; cell.editable = YES; cell.selectable = YES;
    field.font = [NSFont messageFontOfSize:11];
    field.placeholderString = placeholder;
    [window.contentView addSubview:field];
    TSConfigureConsoleInput(field);
    NSString *name = [NSString stringWithFormat:@"%@ %.0f %@", language, width, appearance];
    // The field still wraps a long placeholder onto a second line, as the nib sets it.
    Require([name stringByAppendingString:@": wraps"], cell.wraps && !cell.usesSingleLineMode && !cell.isScrollable);

    NSAttributedString *shown = field.placeholderAttributedString;
    Require([name stringByAppendingString:@": placeholder text kept"], [shown.string isEqualToString:placeholder]);
    __block NSUInteger keys = 0;
    [placeholder enumerateSubstringsInRange:NSMakeRange(0, placeholder.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
            CGFloat size = [[shown attribute:NSFontAttributeName atIndex:range.location effectiveRange:NULL] pointSize];
            BOOL key = [character rangeOfString:@"\u20E3"].location != NSNotFound;
            if (key) keys++;
            if (fabs(size - (key ? 10 : 11)) > 0.01) {
                Require([NSString stringWithFormat:@"%@: %@ at %.1f pt", name, character, size], NO);
                *stop = YES;
            }
        }];
    Require([name stringByAppendingString:@": four keys"], keys == 4);
    // The lines are held at their height; nothing else of their layout is set.
    NSMutableParagraphStyle *layout = [[shown attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] mutableCopy];
    Require([name stringByAppendingString:@": height of the lines held"], layout.maximumLineHeight > 0);
    layout.maximumLineHeight = 0;
    Require([name stringByAppendingString:@": layout of the lines unchanged"], [layout isEqual:NSParagraphStyle.defaultParagraphStyle]);
    Require([name stringByAppendingString:@": placeholder colour"],
        [[shown attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] isEqual:NSColor.placeholderTextColor]);

    // Drawn before and after the empty field takes the keyboard: the band at its top must not change.
    NSView *host = window.contentView;
    NSBitmapImageRep *before = Snapshot(host);
    [window makeFirstResponder:field];
    NSBitmapImageRep *after = Snapshot(host);
    name = [name stringByAppendingFormat:@" %.0fx", after.pixelsHigh / NSHeight(host.bounds)];
    NSInteger difference = TopBandDifference(before, after, field.frame, host.bounds);
    Require([NSString stringWithFormat:@"%@: top of the keys kept while editing (difference %ld)", name, (long)difference], difference <= 15);

    // Typing replaces the placeholder as before.
    NSText *editor = [window fieldEditor:NO forObject:field];
    [editor insertText:@"iabc"];
    Require([name stringByAppendingString:@": typed text"], [field.currentEditor.string isEqualToString:@"iabc"]);
    [window makeFirstResponder:nil];
    checked++;
}

// The keys as the placeholder draws them: the tops and the bottoms of their frames are level.
static void CheckKeyHeights(NSString *language, NSString *placeholder, NSFont *font)
{
    NSAttributedString *shown = TSConsolePlaceholderWithSmallerKeys(placeholder, font);
    __block CGFloat lowTop = CGFLOAT_MAX, highTop = -CGFLOAT_MAX, lowBottom = CGFLOAT_MAX, highBottom = -CGFLOAT_MAX;
    [placeholder enumerateSubstringsInRange:NSMakeRange(0, placeholder.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
            if ([character rangeOfString:@"\u20E3"].location == NSNotFound) return;
            NSDictionary *attributes = [shown attributesAtIndex:range.location effectiveRange:NULL];
            NSAttributedString *key = [[NSAttributedString alloc] initWithString:character attributes:@{NSFontAttributeName: attributes[NSFontAttributeName]}];
            CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)key);
            CGRect frame = CGRectOffset(CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds), 0, [attributes[NSBaselineOffsetAttributeName] doubleValue]);
            CFRelease(line);
            lowTop = MIN(lowTop, CGRectGetMaxY(frame)); highTop = MAX(highTop, CGRectGetMaxY(frame));
            lowBottom = MIN(lowBottom, CGRectGetMinY(frame)); highBottom = MAX(highBottom, CGRectGetMinY(frame));
        }];
    Require([NSString stringWithFormat:@"%@ %@ %.0f: keys level (tops differ by %.2f, bottoms by %.2f)", language, font.fontName, font.pointSize,
        highTop - lowTop, highBottom - lowBottom], highTop - lowTop < 0.05 && highBottom - lowBottom < 0.05);
}

// The lowest row, in points from the top of the field, where the placeholder is drawn; -1 for none.
static CGFloat LowestInk(NSString *placeholder, CGFloat width, CGFloat height, BOOL editing)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width + 40, height + 20) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 10, width, height)];
    NSTextFieldCell *cell = field.cell;
    cell.controlSize = NSControlSizeSmall; cell.wraps = YES; cell.lineBreakMode = NSLineBreakByWordWrapping;
    cell.bezeled = YES; cell.bezelStyle = NSTextFieldRoundedBezel; cell.editable = YES; cell.selectable = YES;
    field.font = [NSFont messageFontOfSize:11];
    field.placeholderString = placeholder;
    [window.contentView addSubview:field];
    TSConfigureConsoleInput(field);
    if (editing) [window makeFirstResponder:field];
    NSBitmapImageRep *rep = Snapshot(window.contentView);
    CGFloat scale = rep.pixelsHigh / NSHeight(window.contentView.bounds), lowest = -1;
    // Inside the frame of the field, clear of its rounded corners.
    for (NSInteger y = (NSInteger)(14 * scale); y < (NSInteger)((height + 6.5) * scale); y++)
        for (NSInteger x = (NSInteger)(26 * scale); x < (NSInteger)((width + 10) * scale); x++) {
            NSColor *color = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (color.alphaComponent > 0.3 && color.brightnessComponent < 0.75) { lowest = y / scale - 10; break; }
        }
    [window makeFirstResponder:nil];
    return lowest;
}

// The second line of a wrapped placeholder is drawn whole in the field, as in one with room to spare.
static void CheckWrappedLine(NSString *language, CGFloat width, NSString *placeholder)
{
    for (NSNumber *editing in @[@NO, @YES]) {
        CGFloat shown = LowestInk(placeholder, width, 36, editing.boolValue), whole = LowestInk(placeholder, width, 80, editing.boolValue);
        Require([NSString stringWithFormat:@"%@ %.0f%@: last line kept (drawn down to %.1f of %.1f)", language, width,
            editing.boolValue ? @" editing" : @"", shown, whole], whole > 10 && fabs(shown - whole) <= 1);
    }
}

// With the input field of the document nib, and larger or bolder text too, the top edges of the keys are kept while the empty field has the keyboard.
static void CheckTopEdges(NSString *language, NSTextField *nibField, CGFloat width, NSFont *font)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width + 40, 46) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 5, width, 36)];
    field.cell = [nibField.cell copy];
    field.stringValue = @"";
    field.font = font;
    [window.contentView addSubview:field];
    TSConfigureConsoleInput(field);
    NSBitmapImageRep *before = Snapshot(window.contentView);
    [window makeFirstResponder:field];
    NSBitmapImageRep *after = Snapshot(window.contentView);
    // Inside the frame of the field and right of the insertion point.
    CGFloat scale = after.pixelsHigh / NSHeight(window.contentView.bounds);
    NSInteger worst = 0;
    for (NSInteger y = (NSInteger)(8 * scale); y < (NSInteger)(16 * scale); y++)
        for (NSInteger x = (NSInteger)(35 * scale); x < (NSInteger)((width + 10) * scale); x++) {
            NSColor *p = [[before colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            NSColor *q = [[after colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            worst = MAX(worst, (NSInteger)lround(255 * fabs(p.brightnessComponent - q.brightnessComponent)));
        }
    Require([NSString stringWithFormat:@"%@ %.0f %@ %.0f: top edges kept while editing (difference %ld)", language, width, font.fontName, font.pointSize, (long)worst], worst <= 15);
    [window makeFirstResponder:nil];
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        NSString *list = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *line in [list componentsSeparatedByString:@"\n"]) {
            NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
            if (parts.count != 4) continue;
            for (NSFont *font in @[[NSFont messageFontOfSize:11], [NSFont messageFontOfSize:18], [NSFont boldSystemFontOfSize:11],
                                   [NSFont systemFontOfSize:18 weight:NSFontWeightHeavy], [NSFont fontWithName:@"Menlo" size:11],
                                   [NSFont fontWithName:@"Times New Roman" size:14]])
                CheckKeyHeights(parts[0], parts[2], font);
            NibOwner *owner __attribute__((objc_precise_lifetime)) = [NibOwner new];
            NSArray *objects __attribute__((objc_precise_lifetime)) = nil;
            [[[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:parts[3]] bundle:nil] instantiateWithOwner:owner topLevelObjects:&objects];
            Require([parts[0] stringByAppendingString:@": input field of the nib"], [owner.texCommand.placeholderString isEqualToString:parts[2]]);
            for (NSNumber *size in @[@11, @12, @14, @18, @24])
                for (NSNumber *weight in @[@(NSFontWeightRegular), @(NSFontWeightBold)])
                    for (NSNumber *width in @[@(parts[1].doubleValue), @320])
                        CheckTopEdges(parts[0], owner.texCommand, width.doubleValue, [NSFont systemFontOfSize:size.doubleValue weight:weight.doubleValue]);
            for (NSNumber *width in @[@(parts[1].doubleValue), @320])
                CheckWrappedLine(parts[0], width.doubleValue, parts[2]);
            for (NSNumber *width in @[@(parts[1].doubleValue), @320])
                for (NSAppearanceName appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua])
                    CheckField(parts[0], width.doubleValue, parts[2], appearance);
        }
        // A field without keys keeps its plain placeholder.
        NSTextField *plain = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 36)];
        plain.placeholderString = @"Input to Experiment";
        TSConfigureConsoleInput(plain);
        Require(@"no keys: no attributed placeholder", plain.placeholderAttributedString == nil);
        if (failures) { printf("FAIL: %d problems\n", failures); return 1; }
        printf("PASS: in %d cases the keys of the console placeholder are 10 pt in 11 pt text, at one height, a wrapped second line is kept, and the top of ↩⃣ is kept while the empty field has the keyboard\n", checked);
    }
    return 0;
}
