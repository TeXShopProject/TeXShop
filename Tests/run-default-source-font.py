#!/usr/bin/env python3
"""The default source font is the monospaced system font (SF Mono), and a saved source font that cannot be used gives it.

The font functions of Sources/Utilities/TSFontSupport.h, -[NSText setFontSafely:], and the production
-[TSDocument setDocumentFontFromPreferences:], -fixUpTabs and the lines that give a document its font when it opens
are compiled onto a small document stand-in whose two source views show one text, as a split source does. The views
are never put in a window and the settings stay in memory.

Checked: the default font and its fallbacks when AppKit gives no monospaced system font or Menlo; which fonts are
the monospaced system font; that a text view takes it; its name in Settings; the font, typing font and tabs of both
halves of the source for a saved font that can be used, none, damaged data, a font the source does not take, sizes
out of 1-288 and sizes that are not finite (written into the saved data, as AppKit reads them back); and, with
SaveDocumentFont off, the default font in both halves when a document opens and after a change of the settings.
The saved data is never changed. --mutations checks that each rule is needed."""
from pathlib import Path
import argparse, re, subprocess, sys, tempfile
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
DOCUMENT = 'Sources/Document/TSDocument.m'
HEADER = 'Sources/Utilities/TSFontSupport.h'
SAFELY = 'Sources/Utilities/NSText-Extras.m'

MUTATIONS = {
    'size-not-kept': (HEADER, '    return MIN(MAX(size, 1.0), 288.0);\n', '    return size;\n'),
    'infinite-size-kept': (HEADER, '    if (!isfinite(size)) return TSDefaultDocumentFontSize;\n', ''),
    'never-system-font': (HEADER, '    return font != nil && family.length > 0 && [font.familyName isEqualToString:family];',
                          '    return NO;'),
    'fallback-not-in-panel': (HEADER, '    if (menlo != nil && [available containsObject:menlo.fontName]) [candidates addObject:menlo];',
                              '    if (menlo != nil) [candidates addObject:menlo];'),
    'saved-infinite-used': (HEADER, '    if (saved != nil && isfinite(saved.pointSize) && TSFontIsUsableForText(saved)) {',
                            '    if (saved != nil && TSFontIsUsableForText(saved)) {'),
    'refused-saved-used': (HEADER, '    if (saved != nil && isfinite(saved.pointSize) && TSFontIsUsableForText(saved)) {',
                           '    if (saved != nil && isfinite(saved.pointSize)) {'),
    'default-at-default-size': (HEADER, '    return TSDefaultDocumentFont(saved != nil ? saved.pointSize : TSDefaultDocumentFontSize);',
                                '    return TSDefaultDocumentFont(TSDefaultDocumentFontSize);'),
    'default-size-12': (HEADER, 'static const CGFloat TSDefaultDocumentFontSize = 13.0;', 'static const CGFloat TSDefaultDocumentFontSize = 12.0;'),
    'display-name-with-dot': (HEADER, '    if (!TSIsSystemMonospacedFont(font)) return font.displayName ?: font.fontName;',
                              '    return font.displayName ?: font.fontName;'),
    'safely-panel-only': (SAFELY, '    if (TSFontIsUsableForText(aFont))',
                          '    if ([[[NSFontManager sharedFontManager] availableFonts] containsObject:aFont.fontName])'),
    # -setDocumentFontFromPreferences: ends in -fixUpTabs, which gives both halves the same font again, so the font it
    # gives first is checked by run-tab-width.py (refused-font-kept) and the cases below, not by a mutation here.
    'open-without-default': (DOCUMENT, '\t\t[textView1 setFontSafely:defaultFont];\n\t\t[textView2 setFontSafely:defaultFont];\n', ''),
}

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutations', action='store_true')
args = parser.parse_args()


def method(source, signature):
    """A method or function from its signature to the closing brace at the start of a line."""
    start = source.index('\n' + signature) + 1
    end = re.compile(r'\n ?\}\n').search(source, start)
    return source[start:end.end()]


def opening(source):
    """The lines that give a document its font when it opens (-windowControllerDidLoadNib:)."""
    start = source.index('\tif ([SUD boolForKey:SaveDocumentFontKey] == YES)\n\t{\n\t\t[self setDocumentFontFromPreferences:nil];')
    end = source.index('\n\n\n\t[pdfView setDocument: self];', start)
    return source[start:end]


globals_m = source_file(root, 'globals.m').read_text(encoding='latin1')
keys = dict(re.findall(r'^NSString \*(\w+Key)\s*=\s*(@"[^"]*");', globals_m, re.M))
defines = '\n'.join(f'#define {k} {v}' for k, v in sorted(keys.items()))

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TSFontSupport.h"
#import "TestAppKitIsolation.h"
#import "TSSourceFormatRanges.h"
#define SUD TSIsolatedAppKitDefaults
@@DEFINES@@
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }

@interface NSText (Extras)
- (void)setFontSafely:(NSFont *)aFont;
@end

@interface TSDocument : NSObject {
@public
    NSTextView *textView, *textView1, *textView2;
    NSTextStorage *_textStorage;
}
- (void)applyExperimentTextLayout;
- (void)fixUpTabs;
- (void)setDocumentFontFromPreferences:(NSNotification *)notification;
- (void)openFont;
@end

@@TAB_STOPS@@

@implementation TSDocument
- (void)applyExperimentTextLayout {}
@@FIX_UP_TABS@@
@@SET_DOCUMENT_FONT@@
- (void)openFont
{
@@OPENING@@
}
@end

// A document whose two source views show one text, as a split source does; neither is in a window. The views start
// in Helvetica 13, as from the nib.
static TSDocument *MakeDocument(NSString *text)
{
    TSDocument *document = [TSDocument new];
    document->_textStorage = [[NSTextStorage alloc] initWithString:text];
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        NSLayoutManager *layout = [NSLayoutManager new];
        NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(100000, 1.0e7)];
        [layout addTextContainer:container];
        [document->_textStorage addLayoutManager:layout];
        NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100000, 1000) textContainer:container];
        view.font = [NSFont fontWithName:@"Helvetica" size:13];
        [views addObject:view];
    }
    document->textView = document->textView1 = views[0];
    document->textView2 = views[1];
    return document;
}

static BOOL Same(NSFont *a, NSFont *b) { return a && b && [a.fontName isEqual:b.fontName] && a.pointSize == b.pointSize; }
static NSString *Name(NSFont *font) { return font ? [NSString stringWithFormat:@"%@ %g", font.fontName, font.pointSize] : @"none"; }

// The saved data of `font` with its size written as `size`, as settings written by hand or by another version are.
static NSData *SavedWithSize(NSFont *font, float size)
{
    NSFont *marked = [NSFont fontWithDescriptor:font.fontDescriptor size:77.25];
    NSMutableData *data = [[NSArchiver archivedDataWithRootObject:marked] mutableCopy];
    float mark = 77.25f;
    NSRange at = [data rangeOfData:[NSData dataWithBytes:&mark length:4] options:0 range:NSMakeRange(0, data.length)];
    if (at.location == NSNotFound) { Check(NO, @"the size can be written into the saved data"); return data; }
    [data replaceBytesInRange:at withBytes:&size];
    return data;
}

// Both halves of the source and their typing show `want`, and a tab is as wide as `spaces` spaces of it.
static void CheckSource(TSDocument *document, NSFont *want, NSInteger spaces, NSString *label)
{
    for (NSTextView *view in @[document->textView1, document->textView2]) {
        NSString *half = view == document->textView1 ? @"upper" : @"lower";
        NSFont *shown = document->_textStorage.length ? [document->_textStorage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : view.font;
        Check(Same(shown, want), [NSString stringWithFormat:@"%@: the %@ half shows %@, not %@", label, half, Name(shown), Name(want)]);
        Check(Same(view.typingAttributes[NSFontAttributeName], want), [NSString stringWithFormat:@"%@: the %@ half types in %@, not %@",
              label, half, Name(view.typingAttributes[NSFontAttributeName]), Name(want)]);
    }
    if (spaces > 0) {
        CGFloat space = [@" " sizeWithAttributes:@{NSFontAttributeName: want}].width;
        NSParagraphStyle *style = document->textView1.defaultParagraphStyle;
        Check(fabs(style.tabStops.firstObject.location - spaces * space) < 0.01, [NSString stringWithFormat:
              @"%@: the first tab stop is at %.3f, %ld spaces of %@ are %.3f", label, style.tabStops.firstObject.location,
              (long)spaces, Name(want), spaces * space]);
    }
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    NSArray<NSString *> *panel = NSFontManager.sharedFontManager.availableFonts;
    NSFont *mono12 = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    // The default font, at the default size (13 points).
    NSFont *monoDefault = [NSFont monospacedSystemFontOfSize:TSDefaultDocumentFontSize weight:NSFontWeightRegular];
    Check(TSDefaultDocumentFontSize == 13, @"the default size is 13");
    NSFont *menlo14 = [NSFont fontWithName:@"Menlo-Regular" size:14];
    Check(mono12 && menlo14 && [panel containsObject:@"Menlo-Regular"], @"AppKit gives the monospaced system font, and Menlo is installed");
    Check(![panel containsObject:mono12.fontName], @"the monospaced system font is not among the fonts of the Font panel");

    // 1, 9. The default font and its fallbacks; each is one a text view takes.
    Check(Same(TSDefaultDocumentFont(12), mono12) && Same(TSDefaultDocumentFont(17), [NSFont monospacedSystemFontOfSize:17 weight:NSFontWeightRegular]),
          @"the default font is the monospaced system font, at the size asked");
    Check(TSDefaultDocumentFont(INFINITY).pointSize == 13 && TSDefaultDocumentFont(NAN).pointSize == 13 &&
          TSDefaultDocumentFont(1000).pointSize == 288 && TSDefaultDocumentFont(0.25).pointSize == 1,
          @"the default font keeps its size between 1 and 288, and is 13 for a size that is not finite");
    NSFont *withoutSystem = TSDefaultDocumentFontFrom(12, nil, panel);
    Check([withoutSystem.fontName isEqual:@"Menlo-Regular"] && TSFontIsUsableForText(withoutSystem), @"without the monospaced system font, Menlo");
    NSMutableArray *noMenlo = [panel mutableCopy]; [noMenlo removeObject:@"Menlo-Regular"];
    NSFont *fixed = [NSFont userFixedPitchFontOfSize:12];
    NSFont *withoutMenlo = TSDefaultDocumentFontFrom(12, nil, noMenlo);
    if ([noMenlo containsObject:fixed.fontName])
        Check(Same(withoutMenlo, fixed) && TSFontIsUsableForText(withoutMenlo), [@"without Menlo, the user's fixed-pitch font: " stringByAppendingString:Name(withoutMenlo)]);
    else
        Check(Same(withoutMenlo, [NSFont userFontOfSize:12]), [@"without Menlo and the fixed-pitch font, the user font: " stringByAppendingString:Name(withoutMenlo)]);
    NSFont *withNothing = TSDefaultDocumentFontFrom(12, nil, @[]);
    Check(Same(withNothing, [NSFont userFontOfSize:12]), @"with no font of the panel, the user font");

    // 2. The monospaced system font, in any weight or slant; other fonts are not.
    NSFont *semibold = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold];
    NSFont *light = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightLight];
    NSFont *italic = [NSFontManager.sharedFontManager convertFont:mono12 toHaveTrait:NSItalicFontMask];
    Check(TSIsSystemMonospacedFont(mono12) && TSIsSystemMonospacedFont(semibold) && TSIsSystemMonospacedFont(light) && TSIsSystemMonospacedFont(italic),
          @"Regular, Semibold, Light and italic are the monospaced system font");
    Check(!TSIsSystemMonospacedFont(menlo14) && !TSIsSystemMonospacedFont([NSFont fontWithName:@"Helvetica" size:12]) && !TSIsSystemMonospacedFont(nil),
          @"Menlo, Helvetica and no font are not");
    NSFont *separate = [NSFont fontWithName:@"SFMono-Regular" size:12];
    if (separate && ![separate.fontName hasPrefix:@"."])
        Check(!TSIsSystemMonospacedFont(separate), @"the separately installed SF Mono is an ordinary font");

    // 5. A text view takes the monospaced system font, and still refuses a font that is not in the panel.
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    view.font = menlo14;
    [view setFontSafely:semibold];
    Check(Same(view.font, semibold), @"a text view takes the monospaced system font");
    NSFont *refused = nil;
    for (NSString *name in @[@"Courier", @"Times-Roman", @"LastResort", @".SFNS-Regular"]) {
        NSFont *font = [NSFont fontWithName:name size:12];
        if (font && ![panel containsObject:font.fontName] && !TSIsSystemMonospacedFont(font)) { refused = font; break; }
    }
    if (refused) {
        [view setFontSafely:refused];
        Check(Same(view.font, semibold), [@"a text view refuses a font that is not in the panel: " stringByAppendingString:Name(refused)]);
    } else printf("note: every font tried is in the panel here\n");

    // 6. The name in Settings.
    Check([TSDocumentFontDisplayName(mono12) isEqual:@"SF Mono Regular"], [@"the monospaced system font is named SF Mono Regular: " stringByAppendingString:TSDocumentFontDisplayName(mono12)]);
    Check([TSDocumentFontDisplayName(semibold) hasPrefix:@"SF Mono"] && ![TSDocumentFontDisplayName(semibold) containsString:@"."], @"its other weights are named SF Mono too");
    Check([TSDocumentFontDisplayName(menlo14) isEqual:menlo14.displayName], @"another font keeps its own name");

    // 8, 14. With SaveDocumentFont on, what the saved data gives both halves of the source; the data is not changed.
    [SUD setBool:YES forKey:SaveDocumentFontKey];
    [SUD setInteger:4 forKey:tabsKey];
    NSFont *menlo = [NSFont fontWithName:@"Menlo-Regular" size:12];
    NSMutableArray *cases = [NSMutableArray arrayWithArray:@[
        @[@"Menlo 14", [NSArchiver archivedDataWithRootObject:menlo14], menlo14],
        @[@"SF Mono Semibold", [NSArchiver archivedDataWithRootObject:semibold], semibold],
        @[@"no saved font", NSNull.null, monoDefault],
        @[@"damaged data", [@"not a font" dataUsingEncoding:NSUTF8StringEncoding], monoDefault],
        @[@"data of a string", [NSArchiver archivedDataWithRootObject:@"Menlo"], monoDefault],
    ]];
    if (refused) [cases addObject:@[@"a font the source does not take, at 15", [NSArchiver archivedDataWithRootObject:[NSFont fontWithDescriptor:refused.fontDescriptor size:15]],
                                    [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightRegular]]];
    for (NSFont *base in @[menlo, mono12]) {
        NSString *family = base == menlo ? @"Menlo" : @"SF Mono";
        NSFont *(^sized)(CGFloat) = ^NSFont *(CGFloat size) { return [NSFont fontWithDescriptor:base.fontDescriptor size:size]; };
        [cases addObjectsFromArray:@[
            @[[family stringByAppendingString:@" of an infinite size"], SavedWithSize(base, INFINITY), monoDefault],
            @[[family stringByAppendingString:@" of 1e20"], SavedWithSize(base, 1e20f), sized(288)],
            @[[family stringByAppendingString:@" of 289"], SavedWithSize(base, 289), sized(288)],
            @[[family stringByAppendingString:@" of 0.5"], SavedWithSize(base, 0.5), sized(1)],
            @[[family stringByAppendingString:@" of 1"], SavedWithSize(base, 1), sized(1)],
            @[[family stringByAppendingString:@" of 288"], SavedWithSize(base, 288), sized(288)],
            // AppKit reads these back as 12, 12 and 13; a change of that is found by the check of each macOS update.
            @[[family stringByAppendingString:@" of 0"], SavedWithSize(base, 0), sized(12)],
            @[[family stringByAppendingString:@" of -1"], SavedWithSize(base, -1), sized(12)],
            @[[family stringByAppendingString:@" of NaN"], SavedWithSize(base, NAN), sized(13)],
        ]];
    }
    for (NSArray *item in cases) {
        NSString *label = item[0]; id data = item[1]; NSFont *want = item[2];
        if (data == NSNull.null) [SUD removeObjectForKey:DocumentFontKey]; else [SUD setObject:data forKey:DocumentFontKey];
        Check(Same(TSUsableDocumentFont(data == NSNull.null ? nil : data), want), [NSString stringWithFormat:@"%@ gives %@, not %@", label,
              Name(TSUsableDocumentFont(data == NSNull.null ? nil : data)), Name(want)]);
        for (NSString *text in @[@"\tx\n", @""]) {
            TSDocument *document = MakeDocument(text);
            [document setDocumentFontFromPreferences:nil];
            CheckSource(document, want, text.length ? 4 : 0, [NSString stringWithFormat:@"%@, %@ source", label, text.length ? @"a" : @"an empty"]);
            document = MakeDocument(text);
            [document openFont];
            CheckSource(document, want, 0, [NSString stringWithFormat:@"%@, %@ source opened", label, text.length ? @"a" : @"an empty"]);
        }
        id after = [SUD objectForKey:DocumentFontKey];
        Check(data == NSNull.null ? after == nil : [after isEqual:data], [label stringByAppendingString:@": the saved data is not changed"]);
    }

    // 15. With SaveDocumentFont off and Menlo 18 saved: the default font when a document opens, its tabs as they
    // were made; after a change of the settings, the default font, with the tabs measured in it.
    [SUD setBool:NO forKey:SaveDocumentFontKey];
    NSData *menlo18 = [NSArchiver archivedDataWithRootObject:[NSFont fontWithName:@"Menlo-Regular" size:18]];
    [SUD setObject:menlo18 forKey:DocumentFontKey];
    for (NSString *text in @[@"\tx\n", @""]) {
        NSString *which = text.length ? @"a source" : @"an empty source";
        TSDocument *document = MakeDocument(text);
        NSParagraphStyle *before = document->textView1.defaultParagraphStyle;
        [document openFont];
        CheckSource(document, monoDefault, 0, [@"SaveDocumentFont off, opened: " stringByAppendingString:which]);
        Check(document->textView1.defaultParagraphStyle == before || [document->textView1.defaultParagraphStyle isEqual:before], [@"SaveDocumentFont off, opened: the tabs are left as they were made, " stringByAppendingString:which]);
        [document setDocumentFontFromPreferences:nil];
        CheckSource(document, monoDefault, text.length ? 4 : 0, [@"SaveDocumentFont off, after a change of the settings: " stringByAppendingString:which]);
    }
    Check([[SUD objectForKey:DocumentFontKey] isEqual:menlo18], @"SaveDocumentFont off: the saved data is not changed");

    if (failures) return 1;
    printf("PASS: the default source font is the monospaced system font, with its fallbacks; text views take it and Settings "
           "names it SF Mono; %lu kinds of saved data give both halves of the source, their typing and their tabs the same font, "
           "and with SaveDocumentFont off both halves take the default font\n", (unsigned long)cases.count);
} return 0; }
'''


def build_and_run(text):
    program = PROGRAM
    for name, value in {'DEFINES': defines,
                        'TAB_STOPS': method(text[DOCUMENT], 'static NSArray *tabStopArrayForFontAndTabWidth('),
                        'FIX_UP_TABS': method(text[DOCUMENT], '- (void)fixUpTabs {'),
                        'SET_DOCUMENT_FONT': method(text[DOCUMENT], '- (void)setDocumentFontFromPreferences:(NSNotification *)notification'),
                        'OPENING': opening(text[DOCUMENT])}.items():
        program = program.replace(f'@@{name}@@', value)
    with tempfile.TemporaryDirectory(prefix='texshop-default-source-font-') as tmp:
        tmp = Path(tmp)
        (tmp / 'probe.m').write_text(program, encoding='latin1')
        (tmp / 'TSFontSupport.h').write_text(text[HEADER])
        (tmp / 'NSText-Extras.m').write_text(text[SAFELY])
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(tmp), *include_args(root),
                                '-I', str(root / 'Tests'), str(tmp / 'probe.m'), str(tmp / 'NSText-Extras.m'), '-o', str(tmp / 'probe')],
                               capture_output=True, text=True)
        if built.returncode:
            sys.exit('FAIL: the probe did not compile: ' + built.stderr[-2000:])
        return subprocess.run([str(tmp / 'probe')], capture_output=True, text=True, timeout=300)


sources = {path: (root / path).read_text(encoding='latin1' if path == DOCUMENT else 'utf-8') for path in (DOCUMENT, HEADER, SAFELY)}
result = build_and_run(sources)
print(result.stdout, end='')
if result.returncode:
    print(result.stderr)
    sys.exit('FAIL')
if args.mutations:
    for name, (path, old, new) in MUTATIONS.items():
        assert sources[path].count(old) == 1, f'{name}: the text to change is not found once in {path}'
        mutated = dict(sources, **{path: sources[path].replace(old, new)})
        outcome = build_and_run(mutated)
        fails = [line for line in outcome.stdout.splitlines() if line.startswith('FAIL')]
        if not outcome.returncode or not fails:
            sys.exit(f'FAIL: mutation {name} was not detected')
        print(f'DETECTED {name}: {fails[0]}')
