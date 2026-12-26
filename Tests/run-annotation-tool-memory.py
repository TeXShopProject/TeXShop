#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""The colors and the font last given to an annotation of each tool start the next one (#123).

Builds the production TSAnnotationToolMemory against settings of its own suite, which is removed.
--mutation NAME breaks the production code in one place: the test must then fail."""
import argparse, os, pathlib, subprocess, sys, tempfile, uuid

ROOT = pathlib.Path(__file__).resolve().parents[1]
MUTATIONS = {
    'forgets': ('    [_defaults setObject:looks forKey:TSAnnotationToolLooksKey];\n', ''),
    'by-type': ('    if (made != nil)\n', '    if (made != nil && annotation == nil)\n'),
    'one-look': ('    looks[tool] = look;\n', '    for (NSString *each in @[@"square", @"borderedSquare", tool]) looks[each] = look;\n'),
    'no-alpha': ('@(rgb.blueComponent), @(rgb.alphaComponent)]', '@(rgb.blueComponent), @1]'),
    'note-text-color': ('TSTakesText(tool) ? TSComponentsOfColor(annotation.fontColor) : nil', 'TSComponentsOfColor(annotation.fontColor)'),
    'by-look-each-time': ('    if (tool != nil)\n        objc_setAssociatedObject', '    if (tool == nil)\n        objc_setAssociatedObject'),
    'any-line': ('TSIsArrowhead(annotation.endLineStyle) ? TSAnnotationToolArrow', 'YES ? TSAnnotationToolArrow'),
    'size-not-kept-in-range': ('@(MIN(MAX(font.pointSize, TSSmallestFontSize), TSLargestFontSize))', '@(font.pointSize)'),
    'head-not-filled': ('        annotation.interiorColor = annotation.color;\n', '        (void)0;\n'),
    'head-keeps-old-color': ('    if (filled)\n', '    if (filled && annotation == nil)\n'),
    'fills-any-head': ('[annotation.type isEqualToString:@"Line"] && TSSameHue', '[annotation.type isEqualToString:@"Line"] || TSSameHue'),
    'opacity-tells': ('i < 3; i++', 'i < 4; i++'),
    'fills-shapes': ('[annotation.type isEqualToString:@"Line"] && TSSameHue', 'TSSameHue'),
    'any-opacity': ('    if (alpha < 0 || alpha > 1)\n        return nil;\n', ''),
    'trusts-settings': ('    if (components.count != 4)\n        return nil;\n', ''),
}
PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TSAnnotationToolMemory.h"
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
static PDFAnnotation *Make(NSString *type) {
    return [[PDFAnnotation alloc] initWithBounds:NSMakeRect(10, 10, 100, 40) forType:(PDFAnnotationSubtype)type withProperties:nil];
}
static BOOL Is(NSColor *color, CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return c && fabs(c.redComponent - r) < 0.02 && fabs(c.greenComponent - g) < 0.02 && fabs(c.blueComponent - b) < 0.02 && fabs(c.alphaComponent - a) < 0.02;
}
int main(int argc, const char **argv) { @autoreleasepool {
    NSString *suite = @(argv[1]);
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    TSAnnotationToolMemory *memory = [[TSAnnotationToolMemory alloc] initWithDefaults:defaults];
    NSColor *teal = [NSColor colorWithSRGBRed:0.1 green:0.6 blue:0.7 alpha:0.5];

    // Nothing chosen yet: the tool's own look.
    PDFAnnotation *mark = Make(PDFAnnotationSubtypeHighlight);
    NSColor *own = mark.color;
    [memory prepareNewAnnotation:mark ofTool:TSAnnotationToolHighlight];
    REQUIRE(own == mark.color || [own isEqual:mark.color]);

    // A color given to one is that of the next one, also in settings read anew, with its opacity.
    mark.color = teal;
    [memory noteTrait:TSAnnotationToolColor ofAnnotation:mark tool:[memory toolOfAnnotation:mark]];
    TSAnnotationToolMemory *later = [[TSAnnotationToolMemory alloc] initWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:suite]];
    PDFAnnotation *next = Make(PDFAnnotationSubtypeHighlight);
    [later prepareNewAnnotation:next ofTool:TSAnnotationToolHighlight];
    REQUIRE(Is(next.color, 0.1, 0.6, 0.7, 0.5));
    // Not that of another tool.
    PDFAnnotation *line = Make(PDFAnnotationSubtypeUnderline);
    line.color = NSColor.redColor;
    [later prepareNewAnnotation:line ofTool:TSAnnotationToolUnderline];
    REQUIRE([line.color isEqual:NSColor.redColor]);

    // Two tools of one type have a memory each.
    PDFAnnotation *square = Make(PDFAnnotationSubtypeSquare);
    [memory prepareNewAnnotation:square ofTool:TSAnnotationToolSquare];
    square.color = NSColor.blueColor;
    [memory noteTrait:TSAnnotationToolColor ofAnnotation:square tool:[memory toolOfAnnotation:square]];
    PDFAnnotation *bordered = Make(PDFAnnotationSubtypeSquare);
    bordered.color = NSColor.greenColor;
    [memory prepareNewAnnotation:bordered ofTool:TSAnnotationToolBorderedSquare];
    REQUIRE([bordered.color isEqual:NSColor.greenColor]);

    // A text whose background was colored is still one of the Text tool; its text color and font are kept too.
    PDFAnnotation *text = Make(PDFAnnotationSubtypeFreeText);
    text.color = NSColor.clearColor;
    [memory prepareNewAnnotation:text ofTool:TSAnnotationToolText];
    text.color = NSColor.yellowColor;
    REQUIRE([[memory toolOfAnnotation:text] isEqualToString:TSAnnotationToolText]);
    text.fontColor = teal;
    text.font = [NSFont fontWithName:@"Helvetica-Bold" size:21];
    [memory noteTrait:TSAnnotationToolTextColor ofAnnotation:text tool:TSAnnotationToolText];
    [memory noteTrait:TSAnnotationToolFont ofAnnotation:text tool:TSAnnotationToolText];
    PDFAnnotation *text2 = Make(PDFAnnotationSubtypeFreeText);
    text2.color = NSColor.clearColor;
    [memory prepareNewAnnotation:text2 ofTool:TSAnnotationToolText];
    REQUIRE(Is(text2.fontColor, 0.1, 0.6, 0.7, 1)); // PDFKit keeps no opacity for the text
    REQUIRE([text2.font.fontName isEqualToString:@"Helvetica-Bold"] && text2.font.pointSize == 21);
    REQUIRE(text2.color.alphaComponent == 0);

    // Annotations that were in the PDF: the tool that makes such a one.
    PDFAnnotation *found = Make(PDFAnnotationSubtypeFreeText);
    found.color = NSColor.clearColor;
    REQUIRE([[memory toolOfAnnotation:found] isEqualToString:TSAnnotationToolText]);
    found.color = NSColor.greenColor;
    REQUIRE([[memory toolOfAnnotation:found] isEqualToString:TSAnnotationToolText]); // also while its look changes
    PDFAnnotation *filled = Make(PDFAnnotationSubtypeFreeText);
    filled.color = NSColor.greenColor;
    REQUIRE([[memory toolOfAnnotation:filled] isEqualToString:TSAnnotationToolBorderedText]);
    // The width of a border is not in the PDF: a square read from it may be of either tool.
    REQUIRE([memory toolOfAnnotation:Make(PDFAnnotationSubtypeSquare)] == nil && [memory toolOfAnnotation:Make(PDFAnnotationSubtypeCircle)] == nil);
    REQUIRE([[memory toolOfAnnotation:Make(PDFAnnotationSubtypeText)] isEqualToString:TSAnnotationToolPopup]);
    REQUIRE([memory toolOfAnnotation:Make(PDFAnnotationSubtypeInk)] == nil);

    PDFAnnotation *plainLine = Make(PDFAnnotationSubtypeLine), *arrow = Make(PDFAnnotationSubtypeLine);
    arrow.endLineStyle = kPDFLineStyleClosedArrow;
    REQUIRE([memory toolOfAnnotation:plainLine] == nil && [[memory toolOfAnnotation:arrow] isEqualToString:TSAnnotationToolArrow]);

    // The head of a new arrow is filled with its color, also the one last chosen, and stays so.
    PDFAnnotation *drawn = Make(PDFAnnotationSubtypeLine);
    drawn.endLineStyle = kPDFLineStyleClosedArrow;
    drawn.color = NSColor.purpleColor;
    [memory prepareNewAnnotation:drawn ofTool:TSAnnotationToolArrow];
    REQUIRE([drawn.interiorColor isEqual:drawn.color]);
    TSAnnotationSetColor(drawn, teal);
    REQUIRE(Is(drawn.color, 0.1, 0.6, 0.7, 0.5) && Is(drawn.interiorColor, 0.1, 0.6, 0.7, 0.5));
    [memory noteTrait:TSAnnotationToolColor ofAnnotation:drawn tool:TSAnnotationToolArrow];
    PDFAnnotation *drawn2 = Make(PDFAnnotationSubtypeLine);
    drawn2.color = NSColor.purpleColor;
    [memory prepareNewAnnotation:drawn2 ofTool:TSAnnotationToolArrow];
    REQUIRE(Is(drawn2.color, 0.1, 0.6, 0.7, 0.5) && Is(drawn2.interiorColor, 0.1, 0.6, 0.7, 0.5));
    // A PDF may give the two colors another opacity.
    drawn2.interiorColor = [teal colorWithAlphaComponent:1];
    TSAnnotationSetColor(drawn2, NSColor.redColor);
    REQUIRE(Is(drawn2.interiorColor, 1, 0, 0, 1));
    // An empty head, one of another color, and the inside of a shape stay as they are.
    TSAnnotationSetColor(arrow, NSColor.redColor);
    REQUIRE(arrow.interiorColor == nil && Is(arrow.color, 1, 0, 0, 1));
    arrow.interiorColor = NSColor.yellowColor;
    TSAnnotationSetColor(arrow, NSColor.blueColor);
    REQUIRE(Is(arrow.interiorColor, 1, 1, 0, 1));
    PDFAnnotation *shape = Make(PDFAnnotationSubtypeSquare);
    shape.color = shape.interiorColor = NSColor.yellowColor;
    TSAnnotationSetColor(shape, NSColor.blueColor);
    REQUIRE(Is(shape.interiorColor, 1, 1, 0, 1) && Is(shape.color, 0, 0, 1, 1));

    // A font larger than the memory takes is kept at the largest size.
    text.font = [NSFont fontWithName:@"Helvetica" size:300];
    [memory noteTrait:TSAnnotationToolFont ofAnnotation:text tool:TSAnnotationToolText];
    PDFAnnotation *large = Make(PDFAnnotationSubtypeFreeText);
    [memory prepareNewAnnotation:large ofTool:TSAnnotationToolText];
    REQUIRE([large.font.fontName isEqualToString:@"Helvetica"] && large.font.pointSize == 288);

    // The text of a note has no color of its own: it is not remembered.
    PDFAnnotation *note = Make(PDFAnnotationSubtypeText);
    note.fontColor = teal;
    [memory noteTrait:TSAnnotationToolTextColor ofAnnotation:note tool:TSAnnotationToolPopup];
    REQUIRE([defaults dictionaryForKey:TSAnnotationToolLooksKey][TSAnnotationToolPopup] == nil);

    // Settings edited elsewhere: what cannot be used is left out.
    for (id bad in @[@"x", @{@"highlight": @3}, @{@"highlight": @{@"color": @[@1, @0]}}, @{@"highlight": @{@"color": @[@1, @0, @0, @"a"]}}, @{@"highlight": @{@"color": @[@1, @0, @0, @-1]}},
                     @{@"text": @{@"fontName": @"Helvetica", @"fontSize": @10000}},
                     @{@"text": @{@"fontName": @"NoSuchFontAtAll", @"fontSize": @12}}, @{@"text": @{@"fontName": @"Helvetica", @"fontSize": @-3}}]) {
        [defaults setObject:bad forKey:TSAnnotationToolLooksKey];
        PDFAnnotation *a = Make(PDFAnnotationSubtypeHighlight), *t = Make(PDFAnnotationSubtypeFreeText);
        a.color = NSColor.orangeColor;
        NSFont *font = t.font;
        BOOL taken = YES;
        @try {
            [memory prepareNewAnnotation:a ofTool:TSAnnotationToolHighlight];
            [memory prepareNewAnnotation:t ofTool:TSAnnotationToolText];
        } @catch (NSException *exception) { taken = NO; }
        REQUIRE(taken);
        REQUIRE([a.color isEqual:NSColor.orangeColor] && (font == t.font || [font isEqual:t.font]));
    }
    [defaults removePersistentDomainForName:suite];
    puts("PASS annotation tool memory");
} return 0; }
'''

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mutation', choices=sorted(MUTATIONS))
    mutation = parser.parse_args().mutation
    # Every tool of the bar asks the memory for its own look.
    tools = (ROOT / 'Sources/Preview/MyPDFKitView-Annotations.m').read_text()
    for name in ('Strikeout Highlight Underline Square BorderedSquare Circle BorderedCircle Arrow Text BorderedText Popup').split():
        assert tools.count(f'prepareNewAnnotation: theAnnotation ofTool: TSAnnotationTool{name}]') == 1, name
    source = (ROOT / 'Sources/Preview/TSAnnotationToolMemory.m').read_text()
    if mutation:
        old, new = MUTATIONS[mutation]
        assert source.count(old) == 1, mutation
        source = source.replace(old, new)
    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        (folder / 'TSAnnotationToolMemory.m').write_text(source)
        (folder / 'main.m').write_text(PROGRAM)
        subprocess.run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(ROOT / 'Sources/Preview'), '-framework', 'Cocoa', '-framework', 'Quartz',
                        str(folder / 'main.m'), str(folder / 'TSAnnotationToolMemory.m'), '-o', str(folder / 'test')], check=True)
        suite = 'TeXShopToolMemoryTest-' + uuid.uuid4().hex
        try:
            return subprocess.run([str(folder / 'test'), suite], timeout=60,
                                  env={**os.environ, 'HOME': str(folder), 'CFFIXED_USER_HOME': str(folder)}).returncode
        finally:
            subprocess.run(['defaults', 'delete', suite], capture_output=True)

if __name__ == '__main__':
    sys.exit(main())
