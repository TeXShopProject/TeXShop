#!/usr/bin/env python3
"""Preview › Page Box › Box Outlines: the commands that turn the outlines on and off.

A probe compiles the document's outline commands of TSPreviewPageBox.m (toggle one box, Show All
Box Outlines, Hide All Box Outlines, the validation of their items) with stand-ins for the
document and both parts of its Preview, and checks:
- Show All Box Outlines turns on the outlines of all five boxes, in both parts, and its item is
  usable while any of the five is off; it does nothing without a PDF;
- Hide All Box Outlines turns them all off, usable while any is on;
- turning one box off after Show All leaves the other four on, and Show All becomes usable again;
- every item is one of the Page Box actions, so the windows send it to the document.
Each mutation must make the probe fail.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
preview = root / 'Sources/Preview'
source = (preview / 'TSPreviewPageBox.m').read_text(encoding='utf-8')
header = (preview / 'TSPreviewPageBox.h').read_text(encoding='utf-8')

def method(text, start):
    i = text.index(start)
    j = text.index('\n{', i)
    depth = 0
    for k in range(j + 1, len(text)):
        if text[k] == '{': depth += 1
        elif text[k] == '}':
            depth -= 1
            if depth == 0: return text[i:k + 1]
    raise ValueError(start)

inlines = '\n'.join([
    re.search(r'static inline BOOL TSPageBoxTagIsValid[^\n]*', header).group(0),
    re.search(r'static inline PDFDisplayBox TSPageBoxForTag[^\n]*', header).group(0),
    re.search(r'static inline NSUInteger TSPageBoxOutlineBit[^\n]*', header).group(0),
    re.search(r'static inline NSUInteger TSPageBoxAllOutlines\(void\)\n\{.*?\n\}', header, re.S).group(0),
])
methods = '\n\n'.join(method(source, start) for start in (
    '- (void)togglePreviewBoxOutline:(id)sender',
    '- (void)showAllPreviewBoxOutlines:(id)sender',
    '- (void)hideAllPreviewBoxOutlines:(id)sender',
    '- (void)togglePreviewDefinedBoxes:(id)sender',
    '- (BOOL)validatePreviewPageBoxItem:(NSMenuItem *)item',
    '- (BOOL)isPreviewPageBoxAction:(SEL)action',
))

MUTATIONS = {
    'show-all-misses-art': ('TSPageBoxOutlineBit(kPDFDisplayBoxBleedBox) | TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox) |\n        TSPageBoxOutlineBit(kPDFDisplayBoxArtBox);',
                            'TSPageBoxOutlineBit(kPDFDisplayBoxBleedBox) | TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox);'),
    'show-all-one-part': ('    self.previewBoxOutlines = all;\n    for (MyPDFKitView *part in [self previewPageBoxViews])\n        [part updateBoxOutlines];',
                          '    self.previewBoxOutlines = all;\n    [(MyPDFKitView *)[self pdfKitView] updateBoxOutlines];'),
    'show-all-always-usable': ('return hasDocument && self.previewBoxOutlines != TSPageBoxAllOutlines();', 'return hasDocument;'),
    'show-all-not-routed': ('action == @selector(showAllPreviewBoxOutlines:) || ', ''),
    'defined-one-part': ('    self.previewShowsDefinedBoxes = !self.previewShowsDefinedBoxes;\n    for (MyPDFKitView *part in [self previewPageBoxViews])\n        [part updateBoxOutlines];',
                         '    self.previewShowsDefinedBoxes = !self.previewShowsDefinedBoxes;\n    [view updateBoxOutlines];'),
    'defined-not-routed': ('||\n        action == @selector(togglePreviewDefinedBoxes:)', ''),
    'defined-unchecked': ('item.state = self.previewShowsDefinedBoxes ? NSControlStateValueOn : NSControlStateValueOff;', 'item.state = NSControlStateValueOff;'),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
INLINES
static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

@interface MyPDFKitView : NSObject
@property (strong, nullable) PDFDocument *document;
@property NSUInteger updates;
@property (weak) id owner;
- (void)updateBoxOutlines;
@end
@implementation MyPDFKitView
- (void)updateBoxOutlines { self.updates++; }
@end

@interface TSDocument : NSObject
@property PDFDisplayBox previewDisplayBox;
@property NSUInteger previewBoxOutlines;
@property BOOL previewShowsDefinedBoxes;
@property (strong) MyPDFKitView *one, *two;
@property NSUInteger layoutUpdates;
@end
@implementation TSDocument
- (id)pdfKitView { return self.one; }
- (NSArray<MyPDFKitView *> *)previewPageBoxViews { return @[self.one, self.two]; }
- (void)updatePreviewLayoutControls { self.layoutUpdates++; }
- (void)changePreviewDisplayBox:(id)sender {}
METHODS
@end

static NSMenuItem *Item(SEL action, NSInteger tag)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""];
    item.tag = tag;
    return item;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        TSDocument *doc = [TSDocument new];
        doc.one = [MyPDFKitView new];
        doc.two = [MyPDFKitView new];
        NSMenuItem *show = Item(@selector(showAllPreviewBoxOutlines:), 0);
        NSMenuItem *hide = Item(@selector(hideAllPreviewBoxOutlines:), 0);
        NSMenuItem *trim = Item(@selector(togglePreviewBoxOutline:), 4);
        const NSUInteger all = 0x1F;

        // Without a PDF nothing can be chosen and Show All does nothing.
        CHECK(![doc validatePreviewPageBoxItem:show], "Show All usable without a PDF");
        [doc showAllPreviewBoxOutlines:show];
        CHECK(doc.previewBoxOutlines == 0, "Show All without a PDF turned outlines on: %lx", (unsigned long)doc.previewBoxOutlines);

        doc.one.document = doc.two.document = [PDFDocument new];
        CHECK([doc validatePreviewPageBoxItem:show], "Show All not usable with no outline on");
        CHECK(![doc validatePreviewPageBoxItem:hide], "Hide All usable with no outline on");

        [doc showAllPreviewBoxOutlines:show];
        CHECK(doc.previewBoxOutlines == all, "Show All gave %lx, not the five boxes", (unsigned long)doc.previewBoxOutlines);
        CHECK(doc.one.updates == 1 && doc.two.updates == 1, "Show All updated the parts %lu and %lu times",
              (unsigned long)doc.one.updates, (unsigned long)doc.two.updates);
        CHECK(doc.layoutUpdates == 1, "Show All did not update the toolbar item");
        CHECK(![doc validatePreviewPageBoxItem:show], "Show All usable with all five on");
        CHECK([doc validatePreviewPageBoxItem:hide], "Hide All not usable with all five on");
        CHECK(trim.state == NSControlStateValueOff && [doc validatePreviewPageBoxItem:trim] && trim.state == NSControlStateValueOn,
              "TrimBox not checked after Show All");

        // Showing all again changes nothing.
        [doc showAllPreviewBoxOutlines:show];
        CHECK(doc.one.updates == 1 && doc.layoutUpdates == 1, "Show All with all on updated again");

        // One box off: the others stay, and Show All is usable again.
        [doc togglePreviewBoxOutline:trim];
        CHECK(doc.previewBoxOutlines == (all & ~TSPageBoxOutlineBit(kPDFDisplayBoxTrimBox)), "TrimBox off gave %lx",
              (unsigned long)doc.previewBoxOutlines);
        CHECK([doc validatePreviewPageBoxItem:show], "Show All not usable with TrimBox off");
        [doc showAllPreviewBoxOutlines:show];
        CHECK(doc.previewBoxOutlines == all, "Show All after TrimBox off gave %lx", (unsigned long)doc.previewBoxOutlines);

        [doc hideAllPreviewBoxOutlines:hide];
        CHECK(doc.previewBoxOutlines == 0, "Hide All left %lx", (unsigned long)doc.previewBoxOutlines);
        CHECK(doc.one.updates == 4 && doc.two.updates == 4, "the parts were updated %lu and %lu times, not 4",
              (unsigned long)doc.one.updates, (unsigned long)doc.two.updates);

        // Show Boxes Defined in PDF: on and off by itself, in both parts; Show All and Hide All leave it.
        NSMenuItem *defined = Item(@selector(togglePreviewDefinedBoxes:), 0);
        CHECK([doc validatePreviewPageBoxItem:defined] && defined.state == NSControlStateValueOff, "defined boxes usable, unchecked");
        [doc togglePreviewDefinedBoxes:defined];
        CHECK(doc.previewShowsDefinedBoxes && doc.previewBoxOutlines == 0, "defined boxes on, outlines left off");
        CHECK(doc.one.updates == 5 && doc.two.updates == 5, "defined boxes updated the parts %lu and %lu times, not 5",
              (unsigned long)doc.one.updates, (unsigned long)doc.two.updates);
        CHECK([doc validatePreviewPageBoxItem:defined] && defined.state == NSControlStateValueOn, "defined boxes checked once on");
        [doc showAllPreviewBoxOutlines:show];
        [doc hideAllPreviewBoxOutlines:hide];
        CHECK(doc.previewShowsDefinedBoxes, "Show All and Hide All turned the defined boxes off");
        [doc togglePreviewDefinedBoxes:defined];
        CHECK(!doc.previewShowsDefinedBoxes, "defined boxes off again");

        for (NSMenuItem *item in @[show, hide, trim, defined])
            CHECK([doc isPreviewPageBoxAction:item.action], "%s is not sent to the document", sel_getName(item.action));
        CHECK(![doc isPreviewPageBoxAction:@selector(copy:)], "copy: taken for a Page Box action");

        if (failures) return 1;
        printf("PASS: Show All turns on all five outlines in both parts, usable while one is off; Hide All turns them off; all routed to the document\n");
    }
    return 0;
}
'''

def run(mutation=None):
    text = methods
    head = inlines
    if mutation:
        old, new = MUTATIONS[mutation]
        both = head + '\n' + text
        assert both.count(old) == 1, (mutation, both.count(old))
        if old in head: head = head.replace(old, new)
        else: text = text.replace(old, new)
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        (temp / 'probe.m').write_text(PROGRAM.replace('INLINES', head).replace('METHODS', text), encoding='utf-8')
        built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz',
                                str(temp / 'probe.m'), '-o', str(temp / 'probe')], capture_output=True, text=True)
        if built.returncode:
            sys.exit('ERROR: the probe did not compile:\n' + built.stderr)
        result = subprocess.run([str(temp / 'probe')], capture_output=True, text=True, timeout=60)
        return result.returncode, result.stdout + result.stderr

parser = argparse.ArgumentParser()
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutation:
    status, out = run(args.mutation)
    print(out.strip())
    sys.exit(status)
status, out = run()
print(out.strip())
if status:
    sys.exit(1)
missed = []
for name in MUTATIONS:
    status, out = run(name)
    if status == 0:
        missed.append(name)
    else:
        print('PASS: detected mutation %s: %s' % (name, next((l for l in out.splitlines() if l.startswith('FAIL')), out.strip()[:120])))
if missed:
    sys.exit('FAIL: mutations not detected: ' + ', '.join(missed))
