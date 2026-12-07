#!/usr/bin/env python3
"""The selection of a text view that is not the one in use, in a theme whose kind (light or dark) is not the window's.

AppKit fills the selection of a view that is not in use (its window is not the key window, or another view of the
window is) with a gray of its own, light in a light window and dark in a dark one, and leaves the text its colors. The
light text of a dark theme in a light window could not be read on it (1.17 for a text of #DDF1EE), nor the dark text
of a light theme in a dark window (1.43 for #173239). TSThemeInactiveSelectionColor (TSThemeSystemColor.h) gives the
gray of a window of the theme's kind, and the layout managers of the text views fill the selection with it
(TSThemeFillBackground): the selection looks as it does in a window of the theme's kind.

The production code is compiled as it is: the header, TSLayoutManager.m (the source, both parts of a split, the
Experiment source), TSAdvancedFindLayoutManager and -setTextColor: of TSAdvancedFindTextView.m (the console, the log,
the Experiment output; the macro editor's layout manager is a subclass). Text views in windows that are never shown
are drawn into bitmaps, and the pixels of the selection are read: its ground, a character in the text color and a
character in a syntax color. For each bundled theme as it is and with its own selection color (the switch off), two
themes of their own selection color with the texts above, the console colors of the bundled themes, fields of the find
panels in the colors of each of these themes, white text on a middle gray, a middle gray on black, a ground of the dark
gray, a console whose selected output is red and one that begins in red; in a light and a dark window, and in the two
of Increase Contrast; in use, in a window that is not the key window, and with the other view of the window in use
(the other part of a split), in a key window and in one that is not:
- in use, nothing changes: the theme's or the system's selection color, and the text as before;
- not in use, the ground is the gray of a window of the theme's kind (dark where the theme's text is lighter than its
  ground; the text color the theme gave the view, not that of the first character): the window's own where they are
  of one kind, as before, and the other one where they are not;
- where the selected text is white (the system's selection in a dark window, in the view that has the keyboard of its
  window), the gray is the window's own, as before;
- the selected text is drawn as there too: in a light window, a dark theme's selected text in the view that has the
  keyboard of its window, under the system's selection, is white on the dark gray (the syntax colors too, and the red
  of the console), as a dark window draws it; elsewhere the text and the syntax colors keep their own;
- the fields of the Advanced Find panel and of Find in Files of the Same Root sit in a box of the theme's kind
  (-fieldAppearance of TSAdvancedFindFieldStyle.m with TSSyntaxBackgroundIsDark of TSSyntaxColorScheme.m, compiled as
  they are), and so draw the gray of that kind;
- the layout managers set the color of the drawing back as it was given after a fill in the other gray;
- glyphs drawn as one (the "ffi" ligature of "\\office" in Hoefler Text, a character with a combining mark, an emoji of
  a ZWJ sequence, a conjunct of Devanagari) are never split between the parts of a drawing (TSThemeDrawBySelection),
  and are selected where their first character is, in one drawing and glyph by glyph; for a selection of every one or
  two characters, the source and the console draw the same pixels not in use in a light window as in a dark one, where
  AppKit draws the selection of a dark theme itself;
- with "a" selected on each of 2000 lines, drawing a line turns at most two selections into glyphs, at the start, in
  the middle and at the end of the text.
Nothing is shown on screen. --mutations changes key parts of the production code and the test must then fail."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import json, plistlib, re, subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
header = source_file(root, 'TSThemeSystemColor.h').read_text(encoding='utf-8')
layout = source_file(root, 'TSLayoutManager.m').read_text(encoding='latin1')
find = source_file(root, 'TSAdvancedFindTextView.m').read_text(encoding='utf-8')
start = find.index('@implementation TSAdvancedFindLayoutManager {')
find_layout = find[start:find.index('\n@end\n', start) + len('\n@end\n')]
# The settings of the invisible characters, which TSLayoutManager reads (they are all off here).
globals_m = source_file(root, 'globals.m').read_text(encoding='latin1')
marker_keys = re.findall(r'^NSString \*(?:show(?:Space|FullwidthSpace|Tab|NewLine)CharacterKey|(?:Space|FullwidthSpace|Tab|NewLine)CharacterKindKey)\s*=.*?;', globals_m, re.M)
assert len(marker_keys) == 8
# The console, the log and the Experiment output remember the text color the theme gives them.
set_text_color = method(find, '- (void)setTextColor:(nullable NSColor *)textColor\n{')
# The fields of the find panels take the appearance of their theme's kind from their boxes.
style = source_file(root, 'TSAdvancedFindFieldStyle.m').read_text(encoding='utf-8')
field_appearance = method(style, '- (nullable NSAppearance *)fieldAppearance\n{')
# It tells the kind of its theme by the luminance of the ground, as the syntax coloring does.
scheme = source_file(root, 'TSSyntaxColorScheme.m').read_text(encoding='utf-8')
syntax_luminance = method(scheme, 'static CGFloat TSSyntaxLuminance(NSColor *color)\n{')
background_is_dark = method(scheme, 'BOOL TSSyntaxBackgroundIsDark(NSColor *background)\n{')
assert '        field.box.appearance = style.fieldAppearance;' in source_file(root, 'TSAdvancedFindPanelController+Coloring.m').read_text(encoding='utf-8')
assert '    self.findBox.appearance = self.replaceBox.appearance = style.fieldAppearance;' in source_file(root, 'TSTeXRootSearchWindowController.m').read_text(encoding='utf-8')
# The macro editor's layout manager fills grounds as its superclass does.
tokens_header = source_file(root, 'TSMacroContentTokens.h').read_text(encoding='utf-8')
tokens = source_file(root, 'TSMacroContentTokens.m').read_text(encoding='utf-8')
assert '@interface TSMacroContentLayoutManager : TSAdvancedFindLayoutManager' in tokens_header
assert 'fillBackgroundRectArray' not in tokens
# The text views that draw a theme's colors have one of the two layout managers.
assert '\tTSLayoutManager *layoutManager = [[TSLayoutManager alloc] init];' in source_file(root, 'TSTextView.m').read_text(encoding='latin1')
assert '@interface ScrapTextView : TSAdvancedFindTextView' in source_file(root, 'ScrapTextView.h').read_text(encoding='latin1')
assert '[TSAdvancedFindLayoutManager installInTextView:self];' in find

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TSThemeSystemColor.h"
#import "TSLayoutManager.h"
#import "TSAdvancedFindTextView.h"
#import "TSAdvancedFindHighlights.h"
#import "MemoryDefaults.h"
#import <objc/runtime.h>
NSColor *InvisibleColor;
__MARKER_KEYS__
static TSMemoryDefaults *settings;
static id MemoryStandardDefaults(id self, SEL cmd) { return settings; }

__FIND_LAYOUT__

@implementation TSAdvancedFindTextView
__SET_TEXT_COLOR__
@end

// The appearance the boxes of the find fields are given: -fieldAppearance of TSAdvancedFindFieldStyle.
__BACKGROUND_IS_DARK__

@interface FieldStyle : NSObject
@property (nonatomic, nullable) NSColor *backgroundColor;
@end
@implementation FieldStyle
__FIELD_APPEARANCE__
@end

// A window that is never shown; it is the key window when the test says so.
static BOOL KeyWindow;
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (BOOL)isKeyWindow { return KeyWindow; }
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// A layout manager that counts how many ranges of characters it turns into glyphs.
@interface CountingLayoutManager : NSLayoutManager
@property (nonatomic) NSUInteger conversions;
@end
@implementation CountingLayoutManager
- (NSRange)glyphRangeForCharacterRange:(NSRange)range actualCharacterRange:(NSRangePointer)actual
{
    self.conversions++;
    return [super glyphRangeForCharacterRange:range actualCharacterRange:actual];
}
@end

// The parts TSThemeDrawBySelection gives for a range of glyphs, as [location, length, selected]; then, for each glyph of
// the view, the first of its characters.
static NSArray *Parts(NSTextView *view, NSRange glyphs)
{
    NSMutableArray *parts = [NSMutableArray array];
    TSThemeDrawBySelection(view.layoutManager, view, glyphs, ^(NSRange part, BOOL selected) {
        [parts addObject:@[@(part.location), @(part.length), @(selected)]];
    });
    return parts;
}
// For each glyph of a view: [its first character, the location and length of the glyphs of its characters].
static NSArray *GlyphCharacters(NSTextView *view)
{
    NSMutableArray *glyphs = [NSMutableArray array];
    NSLayoutManager *manager = view.layoutManager;
    for (NSUInteger glyph = 0; glyph < manager.numberOfGlyphs; glyph++) {
        NSRange actual = NSMakeRange(glyph, 1);
        [manager characterRangeForGlyphRange:NSMakeRange(glyph, 1) actualGlyphRange:&actual];
        [glyphs addObject:@[@([manager characterIndexForGlyphAtIndex:glyph]), @(actual.location), @(actual.length)]];
    }
    return glyphs;
}

// The texts whose glyphs are drawn as one: the "ffi" ligature of "\office" in Hoefler Text, "é" and "が" of a
// character and a combining mark, an emoji of a ZWJ sequence, the conjunct "क्ष" of Devanagari.
static NSArray<NSString *> *ClusterTexts(void)
{
    return @[@"\\office", @"xéy", @"あがい", @"x\U0001F469\U0001F3FD‍\U0001F4BBy", @"xक्षिय"];
}

// A text view with the layout manager of the source (0) or of the console (1), in a theme whose text is white on a
// light ground (a dark theme by its text), every character in a dark syntax color, under the system's selection.
static NSTextView *ClusterView(int layout, NSString *text)
{
    Class kind = layout == 1 ? TSAdvancedFindTextView.class : NSTextView.class;
    NSTextView *view = [[kind alloc] initWithFrame:NSMakeRect(0, 0, 300, 60)];
    if (layout == 0)
        [view.textContainer replaceLayoutManager:[[TSLayoutManager alloc] init]];
    else
        [TSAdvancedFindLayoutManager installInTextView:view];
    view.richText = NO;
    view.backgroundColor = [NSColor colorWithSRGBRed:0xED / 255.0 green:0xED / 255.0 blue:0xED / 255.0 alpha:1];
    view.font = [NSFont fontWithName:@"Hoefler Text" size:36];
    view.string = text;
    view.textColor = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    [view.layoutManager addTemporaryAttribute:NSForegroundColorAttributeName value:[NSColor colorWithSRGBRed:0x1F / 255.0 green:0x1F / 255.0 blue:0x1F / 255.0 alpha:1]
                            forCharacterRange:NSMakeRange(0, text.length)];
    TSThemeSetSelectionColor(view, NSColor.selectedTextBackgroundColor);
    [view.layoutManager ensureLayoutForTextContainer:view.textContainer];
    return view;
}

// The pixels of such a view, its selection not in use (the view has the keyboard of a window that is not the key
// window), in a window of the appearance named.
static NSBitmapImageRep *ClusterPicture(int layout, NSString *text, NSRange selection, NSAppearanceName name)
{
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 60) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:YES];
    window.appearance = [NSAppearance appearanceNamed:name];
    NSTextView *view = ClusterView(layout, text);
    window.contentView = view;
    KeyWindow = NO;
    [window makeFirstResponder:view];
    view.selectedRange = selection;
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:600 pixelsHigh:120 bitsPerSample:8 samplesPerPixel:4
                                                                         hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    bitmap.size = view.bounds.size;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
    return bitmap;
}

static NSColor *Color(NSArray<NSNumber *> *c)
{
    return [NSColor colorWithSRGBRed:c[0].doubleValue green:c[1].doubleValue blue:c[2].doubleValue alpha:1];
}
static NSString *Hex(NSColor *color)
{
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)lround(c.redComponent * 255), (int)lround(c.greenComponent * 255), (int)lround(c.blueComponent * 255)];
}

// A text view as the document makes its source (layout 0), as the console comes from its nib (layout 1) or as a field
// of the find panels is made (layout 2, AppKit's layout manager), with the colors of a theme: characters 0-1 in the
// text color, 3-4 in a syntax color (a temporary attribute, as the syntax coloring gives it), 2 and 5 spaces; then a
// second line that is never selected.
static NSTextView *View(int layout, NSTextStorage *shared, NSDictionary *colors, BOOL systemSelection, BOOL setsSelection)
{
    Class kind = layout == 1 ? TSAdvancedFindTextView.class : NSTextView.class;
    NSTextView *view = [[kind alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
    if (layout == 0) {
        TSLayoutManager *manager = [[TSLayoutManager alloc] init];
        [view.textContainer replaceLayoutManager:manager];
    } else if (layout == 1)
        [TSAdvancedFindLayoutManager installInTextView:view];
    else if (![view.layoutManager isMemberOfClass:NSLayoutManager.class])
        exit(3);
    if (shared)
        [view.layoutManager replaceTextStorage:shared];
    view.richText = NO;
    // The fields draw no ground: their box does (TSAdvancedFindInputBox).
    view.drawsBackground = layout != 2;
    view.backgroundColor = Color(colors[@"background"]);
    view.font = [NSFont fontWithName:@"Menlo" size:24];
    if (!shared)
        view.string = @"██ ██ \n██ ";
    view.textColor = Color(colors[@"text"]);
    [view.layoutManager addTemporaryAttribute:NSForegroundColorAttributeName value:Color(colors[@"syntax"]) forCharacterRange:NSMakeRange(3, 2)];
    if (setsSelection)
        TSThemeSetSelectionColor(view, systemSelection ? NSColor.selectedTextBackgroundColor : Color(colors[@"selection"]));
    return view;
}

// The pixel in the middle of a character, as the view draws it.
static NSString *Pixel(NSTextView *view, NSBitmapImageRep *bitmap, NSUInteger character)
{
    NSLayoutManager *manager = view.layoutManager;
    NSRect box = [manager boundingRectForGlyphRange:[manager glyphRangeForCharacterRange:NSMakeRange(character, 1) actualCharacterRange:NULL]
                                    inTextContainer:view.textContainer];
    NSPoint origin = view.textContainerOrigin;
    CGFloat scale = bitmap.pixelsWide / NSWidth(view.bounds);
    NSUInteger pixel[4] = {0, 0, 0, 0};
    [bitmap getPixel:pixel atX:(NSInteger)((origin.x + NSMidX(box)) * scale) y:(NSInteger)((origin.y + NSMidY(box)) * scale)];
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)pixel[0], (int)pixel[1], (int)pixel[2]];
}

static NSDictionary *Draw(NSTextView *view, NSUInteger first)
{
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:400 pixelsHigh:160 bitsPerSample:8 samplesPerPixel:4
                                                                         hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    bitmap.size = view.bounds.size;
    // A field is drawn with its box, which draws its ground.
    NSView *drawn = view.drawsBackground ? view : view.window.contentView;
    [drawn cacheDisplayInRect:[view convertRect:view.bounds toView:drawn] toBitmapImageRep:bitmap];
    return @{@"text": Pixel(view, bitmap, first), @"ground": Pixel(view, bitmap, 2), @"syntax": Pixel(view, bitmap, 3),
             @"otherText": Pixel(view, bitmap, 7), @"otherGround": Pixel(view, bitmap, 9)};
}

int main(int argc, char **argv) { @autoreleasepool {
    settings = [TSMemoryDefaults new];
    method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)), (IMP)MemoryStandardDefaults);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSArray<NSDictionary *> *cases = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:NULL];
    NSArray<NSAppearanceName> *names = @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua,
                                         NSAppearanceNameAccessibilityHighContrastAqua, NSAppearanceNameAccessibilityHighContrastDarkAqua];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    // The system's colors in each kind of window.
    NSMutableArray *system = [NSMutableArray array];
    for (NSAppearanceName name in names)
        [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
            [system addObject:@{@"selection": Hex(NSColor.selectedTextBackgroundColor), @"selectedText": Hex(NSColor.selectedTextColor),
                                @"gray": Hex(NSColor.unemphasizedSelectedContentBackgroundColor)}];
        }];
    result[@"system"] = system;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *item in cases) for (NSUInteger appearance = 0; appearance < names.count; appearance++) {
        int layout = [item[@"layout"] intValue];
        BOOL systemSelection = [item[@"system"] boolValue], setsSelection = [item[@"sets"] boolValue];
        // 0: in use; 1: its window is not the key window; 2: the other part of a split is in use, in the key window;
        // 3: the same in a window that is not the key window.
        for (int state = 0; state < 4; state++) {
            TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 160) styleMask:NSWindowStyleMaskTitled
                                                                 backing:NSBackingStoreBuffered defer:YES];
            window.appearance = [NSAppearance appearanceNamed:names[appearance]];
            NSTextView *view = View(layout, nil, item, systemSelection, setsSelection);
            NSTextView *other = View(layout, view.textStorage, item, systemSelection, setsSelection);
            other.frame = NSMakeRect(0, 80, 200, 80);
            // The views sit in a box, which gives the find fields their appearance.
            NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 200, 160)];
            box.boxType = NSBoxCustom;
            box.borderWidth = 0;
            box.contentViewMargins = NSZeroSize;
            if (layout == 2) {
                FieldStyle *style = [FieldStyle new];
                style.backgroundColor = Color(item[@"background"]);
                box.appearance = [style fieldAppearance];
                box.fillColor = Color(item[@"background"]);
            }
            // The selection: from the first character, or from the one given; it is in a color of its own in the
            // text, as the console's output after an error, when the case says so.
            NSUInteger first = [item[@"first"] unsignedIntegerValue];
            NSRange selection = NSMakeRange(first, 6 - first);
            if (item[@"stored"])
                [view.textStorage addAttribute:NSForegroundColorAttributeName value:Color(item[@"stored"]) range:selection];
            window.contentView = box;
            [box.contentView addSubview:view];
            [box.contentView addSubview:other];
            KeyWindow = state == 0 || state == 2;
            [window makeFirstResponder:state >= 2 ? other : view];
            view.selectedRange = selection;
            NSMutableDictionary *row = [Draw(view, first) mutableCopy];
            row[@"name"] = item[@"name"]; row[@"appearance"] = @(appearance); row[@"state"] = @(state);
            [rows addObject:row];
            KeyWindow = NO;
        }
    }
    result[@"rows"] = rows;
    // What is asked of the function outside a drawing: nothing to change without a layout manager, or for another ground.
    NSTextView *view = View(0, nil, cases[0], NO, YES);
    NSColor *gray = NSColor.unemphasizedSelectedContentBackgroundColor;
    NSRange six = NSMakeRange(0, 6);
    // A view that draws no ground: a dark theme in a light window, which would otherwise get the dark gray.
    NSDictionary *darkTheme = nil;
    for (NSDictionary *item in cases)
        if ([item[@"name"] isEqualToString:@"a dark theme / own selection / layout 0"])
            darkTheme = item;
    NSTextView *bare = View(0, nil, darkTheme, NO, YES);
    bare.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    bare.drawsBackground = NO;
    result[@"plain"] = @[@(TSThemeInactiveSelectionColor(nil, nil, gray) == gray),
                         @(TSThemeInactiveSelectionColor(view, nil, NSColor.selectedTextBackgroundColor) == NSColor.selectedTextBackgroundColor),
                         @(TSThemeInactiveSelectionColor(view, nil, NSColor.redColor) == NSColor.redColor),
                         @(TSThemeInactiveSelectionColor(bare, nil, gray) == gray),
                         @(fabs(TSThemeContrast(NSColor.blackColor, NSColor.whiteColor) - 21) < 1e-6),
                         @(fabs(TSThemeContrast(NSColor.whiteColor, NSColor.whiteColor) - 1) < 1e-6),
                         @(TSThemeContrast(nil, NSColor.whiteColor) == 0),
                         @(TSThemeContrast([NSColor colorWithPatternImage:[[NSImage alloc] initWithSize:NSMakeSize(1, 1)]], NSColor.whiteColor) == 0)];
    // A fill in the other gray, by each layout manager, followed by a fill in the color of the drawing as it was: a
    // dark theme, its selection not in use in a light window.
    NSMutableArray *restore = [NSMutableArray array];
    for (int layout = 0; layout < 2; layout++) {
        TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 80) styleMask:NSWindowStyleMaskTitled
                                                             backing:NSBackingStoreBuffered defer:YES];
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        NSTextView *filled = View(layout, nil, darkTheme, NO, YES);
        window.contentView = filled;
        [window makeFirstResponder:filled];
        filled.selectedRange = six;
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:20 pixelsHigh:10 bitsPerSample:8 samplesPerPixel:4
                                                                             hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        [window.appearance performAsCurrentDrawingAppearance:^{
            [gray setFill];
            NSRect rect = NSMakeRect(0, 0, 10, 10);
            [filled.layoutManager fillBackgroundRectArray:&rect count:1 forCharacterRange:six color:gray];
            NSRectFill(NSMakeRect(10, 0, 10, 10));
        }];
        [NSGraphicsContext restoreGraphicsState];
        NSString *(^at)(NSInteger) = ^NSString *(NSInteger x) {
            NSUInteger pixel[4] = {0, 0, 0, 0};
            [bitmap getPixel:pixel atX:x y:5];
            return [NSString stringWithFormat:@"%02X%02X%02X", (int)pixel[0], (int)pixel[1], (int)pixel[2]];
        };
        [restore addObject:@[at(5), at(15)]];
    }
    result[@"restore"] = restore;
    // Glyphs drawn as one. For each text and each selection, given as ranges of characters: the parts that
    // TSThemeDrawBySelection gives for the whole line and for each glyph alone (as the find highlights split a drawing).
    // Then the same view drawn not in use in a light window and in a dark one, where AppKit draws a dark theme's
    // selection itself: the pixels must be the same.
    NSMutableArray *clusters = [NSMutableArray array];
    BOOL hoefler = NO;
    for (NSString *text in ClusterTexts()) {
        NSTextView *view = ClusterView(0, text);
        hoefler = [view.font.familyName isEqualToString:@"Hoefler Text"];
        NSMutableArray<NSArray<NSValue *> *> *selections = [NSMutableArray array];
        for (NSUInteger length = 1; length <= 2; length++)
            for (NSUInteger location = 0; location + length <= text.length; location++)
                if (!CFStringIsSurrogateLowCharacter([text characterAtIndex:location]) &&
                    !CFStringIsSurrogateHighCharacter([text characterAtIndex:location + length - 1]))
                    [selections addObject:@[[NSValue valueWithRange:NSMakeRange(location, length)]]];
        [selections addObject:@[[NSValue valueWithRange:NSMakeRange(0, text.length)]]];
        [selections addObject:@[[NSValue valueWithRange:NSMakeRange(0, 1)], [NSValue valueWithRange:NSMakeRange(text.length - 2, 2)]]];
        [selections addObject:@[[NSValue valueWithRange:NSMakeRange(2, 0)]]];
        NSMutableArray *cases = [NSMutableArray array];
        for (NSArray<NSValue *> *selection in selections) {
            view.selectedRanges = selection;
            NSMutableArray *kept = [NSMutableArray array];
            for (NSValue *value in view.selectedRanges)
                [kept addObject:@[@(value.rangeValue.location), @(value.rangeValue.length)]];
            NSUInteger count = view.layoutManager.numberOfGlyphs;
            NSMutableArray *alone = [NSMutableArray array];
            for (NSUInteger glyph = 0; glyph < count; glyph++)
                [alone addObjectsFromArray:Parts(view, NSMakeRange(glyph, 1))];
            NSMutableArray *differ = [NSMutableArray array], *white = [NSMutableArray array];
            if (selection.count == 1 && selection[0].rangeValue.length > 0)
                for (int layout = 0; layout < 2; layout++) {
                    NSBitmapImageRep *light = ClusterPicture(layout, text, selection[0].rangeValue, NSAppearanceNameAqua);
                    NSBitmapImageRep *dark = ClusterPicture(layout, text, selection[0].rangeValue, NSAppearanceNameDarkAqua);
                    NSUInteger different = 0, whites = 0;
                    for (NSInteger y = 0; y < light.pixelsHigh; y++)
                        for (NSInteger x = 0; x < light.pixelsWide; x++) {
                            NSUInteger a[4] = {0, 0, 0, 0}, b[4] = {0, 0, 0, 0};
                            [light getPixel:a atX:x y:y];
                            [dark getPixel:b atX:x y:y];
                            different += a[0] != b[0] || a[1] != b[1] || a[2] != b[2];
                            whites += b[0] == 255 && b[1] == 255 && b[2] == 255;
                        }
                    [differ addObject:@(different)];
                    [white addObject:@(whites)];
                }
            [cases addObject:@{@"selection": kept, @"whole": Parts(view, NSMakeRange(0, count)), @"alone": alone, @"differ": differ, @"white": white}];
        }
        [clusters addObject:@{@"text": text, @"glyphs": GlyphCharacters(view), @"cases": cases}];
    }
    result[@"clusters"] = @{@"font": @(hoefler), @"texts": clusters};
    // Many selections: "a b c" on 2000 lines, every "a" selected. Drawing a line converts only the selections near it.
    NSTextView *many = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];
    CountingLayoutManager *counting = [CountingLayoutManager new];
    [many.textContainer replaceLayoutManager:counting];
    many.richText = NO;
    many.string = [@"" stringByPaddingToLength:6 * 2000 withString:@"a b c\n" startingAtIndex:0];
    NSMutableArray *every = [NSMutableArray array];
    for (NSUInteger line = 0; line < 2000; line++)
        [every addObject:[NSValue valueWithRange:NSMakeRange(6 * line, 1)]];
    many.selectedRanges = every;
    [counting ensureLayoutForTextContainer:many.textContainer];
    NSMutableArray *lines = [NSMutableArray array];
    for (NSNumber *line in @[@0, @1000, @1999]) {
        NSRange glyphs = [counting glyphRangeForCharacterRange:NSMakeRange(6 * line.unsignedIntegerValue, 6) actualCharacterRange:NULL];
        counting.conversions = 0;
        NSArray *parts = Parts(many, glyphs);
        [lines addObject:@{@"line": line, @"glyphs": @[@(glyphs.location), @(glyphs.length)], @"parts": parts, @"conversions": @(counting.conversions)}];
    }
    result[@"many"] = @{@"selections": @(many.selectedRanges.count), @"lines": lines};
    // Whether a range has a selected character (the tokens of the macro editor).
    many.selectedRanges = @[[NSValue valueWithRange:NSMakeRange(1, 2)], [NSValue valueWithRange:NSMakeRange(5, 0)], [NSValue valueWithRange:NSMakeRange(8, 3)]];
    result[@"isSelected"] = @[@(TSThemeIsSelected(many, NSMakeRange(0, 2))), @(TSThemeIsSelected(many, NSMakeRange(3, 2))),
                              @(TSThemeIsSelected(many, NSMakeRange(5, 1))), @(TSThemeIsSelected(many, NSMakeRange(10, 4))),
                              @(TSThemeIsSelected(many, NSMakeRange(11, 3))), @(TSThemeIsSelected(nil, NSMakeRange(0, 4)))];
    fputs([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:NULL] encoding:NSUTF8StringEncoding].UTF8String, stdout);
} return 0; }
'''


def luminance(c):
    v = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c[:3]]
    return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]


def contrast(a, b):
    x, y = luminance(a), luminance(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)


def rgb(text):
    return [int(text[i:i + 2], 16) / 255 for i in (0, 2, 4)]


def hexa(c):
    return '%02X%02X%02X' % tuple(round(x * 255) for x in c[:3])


def same(a, b):
    """Two pixels that differ by rounding only."""
    return all(abs(int(a[i:i + 2], 16) - int(b[i:i + 2], 16)) <= 1 for i in (0, 2, 4))


def cases():
    """What is drawn: the name, the layout manager (0 the source's, 1 the console's), the colors, whether the view is
    given a selection color (the console is not), and whether that is the system's."""
    found = []
    folder = root / 'Resources/TeXShop/Themes'
    for path in sorted(folder.glob('*.plist')):
        theme = plistlib.loads(path.read_bytes())
        colors = {'text': theme['EditorText'][:3], 'background': theme['EditorBackground'][:3], 'syntax': theme['SyntaxCommand'][:3],
                  'selection': theme['EditorSelection'][:3]}
        found.append(dict(colors, name=path.stem + ' / as it is', layout=0, sets=True, system=bool(theme['EditorSelectionUsesSystemColor'])))
        found.append(dict(colors, name=path.stem + ' / the other switch', layout=0, sets=True, system=not theme['EditorSelectionUsesSystemColor']))
        console = {'text': theme['ConsoleText'][:3], 'background': theme['ConsoleBackground'][:3], 'syntax': theme['ConsoleText'][:3],
                   'selection': theme['EditorSelection'][:3]}
        found.append(dict(console, name=path.stem + ' / console', layout=1, sets=False, system=True))
        found.append(dict(colors, name=path.stem + ' / find field', layout=2, sets=True, system=bool(theme['EditorSelectionUsesSystemColor'])))
    # Themes of their own selection color whose text could not be read in a window of the other kind.
    own = {'a dark theme': ('DDF1EE', '0E2A2E', '7FD0C8', '1F4F55'), 'a light theme': ('173239', 'F4FAF8', '00727E', 'A2D1D4')}
    for name, (text, background, syntax, selection) in own.items():
        colors = {'text': rgb(text), 'background': rgb(background), 'syntax': rgb(syntax), 'selection': rgb(selection)}
        for layout in (0, 1, 2):
            found.append(dict(colors, name='%s / own selection / layout %d' % (name, layout), layout=layout, sets=True, system=False))
            found.append(dict(colors, name='%s / system selection / layout %d' % (name, layout), layout=layout, sets=True, system=True))
    # White text on a middle gray, which is light by its ground alone (as for the boxes of the find fields); text of a
    # middle gray on black, which reads a little better on the light gray than on the dark one; a ground that is the
    # dark gray: a theme of the window's kind keeps it, a theme of the other kind gets it as in a window of its kind.
    special = {'white on a middle gray': ('FFFFFF', '767676', 'F0F0F0', '909090'),
               'a middle gray on black': ('808080', '000000', '909090', '303030'),
               'a ground of the dark gray': ('FFFFFF', '464646', 'E0E0E0', '5A5A5A')}
    for name, (text, background, syntax, selection) in special.items():
        colors = {'text': rgb(text), 'background': rgb(background), 'syntax': rgb(syntax), 'selection': rgb(selection)}
        for layout in (0, 1, 2):
            found.append(dict(colors, name='%s / layout %d' % (name, layout), layout=layout, sets=True, system=True))
    # The output of the console after an error, red in the text after a character in the console's text color, in
    # DarkTheme's console colors; only the red is selected. Then a console that begins in red, black text on a middle
    # gray: the view's text color is the red of the first character, the theme's is black.
    theme = plistlib.loads((folder / 'DarkTheme.plist').read_bytes())
    red = [1.0, 0.0, 0.0]
    found.append({'text': theme['ConsoleText'][:3], 'background': theme['ConsoleBackground'][:3], 'syntax': red, 'stored': red,
                  'selection': theme['EditorSelection'][:3], 'name': 'red output of the console', 'layout': 1, 'sets': False, 'system': True,
                  'first': 1})
    found.append({'text': rgb('000000'), 'background': rgb('777777'), 'syntax': red, 'stored': red, 'selection': rgb('A0A0A0'),
                  'name': 'a console that begins in red', 'layout': 1, 'sets': False, 'system': True})
    return found


def check(output, items):
    result = json.loads(output)
    # No view, a view without a ground, or a ground that is not the inactive selection: nothing changes. The contrast.
    assert result['plain'] == [True] * 8, result['plain']
    system = result['system']
    # The kinds of window come in pairs: 0 light, 1 dark, 2 light and 3 dark of Increase Contrast.
    for light, dark in ((0, 1), (2, 3)):
        assert luminance(rgb(system[light]['gray'])) > 0.5 > luminance(rgb(system[dark]['gray'])), system
    # After a fill in the other gray, the color of the drawing is the one given.
    for layout, (filled, after) in enumerate(result['restore']):
        assert same(filled, system[1]['gray']) and same(after, system[0]['gray']), (layout, filled, after)
    # The parts of a drawing by selection cover the glyphs in order, each once; a glyph is selected where its first
    # character is.
    def flags(parts, start, count):
        shown = []
        for location, length, selected in parts:
            assert location == start + len(shown) and length > 0, parts
            shown += [selected] * length
        assert len(shown) == count, (parts, count)
        return shown
    clusters = result['clusters']
    assert clusters['font'], 'Hoefler Text'
    pictures = 0
    for text in clusters['texts']:
        glyphs = text['glyphs']
        # The glyphs drawn as one: those of the characters of each glyph, joined; each takes its first character.
        group = list(range(len(glyphs)))
        def root(g):
            while group[g] != g:
                g = group[g]
            return g
        for g, (character, location, length) in enumerate(glyphs):
            for other in range(location, location + length):
                group[root(other)] = root(g)
        first = {}
        for g, (character, location, length) in enumerate(glyphs):
            first[root(g)] = min(first.get(root(g), character), character)
        starts = {min(h for h in range(len(glyphs)) if root(h) == root(g)) for g in range(len(glyphs))}
        for case in text['cases']:
            expected = [any(at <= first[root(g)] < at + length for at, length in case['selection']) for g in range(len(glyphs))]
            where = (text['text'], case['selection'])
            assert flags(case['whole'], 0, len(glyphs)) == expected, ('glyphs drawn as one', where, case['whole'], glyphs)
            assert flags(case['alone'], 0, len(glyphs)) == expected, ('glyphs drawn as one, glyph by glyph', where, case['alone'])
            assert all(location in starts for location, length, selected in case['whole']), ('a part begins inside glyphs drawn as one', where, case['whole'])
            assert all(n == 0 for n in case['differ']), ('drawn otherwise than in a window of the theme\'s kind', where, case['differ'])
            pictures += len(case['differ'])
            if case['differ'] and any(expected):
                assert all(n > 0 for n in case['white']), ('no white text in the dark window', where, case['white'])
    # "ffi" of "\\office" is drawn as one: with only its "i" selected it is not selected, and with its first "f" it is.
    office = clusters['texts'][0]
    assert office['glyphs'][4][1] <= office['glyphs'][2][1] < office['glyphs'][4][1] + office['glyphs'][4][2], office['glyphs']
    assert pictures > 50, pictures
    many = result['many']
    assert many['selections'] == 2000, many['selections']
    for line in many['lines']:
        start, count = line['glyphs']
        assert flags(line['parts'], start, count) == [True] + [False] * (count - 1), line
        assert line['conversions'] <= 2, ('many selections converted', line)
    assert result['isSelected'] == [True, False, False, True, False, False], result['isSelected']
    by_name = {item['name']: item for item in items}
    rows = result['rows']
    assert len(rows) == len(items) * 4 * 4, len(rows)
    counts = {'in use': 0, 'own gray': 0, 'other gray': 0, 'white there': 0}
    worst = {}
    for row in rows:
        item = by_name[row['name']]
        where = (row['name'], row['appearance'], row['state'])
        theme_dark = luminance(item['text']) > luminance(item['background'])
        # A find field draws as a window of its box's kind does, which is that of its ground (-fieldAppearance).
        field_dark = luminance(item['background']) < 0.18
        kind = (1 if field_dark else 0) if item['layout'] == 2 else row['appearance']
        mine, dark = system[kind], kind % 2 == 1
        other = system[kind + (-1 if dark else 1)]
        text = hexa(item.get('stored', item['text']))
        syntax, background = hexa(item['syntax']), hexa(item['background'])
        # Outside the selection the view draws the theme's colors: the pixels are read where the characters are.
        assert same(row['otherText'], hexa(item['text'])) and same(row['otherGround'], background), (where, row)
        # The selected text: white under the system's selection in a dark window, in the view that has the keyboard of
        # its window (the window need not be the key window); otherwise as it is.
        white = item['system'] and dark and row['state'] < 2
        # Not in use, the selection is drawn as a window of the theme's kind draws it, but where the text is white, and
        # in the fields (AppKit's layout manager): the selected text too, white there under the system's selection.
        own = white or item['layout'] == 2 or theme_dark == dark
        emulated = item['system'] and row['state'] == 1 and not own and not dark
        drawn_text = mine['selectedText'] if white else other['selectedText'] if emulated else text
        assert same(row['text'], drawn_text), (where, row, drawn_text)
        assert same(row['syntax'], drawn_text if white or emulated else syntax), (where, row)
        if row['state'] == 0:
            assert same(row['ground'], mine['selection'] if item['system'] else hexa(item['selection'])), (where, row)
            counts['in use'] += 1
            continue
        # Not in use: the gray of a window of the theme's kind; the window's own under white text and in the fields.
        counts['white there'] += emulated
        expected = mine['gray'] if own else other['gray']
        assert same(row['ground'], expected), (where, row, expected)
        counts['own gray' if own else 'other gray'] += 1
        worst[row['name']] = min(worst.get(row['name'], 99), contrast(rgb(row['text']), rgb(row['ground'])))
    # The two themes whose selected text could not be read (1.17 and 1.43) now read in every window; so does white
    # text on a middle gray, outside the find fields (their box is light: 1.37, as before).
    for name in ('a dark theme', 'a light theme'):
        for kind in ('own', 'system'):
            for manager in (0, 1, 2):
                key = '%s / %s selection / layout %d' % (name, kind, manager)
                assert worst[key] >= 8, (key, worst[key])
    for manager in (0, 1):
        assert worst['white on a middle gray / layout %d' % manager] >= 4.5, worst
    assert counts['other gray'] > 0 and counts['own gray'] > 0 and counts['white there'] > 0 and counts['in use'] == len(items) * 4, counts
    return 'PASS: %d drawings of %d text views; not in use, %d keep the window\'s gray and %d get the other one, %d with white text' % (
        len(rows), len(items), counts['own gray'], counts['other gray'], counts['white there'])


def run(parts, label):
    program = (PROGRAM.replace('__FIND_LAYOUT__', parts['find']).replace('__MARKER_KEYS__', '\n'.join(marker_keys))
               .replace('__FIELD_APPEARANCE__', parts['field']).replace('__SET_TEXT_COLOR__', parts['text color'])
               .replace('__BACKGROUND_IS_DARK__', parts['luminance'] + '\n\n' + parts['dark']))
    items = cases()
    with tempfile.TemporaryDirectory(prefix='texshop-inactive-selection-') as folder:
        folder = Path(folder)
        (folder / 'test.m').write_text(program, encoding='utf-8')
        (folder / 'TSLayoutManager.m').write_bytes(parts['layout'].encode('latin1'))
        include = folder / 'include'
        include.mkdir()
        (include / 'TSThemeSystemColor.h').write_text(parts['header'], encoding='utf-8')
        (folder / 'cases.json').write_text(json.dumps(items), encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(include), '-I', str(root / 'Tests'), *include_args(root),
                        str(folder / 'test.m'), str(folder / 'TSLayoutManager.m'), str(source_file(root, 'TSAdvancedFindHighlights.m')),
                        '-o', str(folder / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, [('statement span:TSAdvancedFindLayoutManager', find, parts['find']),
                                      ('complete method:fieldAppearance', style, parts['field']),
                                      ('complete method:setTextColor', find, parts['text color']),
                                      ('complete method:TSSyntaxLuminance', scheme, parts['luminance']),
                                      ('complete method:TSSyntaxBackgroundIsDark', scheme, parts['dark'])])
        home = folder / 'home'
        (home / 'Library').mkdir(parents=True)
        tmp = folder / 'tmp'
        tmp.mkdir()
        done = subprocess.run([str(folder / 'test'), str(folder / 'cases.json')], capture_output=True, text=True, timeout=600,
                              env={'CFFIXED_USER_HOME': str(home), 'HOME': str(home), 'TMPDIR': str(tmp) + '/', 'PATH': '/usr/bin:/bin'})
        assert done.returncode == 0, (label, done.returncode, done.stderr[-2000:])
        return check(done.stdout, items)


parts = {'header': header, 'layout': layout, 'find': find_layout, 'field': field_appearance, 'text color': set_text_color,
         'luminance': syntax_luminance, 'dark': background_is_dark}
print(run(parts, 'production'))
if '--mutations' in sys.argv:
    override = ('''TSThemeFillBackground(self.firstTextView, nil, color, ^(NSColor *ground) {
        [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:ground];
    });''', '''nil;
    [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:color];''')
    find_override = ('''TSThemeFillBackground(view, themeText, color, ^(NSColor *ground) {
        [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:ground];
    });''', '''nil;
    [super fillBackgroundRectArray:rectArray count:rectCount forCharacterRange:charRange color:color];''')
    choice = '    return themeDark == dark ? nil : other;'
    mutations = {
        'the gray never changed': ('header', choice, '    return nil;'),
        'the other gray always': ('header', choice, '    return other;'),
        'the kinds compared the wrong way': ('header', choice, '    return themeDark != dark ? nil : other;'),
        'the kind of a theme by its ground alone': ('header', 'BOOL themeDark = TSThemeLuminance(textHere) > TSThemeLuminance(groundHere);',
                                                    'BOOL themeDark = TSThemeLuminance(groundHere) < 0.18;'),
        'the text color of the first character in the console': ('find', 'NSColor *_Nullable themeText = [view isKindOfClass:TSAdvancedFindTextView.class] ? ((TSAdvancedFindTextView *)view).themeTextColor : nil;',
                                                                  'NSColor *_Nullable themeText = nil;'),
        'the theme\'s text color not remembered': ('text color', '    _themeTextColor = textColor;\n', ''),
        'white text not counted': ('header', '    if (selectedHere != nil)\n', '    if (NO)\n'),
        'white text counted in a view without the keyboard': ('header', 'view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;\n    if (selected != nil && !dark',
                                                              'view.selectedTextAttributes[NSForegroundColorAttributeName];\n    if (selected != nil && !dark'),
        'the selected text color taken in a view without the keyboard': ('header', 'view.window.firstResponder == view ? view.selectedTextAttributes[NSForegroundColorAttributeName] : nil;\n    if (selected == nil || appearance == nil)',
                                                                         'view.selectedTextAttributes[NSForegroundColorAttributeName];\n    if (selected == nil || appearance == nil)'),
        'the system text color counted in a light window': ('header', '    if (selected != nil && !dark && [selected isEqual:NSColor.selectedTextColor])\n', '    if (NO)\n'),
        'the gray of the same kind of window': ('header', 'appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua]', 'appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua]'),
        'a dark window taken as light': ('header', 'isEqualToString:NSAppearanceNameDarkAqua];', 'isEqualToString:NSAppearanceNameDarkAqua] && NO;'),
        'the selection in use changed too': ('header', '![color isEqual:NSColor.unemphasizedSelectedContentBackgroundColor]', '[color isEqual:NSColor.redColor]'),
        'a view without a ground changed too': ('header', 'NSColor *_Nullable background = view.drawsBackground ? view.backgroundColor : nil;',
                                                'NSColor *_Nullable background = view.backgroundColor;'),
        'the gray not set for the fill': ('header', '    [ground setFill];\n    fill(ground);', '    fill(ground);'),
        'the color of the drawing not set again': ('header', '    fill(ground);\n    [color setFill];', '    fill(ground);'),
        'the source fills the system gray': ('layout', *override),
        'the console fills the system gray': ('find', *find_override),
        'the find fields in the window\'s appearance': ('field', '    if (!background)\n', '    if (YES)\n'),
        'the selected text keeps its colors there': ('header', '        resolved = [selected colorUsingColorSpace:NSColorSpace.sRGBColorSpace];', '        resolved = nil;'),
        'the source draws the selected glyphs in their colors': ('layout', 'NSColor *_Nullable selectedText = TSThemeInactiveSelectedTextColor(view, inactiveSelectionAppearance);',
                                                                 'NSColor *_Nullable selectedText = nil;'),
        'the console draws the selected glyphs in their colors': ('find', 'NSColor *_Nullable selectedText = TSThemeInactiveSelectedTextColor(view, _inactiveSelectionAppearance);',
                                                                  'NSColor *_Nullable selectedText = nil;'),
        'the source keeps no appearance for the glyphs': ('layout', '    if (appearance != nil)\n        inactiveSelectionAppearance = appearance;\n', ''),
        'the glyphs after the selection in its text color': ('header', '    if (end > at)\n        draw(NSMakeRange(at, end - at), NO);', '    if (end > at)\n        draw(NSMakeRange(at, end - at), YES);'),
        'glyphs drawn as one selected by a later character': ('header', '        first = character < selected.location ? NSMaxRange(cluster) : MAX(cluster.location, at);\n',
                                                              '        first = MAX(cluster.location, at);\n'),
        'the parts split glyphs drawn as one (by the first character of each glyph)': ('header', '''        NSRange cluster = TSThemeGlyphCluster(manager, first, &character);
        first = character < selected.location ? NSMaxRange(cluster) : MAX(cluster.location, at);
''', '''        while (first < last && [manager characterIndexForGlyphAtIndex:first] < selected.location)
            first++;
        while (last > first && [manager characterIndexForGlyphAtIndex:last - 1] >= NSMaxRange(selected))
            last--;
'''),
        'the first character of a glyph, not of the glyphs drawn as one': ('header', '    *first = [manager characterRangeForGlyphRange:cluster actualGlyphRange:&cluster].location;',
                                                                          '    *first = [manager characterIndexForGlyphAtIndex:glyph];'),
        'the selections before the glyphs converted': ('header', 'for (NSUInteger index = TSThemeFirstSelectionAfter(ranges, characters.location); index',
                                                       'for (NSUInteger index = 0; index'),
        'the selections after the glyphs converted': ('header', '        if (selected.location >= NSMaxRange(characters))\n            break;\n', ''),
        'a selection that begins before a character passed over': ('header', '        if (NSMaxRange(ranges[middle].rangeValue) <= location)', '        if (ranges[middle].rangeValue.location <= location)'),
        'the glyphs drawn in the selected text color where they do not show it': ('layout', '                self->inactiveSelectionTextColor = selected ? selectedText : nil;', '                self->inactiveSelectionTextColor = selectedText;'),
    }
    def mutant(name):
        where, before, after = mutations[name]
        changed = dict(parts)
        assert changed[where].count(before) == 1, name
        changed[where] = changed[where].replace(before, after)
        try:
            run(changed, name)
        except AssertionError as error:
            return 'DETECTED %s %s' % (name, str(error)[:150].replace('\n', ' '))
        raise SystemExit('NOT DETECTED: ' + name)

    # Every mutation changes one place of the code, before any is built.
    for name, (where, before, after) in mutations.items():
        assert parts[where].count(before) == 1, name
    # Each run has its own folder; four at a time.
    with ThreadPoolExecutor(max_workers=4) as pool:
        for line in pool.map(mutant, mutations):
            print(line)
print('PASS: the selection of a view that is not in use reads in a theme of either kind in a window of either kind')
