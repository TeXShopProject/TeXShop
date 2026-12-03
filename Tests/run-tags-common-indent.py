#!/usr/bin/env python3
"""Check that the Tags menus leave out the indentation all the tags of a document share.

TeXShop puts a heading before each tag, indented with spaces by its level (chapter and part
none, section 4, subsection 8, subsubsection and paragraph 12; the lines with "%:" 16; the
ConTeXt and XML tables have their own). The spaces all the tags of a document begin with are
left out, so that a document whose tags are only "%:" lines, or that has no chapter, starts at
the left edge of the menu; the differences between levels stay. Only the spaces of the headings
count, never the spaces the text of a tag begins with. The three menus (the Tags menu in the
menu bar, the Tags menu of the toolbar and that of the other part of a split window) get the
same titles, in the order of the document, with the line number as tag and the line as
represented object.

The production setupTags1 and getNextLineForText:, the XML helpers of TSDocument-XML.m and the
tag tables of TSAppDelegate.m are compiled onto a small stand-in for the document. No window
is shown and no menu is opened; preferences are registered in memory. Each rule is then broken
in the production code, and the check must notice.
"""
import os, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args, source_file

root = Path(__file__).resolve().parents[1]
document = source_file(root, 'TSDocument.m').read_text()
xml = source_file(root, 'TSDocument-XML.m').read_text()
delegate = source_file(root, 'TSAppDelegate.m').read_text()

fragments = []
def method(source, signature):
    fragment = production_method(source, signature)
    fragments.append(('complete method:' + signature, source, fragment))
    return fragment
def span(source, first, last):
    assert source.count(first) == 1, first
    start = source.index(first); end = source.index(last, start) + len(last)
    fragment = source[start:end]
    fragments.append(('statements:' + first, source, fragment))
    return fragment

INDENT = span(document, '// The number of spaces that begin the heading TeXShop puts before a tag', '    return count;\n}')
SETUP = method(document, '- (void) setupTags1\n{')
NEXT_LINE = method(document, '- (NSString *) getNextLineForText: (NSString *)text ofLength: (NSUInteger)length fromLocation: (NSUInteger *)startLocation')
XML = '\n'.join(method(xml, s) for s in ['- (NSInteger)xmlTag: (NSString *)line;', '- (NSString *)xmlGetTitle: (NSString *)titleLine',
                                          '- (NSString *)xmlGetImageSource: (NSString *)titleLine'])
TABLES = span(delegate, '    if ([SUD boolForKey: ConTeXtTagsKey]) {', '                            @"mark: ",\n                            nil];')

PROGRAM = r'''
#import "TestAppKitIsolation.h"
#import <Cocoa/Cocoa.h>
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *CreateTagListKey = @"CreateTagList", *TagSectionsKey = @"TagSections", *ConTeXtTagsKey = @"ConTeXtTags";
static NSArray *g_taggedTeXSections, *g_taggedTagSections, *g_taggedXMLSections, *g_taggedXMLTagSections;
static bool g_activeXMLTags[11];
static NSInteger g_texChar = '\\', g_commentChar = '%';
static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) failures++; fprintf(stderr, "%s%s\n", ok ? "ok: " : "FAIL: ", what.UTF8String); }

@interface Tables : NSObject
@end
@implementation Tables
- (void)updateXMLTabs { for (int i = 0; i < 11; i++) g_activeXMLTags[i] = true; }
- (void)make
{
@@TABLES@@
}
@end

@interface TextStandIn : NSObject
@property NSString *string;
@end
@implementation TextStandIn
@end

@interface TSDocument : NSObject
{
@public
    NSPopUpButton *tags, *stags;
    TextStandIn *textView;
    BOOL fileIsTex, xmlNoParameter;
    NSUInteger tagLocation, tagLocationLine;
}
@property BOOL fileIsXML;
@end
@implementation TSDocument
- (void)doTag:(id)sender {}
@@INDENT@@
@@SETUP@@
@@NEXT_LINE@@
@@XML@@
@end

// The titles of the three menus, after the first item of each pull-down menu, which is its title.
static NSArray<NSString *> *Titles(TSDocument *d, NSString *source, BOOL context, BOOL xml)
{
    [SUD registerDefaults:@{CreateTagListKey: @YES, TagSectionsKey: @YES, ConTeXtTagsKey: @(context)}];
    [[Tables new] make];
    d->textView.string = source; d.fileIsXML = xml;
    [d setupTags1];
    NSMenu *bar = [[NSApp.mainMenu itemWithTitle:@"Tags"] submenu];
    NSMutableArray *a = [NSMutableArray array], *b = [NSMutableArray array], *c = [NSMutableArray array];
    Check([d->tags itemAtIndex:0].title.length > 0 && [[d->tags itemAtIndex:0].title isEqual:[d->stags itemAtIndex:0].title], @"the pull-down menus keep their title first");
    for (NSInteger i = 1; i < d->tags.numberOfItems; i++) [a addObject:[d->tags itemAtIndex:i].title];
    for (NSInteger i = 1; i < d->stags.numberOfItems; i++) [b addObject:[d->stags itemAtIndex:i].title];
    for (NSMenuItem *item in bar.itemArray) [c addObject:item.title];
    Check([a isEqual:b] && [a isEqual:c], [NSString stringWithFormat:@"the three menus are the same: %@ / %@ / %@", a, b, c]);
    NSMutableArray<NSMenuItem *> *items = [NSMutableArray array];
    for (NSInteger i = 1; i < d->tags.numberOfItems; i++) [items addObject:[d->tags itemAtIndex:i]];
    for (NSInteger i = 1; i < d->stags.numberOfItems; i++) [items addObject:[d->stags itemAtIndex:i]];
    [items addObjectsFromArray:bar.itemArray];
    BOOL wired = YES;
    for (NSMenuItem *item in items) wired = wired && item.target == d && item.action == @selector(doTag:) && [item.representedObject isKindOfClass:NSString.class]
        && [[source componentsSeparatedByString:@"\n"] containsObject:[item.representedObject stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    Check(wired, @"every item of the three menus goes to doTag: of the document with a line of the source");
    return a;
}

static void Expect(TSDocument *d, NSString *what, NSString *source, BOOL context, BOOL xml, NSArray *want)
{
    // The title of a "%:" line or of a command without braces ends with the line's newline, as it always has.
    NSMutableArray *got = [NSMutableArray array];
    for (NSString *title in Titles(d, source, context, xml))
        [got addObject:[title stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    Check([got isEqual:want], [NSString stringWithFormat:@"%@: %@", what, [got componentsJoinedByString:@" | "]]);
}

int main(int argc, const char *argv[]) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSMenu *main = [NSMenu new]; NSMenuItem *tagsItem = [main addItemWithTitle:@"Tags" action:NULL keyEquivalent:@""];
    tagsItem.submenu = [[NSMenu alloc] initWithTitle:@"Tags"]; NSApp.mainMenu = main;
    TSDocument *d = [TSDocument new];
    d->tags = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    d->stags = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    d->textView = [TextStandIn new]; d->fileIsTex = YES;

    Expect(d, @"only %: lines start at the left edge", @"%:登竜門\nx = 1\n%:高２夏期Ｂ\n", NO, NO, @[@"登竜門", @"高２夏期Ｂ"]);
    Expect(d, @"the spaces of the text of a %: line are kept", @"%:  two\n%: one\n", NO, NO, @[@"  two", @" one"]);
    Expect(d, @"no chapter: section at the left edge, the levels kept",
           @"\\section{A}\n\\subsection{B}\n\\subsubsection{C}\n\\paragraph{P}\n%:note\n", NO, NO,
           @[@"section: A", @"    subsection: B", @"        subsubsection: C", @"        paragraph: P", @"            note"]);
    Expect(d, @"a chapter keeps every indentation as before",
           @"\\chapter{K}\n\\section{A}\n%:note\n", NO, NO, @[@"chapter: K", @"    section: A", @"                note"]);
    Expect(d, @"subsections and %: lines only: subsection at the left edge",
           @"\\subsection{B}\n%:note\n\\subsection{D}\n", NO, NO, @[@"subsection: B", @"        note", @"subsection: D"]);
    Expect(d, @"beamer frames at 6", @"\\begin{frame}\n\\frametitle{T}\n", NO, NO, @[@"frame: ", @"  frametitle: T"]);
    Expect(d, @"ConTeXt: subsections only", @"\\subsection{B}\n\\subsubsection{C}\n", YES, NO, @[@"subsection: B", @"    subsubsection: C"]);
    Expect(d, @"XML: sections at 1 begin at the left edge", @"<section>\n<title>S</title>\n<subsection>\n<title>U</title>\n", NO, YES,
           @[@"section: S", @"  subsection: U"]);
    Expect(d, @"XML: a mark keeps the others in place", @"<!--!M-->\n<section>\n<title>S</title>\n", NO, YES, @[@"main: M", @" section: S"]);
    Expect(d, @"XML: a mark after a section", @"<section>\n<title>S</title>\n<!--!M-->\n", NO, YES, @[@" section: S", @"main: M"]);
    Expect(d, @"no tags: empty menus", @"plain text\nmore\n", NO, NO, @[]);

    // The line numbers and lines stay with their items.
    Titles(d, @"\\section{A}\nx\n%:B\n", NO, NO);
    Check([d->tags itemAtIndex:1].tag == 1 && [d->tags itemAtIndex:2].tag == 3 && [[[d->tags itemAtIndex:2] representedObject] hasPrefix:@"%:B"]
          && [[[NSApp.mainMenu itemWithTitle:@"Tags"] submenu] itemAtIndex:1].tag == 3, @"line numbers and lines follow the items");
    if (failures) return 1;
    fprintf(stderr, "PASS: the Tags menus leave out the indentation all tags share, keep the levels and the spaces of the text, the same in the three menus\n");
} return 0; }
'''

MUTATIONS = {
    'nothing left out': ('        titleString = [entry[0] substringFromIndex: common];\n', '        titleString = entry[0];\n'),
    'spaces of the text counted': ('    for (NSArray *entry in found)\n        common = MIN(common, [entry[1] unsignedIntegerValue]);\n',
                                   '    for (NSArray *entry in found)\n        common = MIN(common, TSTagIndentOfHeading(entry[0]));\n'),
    '%: lines count as level 0': ('                indent = [commentTab length];\n', ''),
    'XML headings count as level 0': ('                    indent = TSTagIndentOfHeading(titleString);\n', ''),
    'TeX headings count as level 0': ('                        indent = TSTagIndentOfHeading(tag);\n', ''),
    'indent carried to the next line': ('            titleString = 0;\n            indent = 0;\n', '            titleString = 0;\n'),
    'menu bar not left out': ('        anItem = [[NSMenuItem alloc] initWithTitle: titleString action:', '        anItem = [[NSMenuItem alloc] initWithTitle: entry[0] action:'),
}


def run(setup, tmp, name):
    program = PROGRAM
    for token, text in (('TABLES', TABLES), ('INDENT', INDENT), ('SETUP', setup), ('NEXT_LINE', NEXT_LINE), ('XML', XML)):
        assert program.count('@@%s@@' % token) == 1, token
        program = program.replace('@@%s@@' % token, text)
    if setup is SETUP:
        verify_embedded(program, fragments)
    source = tmp / (name + '.m'); source.write_text(program)
    binary = tmp / name
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I' + str(root / 'Tests'), *include_args(root), '-framework', 'Cocoa',
                    str(source), '-o', str(binary)], check=True)
    home = tmp / ('home-' + name); (home / 'Library/Preferences').mkdir(parents=True)
    result = subprocess.run([str(binary)], env={**os.environ, 'CFFIXED_USER_HOME': str(home), 'HOME': str(home)},
                            capture_output=True, text=True, timeout=120)
    return result


with tempfile.TemporaryDirectory(prefix='TeXShop-tags-indent-') as tmp:
    tmp = Path(tmp)
    result = run(SETUP, tmp, 'normal')
    sys.stdout.write(result.stderr)
    if result.returncode != 0:
        print('FAIL: the production code')
        sys.exit(1)
    missed = []
    for i, (name, (old, new)) in enumerate(MUTATIONS.items()):
        assert SETUP.count(old) == 1, name
        if run(SETUP.replace(old, new), tmp, 'mutation%d' % i).returncode == 0:
            missed.append(name)
        print(('MISSED ' if name in missed else 'DETECTED ') + name, flush=True)
    if missed:
        print('FAIL: mutations not detected: ' + ', '.join(missed))
        sys.exit(1)
    print('PASS: %d mutations detected' % len(MUTATIONS))
