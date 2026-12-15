#!/usr/bin/env python3
"""File › Show in Finder and the Show in Finder toolbar item select the files of a window (#106).

- The MainMenu of every language has File › Show in Finder right after Revert to Saved, with the
  identifier TSShortcut.showInFinder:.0, no key, sent along the responder chain, and the title of
  the toolbar item.
- The source window, the Preview window and the single window offer the toolbar item (with and
  without the Sharing item); no default set has it, and the single window keeps it on the source's
  side. Its image is the Finder's symbol, or a folder where macOS has no Finder symbol; its tool tip
  is its name.
- The source window shows the source, the Preview window its PDF (a picture's window the picture),
  the single window both. The menu item and the toolbar item are enabled only when there is a file
  to select.
- The menu item acts only for the window in front: a panel that reaches the document or a window
  behind it (the Experiment panel, Multiple Replace) shows no file. Multiple Replace names its own
  Show in Finder of the sets differently, so that File › Show in Finder never reaches it.
- Old KeyEquivalents.plist positions do not count the new item.
- The production method finderURLsForFiles: runs unchanged in an off-screen harness on files in
  its own TMPDIR: a missing file, a folder of the same name, a PDF the Preview has not read (or
  could not read: notePDFLoadedAtPath: and applyExternalPDFPath: record only a PDF the Preview
  shows), or an
  unsaved document is left out, the same file is selected once, and a PDF opened by itself is the
  document's own file. Nothing is shown;
  the harness does not call the Finder, and touches no defaults.

--mutation NAME breaks a production line, and the checks must fail.
"""
import argparse, json, os, re, subprocess, sys, tempfile
from pathlib import Path
from xml.etree import ElementTree
from production_fragments import method as production_method, verify_embedded
from source_tree import source_file

MUTATIONS = {
    # A file that is not on disk is selected too.
    'missing-file': ("if ([paths containsObject: standard] || ! [[NSFileManager defaultManager] fileExistsAtPath: standard isDirectory: &folder] || folder)",
                     "if ([paths containsObject: standard])"),
    # A folder of the PDF's name is selected.
    'folder': ("isDirectory: &folder] || folder)", "isDirectory: &folder])"),
    # The PDF beside the source is selected before the Preview has read it.
    'unread-pdf': ("NSString *pdfPath = [self documentIsPDF] ? sourcePath : self.loadedPDFPath;", "NSString *pdfPath = [self shownPDFPath];"),
    # The PDF the title names is selected, though the Preview has not read it.
    'title-pdf': ("NSString *pdfPath = [self documentIsPDF] ? sourcePath : self.loadedPDFPath;", "NSString *pdfPath = [self documentIsPDF] ? sourcePath : self.previewTitlePath;"),
    # A PDF read again on its own after an outside change is not recorded.
    'external-load': ("    [self.myPDFKitView reShowWithDocument:replacement];\n    self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;\n", "    [self.myPDFKitView reShowWithDocument:replacement];\n"),
    # A PDF that could not be read counts as read.
    'failed-load': ("self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;", "self.loadedPDFPath = path;"),
    # A panel that reaches the document selects its source.
    'panel-source': ("return [self sourceWindowIsKey] && [self canShowFilesInFinder: TSFinderFilesSource];", "return [self canShowFilesInFinder: TSFinderFilesSource];"),
    # A panel in front of the single window selects its files.
    'panel-single': ("return self.isKeyWindow && [self.myDocument canShowFilesInFinder:TSFinderFilesBoth];", "return [self.myDocument canShowFilesInFinder:TSFinderFilesBoth];"),
    # The Preview window selects the source.
    'preview-source': ('return (self == (id)[self.myDocument pdfKitWindow]) ? TSFinderFilesPreview : TSFinderFilesSource;',
                       'return TSFinderFilesSource;'),
    # The single window selects only the source.
    'single-source': ('[self.myDocument showFilesInFinder:TSFinderFilesBoth];', '[self.myDocument showFilesInFinder:TSFinderFilesSource];'),
    # The menu item is always enabled.
    'menu-always': ('    if (anItem.action == @selector(showInFinder:))\n        return [self sourceWindowIsKey] && [self canShowFilesInFinder: TSFinderFilesSource];\n', ''),
    # The toolbar item of the Preview selects the source.
    'toolbar-preview': ('	if ([toolbarID isEqual: kPDFKitToolbarIdentifier])\n		return TSFinderFilesPreview;\n', ''),
    # The Preview window does not offer the item.
    'preview-missing': ('                    kToolsKKTID,\n                    kShowInFinderTID,\n', '                    kToolsKKTID,\n'),
    # File › Show in Finder reaches Multiple Replace, which makes and selects the folder of its sets.
    'replace-reached': ('- (void)showSetsInFinder:(id)sender', '- (void)showInFinder:(id)sender'),
    # Old positions count the new item.
    'legacy-position': ('               ![item.identifier isEqualToString:TSLegacyShowInFinderItem] &&\n', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
files = {name: source_file(root, name) for name in ('TSToolbarController.m', 'TSDocument.m', 'TSPreviewWindow.m', 'TSFullSplitWindow.m', 'TSLegacyMenuKeyEquivalents.inc', 'TSMultipleReplaceWindowController.m')}
texts = {name: path.read_text(encoding='latin1' if name == 'TSDocument.m' else 'utf-8') for name, path in files.items()}

if args.mutation:
    old, new = MUTATIONS[args.mutation]
    hits = [name for name, text in texts.items() if old in text]
    if len(hits) != 1:
        sys.exit('mutation does not apply: ' + args.mutation)
    texts[hits[0]] = texts[hits[0]].replace(old, new, 1)
toolbar, document = texts['TSToolbarController.m'], texts['TSDocument.m']
preview, single, legacy = texts['TSPreviewWindow.m'], texts['TSFullSplitWindow.m'], texts['TSLegacyMenuKeyEquivalents.inc']

failures = []
def fail(message):
    failures.append(message)

def strings(path):
    out = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(path)], capture_output=True, text=True)
    return json.loads(out.stdout)

# 1. The menu item of every language, named as the toolbar item.
interfaces = root / 'Resources' / 'Interfaces'
nibs = sorted(interfaces.glob('*.lproj/MainMenu.nib/designable.nib'))
if len(nibs) != 12:
    fail('twelve MainMenu nibs')
for nib in nibs:
    lang = nib.parent.parent.name.replace('.lproj', '')
    tree = ElementTree.parse(nib).getroot()
    found = None
    for menu in tree.iter('menu'):
        items = [i for i in menu.findall('items/menuItem')]
        for n, item in enumerate(items):
            if item.get('identifier') == 'TSShortcut.showInFinder:.0':
                found = (items, n, item)
    if not found:
        fail(f'{lang}: File › Show in Finder')
        continue
    items, n, item = found
    if n == 0 or items[n - 1].get('identifier') != 'TSShortcut.revertDocumentToSaved:.0':
        fail(f'{lang}: Show in Finder follows Revert to Saved')
    action = item.find('connections/action')
    if action is None or action.get('selector') != 'showInFinder:' or action.get('target') != '-1' or item.get('keyEquivalent'):
        fail(f'{lang}: Show in Finder sends showInFinder: along the responder chain, with no key')
    table = strings(interfaces / f"{'en' if lang == 'Base' else lang}.lproj" / 'ToolbarItems.strings')
    for prefix in ('tiLabel', 'tiPaletteLabel'):
        if table.get(prefix + 'ShowInFinder') != item.get('title'):
            fail(f'{lang}: {prefix}ShowInFinder is the title of the menu item {item.get("title")!r} (it is {table.get(prefix + "ShowInFinder")!r})')
    compiled = (nib.parent / 'keyedobjects-101300.nib').read_bytes()
    if item.get('title').encode('utf-8') not in compiled or b'showInFinder:' not in compiled:
        fail(f'{lang}: the compiled MainMenu has Show in Finder')

# 2. The toolbars.
def body(signature):
    return production_method(toolbar, signature)
allowed = body('- (NSArray *) toolbarAllowedItemIdentifiers: (NSToolbar *) toolbar')
for name, start, end in [('source window', 'if ([toolbarID isEqual:kSourceToolbarIdentifier])', 'if ([toolbarID isEqual:kPDFToolbarIdentifier])'),
                         ('Preview window', 'if ([toolbarID isEqual:kPDFKitToolbarIdentifier])', 'if ([toolbarID isEqual:kFullWindowToolbarIdentifier])'),
                         ('single window', 'if ([toolbarID isEqual:kFullWindowToolbarIdentifier])', 'if ([toolbarID isEqual:kHtmlWindowToolbarIdentifier])')]:
    i = allowed.index(start)
    lists = allowed[i:allowed.index(end, i)].split('nil]')[:2]
    if not all('kShowInFinderTID' in l for l in lists):
        fail(f'the {name} offers Show in Finder with and without the Sharing item')
image = allowed[allowed.index('if ([toolbarID isEqual:kPDFToolbarIdentifier])'):].split('\n')[1]
if 'kShowInFinderTID' in image:
    fail('the window of a picture keeps its own toolbar')
side = re.search(r'TSFullSplitSourceItems\(void\)\s*\{(.*?)\}', toolbar, re.S).group(1)
if 'kShowInFinderTID' not in side:
    fail('the single window keeps Show in Finder on the source\'s side')
for signature in ('- (NSArray *) toolbarDefaultItemIdentifiers: (NSToolbar *) toolbar', '- (NSArray *) defaultItemIdentifiersOfToolbar: (NSToolbar *) toolbar'):
    if 'kShowInFinderTID' in body(signature):
        fail('no default set has Show in Finder')
m = re.search(r'if \(\[itemIdent isEqual: kShowInFinderTID\]\) \{(.*?)return toolbarItem;', toolbar, re.S)
item = m.group(1) if m else ''
if '@"finder"' not in item or '@"folder"' not in item or item.index('@"finder"') > item.index('@"folder"'):
    fail('the item shows the Finder\'s symbol, or a folder before macOS 26')
if 'target:self action:@selector(showInFinderFromToolbar:)' not in item or '[toolbarItem setToolTip: [toolbarItem label]];' not in item:
    fail('the item asks its document, and its tool tip is its name')
files_for = re.search(r'static TSFinderFiles TSFinderFilesForToolbar\(NSString \*toolbarID\)\s*\{(.*?)\n\}', toolbar, re.S)
want = [('kFullWindowToolbarIdentifier', 'TSFinderFilesBoth'), ('kPDFKitToolbarIdentifier', 'TSFinderFilesPreview')]
if not files_for or any(f'if ([toolbarID isEqual: {t}])\n\t\treturn {f};' not in files_for.group(1) for t, f in want) or 'return TSFinderFilesSource;' not in files_for.group(1):
    fail('the toolbar item selects the files of its window: both, the PDF, or the source')
validate = body('- (BOOL) validateToolbarItem: (NSToolbarItem *) toolbarItem {')
if 'if ([itemID isEqual: kShowInFinderTID])\n\t\treturn [self canShowFilesInFinder: TSFinderFilesForToolbar(toolbarID)];' not in validate:
    fail('the toolbar item is enabled only when there is a file to select')
if 'showFilesInFinder: TSFinderFilesForToolbar([[sender toolbar] identifier])' not in body('- (void) showInFinderFromToolbar: (NSToolbarItem *)sender'):
    fail('the toolbar item selects the files of its own toolbar')

# 3. The windows and the menu.
if 'return (self == (id)[self.myDocument pdfKitWindow]) ? TSFinderFilesPreview : TSFinderFilesSource;' not in preview \
        or preview.count('[self finderFiles]') != 2:
    fail('the Preview window selects its PDF, and a picture\'s window the picture, for the menu and its check')
if 'if (self.isKeyWindow)\n        [self.myDocument showFilesInFinder:TSFinderFilesBoth];' not in single \
        or 'if (item.action == @selector(showInFinder:))\n        return self.isKeyWindow && [self.myDocument canShowFilesInFinder:TSFinderFilesBoth];' not in single:
    fail('the single window selects the source and the PDF, for the menu and its check, only while it is in front')
if 'if ([self isKeyWindow])\n\t\t[self.myDocument showFilesInFinder: [self finderFiles]];' not in preview \
        or 'return [self isKeyWindow] && [self.myDocument canShowFilesInFinder: [self finderFiles]];' not in preview:
    fail('the Preview window selects its files only while it is in front')
if 'if ([self sourceWindowIsKey])\n\t\t[self showFilesInFinder: TSFinderFilesSource];' not in production_method(document, '- (IBAction) showInFinder: (id)sender') \
        or 'if (anItem.action == @selector(showInFinder:))\n        return [self sourceWindowIsKey] && [self canShowFilesInFinder: TSFinderFilesSource];' not in document \
        or 'return textWindow != nil && [NSApp keyWindow] == textWindow;' not in production_method(document, '- (BOOL) sourceWindowIsKey'):
    fail('the source window selects its source, for the menu and its check; panels that reach the document do not')
if 'self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;' not in production_method(document, '- (void)notePDFLoadedAtPath:'):
    fail('the PDF the Preview has read is recorded when it is read, and forgotten when it could not be read')
if '[self.myPDFKitView reShowWithDocument:replacement];\n    self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;' not in production_method(document, '- (void)applyExternalPDFPath:'):
    fail('a PDF the Preview reads again on its own, after it changed outside TeXShop, is recorded as read')
replace = texts['TSMultipleReplaceWindowController.m']
if 'showInFinder:' in replace or 'action:@selector(showSetsInFinder:)' not in replace:
    fail('File › Show in Finder never reaches Multiple Replace, which shows its sets with an action of its own')
if '![item.identifier isEqualToString:TSLegacyShowInFinderItem] &&' not in legacy or '@"TSShortcut.showInFinder:.0"' not in legacy:
    fail('old KeyEquivalents.plist positions skip Show in Finder')

# 4. The files, run.
urls = production_method(document, '- (NSArray<NSURL *> *) finderURLsForFiles: (TSFinderFiles)files')
fragments = [('complete method:finderURLsForFiles', document, urls)] if not args.mutation else []
program = r'''
#import <Cocoa/Cocoa.h>
typedef NS_ENUM(NSInteger, TSFinderFiles) { TSFinderFilesSource, TSFinderFilesPreview, TSFinderFilesBoth };
@interface Doc : NSObject
@property (copy) NSURL *fileURL;
@property BOOL isPDF;
@property (copy) NSString *previewTitlePath, *loadedPDFPath;
@end
@implementation Doc
- (BOOL) documentIsPDF { return self.isPDF; }
// As TSDocument: the title names the PDF beside the source before the Preview reads one.
- (NSString *) shownPDFPath { return self.previewTitlePath ?: [[self.fileURL.path stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"]; }
''' + urls + r'''
@end
static NSArray *P(NSArray<NSURL *> *urls) { return [urls valueForKey:@"path"]; }
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *dir = [[NSString stringWithUTF8String:argv[1]] stringByStandardizingPath];
        NSString *tex = [dir stringByAppendingPathComponent:@"a b.tex"], *pdf = [dir stringByAppendingPathComponent:@"a b.pdf"];
        NSString *other = [dir stringByAppendingPathComponent:@"out.pdf"];
        [@"x" writeToFile:tex atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        Doc *d = [Doc new]; d.fileURL = [NSURL fileURLWithPath:tex];
        int bad = 0;
        #define CHECK(cond, what) if (!(cond)) { printf("wrong: %s\n", what); bad++; }
        CHECK([P([d finderURLsForFiles:TSFinderFilesSource]) isEqual:@[tex]], "source window: the source");
        CHECK([d finderURLsForFiles:TSFinderFilesPreview].count == 0, "no PDF yet: nothing for the Preview");
        CHECK([P([d finderURLsForFiles:TSFinderFilesBoth]) isEqual:@[tex]], "no PDF yet: the single window has the source");
        [@"x" writeToFile:pdf atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        CHECK([d finderURLsForFiles:TSFinderFilesPreview].count == 0, "a PDF the Preview has not read: nothing for the Preview");
        CHECK([P([d finderURLsForFiles:TSFinderFilesBoth]) isEqual:@[tex]], "a PDF the Preview has not read: the single window has the source");
        d.previewTitlePath = pdf;
        CHECK([d finderURLsForFiles:TSFinderFilesPreview].count == 0, "a PDF only named in the title (not read, or unreadable): nothing for the Preview");
        d.loadedPDFPath = pdf;
        CHECK([P([d finderURLsForFiles:TSFinderFilesPreview]) isEqual:@[pdf]], "Preview window: the PDF beside the source");
        CHECK([P([d finderURLsForFiles:TSFinderFilesBoth]) isEqual:(@[tex, pdf])], "single window: both");
        [@"x" writeToFile:other atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        d.loadedPDFPath = [dir stringByAppendingPathComponent:@"./out.pdf"];
        CHECK([P([d finderURLsForFiles:TSFinderFilesPreview]) isEqual:@[other]], "Preview window: the PDF it was read from");
        Doc *p = [Doc new]; p.fileURL = [NSURL fileURLWithPath:pdf]; p.isPDF = YES; p.loadedPDFPath = other;
        CHECK([P([p finderURLsForFiles:TSFinderFilesBoth]) isEqual:@[pdf]], "a PDF opened by itself: its own file, once");
        Doc *n = [Doc new];
        CHECK([n finderURLsForFiles:TSFinderFilesBoth].count == 0, "an unsaved document: nothing");
        [[NSFileManager defaultManager] removeItemAtPath:other error:NULL];
        [[NSFileManager defaultManager] createDirectoryAtPath:other withIntermediateDirectories:NO attributes:nil error:NULL];
        CHECK([d finderURLsForFiles:TSFinderFilesPreview].count == 0, "a folder of the PDF's name is left out");
        [[NSFileManager defaultManager] removeItemAtPath:tex error:NULL];
        d.loadedPDFPath = pdf;
        CHECK([P([d finderURLsForFiles:TSFinderFilesBoth]) isEqual:@[pdf]], "a source no longer on disk is left out");
        printf(bad ? "files wrong\n" : "files ok\n");
        return bad ? 1 : 0;
    }
}
'''
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as tmp:
    src, exe, work = Path(tmp, 'h.m'), Path(tmp, 'h'), Path(tmp, 'files')
    work.mkdir()
    src.write_text(program)
    env = dict(os.environ, HOME=tmp, TMPDIR=tmp + '/')
    build = subprocess.run(['clang', '-fobjc-arc', '-framework', 'Cocoa', str(src), '-o', str(exe)], capture_output=True, text=True)
    if build.returncode:
        fail('harness does not build:\n' + build.stderr[-2000:])
    else:
        run = subprocess.run([str(exe), str(work)], capture_output=True, text=True, env=env, timeout=60)
        if run.returncode:
            fail('the files of each window: ' + run.stdout + run.stderr)

if failures:
    for f in failures:
        print('FAIL:', f, file=sys.stderr)
    sys.exit(1)
print('PASS: Show in Finder' + (f' (mutation {args.mutation} survived!)' if args.mutation else ''))
if args.mutation:
    sys.exit(2)
