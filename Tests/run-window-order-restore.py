#!/usr/bin/env python3
"""Check that the Preview of a source, and the single window of a source and its Preview, come back in
their place among the windows, and minimized if they were (#71).

Up to 6.00 RC5 macOS kept only the source windows: the Preview of a source was shown again as its
document opened, in front of everything and never minimized, and so was the single window, while the
state macOS kept of the single window (minimized, say) went to the hidden source window. Now the Preview
of a source is a window macOS keeps, as the Preview of a PDF by itself was; it waits for its source,
which macOS opens again, and is not brought back when it was shown next to the single window. The
single window is handed to macOS for its own identifier. A Preview closed while its source stays open
is kept closed: it is opened again as its source opens, and closed again. A document macOS brings back
does not bring its source in front half a second later (Open With Source in Front, or tabs): in 6.00 RC6
build 2975 that put the source of the last document in front of the Preview that was in front.

The production code runs unchanged in stand-ins: the statements of windowControllerDidLoadNib: that make
the windows kept, TSDocument's restoreDocumentWindowWithIdentifier:, previewWindowForRestoration and
restoreUseOfFullSplitWindow:, and TSPreviewWindow's state and restoration. macOS's own part (keeping the
windows, their order and their minimized state) was checked on macOS 26 with the real application.
--mutation NAME leaves out one part (see MUTATIONS); the harness must then fail.
"""
import argparse
import os
import subprocess
import tempfile
from pathlib import Path
from production_fragments import method, verify_embedded

DOC_RESTORE = '- (void)restoreDocumentWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state'
DOC_PREVIEW = '- (NSWindow *)previewWindowForRestoration'
DOC_MOVE = '- (void)restoreUseOfFullSplitWindow:(BOOL)oneWindow'
KEPT_START = '    if (skipTextWindow) {\n          [[[self windowControllers] objectAtIndex:0] setWindow: nil];'
KEPT_END = '        fullSplitWindow.identifier = TSFullSplitWindowRestorationIdentifier;\n    }\n'
CONST_START = 'NSUserInterfaceItemIdentifier const TSPreviewWindowRestorationIdentifier = @"TSPreviewWindowOfPDF";\n'
CONST_END = 'static NSString *const TSPreviewRestorationInOneWindowKey = @"TSPreviewOfSourceInOneWindow";\n'
WIN_ENCODE = '- (void)encodeRestorableStateWithCoder:(NSCoder *)coder'
WIN_RESTORE = '- (void)restoreStateWithCoder:(NSCoder *)coder'
WIN_URL = 'static NSURL *TSPreviewRestorationURL(NSCoder *state)'
WIN_WAIT = 'static void TSRestorePreviewOfSource(NSURL *url, NSInteger triesLeft, void (^completionHandler)(NSWindow *, NSError *))'
WIN_CLASS = '+ (void)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state'
CLOSED_SAVE = ('    // A Preview closed while its source stays open is not opened again on the next launch (#71). It was\n'
               '    // ordered out: an open Preview is not visible while TeXShop is hidden or the Preview is minimized,\n'
               '    // but neither orders it out.\n'
               '    [coder encodeBool:(! skipTextWindow && ! useFullSplitWindow && PDFfromKit && ! self.pdfKitWindow.orderedIn)\n'
               '               forKey:@"TSPreviewClosed"];\n')
CLOSED_RESTORE = ('            // Opened again as the source opened, a Preview closed when TeXShop quit is closed again.\n'
                  '            if ([coder decodeBoolForKey:@"TSPreviewClosed"] && ! useFullSplitWindow && [self.pdfKitWindow isVisible])\n'
                  '                [self.pdfKitWindow close];\n')
ORDER_START = '// While TeXShop quits, its windows close after macOS has kept them; they are not kept closed.\n'
ORDER_END = '        [self.myDocument invalidateRestorableState];\n}\n'
FRONT_START = ('    NSInteger value = [SUD integerForKey:OpenAsTabsKey];\n    \n'
               '    if (([SUD boolForKey:SourceAndPreviewInSameWindowKey])')
FRONT_END = '        [self performSelector: bSelector withObject: self afterDelay: 1];\n    }\n    \n    }\n'
MUTATIONS = {
    'preview-not-kept': ('kept', '        self.pdfKitWindow.identifier = TSPreviewWindowOfSourceRestorationIdentifier;\n', ''),
    'one-window-without-identifier': ('kept', KEPT_END, '    }\n'),
    'one-window-gives-source': ('doc', 'completionHandler(useFullSplitWindow ? fullSplitWindow : sourceWindow, nil);', 'completionHandler(sourceWindow, nil);'),
    'one-window-not-moved': ('doc', '    [self restoreUseOfFullSplitWindow: YES];\n', ''),
    'preview-left-in-one-window': ('preview', '    [self restoreUseOfFullSplitWindow: NO];\n', ''),
    'hidden-preview-given': ('preview', ' || ! [self.pdfKitWindow isVisible]', ''),
    'source-not-waited-for': ('wait', '    if (triesLeft <= 0) {', '    if (YES) {'),
    'stray-preview-restored': ('class', ' && ![state decodeBoolForKey:TSPreviewRestorationInOneWindowKey]', ''),
    'one-window-not-saved': ('encode', '        [coder encodeBool:self.myDocument.useFullSplitWindow forKey:TSPreviewRestorationInOneWindowKey];\n', ''),
    # The frame macOS gives back grows by the toolbar each launch; the Preview's own goes on it afterwards.
    'frame-of-source-preview-left': ('restore', '    if (frame.length)\n        [self setFrameFromString:frame];\n    if (![self.identifier isEqualToString:TSPreviewWindowRestorationIdentifier])\n        return;\n',
                                     '    if (![self.identifier isEqualToString:TSPreviewWindowRestorationIdentifier])\n        return;\n    if (frame.length)\n        [self setFrameFromString:frame];\n'),
    'source-preview-restores-pdf-state': ('restore', '    if (![self.identifier isEqualToString:TSPreviewWindowRestorationIdentifier])\n        return;\n', ''),
    # The first audit: a Preview closed before quitting was opened again in front of the other windows.
    'closed-not-saved': ('closedsave', ' && ! self.pdfKitWindow.orderedIn)', ' && NO)'),
    # The second audit: hidden with TeXShop, an open Preview was not visible and was kept as closed.
    'visibility-taken-for-closed': ('closedsave', '! self.pdfKitWindow.orderedIn)', '! [self.pdfKitWindow isVisible])'),
    'closed-not-restored': ('closedrestore', '                [self.pdfKitWindow close];\n', '                ;\n'),
    'closing-not-noticed': ('order', '        [self.myDocument invalidateRestorableState];\n', '        ;\n'),
    'closed-while-quitting': ('order', '    if (TSPreviewWindowsTerminating)\n        return;\n', ''),
    # 6.00 RC6 build 2975: the source of the document opened last came in front of the restored windows.
    'restored-source-brought-front': ('front', '        if (! self.loadingRestoredWindows) {\n            SEL aSelector = @selector(switchFrontWindow);',
                                      '        if (YES) {\n            SEL aSelector = @selector(switchFrontWindow);'),
    'restored-tab-source-brought-front': ('front', '        if (! self.loadingRestoredWindows) {\n            SEL aSelector = @selector(activateFrontWindow);',
                                          '        if (YES) {\n            SEL aSelector = @selector(activateFrontWindow);'),
    'restore-not-marked': ('doc', '    self.loadingRestoredWindows = YES;\n', ''),
    'preview-restore-not-marked': ('preview', '    self.loadingRestoredWindows = YES;\n', ''),
    'mark-left-on': ('doc', '        self.loadingRestoredWindows = loading;\n        return;', '        return;'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
doc_source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')
win_source = (root / 'Sources/Windows/TSPreviewWindow.m').read_text(encoding='latin1')

def span(source, start_marker, end_marker):
    assert source.count(start_marker) == 1, start_marker
    start = source.index(start_marker)
    end = source.index(end_marker, start) + len(end_marker)
    return source[start:end]

parts = {
    'doc': method(doc_source, DOC_RESTORE),
    'preview': method(doc_source, DOC_PREVIEW),
    'move': method(doc_source, DOC_MOVE),
    'kept': span(doc_source, KEPT_START, KEPT_END),
    'const': span(win_source, CONST_START, CONST_END),
    'encode': method(win_source, WIN_ENCODE),
    'restore': method(win_source, WIN_RESTORE),
    'url': method(win_source, WIN_URL),
    'wait': method(win_source, WIN_WAIT),
    'class': method(win_source, WIN_CLASS),
    'closedsave': span(doc_source, CLOSED_SAVE, CLOSED_SAVE),
    'closedrestore': span(doc_source, CLOSED_RESTORE, CLOSED_RESTORE),
    'order': span(win_source, ORDER_START, ORDER_END),
    'front': span(doc_source, FRONT_START, FRONT_END),
}
sources = {'doc': doc_source, 'preview': doc_source, 'move': doc_source, 'kept': doc_source, 'closedsave': doc_source, 'closedrestore': doc_source, 'front': doc_source}
fragments = [(('statements: ' if k in ('kept', 'const', 'closedsave', 'closedrestore', 'order', 'front') else 'complete method: ') + k, sources.get(k, win_source), v) for k, v in parts.items()]
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert parts[which].count(old) == 1, args.mutation
    parts[which] = parts[which].replace(old, new)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSDrawerPlace.h"
// The side it opens on has its own test, run-drawer-side.py.
#define TSDrawerOpenRestored(drawer) [(drawer) open]
static int failures;
static void check(BOOL ok, NSString *what) { printf("%s: %s\n", ok ? "ok" : "FAIL", what.UTF8String); if (!ok) failures++; }
static NSMutableArray *calls;
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *const OpenAsTabsKey = @"OpenAsTabs";
static NSString *const SourceAndPreviewInSameWindowKey = @"SourceAndPreviewInSameWindow";

// What the production methods call on super: recorded, nothing shown.
@interface TestWindowBase : NSWindow
@property BOOL shown, minimized;
@property NSString *appliedFrame;
@end
@implementation TestWindowBase
- (BOOL)isVisible { return self.shown; }
- (BOOL)isMiniaturized { return self.minimized; }
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)other { self.shown = place != NSWindowOut; }
- (void)close { [calls addObject:@"close"]; self.shown = NO; }
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder { }
- (void)restoreStateWithCoder:(NSCoder *)coder { }
- (NSString *)stringWithSavedFrame { return @"10 20 600 650 0 0 1440 900 "; }
- (void)setFrameFromString:(NSString *)string { self.appliedFrame = string; }
@end
@interface MyPDFKitView : NSObject
- (id)drawer;
@end
@implementation MyPDFKitView
- (id)drawer { [calls addObject:@"drawer"]; return nil; }
@end
@class TSDocument;
@interface TSPreviewWindow : TestWindowBase <NSWindowRestoration>
@property (weak) TSDocument *myDocument;
@property MyPDFKitView *myPDFKitView;
@property BOOL previewClosed;
@property (readonly) BOOL orderedIn;
- (void)encodePreviewStateWithCoder:(NSCoder *)coder;
- (BOOL)restorePreviewStateWithCoder:(NSCoder *)coder;
- (void)restoreDrawerContentsWithCoder:(NSCoder *)coder;
@end
@interface TestDocumentBase : NSDocument
@end
@implementation TestDocumentBase
- (void)restoreDocumentWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state
                          completionHandler:(void (^)(NSWindow *, NSError *))completionHandler
{ [calls addObject:@"super"]; if (self.windowControllers.count == 0) [self makeWindowControllers]; completionHandler(nil, nil); }
@end
// Preview > Open Combined Spreads (#81): no combined PDFs in this test.
static inline BOOL TSSpreadCombineURLIsTemporary(NSURL *url) { (void)url; return NO; }
static inline void TSSpreadCombineRemoveWorkFolderOfURL(NSURL *url) { (void)url; }
// The PDFs of the Help menu (#130) are tested by run-help-copies.py.
static NSURL *TSHelpURLToRestore(NSURL *url) { return url; }
@interface TSDocument : TestDocumentBase {
@public
    BOOL useFullSplitWindow, skipTextWindow, _externalEditor, PDFfromKit;
    TestWindowBase *fullSplitWindow;
    TestWindowBase *textWindow;
}
@property BOOL useTabs, useTabsWithFiles;
@property BOOL loadingRestoredWindows;
@property TSPreviewWindow *pdfKitWindow;
@property NSWindowController *standardController;
- (BOOL)useFullSplitWindow;
- (BOOL)skipTextWindow;
- (void)encodeConsoleWithCoder:(NSCoder *)coder;
- (void)restoreConsoleWithCoder:(NSCoder *)coder;
- (NSWindow *)previewWindowForRestoration;
@end

CONSTANTS

@implementation TSPreviewWindow
- (void)encodePreviewStateWithCoder:(NSCoder *)coder { [calls addObject:@"encodePreviewState"]; }
- (void)restoreDrawerContentsWithCoder:(NSCoder *)coder {}
- (BOOL)restorePreviewStateWithCoder:(NSCoder *)coder { [calls addObject:@"restorePreviewState"]; return YES; }
WINENCODE
WINRESTORE
WINURL
WINWAIT
WINCLASS
ORDERMETHOD
@end

@implementation TSDocument
- (instancetype)init {
    if ((self = [super init])) {
        PDFfromKit = YES;
        fullSplitWindow = [TestWindowBase new]; textWindow = [TestWindowBase new];
        self.pdfKitWindow = [TSPreviewWindow new];
        self.pdfKitWindow.myDocument = self;
        self.pdfKitWindow.myPDFKitView = [MyPDFKitView new];
    }
    return self;
}
- (BOOL)useFullSplitWindow { return useFullSplitWindow; }
- (void)invalidateRestorableState { [calls addObject:@"invalidate"]; }
- (void)encodeClosedWithCoder:(NSCoder *)coder
{
CLOSEDSAVE}
- (void)restoreClosedWithCoder:(NSCoder *)coder
{
CLOSEDRESTORE}
- (BOOL)skipTextWindow { return skipTextWindow; }
- (void)makeWindowControllers {
    [calls addObject:@"makeWindowControllers"];
    self.standardController = [[NSWindowController alloc] initWithWindow:textWindow];
    [self addWindowController:self.standardController];
    // The window loads with its controller, and windowControllerDidLoadNib: ends as here.
    [self endOfWindowControllerDidLoadNib];
}
- (void)switchFrontWindow { [calls addObject:@"switchFrontWindow"]; }
- (void)activateFrontWindow { [calls addObject:@"activateFrontWindow"]; }
- (void)addTabbedWindows { [calls addObject:@"addTabbedWindows"]; }
- (void)endOfWindowControllerDidLoadNib
{
FRONTSTATEMENTS
}
// As the real ones: the single window shows, the source window and the Preview hide, and back.
// The console has its own test, run-console-restore.py.
- (void)encodeConsoleWithCoder:(NSCoder *)coder { }
- (void)restoreConsoleWithCoder:(NSCoder *)coder { }
- (void)doMove:(id)sender { [calls addObject:@"doMove"]; useFullSplitWindow = YES; fullSplitWindow.shown = YES; textWindow.shown = NO; self.pdfKitWindow.shown = NO; }
- (void)doSeparateWindows:(id)sender { [calls addObject:@"doSeparateWindows"]; useFullSplitWindow = NO; fullSplitWindow.shown = NO; textWindow.shown = YES; self.pdfKitWindow.shown = YES; }
- (void)hideTextWindow { [calls addObject:@"hideTextWindow"]; textWindow.shown = NO; }
- (void)makeWindowsKept
{
KEPTSTATEMENTS
}
DOCRESTORE
DOCPREVIEW
DOCMOVE
@end

static void pump(double seconds) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
// A source as it is opened by macOS for its windows: shown in separate windows, or in one by the setting.
static TSDocument *source(NSURL *url, BOOL oneWindow) {
    TSDocument *d = [TSDocument new];
    d.fileURL = url;
    if (oneWindow) { d->useFullSplitWindow = YES; d->fullSplitWindow.shown = YES; }
    else { d->textWindow.shown = YES; [d.pdfKitWindow orderFront:nil]; }
    return d;
}
static NSKeyedUnarchiver *reader(NSData *data) {
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
    u.requiresSecureCoding = YES;
    return u;
}
static NSData *encoded(TSPreviewWindow *w) {
    NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    [w encodeRestorableStateWithCoder:a];
    [a finishEncoding];
    return a.encodedData;
}
// What +restoreWindowWithIdentifier: hands to macOS, waiting as macOS does.
static NSWindow *restored(NSString *identifier, NSData *state, double seconds, BOOL *answered) {
    __block NSWindow *window = nil; __block BOOL done = NO;
    [TSPreviewWindow restoreWindowWithIdentifier:identifier state:reader(state)
        completionHandler:^(NSWindow *w, NSError *e) { window = w; done = YES; }];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done && [until timeIntervalSinceNow] > 0) pump(0.02);
    *answered = done;
    return window;
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    calls = [NSMutableArray array];
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/a.tex", argv[1]]];
    [@"x" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSDocumentController *controller = [NSDocumentController sharedDocumentController];

    // Which windows macOS keeps.
    for (NSString *kind in @[@"source", @"PDF by itself", @"external editor"]) {
        TSDocument *d = [TSDocument new];
        d->skipTextWindow = [kind isEqual:@"PDF by itself"]; d->_externalEditor = [kind isEqual:@"external editor"];
        d.standardController = [[NSWindowController alloc] initWithWindow:d->textWindow]; [d addWindowController:d.standardController];
        [d makeWindowsKept];
        NSString *preview = d.pdfKitWindow.restorationClass == [TSPreviewWindow class] ? d.pdfKitWindow.identifier : @"not kept";
        NSString *expected = [kind isEqual:@"source"] ? TSPreviewWindowOfSourceRestorationIdentifier
            : ([kind isEqual:@"PDF by itself"] ? TSPreviewWindowRestorationIdentifier : @"not kept");
        check([preview isEqual:expected], [NSString stringWithFormat:@"%@: the Preview is %@ (%@)", kind, expected, preview]);
        if ([kind isEqual:@"source"])
            check([d->fullSplitWindow.identifier isEqual:TSFullSplitWindowRestorationIdentifier], @"source: the single window has its own identifier for macOS");
    }

    // The single window, asked for by macOS.
    for (NSNumber *bySetting in @[@NO, @YES]) {
        TSDocument *d = [TSDocument new]; [calls removeAllObjects];
        if (bySetting.boolValue) { d->useFullSplitWindow = YES; d->fullSplitWindow.shown = YES; }
        __block NSWindow *given = nil;
        [d restoreDocumentWindowWithIdentifier:TSFullSplitWindowRestorationIdentifier state:reader([NSData data])
            completionHandler:^(NSWindow *w, NSError *e) { given = w; }];
        check(given == d->fullSplitWindow && d->useFullSplitWindow && ![calls containsObject:@"super"],
              [NSString stringWithFormat:@"the single window (setting %@): macOS gets the single window, not the source window (%@)",
               bySetting.boolValue ? @"one window" : @"separate", calls]);
        check([calls.firstObject isEqual:@"makeWindowControllers"] && [calls containsObject:@"doMove"] == !bySetting.boolValue,
              [NSString stringWithFormat:@"the single window (setting %@): the document is made and moved into one window as needed (%@)",
               bySetting.boolValue ? @"one window" : @"separate", calls]);
    }
    {   TSDocument *d = [TSDocument new]; d.useTabs = YES; [calls removeAllObjects];
        __block NSWindow *given = nil;
        [d restoreDocumentWindowWithIdentifier:TSFullSplitWindowRestorationIdentifier state:reader([NSData data])
            completionHandler:^(NSWindow *w, NSError *e) { given = w; }];
        check(given == d->textWindow && !d->useFullSplitWindow, @"the single window of a document in tabs: it stays out of one window, macOS gets the source window");
        [calls removeAllObjects];
        [d restoreDocumentWindowWithIdentifier:@"_NS:1313" state:reader([NSData data]) completionHandler:^(NSWindow *w, NSError *e) { }];
        check([calls isEqual:@[@"super"]], @"the source window: as AppKit restores it");
    }

    // The Preview of a source.
    {   TSDocument *d = source(url, NO);
        d.standardController = [[NSWindowController alloc] initWithWindow:d->textWindow]; [d addWindowController:d.standardController];
        [calls removeAllObjects];
        check([d previewWindowForRestoration] == d.pdfKitWindow && calls.count == 0, @"a Preview shown in its window: it is the window macOS gets");
        d = source(url, YES);
        d.standardController = [[NSWindowController alloc] initWithWindow:d->textWindow]; [d addWindowController:d.standardController];
        [calls removeAllObjects];
        check([d previewWindowForRestoration] == d.pdfKitWindow && [calls isEqual:@[@"doSeparateWindows"]],
              [NSString stringWithFormat:@"saved in its window, the setting one window: separate windows, macOS gets the Preview (%@)", calls]);
        for (NSString *why in @[@"no Preview", @"external editor", @"PDF by itself", @"Preview hidden"]) {
            d = source(url, NO);
            d.standardController = [[NSWindowController alloc] initWithWindow:d->textWindow]; [d addWindowController:d.standardController];
            if ([why isEqual:@"no Preview"]) d->PDFfromKit = NO;
            if ([why isEqual:@"external editor"]) d->_externalEditor = YES;
            if ([why isEqual:@"PDF by itself"]) d->skipTextWindow = YES;
            if ([why isEqual:@"Preview hidden"]) d.pdfKitWindow.shown = NO;
            check([d previewWindowForRestoration] == nil, [NSString stringWithFormat:@"%@: no Preview for macOS", why]);
        }
    }

    // What the Preview of a source keeps, and how it comes back.
    {   TSDocument *d = source(url, NO);
        d.pdfKitWindow.restorationClass = [TSPreviewWindow class]; d.pdfKitWindow.identifier = TSPreviewWindowOfSourceRestorationIdentifier;
        [calls removeAllObjects];
        NSData *separate = encoded(d.pdfKitWindow);
        NSKeyedUnarchiver *r = reader(separate);
        check([r containsValueForKey:@"TSPreviewOfSourceInOneWindow"] && ![r decodeBoolForKey:@"TSPreviewOfSourceInOneWindow"]
              && [r containsValueForKey:@"TSPreviewWindowFrame"] && ![r containsValueForKey:@"TSPreviewDrawerOpen"] && calls.count == 0,
              [NSString stringWithFormat:@"the Preview of a source keeps its file, its frame and that it had a window of its own; the rest is kept with the source (%@)", calls]);
        d->useFullSplitWindow = YES;
        NSData *stray = encoded(d.pdfKitWindow);
        check([reader(stray) decodeBoolForKey:@"TSPreviewOfSourceInOneWindow"], @"a Preview shown next to the single window keeps that it did");
        d->useFullSplitWindow = NO;

        BOOL answered = NO;
        [controller addDocument:d];
        NSWindow *w = restored(TSPreviewWindowOfSourceRestorationIdentifier, separate, 1, &answered);
        check(answered && w == d.pdfKitWindow, @"its source open: macOS gets the Preview");
        w = restored(TSPreviewWindowOfSourceRestorationIdentifier, stray, 1, &answered);
        check(answered && w == nil, @"shown next to the single window: not brought back");
        [controller removeDocument:d];

        // The source is opened by macOS a moment later.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [controller addDocument:d]; });
        w = restored(TSPreviewWindowOfSourceRestorationIdentifier, separate, 3, &answered);
        check(answered && w == d.pdfKitWindow, @"its source opened a moment later: the Preview waits for it");
        [controller removeDocument:d];
        NSDate *start = [NSDate date];
        w = restored(TSPreviewWindowOfSourceRestorationIdentifier, separate, 8, &answered);
        double waited = -[start timeIntervalSinceNow];
        check(answered && w == nil && waited > 3 && waited < 7, [NSString stringWithFormat:@"its source never opened: no Preview, after %.1f s", waited]);
        check(controller.documents.count == 0, @"the Preview never opens its source itself");
        w = restored(@"TSSomethingElse", separate, 1, &answered);
        check(answered && w == nil, @"another identifier: no window");

        // Its state on the next launch: the frame it kept goes on after macOS's own.
        TSPreviewWindow *again = [TSPreviewWindow new];
        again.restorationClass = [TSPreviewWindow class]; again.identifier = TSPreviewWindowOfSourceRestorationIdentifier;
        [calls removeAllObjects];
        [again restoreStateWithCoder:reader(separate)];
        check([again.appliedFrame isEqual:@"10 20 600 650 0 0 1440 900 "] && calls.count == 0,
              [NSString stringWithFormat:@"restored, the Preview of a source takes its own frame, and leaves the rest to its source (%@)", calls]);
    }
    // A Preview closed while its source stays open.
    for (NSString *how in @[@"open", @"closed", @"minimized", @"hidden with TeXShop", @"in one window", @"PDF by itself", @"no Preview"]) {
        TSDocument *d = source(url, [how isEqual:@"in one window"]);
        if ([how isEqual:@"closed"]) [d.pdfKitWindow orderOut:nil];
        // Hiding TeXShop does not order the window out; it is not visible while TeXShop is hidden.
        if ([how isEqual:@"hidden with TeXShop"]) d.pdfKitWindow.shown = NO;
        // Minimizing does not order the window out either (checked with the real one).
        if ([how isEqual:@"minimized"]) { d.pdfKitWindow.shown = NO; d.pdfKitWindow.minimized = YES; }
        if ([how isEqual:@"PDF by itself"]) { d->skipTextWindow = YES; d.pdfKitWindow.shown = NO; }
        if ([how isEqual:@"no Preview"]) { d->PDFfromKit = NO; d.pdfKitWindow.shown = NO; }
        NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [d encodeClosedWithCoder:a]; [a finishEncoding];
        BOOL closed = [reader(a.encodedData) decodeBoolForKey:@"TSPreviewClosed"];
        check(closed == [how isEqual:@"closed"], [NSString stringWithFormat:@"a Preview %@: kept as %@", how, closed ? @"closed" : @"not closed"]);
        // On the next launch the Preview has been opened again with its source.
        TSDocument *again = source(url, [how isEqual:@"in one window"]);
        [calls removeAllObjects];
        [again restoreClosedWithCoder:reader(a.encodedData)];
        check([calls containsObject:@"close"] == closed, [NSString stringWithFormat:@"a Preview %@: %@ on the next launch", how, closed ? @"closed again" : @"left as it is"]);
    }
    {   TSDocument *d = source(url, NO);
        [calls removeAllObjects];
        [d.pdfKitWindow orderOut:nil];
        check([calls isEqual:@[@"invalidate"]], [NSString stringWithFormat:@"closing the Preview renews what is kept of its source (%@)", calls]);
        [calls removeAllObjects];
        [d.pdfKitWindow orderFront:nil]; [d.pdfKitWindow orderFront:nil];
        check([calls isEqual:@[@"invalidate"]] && !d.pdfKitWindow.previewClosed, [NSString stringWithFormat:@"opening it again renews it once (%@)", calls]);
        [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationWillTerminateNotification object:NSApp];
        [calls removeAllObjects];
        [d.pdfKitWindow orderOut:nil];
        check(calls.count == 0, @"the windows closing as TeXShop quits are not kept as closed");
    }
    // A document macOS brings back does not bring its source in front of the restored windows; one
    // opened now does, as Open With Source in Front or tabs ask.
    for (NSNumber *tabs in @[@0, @1]) {
        [SUD setInteger:tabs.integerValue forKey:OpenAsTabsKey];
        NSString *front = tabs.boolValue ? @"activateFrontWindow" : @"switchFrontWindow";
        NSString *how = tabs.boolValue ? @"tabs" : @"Open With Source in Front";
        TSDocument *d = [TSDocument new]; [calls removeAllObjects];
        [d restoreDocumentWindowWithIdentifier:@"_NS:1" state:reader([NSData data]) completionHandler:^(NSWindow *w, NSError *e) { }];
        pump(0.8);
        check([calls containsObject:@"makeWindowControllers"] && ![calls containsObject:front] && !d.loadingRestoredWindows,
              [NSString stringWithFormat:@"the source window brought back by macOS (%@): not put in front (%@)", how, calls]);
        d = [TSDocument new]; [calls removeAllObjects];
        [d restoreDocumentWindowWithIdentifier:TSFullSplitWindowRestorationIdentifier state:reader([NSData data]) completionHandler:^(NSWindow *w, NSError *e) { }];
        pump(0.8);
        check(![calls containsObject:front] && !d.loadingRestoredWindows, [NSString stringWithFormat:@"the single window brought back by macOS (%@): the source not put in front (%@)", how, calls]);
        d = [TSDocument new]; d.fileURL = url; [calls removeAllObjects];
        [d previewWindowForRestoration];
        pump(0.8);
        check([calls containsObject:@"makeWindowControllers"] && ![calls containsObject:front] && !d.loadingRestoredWindows,
              [NSString stringWithFormat:@"the Preview brought back by macOS before its source window (%@): the source not put in front (%@)", how, calls]);
        d = [TSDocument new]; [calls removeAllObjects];
        [d makeWindowControllers];
        pump(0.8);
        check([calls containsObject:front], [NSString stringWithFormat:@"a document opened now (%@): its source put in front (%@)", how, calls]);
    }
    [SUD removeObjectForKey:OpenAsTabsKey];
    if (failures) return 1;
    puts("PASS: the Preview of a source and the single window come back in their place, minimized if they were");
} return 0; }
'''
names = {'CONSTANTS': 'const', 'WINENCODE': 'encode', 'WINRESTORE': 'restore', 'WINURL': 'url', 'WINWAIT': 'wait', 'WINCLASS': 'class',
         'KEPTSTATEMENTS': 'kept', 'DOCRESTORE': 'doc', 'DOCPREVIEW': 'preview', 'DOCMOVE': 'move',
         'CLOSEDSAVE': 'closedsave', 'CLOSEDRESTORE': 'closedrestore', 'ORDERMETHOD': 'order', 'FRONTSTATEMENTS': 'front'}
for placeholder, key in names.items():
    program = program.replace(placeholder, parts[key])
verify_embedded(program, fragments if not args.mutation else [])
with tempfile.TemporaryDirectory(prefix='texshop-window-order-restore-') as directory:
    temp = Path(directory)
    (temp / 'test.m').write_text(program, encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-I', str(root / 'Tests'), '-I', str(root / 'Sources/Windows'),
                    str(temp / 'test.m'), '-o', str(temp / 'test')], check=True)
    home = temp / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    environment = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp))
    result = subprocess.run([str(temp / 'test'), str(temp)], timeout=90, env=environment, capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + [l for l in output.splitlines() if l.startswith('FAIL')][0])
    else:
        print(output)
        result.check_returncode()
