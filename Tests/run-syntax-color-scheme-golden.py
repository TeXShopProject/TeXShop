#!/usr/bin/env python3
"""The colors that a theme gives syntax coloring stay exactly the same.

-[TSDocument changeColorsUsingDictionary:] turns a theme into the attribute
dictionaries of syntax coloring: commands, comments, the marker and the three
kinds of brackets, index, footnote, the seven expl3 colors, the five XML colors,
the fullwidth highlight, the active line, and the brace and content highlights; and the roles of
regular expressions in the find and replace fields, which take keys of the source (and the marks of errors and
incompatibilities, which take none). In every bundled theme the six parts of a regular expression have colors
that can be told apart (Manteuffel, LiteTheme and SolarizedDark have one color for repetitions and groups); the themes of 5.59 show the colors
of their keys; a part whose color is changed reads on the background as well as before, and a theme of the user's
own whose spare colors would not do keeps the colors of its keys.
Every bundled theme, the reserve copies of Lite and Dark, and made-up themes
that lack the newer keys, the basic syntax colors or every key are applied in a light and a dark window. The color
space, components and alpha of every color are compared with
Tests/Fixtures/SyntaxColorSchemeGolden.txt.

The production method and the color look-ups of TSColorSupport are compiled
unchanged onto a small TSDocument stand-in. No window is created.

  --update         rewrite the golden file from the current sources
  --mutation NAME  check that a change of the colors is detected
"""
from pathlib import Path
import argparse, math, plistlib, re, subprocess, sys, tempfile
from mutation_outcome import broken, replace_counted, require_failed_check
from source_tree import include_args
from production_fragments import method

ROOT = Path(__file__).resolve().parents[1]
COLOR = 'Sources/Editor/TSDocument-Color.m'
SUPPORT = 'Sources/Editor/TSColorSupport.m'
SCHEME = 'Sources/Syntax/TSSyntaxColorScheme.m'
GOLDEN = ROOT / 'Tests/Fixtures/SyntaxColorSchemeGolden.txt'

MUTATIONS = {
    # Footnotes fall back to the comment color instead of the command color.
    'footnote-fallback': (SCHEME, 'return [support colorFromDictionary:theme andKey:@"SyntaxCommand"];',
                          'return [support colorFromDictionary:theme andKey:@"SyntaxComment"];'),
    # The built-in defaults of a dark window are not used.
    'no-dark-defaults': (COLOR, 'withDarkColors = YES;', 'withDarkColors = NO;'),
    # A transparent fullwidth background is added after all.
    'transparent-fullwidth-background': (SCHEME, 'if (color && color.alphaComponent > 0)', 'if (color)'),
    # The scheme keeps the dictionaries of the roles that it was given, which may change afterwards.
    'shares-inner-dictionaries': (SCHEME, '            copied[role] = [roleAttributes copy];', '            copied[role] = roleAttributes;'),
    # The parts of a regular expression keep the colors of their keys, the same ones included.
    'regex-colors-not-separated': (SCHEME, '    TSSyntaxSeparateRegexColors(attributes, theme, dark);\n', ''),
    # Only colors that are exactly the same count as the same.
    'regex-near-colors-pass': (SCHEME, 'TSSyntaxRegexColorDifference = 10.0;', 'TSSyntaxRegexColorDifference = 0.001;'),
    # A spare color is taken however it reads on the background and the selection.
    'regex-spare-unreadable': (SCHEME, ' || !readsAsWell(other, color))', ')'),
    # Only the background counts, not the theme's selection color.
    'regex-selection-not-read': (SCHEME, '        [grounds addObject:selection];\n', '        (void)selection;\n'),
    # A part without a color of its own counts as having none, not the color of the text.
    'regex-class-text-color-ignored': (SCHEME, "[NSForegroundColorAttributeName] ?: text];", "[NSForegroundColorAttributeName] ?: NSColor.clearColor];"),
    # A spare color may be the color of a part handled later.
    'regex-later-not-avoided': (SCHEME, '                if (laterColor)\n                    [avoided addObject:laterColor];\n', ''),
    # A part whose color is taken gets the first spare color, taken or not.
    'regex-spare-color-taken': (SCHEME, 'if (other == nil || isNear(other, avoided) ||', 'if (other == nil ||'),
    # The system's selection color on a light background is not read: a spare color of that blue disappears in it.
    'regex-system-selection-not-read': (SCHEME, '    else if (!darkBackground && system)\n', '    else if (NO)\n'),
    # A spare color may be the color of the text, or of comments.
    'regex-spare-is-text': (SCHEME, '            [avoided addObjectsFromArray:plain];\n', ''),
    'regex-spare-is-comment': (SCHEME, '    if (comment)\n        [plain addObject:comment];\n', ''),
    # The gray of a selection in a window not in use is not read: a spare color of that gray disappears in it.
    'regex-inactive-not-read': (SCHEME, '    if (inactive)\n        [grounds addObject:inactive];\n', ''),
    # Without fullwidth colors the document gets an empty dictionary, which still takes the fullwidth branch.
    'empty-fullwidth': (COLOR, 'fullwidthAttributes.count ? fullwidthAttributes : nil', 'fullwidthAttributes'),
}
parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
group = parser.add_mutually_exclusive_group()
group.add_argument('--update', action='store_true')
group.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()

text = {path: (ROOT / path).read_text(encoding='utf-8' if path == SCHEME else 'latin1') for path in (COLOR, SUPPORT, SCHEME)}
if args.mutation:
    path, old, new = MUTATIONS[args.mutation]
    text[path] = replace_counted(text[path], old, new, args.mutation)

change_colors = method(text[COLOR], '- (void) changeColorsUsingDictionary: (NSDictionary *)colorDictionary')
# The colors made by TSSyntaxColorScheme, where the document takes them from.
scheme = re.sub(r'^#import "TSColorSupport.h"$', '', text[SCHEME], flags=re.M)
support = '\n'.join(method(text[SUPPORT], s) for s in [
    '- (NSArray *) colorArrayFromDictionary:', '- (NSColor *) colorFromDictionary:', '- (NSColor *) colorAndAlphaFromDictionary:',
    '- (NSColor *)liteColorWithKey:', '- (NSColor *)darkColorWithKey:',
    '- (NSColor *)liteColorAndAlphaWithKey:', '- (NSColor *)darkColorAndAlphaWithKey:',
    '- (NSColor *)opaqueColorForKey: (NSString *)theKey fromDictionary:',
    '- (NSColor *)insertionPointColorFromDictionary:', '- (NSColor *)selectionColorFromDictionary:'])

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TSThemeAlpha.h"
#import "TSReverseSyncMark.h"
#import "TSThemeSystemColor.h"
#import "TSPreviewSplitDivider.h"
#define MOJAVEORHIGHER
BOOL atLeastMojave = YES;
NSDictionary *liteColors, *darkColors;
NSColor *PreviewBackgroundColor;

static NSString * const TSThemeNoteTextKey = @"NoteText", * const TSThemeNoteBackgroundKey = @"NoteBackground";
@interface TSColorSupport : NSObject
@end
@implementation TSColorSupport
+ (id)sharedInstance { static id shared; if (!shared) shared = [self new]; return shared; }
@@SUPPORT@@
@end
@@SCHEME@@

// The source window: only its appearance is read.
@interface FakeAppearance : NSObject
@property (copy) NSAppearanceName name;
@end
@implementation FakeAppearance
@end
@interface FakeWindow : NSObject
@property (strong) FakeAppearance *effectiveAppearance;
@property CGFloat alphaValue;
- (void)display;
@end
@implementation FakeWindow
- (void)display {}
@end

// The previews: only told to redraw their paper in the theme's color.
@interface FakePDFView : NSView
- (void)updatePreviewPaperColor;
@end
@implementation FakePDFView
- (void)updatePreviewPaperColor {}
@end

@interface TSDocument : NSObject {
    @public
    NSTextView *textView1, *textView2, *outputText;
    FakeWindow *textWindow, *fullSplitWindow, *outputWindow;
}
@property (strong) NSDictionary *EntryColorAttribute, *commandColorAttribute, *commentColorAttribute,
    *explColorAttribute1, *explColorAttribute2, *explColorAttribute3, *explColorAttribute4, *explColorAttribute5,
    *explColorAttribute6, *explColorAttribute7, *footnoteColorAttribute, *fullwidthSymbolColorAttribute,
    *indexColorAttribute, *markerColorAttribute, *markerColorCurlyAttribute, *markerColorParenAttribute,
    *markerColorSquareAttribute, *commentXMLColorAttribute, *tagXMLColorAttribute,
    *specialXMLColorAttribute, *parameterXMLColorAttribute, *valueXMLColorAttribute;
@property (strong) TSSyntaxColorScheme *syntaxColorScheme;
@property (strong) NSTextView *logTextView;
@property (strong) FakeWindow *logWindow, *pdfKitWindow;
@property (strong) FakePDFView *myPDFKitView, *myPDFKitView2;
// The selection of the source and the view marked by a reverse sync (TSDocument).
@property (strong) NSColor *sourceSelectionColor;
@property (strong) NSColor *sourceThemeBackgroundColor;
@property (weak) NSTextView *reverseSyncTextView;
@property (getter=textSelectionYellow) BOOL textSelectionYellow;
// The other colors that the document keeps with its theme (TSDocument).
@property (strong) NSColor *reverseSyncColor, *reverseSyncTextColor, *invisibleCharacterColor, *imageForegroundColor, *imageBackgroundColor, *previewDirectSyncColor;
@property (assign) BOOL reverseSyncNearBackground, reverseSyncNearActiveLine;
@property (assign) NSRange reverseSyncRange;
@property BOOL syntaxcolorEntry, blockCursor;
@end
@implementation TSDocument
- (void)colorizeVisibleAreaInTextView:(NSTextView *)view {}
- (void)applySourceSelectionColorToTextView:(NSTextView *)view { TSThemeSetSelectionColor(view, self.sourceSelectionColor); }
- (void)applyReverseSyncColorToTextView:(NSTextView *)view {}
- (void)applyInvisibleCharacterColor {}
- (void)applyPreviewColorsFromDictionary:(NSDictionary *)colorDictionary dark:(BOOL)withDarkColors {}
- (void)colorizeExperimentSource {}
@@CHANGE_COLORS@@
@end

static NSString *Describe(NSColor *color)
{
    if (!color) return @"none";
    CGColorRef cg = color.CGColor;
    CFStringRef space = CGColorSpaceCopyName(CGColorGetColorSpace(cg));
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@", space ? (__bridge NSString *)space : @"unnamed"];
    if (space) CFRelease(space);
    const CGFloat *components = CGColorGetComponents(cg);
    for (size_t i = 0; i < CGColorGetNumberOfComponents(cg); i++)
        [out appendFormat:@" %.4f", components[i]];
    return out;
}

static void Print(NSString *label, NSDictionary *attributes)
{
    if (!attributes) { printf("  %s nil\n", label.UTF8String); return; }
    if (!attributes.count) { printf("  %s empty\n", label.UTF8String); return; }
    for (NSString *key in [attributes.allKeys sortedArrayUsingSelector:@selector(compare:)])
        printf("  %s %s %s\n", label.UTF8String, key.UTF8String, Describe(attributes[key]).UTF8String);
}

// A scheme is a value: changing the dictionaries it was made from, or those it returns, changes nothing in it.
static BOOL SchemeIsImmutable(void)
{
    NSMutableDictionary *command = [@{NSForegroundColorAttributeName: NSColor.redColor} mutableCopy];
    NSMutableDictionary *roles = [@{@(TSSyntaxRoleCommand): command} mutableCopy];
    NSMutableDictionary *line = [@{NSBackgroundColorAttributeName: NSColor.yellowColor} mutableCopy];
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithAttributes:roles activeLineAttributes:line
                                                         braceHighlightAttributes:line contentHighlightAttributes:line];
    TSSyntaxColorScheme *copy = [scheme copy];
    command[NSForegroundColorAttributeName] = NSColor.blueColor;
    roles[@(TSSyntaxRoleComment)] = command;
    [line removeAllObjects];
    id returned = [scheme attributesForRole:TSSyntaxRoleCommand];
    if ([returned isKindOfClass:NSMutableDictionary.class] && [returned respondsToSelector:@selector(removeAllObjects)]) {
        @try { [returned removeAllObjects]; } @catch (NSException *exception) {}
    }
    for (TSSyntaxColorScheme *s in @[scheme, copy])
        if (![[s attributesForRole:TSSyntaxRoleCommand][NSForegroundColorAttributeName] isEqual:NSColor.redColor] ||
            [s attributesForRole:TSSyntaxRoleComment].count || s.activeLineAttributes.count != 1)
            return NO;
    return YES;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, const char **argv) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    if (!SchemeIsImmutable()) {
        printf("FAIL: the scheme changed with the dictionaries it was made from\n");
        return 1;
    }
    NSDictionary *themes = [NSDictionary dictionaryWithContentsOfFile:@(argv[1])];
    // The system's selection color in a light window (it follows the accent color; the test fixes it).
    __block NSColor *system = nil;
    [[NSAppearance appearanceNamed:NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
        system = [NSColor.selectedTextBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    printf("systemSelection %.6f %.6f %.6f\n", system.redComponent, system.greenComponent, system.blueComponent);
    // The gray of a selection in a window not in use, as a light and a dark background draw it.
    for (NSAppearanceName kind in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua])
        [[NSAppearance appearanceNamed:kind] performAsCurrentDrawingAppearance:^{
            NSColor *gray = [NSColor.unemphasizedSelectedContentBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            printf("inactiveSelection %s %.6f %.6f %.6f\n", kind == NSAppearanceNameAqua ? "light" : "dark", gray.redComponent,
                   gray.greenComponent, gray.blueComponent);
        }];
    for (NSString *name in [themes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        for (NSString *mode in @[@"light", @"dark"]) {
            NSDictionary *theme = themes[name];
            liteColors = theme; darkColors = theme;
            TSDocument *doc = [TSDocument new];
            doc->textView1 = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            FakeAppearance *appearance = [FakeAppearance new];
            appearance.name = [mode isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
            doc->textWindow = [FakeWindow new];
            doc->textWindow.effectiveAppearance = appearance;
            [doc changeColorsUsingDictionary:theme];
            printf("== %s %s\n", name.UTF8String, mode.UTF8String);
            for (NSString *key in @[@"commandColorAttribute", @"commentColorAttribute", @"markerColorAttribute",
                                    @"markerColorParenAttribute", @"markerColorCurlyAttribute", @"markerColorSquareAttribute",
                                    @"indexColorAttribute", @"footnoteColorAttribute", @"fullwidthSymbolColorAttribute",
                                    @"EntryColorAttribute", @"explColorAttribute1", @"explColorAttribute2", @"explColorAttribute3",
                                    @"explColorAttribute4", @"explColorAttribute5", @"explColorAttribute6", @"explColorAttribute7",
                                    @"commentXMLColorAttribute", @"tagXMLColorAttribute", @"specialXMLColorAttribute",
                                    @"parameterXMLColorAttribute", @"valueXMLColorAttribute"])
                Print(key, [doc valueForKey:key]);
            Print(@"highlightBraces", doc.syntaxColorScheme.braceHighlightAttributes);
            Print(@"highlightContent", doc.syntaxColorScheme.contentHighlightAttributes);
            printf("  editorBackground %s\n  editorText %s\n  invisible %s\n", Describe(doc->textView1.backgroundColor).UTF8String,
                   Describe(doc->textView1.textColor).UTF8String, Describe(doc.invisibleCharacterColor).UTF8String);
            // The roles of the find and replace fields with "Regular expression" on, from the keys of the source.
            NSDictionary<NSString *, NSNumber *> *regex = @{@"regexCharacterClass": @(TSSyntaxRoleRegexCharacterClass),
                @"regexEscape": @(TSSyntaxRoleRegexEscape), @"regexBackreference": @(TSSyntaxRoleRegexBackreference),
                @"regexQuantifier": @(TSSyntaxRoleRegexQuantifier), @"regexAnchor": @(TSSyntaxRoleRegexAnchor),
                @"regexSymbol": @(TSSyntaxRoleRegexSymbol), @"regexIncompatible": @(TSSyntaxRoleRegexIncompatible),
                @"invalid": @(TSSyntaxRoleInvalid)};
            for (NSString *role in @[@"regexCharacterClass", @"regexEscape", @"regexBackreference", @"regexQuantifier", @"regexAnchor",
                                     @"regexSymbol", @"regexIncompatible", @"invalid"])
                Print(role, [doc.syntaxColorScheme attributesForRole:(TSSyntaxRole)regex[role].integerValue]);
        }
    }
    return 0;
} }
'''
program = PROGRAM.replace('@@SUPPORT@@', support).replace('@@SCHEME@@', scheme).replace('@@CHANGE_COLORS@@', change_colors)

themes = {}
for folder, prefix in (('Resources/TeXShop/Themes', ''), ('Resources/Themes', 'reserve-')):
    for path in sorted((ROOT / folder).glob('*.plist')):
        themes[prefix + path.stem] = plistlib.loads(path.read_bytes())
# The nine themes of 5.59, the twenty-five added in 6.00 and the two reserve copies.
assert len(themes) == 36, sorted(themes)
lite = themes['LiteTheme']
# A theme made before the bracket, expl3, footnote, XML and fullwidth keys existed.
themes['made-up-old'] = {key: lite[key] for key in ('EditorBackground', 'EditorText', 'SyntaxComment', 'SyntaxCommand',
                                                    'SyntaxMarker', 'SyntaxIndex', 'EditorHighlightBraces',
                                                    'EditorHighlightContent', 'EditorInvisibleChar') if key in lite}
# Only the marker color among the brackets, a transparent fullwidth background and an opaque one given with three values.
partial = dict(lite)
for key in ('SyntaxMarkerParen', 'SyntaxMarkerCurly', 'SyntaxMarkerSquare', 'SyntaxIndex', 'FootnoteColor', 'EntryColor', 'XMLTag', 'explmsg'):
    partial.pop(key, None)
partial['EditorHighlightZenkakuSymbolBackground'] = [0.2, 0.4, 0.6, 0]
themes['made-up-partial'] = partial
three = dict(lite)
three['EditorHighlightZenkakuSymbolBackground'] = [0.2, 0.4, 0.6]
three.pop('EditorHighlightZenkakuSymbol', None)
themes['made-up-three-values'] = three
# Without the basic syntax colors, or with nothing at all.
bare = {key: value for key, value in lite.items() if key not in ('SyntaxComment', 'SyntaxCommand', 'SyntaxMarker', 'SyntaxMarkerParen',
                                                               'SyntaxMarkerCurly', 'SyntaxMarkerSquare', 'FootnoteColor',
                                                               'EditorHighlightBraces', 'EditorHighlightContent')}
themes['made-up-no-syntax-colors'] = bare
themes['made-up-empty'] = {}
# Themes of users' own whose spare colors would not all do. An anchor whose first spare color is the background takes
# the next one; one whose first spare color the theme lacks takes the built-in color only if it reads on the
# background (set here to the built-in gray of a light window); an escape whose only spare color is a later
# reference's keeps its own.
unreadable = dict(lite)
unreadable['explFunction'] = lite['SyntaxCommand']
unreadable['explIntenseVariable'] = lite['EditorBackground']
themes['made-up-spare-is-background'] = unreadable
missing = dict(lite)
missing['explFunction'] = lite['SyntaxCommand']
missing.pop('explIntenseVariable')
missing['EditorBackground'] = [0.37, 0.37, 0.37, 1]
themes['made-up-spare-missing'] = missing
crowded = dict(lite)
crowded['explIntenseFunction'] = lite['SyntaxCommand']
crowded['explIntenseVariable'] = lite['explVariable']
crowded['explmsg'] = lite['SyntaxCommand']
crowded['explmykey'] = lite['SyntaxMarker']
crowded['explmykeyArgument'] = lite['SyntaxMarkerParen']
themes['made-up-spare-taken-later'] = crowded
# The second spare color reads on the background but not on the theme's gray selection color, nor do the others of
# LiteTheme: the anchor keeps its own color. And one whose character classes have no color of their own, but the color of
# the text, which a spare color also has.
on_selection = dict(lite)
on_selection.update(SyntaxCommand=[0, 0, 0, 1], explFunction=[0, 0, 0, 1], explIntenseVariable=[1, 1, 1, 1],
                    explmsg=[0.52, 0.52, 0.52, 1], EditorSelection=[0.52, 0.52, 0.52, 1], EditorSelectionUsesSystemColor=False)
themes['made-up-spare-unreadable-selected'] = on_selection
plain_class = dict(lite)
plain_class.pop('SyntaxCommand')
plain_class.update(EditorText=[0.45, 0, 0.10, 1], explIntenseFunction=lite['SyntaxMarker'], explIntenseVariable=lite['explFunction'],
                   explmsg=[0.45, 0, 0.10, 1])
themes['made-up-class-in-text-color'] = plain_class
# Character classes in the color of the text, and escapes whose own color is that color too: escapes take another.
plain_escape = dict(plain_class)
plain_escape.update(explIntenseFunction=[0.45, 0, 0.10, 1], explmsg=lite['explmsg'])
themes['made-up-escape-in-text-color'] = plain_escape
# The first spare color, a gray, reads on the white background and on the gray of a selection in a window not in use,
# but not on the system's selection color (the probe runs with that of the default accent color), which this light
# theme uses: the anchor does not take it. And one whose second spare color, after a gray of its selection, is the color
# of the text.
system_selection = dict(lite)
system_selection.update(EditorBackground=[1, 1, 1, 1], SyntaxCommand=[0.22, 0, 0, 1], explFunction=[0.22, 0, 0, 1],
                        explIntenseVariable=[0.48, 0.48, 0.48, 1], EditorSelectionUsesSystemColor=True)
themes['made-up-system-selection'] = system_selection
text_spare = dict(lite)
text_spare.update(EditorText=[0.45, 0, 0.10, 1], explmsg=[0.45, 0, 0.10, 1], SyntaxCommand=lite['explFunction'],
                  explIntenseVariable=[0.52, 0.52, 0.52, 1], EditorSelection=[0.52, 0.52, 0.52, 1], EditorSelectionUsesSystemColor=False)
themes['made-up-spare-is-text'] = text_spare
# The second spare color, after one of the color of comments, is the gray of a selection in a window not in use.
inactive_gray = dict(lite)
inactive_gray.update(EditorBackground=[0x76 / 255] * 3 + [1], EditorSelectionUsesSystemColor=False, EditorSelection=[0x66 / 255] * 3 + [1],
                     SyntaxCommand=[0.22, 0, 0, 1], explFunction=[0.22, 0, 0, 1], SyntaxComment=[0, 0, 0.25, 1],
                     explIntenseVariable=[0, 0, 0.25, 1], explmsg=[0xDC / 255] * 3 + [1])
themes['made-up-spare-is-inactive-gray'] = inactive_gray

with tempfile.TemporaryDirectory(prefix='texshop-syntax-scheme-golden-') as tmp:
    tmp = Path(tmp)
    (tmp / 'probe.m').write_text(program, encoding='utf-8')
    (tmp / 'themes.plist').write_bytes(plistlib.dumps(themes))
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', *include_args(ROOT),
                            str(tmp / 'probe.m'), '-o', str(tmp / 'probe')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    # With the selection color of the default accent color, whatever this Mac has.
    result = subprocess.run([str(tmp / 'probe'), str(tmp / 'themes.plist'), '-AppleHighlightColor', '0.698039 0.843137 1.000000 Blue'],
                            capture_output=True, text=True, timeout=120)
if result.returncode:
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    if args.mutation:
        require_failed_check(args.mutation, result)
        first = next(line for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first.strip()}')
        sys.exit(0)
    sys.exit('FAIL: ' + result.stderr)


def lab(color):
    linear = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in color]
    xyz = ((0.4124564 * linear[0] + 0.3575761 * linear[1] + 0.1804375 * linear[2]) / 0.95047,
           0.2126729 * linear[0] + 0.7151522 * linear[1] + 0.0721750 * linear[2],
           (0.0193339 * linear[0] + 0.1191920 * linear[1] + 0.9503041 * linear[2]) / 1.08883)
    f = [t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116 for t in xyz]
    return 116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])


# In every bundled theme the six parts of a regular expression have colors that can be told apart (the fixture alone
# would only say that they are as they were). The themes of 5.59 show the colors of their keys, as before: Manteuffel
# and, after 6.00 RC 6, LiteTheme and SolarizedDark (whose brackets have the color of markers) have one color for markers
# and parentheses.
REGEX_KEYS = {'regexCharacterClass': 'SyntaxCommand', 'regexEscape': 'explIntenseFunction', 'regexBackreference': 'explVariable',
              'regexQuantifier': 'SyntaxMarker', 'regexAnchor': 'explFunction', 'regexSymbol': 'SyntaxMarkerParen'}
FORMER = ('DarkTheme', 'Dracula', 'GLG-Lite', 'LiteTheme', 'Manteuffel', 'PreTeXt-Dark', 'SolarizedDark', 'SolarizedLite',
          'TransparentTheme', 'reserve-DarkTheme', 'reserve-LiteTheme')
shown, section = {}, None
system, inactive = None, {}
for line in result.stdout.splitlines():
    if line.startswith('systemSelection '):
        system = tuple(float(x) for x in line.split()[1:4])
    elif line.startswith('inactiveSelection '):
        inactive[line.split()[1]] = tuple(float(x) for x in line.split()[2:5])
    elif line.startswith('== '):
        section = line[3:]
        shown[section] = {}
    elif line.split()[0] in REGEX_KEYS:
        shown[section][line.split()[0]] = tuple(float(x) for x in line.split()[3:6])
problems, checked = [], 0
for section, colors in shown.items():
    name = section.rsplit(' ', 1)[0]
    if name.startswith('made-up-'):
        continue
    assert sorted(colors) == sorted(REGEX_KEYS), (section, colors)
    checked += 1
    roles = sorted(colors)
    for i, first in enumerate(roles):
        for second in roles[i + 1:]:
            if name in ('Manteuffel', 'LiteTheme', 'reserve-LiteTheme', 'SolarizedDark') and {first, second} == {'regexQuantifier', 'regexSymbol'}:
                continue
            difference = math.dist(lab(colors[first]), lab(colors[second]))
            if difference < 10:
                problems.append(f'{section}: {first} and {second} are {difference:.1f} apart')
    if name in FORMER:
        for role, key in REGEX_KEYS.items():
            if any(abs(a - b) > 0.00006 for a, b in zip(colors[role], themes[name][key][:3])):
                problems.append(f'{section}: {role} is not the color of {key}')
assert checked == 72, checked
# The made-up themes above take the spare color that does, or keep the colors of their own keys.
for name, role, key in (('made-up-spare-is-background', 'regexAnchor', 'explmsg'),
                        ('made-up-spare-unreadable-selected', 'regexAnchor', 'explFunction'),
                        ('made-up-spare-taken-later', 'regexEscape', 'explIntenseFunction'),
                        ('made-up-spare-taken-later', 'regexBackreference', 'explVariable')):
    for mode in ('light', 'dark'):
        if any(abs(a - b) > 0.00006 for a, b in zip(shown[f'{name} {mode}'][role], themes[name][key][:3])):
            problems.append(f'{name} {mode}: {role} is not the color of {key}')


def luminance(color):
    linear = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in color[:3]]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(first, second):
    a, b = luminance(first), luminance(second)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)


# Every part of a regular expression whose color was changed reads on the background, and on a selection color of the
# theme's own, at least as well as before.
for section, colors in shown.items():
    name = section.rsplit(' ', 1)[0]
    if name not in themes or 'EditorBackground' not in themes[name]:
        continue
    background = themes[name]['EditorBackground']
    light = luminance(background) >= 0.18
    grounds = [('background', background), ('gray of an inactive selection', inactive['light' if light else 'dark'])]
    switch = themes[name].get('EditorSelectionUsesSystemColor')
    if isinstance(switch, (bool, int)) and not switch:
        if 'EditorSelection' in themes[name]:
            grounds.append(('selection', themes[name]['EditorSelection']))
    elif light:
        # The system's selection keeps the colors of syntax coloring on a light background.
        grounds.append(('system selection', system))
    for role, key in REGEX_KEYS.items():
        for ground_name, ground in grounds:
            if key in themes[name] and min(3, contrast(themes[name][key], ground)) - contrast(colors[role], ground) > 0.001:
                problems.append(f'{section}: {role} reads less well on the {ground_name} than the color of {key}')
# Character classes without a color of their own have the color of the text: escapes do not take it.
for mode in ('light', 'dark'):
    for name in ('made-up-class-in-text-color', 'made-up-escape-in-text-color'):
        if math.dist(lab(shown[f'{name} {mode}']['regexEscape']), lab((0.45, 0, 0.10))) < 10:
            problems.append(f'{name} {mode}: the escape has the color of the text')
    # The gray reads on the background and on the gray of an inactive selection as well as the anchor's own color
    # (contrast 3 is enough): only the system's selection rules it out.
    theme = themes['made-up-system-selection']
    spare, own = theme['explIntenseVariable'], theme['explFunction']
    for ground in (theme['EditorBackground'], inactive['light']):
        assert contrast(spare, ground) >= min(3, contrast(own, ground)), ground
    assert contrast(spare, system) < min(3, contrast(own, system)), system
    if math.dist(lab(shown[f'made-up-system-selection {mode}']['regexAnchor']), lab(spare[:3])) < 1:
        problems.append(f'made-up-system-selection {mode}: the anchor has a color that cannot be read on the system\'s selection')
# A part that takes another color than its key's does not take the color of the text or of comments.
for section, colors in shown.items():
    name = section.rsplit(' ', 1)[0]
    theme = themes[name]
    for role, key in REGEX_KEYS.items():
        if key not in theme or math.dist(lab(colors[role]), lab(theme[key][:3])) < 0.5:
            continue
        for plain in ('EditorText', 'SyntaxComment'):
            if plain in theme and math.dist(lab(colors[role]), lab(theme[plain][:3])) < 10:
                problems.append(f'{section}: {role} took a color near that of {plain}')
if problems:
    for line in problems[:10]:
        print('FAIL: ' + line)
    if args.mutation:
        print(f'PASS: detected mutation {args.mutation}: FAIL: {problems[0]}')
        sys.exit(0)
    sys.exit(f'FAIL: {len(problems)} colors of the parts of a regular expression')
if not args.mutation and not args.update:
    print(f'PASS: in {checked // 2} bundled themes and both appearances the six parts of a regular expression differ in color '
          '(but repetitions and groups in Manteuffel, LiteTheme and SolarizedDark), and no part reads less well than in the color of its key')

# The system's colors, which the checks above read, are not recorded: they are those of the macOS that runs the test.
record = (f'# Syntax coloring colors of {len(themes)} themes. Rewrite with run-syntax-color-scheme-golden.py --update.\n'
          + ''.join(line for line in result.stdout.splitlines(keepends=True) if not line.startswith(('systemSelection ', 'inactiveSelection '))))
if args.update:
    GOLDEN.write_text(record, encoding='utf-8')
    print(f'Wrote {GOLDEN.relative_to(ROOT)} ({len(themes)} themes)')
    sys.exit(0)
expected = GOLDEN.read_text(encoding='utf-8')
if record != expected:
    current, theme = {}, None
    differences = []
    old_lines, new_lines = expected.splitlines(), record.splitlines()
    for old, new in zip(old_lines, new_lines):
        if new.startswith('== '):
            theme = new[3:]
        if old != new:
            differences.append(f'{theme}: {old.strip()} -> {new.strip()}')
    if len(old_lines) != len(new_lines):
        differences.append(f'{len(old_lines)} lines -> {len(new_lines)} lines')
    for line in differences[:10]:
        print('FAIL: ' + line)
    if args.mutation:
        print(f'PASS: detected mutation {args.mutation}: FAIL: {differences[0]}')
        sys.exit(0)
    sys.exit(f'FAIL: the colors of {len(differences)} entries changed')
if args.mutation:
    sys.exit(f'FAIL: mutation {args.mutation} was not detected')
print(f'PASS: the syntax coloring colors of {len(themes)} themes in light and dark windows are unchanged')
