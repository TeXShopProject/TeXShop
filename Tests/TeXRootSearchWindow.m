// SPDX-License-Identifier: GPL-2.0-or-later
// The window of the TeX sources of a root (Issue #45, spec §2.7): the model (collecting, generations, the pause,
// stopping, files and items on or off), the window (modes, shared strings, status, Replace All, the question mark,
// files not read), the tree and the list (checks, marks, highlights, VoiceOver labels), the entry rules, the panel's
// and the Multiple Replace window's items, the key kept on the list while a clicked file opens, and the main thread
// kept free. Built by Tests/run-texroot-search-window.py;
// nothing is shown and the defaults stay in memory.
#import "TestAppKitIsolation.h"
#import "TSTeXRootSearchWindowController+Private.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSTeXRootEntryRules.h"
#import "TSTeXRootSearchKeyKeeper.h"
#import "TSAdvancedFindPanelController.h"
#import "TSMultipleReplaceWindowController.h"
#import "TSRegexMultipleReplace.h"
#import "TSRegexReplacementRule.h"
#import <sys/stat.h>

static int failures;
static void Check(BOOL ok, NSString *name)
{
    if (!ok) {
        printf("FAIL %s\n", name.UTF8String);
        failures++;
    }
}

static BOOL Spin(BOOL (^done)(void), NSTimeInterval timeout)
{
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    return done();
}

#pragma mark Fixture

static NSString *Folder;
static NSString *Write(NSString *relative, NSString *text)
{
    NSString *path = [Folder stringByAppendingPathComponent:relative];
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    return path;
}

static TSTeXRootSourceCodec *Codec(void)
{
    return [[TSTeXRootSourceCodec alloc] initWithEncodingForData:^NSStringEncoding(NSData *data, NSURL *url) { return NSUTF8StringEncoding; }
                                                  textForEditing:^NSString *(NSString *text, NSStringEncoding encoding) { return text; }
                                                   textForSaving:^NSString *(NSString *text, NSStringEncoding encoding) { return text; }];
}

/// The environment of the tests: delayed blocks wait in `Pending` until RunPending(); open documents are texts by
/// relative path in `OpenTexts` (and read-only ones in `ReadOnly`).
static NSMutableArray<dispatch_block_t> *Pending;
static NSMutableDictionary<NSString *, NSString *> *OpenTexts;
static NSMutableSet<NSString *> *ReadOnly;
static NSMutableArray<NSArray<NSString *> *> *SourceRequests;
static BOOL DelayRunsAtOnce;
/// What the environment says of the open documents (which are open, on which files).
static NSString *DocumentsSignature = @"start";
/// A slow file system while the collector is prepared (the identities of the open documents' files).
static useconds_t PrepareDelay;
static BOOL PreparedOnMain;

static void RunPending(void)
{
    NSArray<dispatch_block_t> *blocks = [Pending copy];
    [Pending removeAllObjects];
    for (dispatch_block_t block in blocks)
        block();
}

static TSTeXRootSearchEnvironment *Environment(void)
{
    TSTeXRootSearchEnvironment *environment = [TSTeXRootSearchEnvironment new];
    environment.codec = Codec();
    environment.collectorForRoot = ^TSTeXRootProjectCollector *(NSURL *rootURL) {
        TSTeXRootProjectCollector *collector = [[TSTeXRootProjectCollector alloc] initWithRootURL:rootURL codec:Codec() allowsSourceDoc:NO jobNameToken:@"\\jobname"];
        NSMutableDictionary *texts = [NSMutableDictionary dictionary];
        for (NSString *relative in OpenTexts) {
            id identifier = nil;
            [[NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:relative]] getResourceValue:&identifier forKey:NSURLFileResourceIdentifierKey error:NULL];
            if (identifier)
                texts[identifier] = OpenTexts[relative];
        }
        collector.openDocumentTexts = texts;
        return collector;
    };
    environment.sourcesForFiles = ^NSArray<TSTeXRootSearchSource *> *(NSArray<TSTeXRootProjectFile *> *files) {
        NSMutableArray *sources = [NSMutableArray array], *names = [NSMutableArray array];
        for (TSTeXRootProjectFile *file in files) {
            [names addObject:file.relativePath];
            NSString *open = OpenTexts[file.relativePath];
            [sources addObject:open ? [[TSTeXRootSearchSource alloc] initWithFile:file openDocumentText:open lineEnding:@"\n"
                                                                searchOnlyReason:[ReadOnly containsObject:file.relativePath] ? TSTeXRootSearchOnlyReasonNotEditable : TSTeXRootSearchOnlyReasonNone]
                                    : [[TSTeXRootSearchSource alloc] initWithFile:file]];
        }
        [SourceRequests addObject:names];
        return sources;
    };
    environment.documentsSignature = ^id<NSObject> { return [DocumentsSignature copy]; };
    environment.prepareCollector = ^(TSTeXRootProjectCollector *collector) {
        if (NSThread.isMainThread)
            PreparedOnMain = YES;
        if (PrepareDelay)
            usleep(PrepareDelay);
    };
    environment.performAfterDelay = ^(NSTimeInterval delay, dispatch_block_t block) {
        if (DelayRunsAtOnce)
            dispatch_async(dispatch_get_main_queue(), block);
        else
            [Pending addObject:block];
    };
    return environment;
}

static NSURL *RootURL(void) { return [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@"thesis.tex"]]; }

static void MakeProject(void)
{
    Folder = [[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] stringByResolvingSymlinksInPath];
    NSString *head = @"% !TEX root = ../thesis.tex\n";
    Write(@"thesis.tex", @"\\documentclass{book}\n% TODO check eq:main numbering\n\\input{chapters/one}\n");
    Write(@"chapters/one.tex", [head stringByAppendingString:@"\\begin{equation}\\label{eq:main}\nwhich proves \\eqref{eq:main} for all $t$.\n% old: \\label{eq:main}\n"]);
    Write(@"chapters/two.tex", [head stringByAppendingString:@"By \\eqref{eq:main} and Lemma~\\ref{lem:a},\n"]);
    Write(@"chapters/three.tex", [head stringByAppendingString:@"nothing here\n"]);
    Write(@"auxiliary/conventions.tex", [head stringByAppendingString:@"see \\eqref{eq:main}.\n"]);
    Write(@"other.tex", @"% !TEX root = another.tex\neq:main\n");
    NSString *locked = Write(@"chapters/locked.tex", [head stringByAppendingString:@"eq:main\n"]);
    chmod(locked.fileSystemRepresentation, 0);
}

static TSTeXRootSearchModel *OpenModel(TSTeXRootSearchMode mode, NSString *find, NSString *replace)
{
    TSTeXRootSearchModel *model = [[TSTeXRootSearchModel alloc] initWithRootURL:RootURL() environment:Environment()];
    [model setMode:mode findString:find replaceString:replace options:0 syntax:TSRegexReplacementSyntaxICU multipleReplace:nil];
    [model collect];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    return model;
}

static TSTeXRootProjectFile *FileNamed(TSTeXRootSearchModel *model, NSString *relative)
{
    for (TSTeXRootProjectFile *file in model.project.files)
        if ([file.relativePath isEqualToString:relative])
            return file;
    return nil;
}

static TSTeXRootSearchFileResult *ResultNamed(TSTeXRootSearchModel *model, NSString *relative)
{
    for (TSTeXRootSearchFileResult *file in model.results)
        if ([file.source.file.relativePath isEqualToString:relative])
            return file;
    return nil;
}

#pragma mark Model

static void TestModel(void)
{
    TSTeXRootSearchModel *model = OpenModel(TSTeXRootSearchModeFind, @"eq:main", @"eq:central");
    Check(model.project.files.count == 5, [NSString stringWithFormat:@"collected %lu files", (unsigned long)model.project.files.count]);
    Check(model.project.unreadableItems.count == 1, @"the locked file is listed as not read");
    Check(model.numberOfItems == 6 && model.results.count == 4 && [model.results.firstObject.source.file.relativePath isEqualToString:@"thesis.tex"],
          [NSString stringWithFormat:@"find mode: %lu items in %lu files", (unsigned long)model.numberOfItems, (unsigned long)model.results.count]);
    Check(model.resultGeneration == model.generation && !model.canReplaceAll, @"find mode never replaces");

    // A change: the generation moves at once, Replace All waits for the pause and the search.
    model.mode = TSTeXRootSearchModeReplace;
    Check(model.activity == TSTeXRootSearchActivityWaiting && model.resultGeneration != model.generation && !model.canReplaceAll && Pending.count == 1,
          @"a change waits for the pause, and Replace All cannot be pressed meanwhile");
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(model.canReplaceAll && model.numberOfIncludedItems == 6, @"after the search Replace All can be pressed");
    TSTeXRootSearchFileResult *one = ResultNamed(model, @"chapters/one.tex");
    [model setItems:@[one.items[2]] inFile:one included:NO];
    Check(model.numberOfIncludedItems == 5 && model.numberOfFilesWithIncludedItems == 4 && model.canReplaceAll && ![model isItemIncluded:one.items[2] inFile:one],
          @"an item turned off: still the list of the conditions");

    // A late result is dropped: the search ends and its result waits on the main queue while the conditions change.
    [model searchNow];
    usleep(300000); // the background search is done; its result is queued, not yet taken
    model.replaceString = @"eq:other";
    Spin(^BOOL { return NO; }, 0.2);
    Check(model.activity == TSTeXRootSearchActivityWaiting && model.resultGeneration != model.generation && !model.canReplaceAll,
          @"the result of a search that ended before a change is dropped: Replace All cannot be pressed");
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    TSTeXRootSearchFileResult *oneAgain = ResultNamed(model, @"chapters/one.tex");
    Check([oneAgain.items.firstObject.replacement isEqualToString:@"eq:other"] && model.numberOfIncludedItems == 6 && model.canReplaceAll,
          @"new conditions: every item is on again, with the new replacement");
    // Items turned on or off while a search runs: the search still gives the list.
    [model setItems:@[oneAgain.items[1]] inFile:oneAgain included:NO];
    model.options = TSRegexFindIgnoreCase; // the same matches and replacements: the item would stay off if not reset
    RunPending();
    Check(model.activity == TSTeXRootSearchActivityComputing, @"searching for the new option");
    [model setItems:@[ResultNamed(model, @"chapters/two.tex").items[0]] inFile:ResultNamed(model, @"chapters/two.tex") included:NO];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    oneAgain = ResultNamed(model, @"chapters/one.tex");
    Check(model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [model isItemIncluded:oneAgain.items[1] inFile:oneAgain],
          @"a check changed while searching does not keep the search from ending, and a new condition turned every item on again");
    model.options = 0;
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);

    // Files off and on; the items stay off when only the tree changes.
    [model setItems:@[oneAgain.items[0]] inFile:oneAgain included:NO];
    TSTeXRootProjectFile *two = FileNamed(model, @"chapters/two.tex");
    [SourceRequests removeAllObjects];
    [model setFiles:@[two] included:NO];
    Check(!ResultNamed(model, @"chapters/two.tex") && model.resultGeneration == model.generation && model.activity == TSTeXRootSearchActivityIdle && SourceRequests.count == 0,
          @"a file turned off leaves the list at once, without a search");
    [model setFiles:@[two] included:YES];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(ResultNamed(model, @"chapters/two.tex") && [SourceRequests.lastObject isEqual:@[@"chapters/two.tex"]] && model.numberOfIncludedItems == 5,
          [NSString stringWithFormat:@"a file turned on is searched alone (%@), and the item off stays off", SourceRequests]);

    // Collecting again: files off stay off.
    [model setFiles:@[FileNamed(model, @"auxiliary/conventions.tex")] included:NO];
    [model collect];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(![model isFileIncluded:FileNamed(model, @"auxiliary/conventions.tex")] && !ResultNamed(model, @"auxiliary/conventions.tex") && model.numberOfIncludedFiles == 4,
          @"after collecting again a file off stays off");
    Check(![model isItemIncluded:ResultNamed(model, @"chapters/one.tex").items[0] inFile:ResultNamed(model, @"chapters/one.tex")],
          @"after collecting again an item off stays off");
    [model setFiles:model.project.files included:YES];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);

    // An open document: its text on screen is searched; an edit searches it alone again, after the pause.
    OpenTexts[@"chapters/two.tex"] = @"% !TEX root = ../thesis.tex\neq:main eq:main\n";
    [model documentsDidChange];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    TSTeXRootSearchFileResult *open = ResultNamed(model, @"chapters/two.tex");
    Check(open.source.isOpenDocument && open.items.count == 2, @"an open document is searched in its text on screen");
    [model setItems:@[open.items[1]] inFile:open included:NO];
    OpenTexts[@"chapters/two.tex"] = @"% !TEX root = ../thesis.tex\neq:main eq:main\nadded eq:main\n";
    [SourceRequests removeAllObjects];
    [model textDidChangeForFileWithIdentifier:open.source.file.identifier];
    Check(model.activity == TSTeXRootSearchActivityWaiting && !model.canReplaceAll, @"an edit waits for the pause");
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    TSTeXRootSearchFileResult *edited = ResultNamed(model, @"chapters/two.tex");
    Check([SourceRequests isEqual:@[@[@"chapters/two.tex"]]] && edited.items.count == 3 && ![model isItemIncluded:edited.items[1] inFile:edited]
          && [model isItemIncluded:edited.items[2] inFile:edited], @"only the edited document is searched again; the item off on an unchanged line stays off");
    ReadOnly = [NSMutableSet setWithObject:@"chapters/two.tex"];
    [model documentsDidChange];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    edited = ResultNamed(model, @"chapters/two.tex");
    Check(edited.searchOnlyReason == TSTeXRootSearchOnlyReasonNotEditable && ![model isItemIncluded:edited.items[0] inFile:edited]
          && [model searchOnlyReasonOfFile:edited.source.file] == TSTeXRootSearchOnlyReasonNotEditable, @"a read-only document is search only");
    [ReadOnly removeAllObjects];
    [OpenTexts removeAllObjects];

    // Errors and the limit.
    model.options = TSRegexFindRegularExpression;
    model.findString = @"(";
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(model.queryError.code == TSRegexFindErrorInvalidPattern && model.results.count == 0 && !model.canReplaceAll, @"an invalid pattern empties the list");
    model.options = 0;
    model.findString = @"eq:main";
    model.maximumItems = 3;
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(model.reachedLimit && model.numberOfItems == 3 && !model.canReplaceAll, @"at the limit nothing can be replaced");
    [SourceRequests removeAllObjects];
    [model setFiles:@[FileNamed(model, @"thesis.tex")] included:NO];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(SourceRequests.count == 1 && [SourceRequests.firstObject count] == 4, @"with the limit reached, turning a file off searches every file on again");
    model.maximumItems = 500000;
    [model setFiles:model.project.files included:YES];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);

    // Multiple replacement: a rule that cannot be used is shown, the others apply.
    TSRegexReplacementRule *good = [[TSRegexReplacementRule alloc] initWithFindString:@"eq:main" replaceString:@"eq:x" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    TSRegexReplacementRule *bad = [[TSRegexReplacementRule alloc] initWithFindString:@"(" replaceString:@"" usesRegularExpression:YES ignoresCase:NO enabled:YES note:nil];
    model.multipleReplace = [[TSRegexMultipleReplace alloc] initWithRules:@[good, bad] textualOptions:0 regularExpressionOptions:0 replacementSyntax:TSRegexReplacementSyntaxICU];
    model.mode = TSTeXRootSearchModeMultipleReplace;
    RunPending();
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check(model.queryError && model.numberOfItems == 4 && model.canReplaceAll, [NSString stringWithFormat:@"a set with a bad rule (three lines in a row are one hunk): %lu hunks", (unsigned long)model.numberOfItems]);

    // Stopping while searching a long text, and while collecting.
    NSMutableString *big = [NSMutableString stringWithString:@"% !TEX root = ../thesis.tex\n"];
    for (NSUInteger k = 0; k < 200000; k++) [big appendString:@"eq:main and more text to search through here\n"];
    OpenTexts[@"chapters/three.tex"] = big;
    model.mode = TSTeXRootSearchModeReplace;
    [model searchNow];
    Check(model.activity == TSTeXRootSearchActivityComputing, @"searching");
    [model stop];
    Check(model.stopped && model.results.count == 0 && model.activity == TSTeXRootSearchActivityIdle && !model.canReplaceAll, @"stopping empties the list");
    Spin(^BOOL { return NO; }, 0.5);
    Check(model.results.count == 0, @"the stopped search delivers nothing later");
    [OpenTexts removeAllObjects];
    [model collect];
    [model stop];
    Check(model.stopped && model.activity == TSTeXRootSearchActivityIdle, @"collecting can be stopped");
    Spin(^BOOL { return NO; }, 0.3);
    Check(model.activity == TSTeXRootSearchActivityIdle && model.results.count == 0, @"the stopped collection delivers nothing later");
    [model collect];
    Check(!model.stopped, @"collecting again clears the note of the stop");
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    model.eventMessage = @"Replaced";
    [model searchNow];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);
    Check([model.eventMessage isEqualToString:@"Replaced"], @"the event line stays over a search");
    model.replaceString = @"changed";
    Check(model.eventMessage == nil, @"the event line goes with the next change");

    // A document closed while collecting, its unsaved text thrown away: that text is never listed (Codex 3b F1).
    TSTeXRootSearchModel *closing = [[TSTeXRootSearchModel alloc] initWithRootURL:RootURL() environment:Environment()];
    OpenTexts[@"chapters/two.tex"] = @"% !TEX root = ../thesis.tex\nUNSAVED text\n";
    DocumentsSignature = @"two open";
    [closing setMode:TSTeXRootSearchModeReplace findString:@"UNSAVED" replaceString:@"x" options:0 syntax:TSRegexReplacementSyntaxICU multipleReplace:nil];
    [closing collect]; // the open document's text is taken now
    [OpenTexts removeAllObjects];
    DocumentsSignature = @"two closed";
    Spin(^BOOL { return closing.activity == TSTeXRootSearchActivityIdle && closing.project && closing.resultGeneration == closing.generation; }, 30);
    Check(closing.numberOfCollections == 2 && closing.numberOfItems == 0 && !closing.canReplaceAll,
          [NSString stringWithFormat:@"a document closed while collecting: collected again (%lu), its unsaved text not listed (%lu items)",
           (unsigned long)closing.numberOfCollections, (unsigned long)closing.numberOfItems]);
    // Opened while collecting: told by the entry, collecting starts again.
    OpenTexts[@"chapters/two.tex"] = @"% !TEX root = ../thesis.tex\nUNSAVED again\n";
    [closing collect];
    DocumentsSignature = @"two open again";
    [closing openDocumentsDidChange];
    Spin(^BOOL { return closing.activity == TSTeXRootSearchActivityIdle && closing.resultGeneration == closing.generation; }, 30);
    Check(closing.numberOfCollections == 4 && closing.numberOfItems == 1, [NSString stringWithFormat:@"a document opened while collecting is searched in its text (%lu items)", (unsigned long)closing.numberOfItems]);
    // Closed after the files were collected: searching collects again first.
    [OpenTexts removeAllObjects];
    DocumentsSignature = @"two closed again";
    [closing searchNow];
    Spin(^BOOL { return closing.activity == TSTeXRootSearchActivityIdle && closing.resultGeneration == closing.generation; }, 30);
    Check(closing.numberOfCollections == 5 && closing.numberOfItems == 0, @"a document closed since collecting: searching collects again first");
    DocumentsSignature = @"start";
}

#pragma mark Window

static TSAdvancedFindController *MakeController(void)
{
    TSAdvancedFindSettings *settings = [[TSAdvancedFindSettings alloc] initWithDefaults:[TSMemoryDefaults new] findPasteboard:[NSPasteboard pasteboardWithUniqueName]];
    return [[TSAdvancedFindController alloc] initWithSettings:settings];
}

static NSArray<NSView *> *AllViews(NSView *root)
{
    NSMutableArray<NSView *> *all = [NSMutableArray array], *pending = [NSMutableArray arrayWithObject:root];
    while (pending.count) {
        NSView *view = pending.lastObject;
        [pending removeLastObject];
        [all addObject:view];
        [pending addObjectsFromArray:view.subviews];
    }
    return all;
}

/// A label shows all of its text.
static BOOL LabelFits(NSTextField *label)
{
    [label.window.contentView layoutSubtreeIfNeeded];
    NSSize needed = [label.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(label.bounds), CGFLOAT_MAX)];
    return needed.height <= NSHeight(label.bounds) + 1 && NSWidth(label.bounds) > 0;
}

/// As Tests/MultipleReplace.m writes its images: the materials drawn within the window, the controls' cells drawn again.
static void DrawMaterialsWithinWindow(NSView *view)
{
    NSMutableArray<NSView *> *pendingEffects = [view.subviews mutableCopy];
    while (pendingEffects.count) {
        NSView *v = pendingEffects.lastObject;
        [pendingEffects removeLastObject];
        [pendingEffects addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[NSVisualEffectView class]])
            ((NSVisualEffectView *)v).blendingMode = NSVisualEffectBlendingModeWithinWindow;
        if ([v isKindOfClass:[NSVisualEffectView class]] && [v.superview isKindOfClass:[NSTableRowView class]]) {
            v.hidden = YES;
            ((NSTableRowView *)v.superview).backgroundColor = NSColor.unemphasizedSelectedContentBackgroundColor;
        }
    }
}

static BOOL WritePNG(NSView *view, NSAppearance *appearance, NSString *path)
{
    __block BOOL written = NO;
    [appearance performAsCurrentDrawingAppearance:^{
        DrawMaterialsWithinWindow(view);
        [view layoutSubtreeIfNeeded];
        [view displayIfNeeded];
        DrawMaterialsWithinWindow(view); // the rows made by the layout too
        NSBitmapImageRep *raw = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        if (!raw)
            return;
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:raw];
        NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
        [image lockFocus];
        [NSColor.windowBackgroundColor setFill];
        NSRectFill(view.bounds);
        NSImage *cached = [[NSImage alloc] initWithSize:view.bounds.size];
        [cached addRepresentation:raw];
        [cached drawInRect:view.bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        NSMutableArray<NSView *> *pending = [view.subviews mutableCopy];
        while (pending.count) {
            NSView *v = pending.lastObject;
            [pending removeLastObject];
            [pending addObjectsFromArray:v.subviews];
            if (!([v isKindOfClass:[NSButton class]] || [v isKindOfClass:[NSSegmentedControl class]]) || v.isHiddenOrHasHiddenAncestor)
                continue;
            NSRect frame = [v convertRect:v.bounds toView:view];
            // Only the part that the scroll views show: rows scrolled out of a table are not drawn.
            NSRect visible = [v convertRect:v.visibleRect toView:view];
            if (NSIsEmptyRect(visible))
                continue;
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(NSMakeRect(NSMinX(visible), view.isFlipped ? NSHeight(view.bounds) - NSMaxY(visible) : NSMinY(visible), NSWidth(visible), NSHeight(visible)));
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform translateXBy:frame.origin.x yBy:view.isFlipped ? NSHeight(view.bounds) - NSMaxY(frame) : frame.origin.y];
            if (v.isFlipped) {
                [transform translateXBy:0 yBy:frame.size.height];
                [transform scaleXBy:1 yBy:-1];
            }
            [transform concat];
            [[(NSControl *)v cell] drawWithFrame:v.bounds inView:v];
            [NSGraphicsContext restoreGraphicsState];
        }
        [image unlockFocus];
        NSBitmapImageRep *painted = [[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
        written = [[painted representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }];
    return written;
}

/// Return in a field of the window.
@interface TSTeXRootSearchWindowController (Return)
- (IBAction)advancedFindNext:(nullable id)sender;
@end

static void TestWindow(NSString *images)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    controller.settings.replaceString = @"eq:central";
    controller.settings.options = 0;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithFindString:@"\\eqref" replaceString:@"\\cref" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    TSRegexMultipleReplace *set = [[TSRegexMultipleReplace alloc] initWithRules:@[rule] textualOptions:0 regularExpressionOptions:0 replacementSyntax:TSRegexReplacementSyntaxICU];
    [library saveSet:set named:@"Refs" error:NULL];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:library];
    __block NSUInteger helps = 0, edits = 0, replaces = 0, shows = 0;
    window.openHelpHandler = ^{ helps++; };
    window.editSetHandler = ^(NSString *name) { if ([name isEqualToString:@"Refs"]) edits++; };
    window.showItemHandler = ^(TSTeXRootSearchFileResult *file, TSTeXRootSearchItem *item, BOOL front) { shows++; };
    DelayRunsAtOnce = YES;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
    TSTeXRootSearchModel *model = window.model;
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project; }, 30);
    [window updateFromModel];
    Check(!window.window.isVisible, @"the window is never shown");
    Check(window.modeControl.selectedSegment == 0 && !window.findRow.hidden && window.replaceRow.hidden && !window.optionsRow.hidden && window.setRow.hidden
          && window.replaceAllButton.hidden && window.backupBox.hidden, @"Find mode: the find field and the options, no replacement and no Replace All");
    Check([window.rootLabel.stringValue containsString:@"thesis.tex"] && [window.rootLabel.toolTip isEqualToString:RootURL().path], @"the root's name, its path in the tool tip");
    Check([window.explanationLabel.stringValue containsString:@"thesis.tex"] && [window.explanationLabel.stringValue containsString:@"TEX root"], @"the line says what is searched");
    Check([window.findField.string isEqualToString:@"eq:main"], @"the find string is the panel's");
    Check([window.statusField.stringValue isEqualToString:@"Found: 6 · Files: 4 of 5"], [@"status: " stringByAppendingString:window.statusField.stringValue]);
    Check(!window.unreadableButton.hidden && [window.unreadableButton.title containsString:@"1"], @"the file not read is shown");
    NSViewController *unreadable = [window makeUnreadableViewController];
    BOOL listsLocked = NO;
    for (NSView *view in AllViews(unreadable.view))
        if ([view isKindOfClass:[NSTextField class]] && [((NSTextField *)view).stringValue isEqualToString:@"chapters/locked.tex"])
            listsLocked = YES;
    Check(listsLocked, @"the list of files not read names the locked file");

    // The shared strings: what the panel sets shows here, what is typed here goes to the panel.
    controller.settings.findString = @"lem:a";
    Check([window.findField.string isEqualToString:@"lem:a"] && [model.findString isEqualToString:@"lem:a"], @"a find string set elsewhere is shown and searched");
    window.findField.string = @"eq:main";
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidChangeNotification object:window.findField];
    Check([controller.settings.findString isEqualToString:@"eq:main"] && [model.findString isEqualToString:@"eq:main"], @"typing here sets the shared string");
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);

    // The recent searches (#94): Return notes the search; a recent search chosen changes the search once, and only
    // with what the mode uses.
    [window advancedFindNext:nil]; // Return in the find field
    TSAdvancedFindRecentSearch *noted = controller.settings.recentSearches.firstObject;
    Check(controller.settings.recentSearches.count == 1 && [noted.findString isEqualToString:@"eq:main"] && !noted.isReplacement,
          @"Return notes the search, not the replacement");
    {
        // The window's menu of recent searches is the panel's: Return chooses the highlighted search, as a click does,
        // and nothing without a highlight (#94)
        NSMenu *menu = [TSAdvancedFindPanelController.sharedPanelController historyMenuForField:0 width:300 settings:controller.settings];
        NSView *row = menu.itemArray[1].view;
        NSEvent *returnKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                            characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
        controller.settings.findString = @"typed";
        [row keyDown:returnKey];
        Check([controller.settings.findString isEqualToString:@"typed"] && [window.findField.string isEqualToString:@"typed"],
              @"Return in the menu of recent searches chooses nothing when nothing is highlighted");
        [menu.delegate menu:menu willHighlightItem:menu.itemArray[1]];
        [row keyDown:returnKey];
        Check([controller.settings.findString isEqualToString:@"eq:main"] && [window.findField.string isEqualToString:@"eq:main"]
              && controller.settings.recentSearches.count == 1, @"Return in the menu of recent searches puts back the highlighted search here");
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    }
    NSUInteger generation = model.generation;
    [controller.settings restoreRecentSearch:[[TSAdvancedFindRecentSearch alloc] initWithFindString:@"eq:main" replaceString:@"eq:other" options:0
                                                                                  replacementSyntax:TSRegexReplacementSyntaxOgreKit]];
    Check(model.generation == generation && [model.replaceString isEqualToString:@"eq:other"] && model.replacementSyntax == TSRegexReplacementSyntaxOgreKit,
          @"in Find mode a replacement string put back is kept without a new search");
    [controller.settings restoreRecentSearch:[[TSAdvancedFindRecentSearch alloc] initWithFindString:@"lem:a" replaceString:nil
                                                                                            options:TSRegexFindIgnoreCase replacementSyntax:TSRegexReplacementSyntaxICU]];
    Check(model.generation == generation + 1 && [model.findString isEqualToString:@"lem:a"] && model.options == TSRegexFindIgnoreCase
          && [window.findField.string isEqualToString:@"lem:a"] && window.ignoreCaseBox.state == NSControlStateValueOn,
          @"a search put back changes the search once, and the window shows it");
    model.mode = TSTeXRootSearchModeMultipleReplace;
    [window advancedFindNext:nil]; // Return in the find field
    Check(controller.settings.recentSearches.count == 1, @"Return in Multiple Replace mode notes nothing");
    generation = model.generation;
    controller.settings.options = 0;
    [controller.settings restoreRecentSearch:[[TSAdvancedFindRecentSearch alloc] initWithFindString:@"eq:main" replaceString:@"eq:central" options:0
                                                                                  replacementSyntax:TSRegexReplacementSyntaxICU]];
    Check(model.generation == generation, @"in Multiple Replace mode a recent search does not search again");
    model.mode = TSTeXRootSearchModeFind;
    [controller.settings clearHistories];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);

    // Replace mode: the second field, Replace All after the search.
    window.modeControl.selectedSegment = 1;
    [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
    Check(!window.replaceRow.hidden && !window.replaceAllButton.hidden && !window.backupBox.hidden && !window.replaceAllButton.enabled, @"Replace mode: Replace All is gray until a handler and a search");
    window.replaceAllHandler = ^(TSTeXRootSearchWindowController *c) { replaces++; };
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    [window updateFromModel];
    Check(window.replaceAllButton.enabled && [window.statusField.stringValue isEqualToString:@"To replace: 6 · Files: 4"], [@"Replace All can be pressed: " stringByAppendingString:window.statusField.stringValue]);
    [window replaceAll:nil];
    Check(replaces == 1, @"Replace All calls its handler");
    controller.settings.replaceString = @"eq:new";
    Check(!window.replaceAllButton.enabled, @"right after a change Replace All is gray");
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    [window updateFromModel];

    // The list: rows, highlights, checks and the spoken labels.
    NSTableView *list = window.resultsList.tableView;
    Check(list.numberOfRows == 10, [NSString stringWithFormat:@"the list has 4 headings and 6 items (%ld rows)", (long)list.numberOfRows]);
    TSTeXRootSearchFileResult *one = nil;
    for (TSTeXRootSearchFileResult *file in model.results)
        if ([file.source.file.relativePath isEqualToString:@"chapters/one.tex"])
            one = file;
    NSAttributedString *before = [window.resultsList shownTextOfItem:one.items[0] inFile:one after:NO];
    NSAttributedString *after = [window.resultsList shownTextOfItem:one.items[0] inFile:one after:YES];
    NSRange beforeMark = [before.string rangeOfString:@"eq:main"], afterMark = [after.string rangeOfString:@"eq:new"];
    Check([before attribute:NSBackgroundColorAttributeName atIndex:beforeMark.location effectiveRange:NULL] != nil
          && [after attribute:NSBackgroundColorAttributeName atIndex:afterMark.location effectiveRange:NULL] != nil
          && [before attribute:NSBackgroundColorAttributeName atIndex:0 effectiveRange:NULL] == nil, @"the match and what is put in are marked");
    NSInteger itemRow = [window.resultsList rowOfObject:one.items[0]];
    NSString *spoken = [window.resultsList accessibilityLabelOfRow:itemRow];
    Check([spoken containsString:@"Line 2"] && [spoken containsString:@"eq:new"] && [spoken hasSuffix:@"replaced"], [@"spoken row: " stringByAppendingString:spoken]);
    NSButton *box = nil;
    for (NSView *view in AllViews(list))
        if ([view isKindOfClass:[NSButton class]] && [view.identifier isEqualToString:@"checkBox"] && [list rowForView:view] == itemRow)
            box = (NSButton *)view;
    [list layoutSubtreeIfNeeded];
    if (!box) {
        box = [list viewAtColumn:[list columnWithIdentifier:@"check"] row:itemRow makeIfNecessary:YES];
    }
    Check([box isKindOfClass:[NSButton class]] && box.state == NSControlStateValueOn, @"an item's check box is on");
    box.state = NSControlStateValueOff;
    [box sendAction:box.action to:box.target];
    Check(![model isItemIncluded:one.items[0] inFile:one] && [[window.resultsList accessibilityLabelOfRow:itemRow] hasSuffix:@"not replaced"]
          && [[window.resultsList shownTextOfItem:one.items[0] inFile:one after:YES].string containsString:@"eq:main"], @"turned off: kept as it is, and said so");
    [list selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)[window.resultsList rowOfObject:one] + 1, one.items.count)] byExtendingSelection:NO];
    NSEvent *space = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                    characters:@" " charactersIgnoringModifiers:@" " isARepeat:NO keyCode:49];
    [list keyDown:space];
    Check([model isItemIncluded:one.items[0] inFile:one] && [model isItemIncluded:one.items[2] inFile:one], @"Space on the items of a file with one off turns all on");
    [list keyDown:space];
    Check(![model isItemIncluded:one.items[0] inFile:one] && ![model isItemIncluded:one.items[1] inFile:one] && ![model isItemIncluded:one.items[2] inFile:one],
          @"and with all on, all off");
    [list keyDown:space];
    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)itemRow] byExtendingSelection:NO];
    NSEvent *enter = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                    characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
    [list keyDown:enter];
    Check(shows == 1, @"Return shows the item in its document");

    // An item longer than 20 lines: the row says how many more, and the whole change shows every line (Codex 3b F3).
    {
        NSMutableString *before = [NSMutableString stringWithString:@"BEGIN\n"], *after = [NSMutableString stringWithString:@"BEGIN\n"];
        for (NSUInteger k = 2; k <= 23; k++) {
            [before appendFormat:@"line %lu\n", (unsigned long)k];
            [after appendFormat:k == 21 ? @"SECRET_REPLACEMENT_21\n" : @"line %lu\n", (unsigned long)k];
        }
        [before appendString:@"END"];
        [after appendString:@"END"];
        OpenTexts[@"chapters/three.tex"] = [NSString stringWithFormat:@"%% !TEX root = ../thesis.tex\n%@\n", before];
        controller.settings.findString = before;
        controller.settings.replaceString = after;
        [model documentsDidChange];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
        [window updateFromModel];
        TSTeXRootSearchFileResult *three = nil;
        for (TSTeXRootSearchFileResult *file in model.results)
            if ([file.source.file.relativePath isEqualToString:@"chapters/three.tex"])
                three = file;
        TSTeXRootSearchItem *longItem = three.items.firstObject;
        NSString *shownAfter = [window.resultsList shownTextOfItem:longItem inFile:three after:YES].string;
        NSInteger longRow = [window.resultsList rowOfObject:longItem];
        NSString *spokenLong = [window.resultsList accessibilityLabelOfRow:longRow];
        NSViewController *wholeChange = [window.resultsList wholeChangeViewControllerForRow:longRow];
        NSString *wholeAfter = nil;
        for (NSView *view in AllViews(wholeChange.view))
            if ([view isKindOfClass:[NSTextView class]] && [view.accessibilityLabel isEqualToString:@"After"])
                wholeAfter = ((NSTextView *)view).string;
        Check(three && ![shownAfter containsString:@"SECRET"] && [shownAfter hasSuffix:@"⋯ 4 more lines"] && [spokenLong containsString:@"4 more lines"]
              && [wholeAfter containsString:@"SECRET_REPLACEMENT_21"] && [wholeAfter hasSuffix:@"END"],
              [NSString stringWithFormat:@"a long item: the row says 4 more lines, the whole change shows line 21 (%@)", shownAfter]);
        if (images) {
            [NSFileManager.defaultManager createDirectoryAtPath:images withIntermediateDirectories:YES attributes:nil error:NULL];
            NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
            for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
                NSAppearance *appearance = [NSAppearance appearanceNamed:name];
                NSViewController *shown = [window.resultsList wholeChangeViewControllerForRow:longRow];
                shown.view.appearance = appearance;
                NSString *path = [images stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@-whole-change.png", language,
                                                                         [name isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark"]];
                Check(WritePNG(shown.view, appearance, path), @"whole change image");
                window.window.appearance = appearance;
                [window updateFromModel];
                [window.resultsList.tableView scrollRowToVisible:longRow];
                Check(WritePNG((NSView *_Nonnull)window.window.contentView, appearance,
                               [path stringByReplacingOccurrencesOfString:@"-whole-change" withString:@"-long-item"]), @"long item image");
            }
            window.window.appearance = nil;
        }
        // The whole change asked for, then the conditions changed while it is made, with a new item in the same row:
        // it is not shown (Codex 3b F6); asked again, it is.
        __block NSUInteger shownWhole = 0;
        __block NSString *shownWholeText = nil;
        window.resultsList.wholeChangeShowHandler = ^(NSViewController *shownController, NSInteger shownRow) {
            shownWhole++;
            for (NSView *view in AllViews(shownController.view))
                if ([view isKindOfClass:[NSTextView class]] && [view.accessibilityLabel isEqualToString:@"After"])
                    shownWholeText = ((NSTextView *)view).string;
        };
        TSTeXRootSearchResultsList.testDelayBeforeWholeChange = 0.15;
        [window.resultsList showWholeChangeOfRow:longRow];
        controller.settings.findString = @"BEGIN";
        controller.settings.replaceString = @"NOW";
        [model searchNow];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
        [window updateFromModel];
        Spin(^BOOL { return NO; }, 0.4);
        Check(shownWhole == 0 && [[window.resultsList objectAtRow:longRow] isKindOfClass:[TSTeXRootSearchItem class]],
              [NSString stringWithFormat:@"a whole change made for the list before is not shown in the new one (%lu shown)", (unsigned long)shownWhole]);
        [window.resultsList showWholeChangeOfRow:longRow];
        Spin(^BOOL { return shownWhole > 0; }, 5);
        Check(shownWhole == 1 && [shownWholeText hasPrefix:@"NOW"], @"asked again, the whole change of the new list is shown");
        TSTeXRootSearchResultsList.testDelayBeforeWholeChange = 0;
        window.resultsList.wholeChangeShowHandler = nil;

        // 21 lines are shown whole: one line more fits where its count would go.
        NSMutableString *twentyOne = [NSMutableString string];
        for (NSUInteger k = 1; k <= 21; k++)
            [twentyOne appendFormat:k < 21 ? @"row %lu\n" : @"row %lu", (unsigned long)k];
        OpenTexts[@"chapters/three.tex"] = [NSString stringWithFormat:@"%% !TEX root = ../thesis.tex\n%@\n", twentyOne];
        controller.settings.findString = twentyOne;
        controller.settings.replaceString = [twentyOne stringByReplacingOccurrencesOfString:@"row 21" withString:@"ROW 21"];
        [model documentsDidChange];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
        TSTeXRootSearchFileResult *twentyOneFile = nil;
        for (TSTeXRootSearchFileResult *file in model.results)
            if ([file.source.file.relativePath isEqualToString:@"chapters/three.tex"])
                twentyOneFile = file;
        NSString *shown21 = [window.resultsList shownTextOfItem:twentyOneFile.items.firstObject inFile:twentyOneFile after:YES].string;
        Check([shown21 containsString:@"ROW 21"] && ![shown21 containsString:@"more lines"],
              [NSString stringWithFormat:@"21 lines are shown whole (%@)", [shown21 substringFromIndex:shown21.length > 30 ? shown21.length - 30 : 0]]);
        [OpenTexts removeAllObjects];
        controller.settings.findString = @"eq:main";
        controller.settings.replaceString = @"eq:new";
        [model documentsDidChange];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
        [window updateFromModel];
    }

    // The tree: three states, the spoken labels.
    NSOutlineView *tree = window.fileTree.outlineView;
    NSInteger chapters = -1, twoRow = -1;
    for (NSInteger row = 0; row < tree.numberOfRows; row++) {
        NSArray *files = [window.fileTree filesOfRow:row];
        if (files.count == 3)
            chapters = row;
        if (files.count == 1 && [((TSTeXRootProjectFile *)files.firstObject).relativePath isEqualToString:@"chapters/two.tex"])
            twoRow = row;
    }
    Check(tree.numberOfRows == 8 && chapters >= 0 && twoRow >= 0, [NSString stringWithFormat:@"the tree: folder, root, 2 folders, 4 files (%ld rows)", (long)tree.numberOfRows]);
    [window.fileTree toggleRow:twoRow];
    Check([window.fileTree stateOfRow:chapters] == NSControlStateValueMixed && [window.fileTree stateOfRow:0] == NSControlStateValueMixed
          && [[window.fileTree accessibilityLabelOfRow:chapters] hasSuffix:@"partly searched"], @"a file off: its folders are mixed");
    [window.fileTree toggleRow:chapters];
    Check([window.fileTree stateOfRow:chapters] == NSControlStateValueOn && [window.fileTree stateOfRow:twoRow] == NSControlStateValueOn, @"a mixed folder turns all on");
    [window.fileTree toggleRow:chapters];
    Check([window.fileTree stateOfRow:chapters] == NSControlStateValueOff && [[window.fileTree accessibilityLabelOfRow:chapters] hasSuffix:@"not searched"], @"an on folder turns all off");
    [window.fileTree toggleRow:chapters];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle; }, 30);

    // An invalid pattern: said in red and in the find field's description.
    controller.settings.options = TSRegexFindRegularExpression;
    controller.settings.findString = @"(";
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    [window updateFromModel];
    Check(window.findField.accessibilityHelp.length > 0 && [window.statusField.textColor isEqual:NSColor.systemRedColor] && model.results.count == 0,
          @"an invalid pattern is said in red and in the field's description, and the list is empty");
    controller.settings.options = 0;
    controller.settings.findString = @"eq:main";
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    [window updateFromModel];
    Check(window.findField.accessibilityHelp.length == 0, @"a valid pattern clears the description");

    // The question mark, Help, stopping with Escape.
    NSViewController *explanation = [window makeExplanationViewController];
    NSString *texts = @"";
    NSButton *helpButton = nil;
    for (NSView *view in AllViews(explanation.view)) {
        if ([view isKindOfClass:[NSTextField class]])
            texts = [texts stringByAppendingString:((NSTextField *)view).stringValue];
        if ([view isKindOfClass:[NSButton class]])
            helpButton = (NSButton *)view;
    }
    Check([texts containsString:@"20 lines"] && ![texts containsString:@"SourceDoc"], @"the question mark says the rule");
    window.mentionsSourceDoc = YES;
    explanation = [window makeExplanationViewController];
    texts = @"";
    for (NSView *view in AllViews(explanation.view))
        if ([view isKindOfClass:[NSTextField class]])
            texts = [texts stringByAppendingString:((NSTextField *)view).stringValue];
    Check([texts containsString:@"%SourceDoc"], @"with the old heading commands it names %SourceDoc too");
    [helpButton sendAction:helpButton.action to:helpButton.target];
    Check(helps == 1, @"Open Help calls its handler");
    [model searchNow];
    [window.findField cancelOperation:nil]; // Escape in the find field
    Spin(^BOOL { return NO; }, 0.05);
    Check(model.stopped && [window.statusField.stringValue isEqualToString:@"Stopped"], @"Escape stops, and the status says so");

    // Multiple replacement: the set, its rules, Edit…, a change of the set searches again.
    window.modeControl.selectedSegment = 2;
    [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
    Check(window.findRow.hidden && !window.setRow.hidden && [window.setPopUp.titleOfSelectedItem isEqualToString:@"Refs"]
          && [window.ruleCountLabel.stringValue isEqualToString:@"Rules: 1"], @"Multiple Replace mode shows the set");
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    Check(model.numberOfItems == 3, [NSString stringWithFormat:@"the set's hunks: %lu", (unsigned long)model.numberOfItems]);
    [window.editSetButton sendAction:window.editSetButton.action to:window.editSetButton.target];
    Check(edits == 1, @"Edit… shows the set");
    TSRegexReplacementRule *more = [[TSRegexReplacementRule alloc] initWithFindString:@"\\label" replaceString:@"\\tag" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    [library saveSet:[[TSRegexMultipleReplace alloc] initWithRules:@[rule, more] textualOptions:0 regularExpressionOptions:0 replacementSyntax:TSRegexReplacementSyntaxICU] named:@"Refs" error:NULL];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    Check(model.multipleReplace.rules.count == 2 && [window.ruleCountLabel.stringValue isEqualToString:@"Rules: 2"], @"a saved change of the set is searched again");

    // The line that says what is searched wraps in a narrow window.
    [window.window setContentSize:NSMakeSize(720, 420)];
    Check(LabelFits(window.explanationLabel), @"the line that says what is searched is never cut");

    if (images) {
        [NSFileManager.defaultManager createDirectoryAtPath:images withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
        [window.window setContentSize:NSMakeSize(900, 580)];
        [window.window.contentView layoutSubtreeIfNeeded];
        Check(NSWidth(window.fileTree.scrollView.frame) < 260, [NSString stringWithFormat:@"the tree starts narrow (%.0f)", NSWidth(window.fileTree.scrollView.frame)]);
        for (NSNumber *mode in @[@0, @1, @2]) {
            window.modeControl.selectedSegment = mode.integerValue;
            [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
            Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
            [window updateFromModel];
            for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
                NSAppearance *appearance = [NSAppearance appearanceNamed:name];
                window.window.appearance = appearance;
                NSString *path = [images stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@-mode%@.png", language,
                                                                         [name isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark", mode]];
                Check(WritePNG((NSView *_Nonnull)window.window.contentView, appearance, path), [@"image " stringByAppendingString:path]);
                if (mode.integerValue == 0) {
                    NSViewController *pop = [window makeExplanationViewController];
                    pop.view.appearance = appearance;
                    Check(WritePNG(pop.view, appearance, [path stringByReplacingOccurrencesOfString:@"-mode0" withString:@"-explanation"]), @"explanation image");
                }
            }
        }
    }
    [window close];
    DelayRunsAtOnce = NO;
}

/// Every language: the strings are found, the line that says what is searched is whole.
/// Multiple Replace mode with no set yet: the empty pop-up cannot be pressed, Edit… still opens the Multiple Replace
/// window (no name), and a set made there is shown, chosen and searched.
static void TestWindowWithoutSets(void)
{
    TSAdvancedFindController *controller = MakeController();
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".no-sets"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:library];
    __block NSUInteger edits = 0;
    __block NSString *editedName = nil;
    window.editSetHandler = ^(NSString *_Nullable name) {
        edits++;
        editedName = name;
    };
    DelayRunsAtOnce = YES;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeMultipleReplace setName:nil];
    TSTeXRootSearchModel *model = window.model;
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project; }, 30);
    [window updateFromModel];
    Check(!window.setRow.hidden && window.setPopUp.numberOfItems == 0 && !window.setPopUp.enabled,
          @"with no set the pop-up is empty and cannot be pressed, also after the window is brought up to date");
    Check(window.editSetButton.enabled, @"with no set Edit… can be pressed");
    [window.editSetButton sendAction:window.editSetButton.action to:window.editSetButton.target];
    Check(edits == 1 && editedName == nil, @"with no set Edit… opens the Multiple Replace window without a set");
    TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithFindString:@"\\eqref" replaceString:@"\\cref" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    [library saveSet:[[TSRegexMultipleReplace alloc] initWithRules:@[rule] textualOptions:0 regularExpressionOptions:0 replacementSyntax:TSRegexReplacementSyntaxICU] named:@"New" error:NULL];
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; }, 30);
    [window updateFromModel];
    Check(window.setPopUp.enabled && [window.setPopUp.titleOfSelectedItem isEqualToString:@"New"] && model.multipleReplace.rules.count == 1
          && [window.ruleCountLabel.stringValue isEqualToString:@"Rules: 1"] && window.editSetButton.enabled,
          @"a set made in the Multiple Replace window is shown and chosen");
    Check(model.numberOfItems == 3, [NSString stringWithFormat:@"the new set is searched: %lu", (unsigned long)model.numberOfItems]);
    [window.editSetButton sendAction:window.editSetButton.action to:window.editSetButton.target];
    Check(edits == 2 && [editedName isEqualToString:@"New"], @"Edit… then shows the chosen set");
    [window close];
    DelayRunsAtOnce = NO;
}

static void TestLanguage(void)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets2"] isDirectory:YES];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
    DelayRunsAtOnce = YES;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
    Spin(^BOOL { return window.model.activity == TSTeXRootSearchActivityIdle && window.model.project; }, 30);
    [window updateFromModel];
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    for (NSString *text in @[window.window.title, window.explanationLabel.stringValue, window.rootLabel.stringValue, window.statusField.stringValue,
                             [window.modeControl labelForSegment:0], window.unreadableButton.title])
        Check(![text containsString:@"TeXRootSearch."] && text.length > 0, [NSString stringWithFormat:@"%@: a string is missing (%@)", language, text]);
    // The title names what is searched: the TeX sources that have the same root file, in the word the help of each language uses.
    NSDictionary<NSString *, NSString *> *titles = @{
        @"en": @"Find in TeX Sources with the Same Root File",
        @"de": @"In TeX-Quellen mit derselben Hauptdatei suchen",
        @"es": @"Buscar en fuentes TeX con el mismo archivo raíz",
        @"fr": @"Rechercher dans les sources TeX ayant le même fichier racine",
        @"it": @"Cerca nei sorgenti TeX con lo stesso file principale",
        @"ja": @"同じルートファイルを持つTeXソースの検索と置換",
        @"ko": @"같은 루트 파일을 가진 TeX 소스에서 찾기",
        @"nl": @"Zoeken in TeX-bronnen met hetzelfde hoofdbestand",
        @"pt": @"Buscar nas Fontes TeX com o Mesmo Arquivo Principal",
        @"pt-PT": @"Procurar nas fontes TeX com o mesmo ficheiro principal",
        @"ro": @"Căutare în sursele TeX cu același fișier principal",
        @"zh_CN": @"在根文件相同的TeX源文件中查找",
    };
    NSString *expectedTitle = titles[language];
    Check(expectedTitle != nil && [window.window.title isEqualToString:expectedTitle],
          [NSString stringWithFormat:@"%@: the title is %@", language, window.window.title]);
    Check(!window.window.excludedFromWindowsMenu, [language stringByAppendingString:@": the Window menu lists the window by its title"]);
    [window.window setContentSize:NSMakeSize(720, 420)];
    Check(LabelFits(window.explanationLabel), [language stringByAppendingString:@": the line that says what is searched is never cut"]);
    for (TSTeXRootEntryState state = TSTeXRootEntryStateNoDocument; state <= TSTeXRootEntryStateRoot; state++)
        for (NSNumber *applying in @[@NO, @YES]) {
            NSString *title = [TSTeXRootEntryRules titleForState:state applying:applying.boolValue];
            Check([title containsString:@"TEX root"] && [title hasSuffix:@"…"], [NSString stringWithFormat:@"%@: the item %@ keeps TEX root as written", language, title]);
        }
    [window close];
    DelayRunsAtOnce = NO;
}

static NSTimeInterval LongestPause(void (^start)(void), BOOL (^done)(void));
static NSIndexSet *ItemRows(TSTeXRootSearchWindowController *window);
static NSString *RowKey(TSTeXRootSearchWindowController *window, NSInteger row);
static void PressKey(NSTableView *table, unichar key, NSEventModifierFlags modifiers);
static void ClickRow(NSTableView *table, NSInteger row);

#pragma mark Entry rules, panel and Multiple Replace items

@interface TSFakeTeXRootTarget : NSObject <TSTeXRootSearchActions>
@property (nonatomic) NSUInteger shown, applied;
@end
@implementation TSFakeTeXRootTarget
- (IBAction)showTeXRootSearch:(id)sender { self.shown++; }
- (IBAction)applySetToTeXRootSources:(id)sender { self.applied++; }
- (BOOL)validateMenuItem:(NSMenuItem *)item { item.title = @"validated"; return YES; }
@end

static void TestEntry(void)
{
    NSURL *root = RootURL();
    NSURL *child = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@"chapters/one.tex"]];
    NSURL *found = nil;
    Check([TSTeXRootEntryRules stateForDocumentURL:nil text:@"x" allowingSourceDoc:NO jobNameToken:@"\\jobname" rootURL:&found] == TSTeXRootEntryStateUntitled && !found,
          @"an untitled document cannot be used");
    Check([TSTeXRootEntryRules stateForDocumentURL:[NSURL fileURLWithPath:@"/tmp/a.TEX"] text:@"" allowingSourceDoc:NO jobNameToken:@"\\jobname" rootURL:NULL] == TSTeXRootEntryStateNotTeX
          && [TSTeXRootEntryRules stateForDocumentURL:[NSURL fileURLWithPath:@"/tmp/a.bib"] text:@"" allowingSourceDoc:NO jobNameToken:@"\\jobname" rootURL:NULL] == TSTeXRootEntryStateNotTeX,
          @"only the lowercase tex extension");
    Check([TSTeXRootEntryRules stateForDocumentURL:child text:@"% !TEX root = ../thesis.tex\n" allowingSourceDoc:NO jobNameToken:@"\\jobname" rootURL:&found] == TSTeXRootEntryStateChild
          && [found.path isEqualToString:root.path], @"a child names its root");
    Check([TSTeXRootEntryRules stateForDocumentURL:child text:@"% !TeX root = ../thesis.tex\n" allowingSourceDoc:NO jobNameToken:@"\\jobname" rootURL:&found] == TSTeXRootEntryStateRoot
          && [found isEqual:child], @"% !TeX root is not a root line: the file is its own root");
    Check([[TSTeXRootEntryRules titleForState:TSTeXRootEntryStateChild applying:NO] isEqualToString:@"Find in TeX Sources with the Same TEX root…"]
          && [[TSTeXRootEntryRules titleForState:TSTeXRootEntryStateRoot applying:YES] isEqualToString:@"Apply to TeX Sources with This File as TEX root…"],
          @"the titles of the items");
    Check([TSTeXRootProjectCollector problemWithRootURL:[NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@"missing.tex"]]] == TSTeXRootProblemMissing
          && [[TSTeXRootEntryRules messageForProblem:TSTeXRootProblemMissing] containsString:@"TEX root"], @"a missing root is warned of");

    // An open document: search only when its file cannot be written (read only, locked), read from the disk each time
    // (not from the values its URL cached), so that unlocking it and collecting again lets it be replaced in.
    NSString *lockedPath = [Folder stringByAppendingPathComponent:@"locked.tex"];
    [@"x\n" writeToFile:lockedPath atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    NSURL *locked = [NSURL fileURLWithPath:lockedPath];
    NSNumber *cached = nil;
    [locked getResourceValue:&cached forKey:NSURLIsWritableKey error:NULL];
    [locked getResourceValue:&cached forKey:NSURLIsUserImmutableKey error:NULL];
    NSFileManager *manager = NSFileManager.defaultManager;
    Check([TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNone
          && [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:NO] == TSTeXRootSearchOnlyReasonNotEditable
          && [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:2 editable:YES] == TSTeXRootSearchOnlyReasonOpenTwice,
          @"an open document whose file can be written: replaced in when it can be edited");
    [manager setAttributes:@{NSFilePosixPermissions: @0444} ofItemAtPath:lockedPath error:NULL];
    Check([TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable
          && [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:NO] == TSTeXRootSearchOnlyReasonNotWritable,
          @"an open document whose file was made read only: search only, as a file that cannot be written (not the URL's cached value)");
    [manager setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:lockedPath error:NULL];
    [manager setAttributes:@{NSFileImmutable: @YES} ofItemAtPath:lockedPath error:NULL];
    Check([TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable,
          @"an open document whose file is locked: search only");
    [manager setAttributes:@{NSFileImmutable: @NO} ofItemAtPath:lockedPath error:NULL];
    Check([TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNone,
          @"unlocked: it can be replaced in again");
    // Opened through a symbolic link: the file it leads to decides.
    NSString *linkPath = [Folder stringByAppendingPathComponent:@"link.tex"];
    [manager createSymbolicLinkAtPath:linkPath withDestinationPath:lockedPath error:NULL];
    NSURL *link = [NSURL fileURLWithPath:linkPath];
    [manager setAttributes:@{NSFilePosixPermissions: @0444} ofItemAtPath:lockedPath error:NULL];
    BOOL linkReadOnly = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:link numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable;
    [manager setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:lockedPath error:NULL];
    [manager setAttributes:@{NSFileImmutable: @YES} ofItemAtPath:lockedPath error:NULL];
    BOOL linkLocked = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:link numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable;
    [manager setAttributes:@{NSFileImmutable: @NO} ofItemAtPath:lockedPath error:NULL];
    BOOL linkFree = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:link numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNone;
    [manager removeItemAtPath:linkPath error:NULL];
    Check(linkReadOnly && linkLocked && linkFree, @"a document opened through a symbolic link: the file it leads to is read only or locked, or not");

    // A folder on the way that cannot be entered: it cannot be told, so it is not written.
    NSString *closedFolder = [Folder stringByAppendingPathComponent:@"closed"];
    [manager createDirectoryAtPath:closedFolder withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *inside = [closedFolder stringByAppendingPathComponent:@"inside.tex"];
    [@"x\n" writeToFile:inside atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    [manager setAttributes:@{NSFilePosixPermissions: @0000} ofItemAtPath:closedFolder error:NULL];
    BOOL closedNotWritable = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:[NSURL fileURLWithPath:inside] numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable;
    // The same folder named on the way to a file outside it ("closed/../locked.tex"): that way is closed too.
    NSURL *detour = [NSURL fileURLWithPath:[closedFolder stringByAppendingPathComponent:@"../locked.tex"]];
    closedNotWritable = closedNotWritable && [detour.path containsString:@"/../"]
        && [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:detour numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNotWritable;
    [manager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:closedFolder error:NULL];
    [manager removeItemAtPath:closedFolder error:NULL];
    Check(closedNotWritable, @"a file in a folder that cannot be entered: search only (not taken for a file removed)");

    [manager removeItemAtPath:lockedPath error:NULL];
    Check([TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:locked numberOfDocuments:1 editable:YES] == TSTeXRootSearchOnlyReasonNone,
          @"no file there (removed since it was opened): not told as a file that cannot be written");

    // The menus decide from the text alone; choosing an item reads and checks on a background queue (Codex 3b F2).
    NSURL *nowhere = [NSURL fileURLWithPath:@"/nonexistent/folder/child.tex"];
    Check([TSTeXRootEntryRules menuStateForDocumentURL:nowhere text:@"% !TEX root = main.tex\n" allowingSourceDoc:NO] == TSTeXRootEntryStateChild
          && [TSTeXRootEntryRules menuStateForDocumentURL:nowhere text:@"x" allowingSourceDoc:NO] == TSTeXRootEntryStateRoot
          && [TSTeXRootEntryRules menuStateForDocumentURL:nil text:@"x" allowingSourceDoc:NO] == TSTeXRootEntryStateUntitled, @"the menus' state from the text alone");
    __block TSTeXRootEntryState resolved = TSTeXRootEntryStateNoDocument;
    __block NSURL *resolvedRoot = nil;
    __block TSTeXRootProblem resolvedProblem = TSTeXRootProblemNone;
    __block BOOL loadedOnMain = NO;
    NSTimeInterval choosing = LongestPause(^{
        [TSTeXRootEntryRules resolveRootForDocumentURL:child textLoader:^NSString *{
            loadedOnMain = NSThread.isMainThread;
            usleep(150000); // a slow disk
            return @"% !TEX root = ../missing.tex\n";
        } allowingSourceDoc:NO jobNameToken:@"\\jobname" completion:^(TSTeXRootEntryState state, NSURL *root, TSTeXRootProblem problem) {
            resolved = state;
            resolvedRoot = root;
            resolvedProblem = problem;
        }];
    }, ^BOOL { return resolvedRoot != nil; });
    Check(!loadedOnMain && choosing < 0.05 && resolved == TSTeXRootEntryStateChild && resolvedProblem == TSTeXRootProblemMissing
          && [resolvedRoot.lastPathComponent isEqualToString:@"missing.tex"],
          [NSString stringWithFormat:@"choosing an item reads on a background queue (%.0f ms on the main thread), and finds the root missing", choosing * 1000]);
    __block TSTeXRootEntryState menuState = TSTeXRootEntryStateNoDocument;
    __block BOOL menuDone = NO;
    NSTimeInterval validating = LongestPause(^{
        [TSTeXRootEntryRules menuStateForDocumentURL:child textLoader:^NSString *{ usleep(150000); return @"no root line\n"; } allowingSourceDoc:NO
                                          completion:^(TSTeXRootEntryState state) { menuState = state; menuDone = YES; }];
    }, ^BOOL { return menuDone; });
    Check(validating < 0.05 && menuState == TSTeXRootEntryStateRoot, [NSString stringWithFormat:@"the external editor's file is read for the menus in the background (%.0f ms)", validating * 1000]);

    // The panel's Find All menu and the Multiple Replace window's Replace All menu go to the opener.
    TSFakeTeXRootTarget *target = [TSFakeTeXRootTarget new];
    TSAdvancedFindController.texRootSearchTarget = target;
    TSAdvancedFindPanelController *panel = [[TSAdvancedFindPanelController alloc] initWithFindController:MakeController()];
    NSComboButton *findAll = nil;
    for (NSControl *control in panel.buttons)
        if ([control isKindOfClass:[NSComboButton class]] && control.action == NSSelectorFromString(@"advancedFindAll:"))
            findAll = (NSComboButton *)control;
    NSMenuItem *panelItem = nil;
    for (NSMenuItem *item in findAll.menu.itemArray)
        if (item.action == @selector(showTeXRootSearch:))
            panelItem = item;
    [findAll.menu.delegate menuNeedsUpdate:findAll.menu];
    Check(panelItem && panelItem.target == target && [findAll.menu itemAtIndex:[findAll.menu indexOfItem:panelItem] - 1].separatorItem,
          @"the panel's Find All menu ends with the item, after a separator");
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets3"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSMultipleReplaceWindowController *multiple = [[TSMultipleReplaceWindowController alloc] initWithFindController:MakeController() library:library];
    NSComboButton *replaceAll = nil;
    for (NSView *view in AllViews((NSView *_Nonnull)multiple.window.contentView))
        if ([view isKindOfClass:[NSComboButton class]] && ((NSComboButton *)view).action == NSSelectorFromString(@"replaceAll:"))
            replaceAll = (NSComboButton *)view;
    NSMenuItem *applyItem = replaceAll.menu.itemArray.firstObject;
    [replaceAll.menu.delegate menuNeedsUpdate:replaceAll.menu];
    Check(replaceAll && applyItem.action == @selector(applySetToTeXRootSources:) && applyItem.target == target, @"Replace All of the Multiple Replace window has the item under ▾");
    NSEvent *enter = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                                    characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
    Check(!replaceAll.enabled || [replaceAll performKeyEquivalent:enter], @"Return still presses Replace All");
    TSAdvancedFindController.texRootSearchTarget = nil;
}

#pragma mark The main thread

/// The longest time the main thread did not run its timer while `work` was under way.
static NSTimeInterval LongestPause(void (^start)(void), BOOL (^done)(void))
{
    __block CFAbsoluteTime last = CFAbsoluteTimeGetCurrent();
    __block NSTimeInterval longest = 0;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.005 repeats:YES block:^(NSTimer *t) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        longest = MAX(longest, now - last);
        last = now;
    }];
    last = CFAbsoluteTimeGetCurrent(); // what start() does on the main thread counts too
    start();
    Spin(done, 120);
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent();
    longest = MAX(longest, end - last);
    [timer invalidate];
    return longest;
}

static void TestMainThread(void)
{
    // The collector is prepared (the open documents' files identified) on the background queue (Codex 3b F4).
    {
        PrepareDelay = 150000;
        PreparedOnMain = NO;
        __block TSTeXRootSearchModel *slow = nil;
        NSTimeInterval preparing = LongestPause(^{
            slow = [[TSTeXRootSearchModel alloc] initWithRootURL:RootURL() environment:Environment()];
            [slow setMode:TSTeXRootSearchModeFind findString:@"eq:main" replaceString:@"" options:0 syntax:TSRegexReplacementSyntaxICU multipleReplace:nil];
            [slow collect];
        }, ^BOOL { return slow.activity == TSTeXRootSearchActivityIdle && slow.project != nil; });
        printf("main thread: a slow file system while preparing to collect: longest pause %.0f ms\n", preparing * 1000);
        Check(!PreparedOnMain && preparing < 0.1, [NSString stringWithFormat:@"preparing to collect waits for the file system off the main thread (%.0f ms)", preparing * 1000]);
        PrepareDelay = 0;
    }

    // 25 files of 5,000 matches each (the limit per file), 10 MB in all: searching, listing, turning an item off.
    NSMutableString *body = [NSMutableString string];
    for (NSUInteger k = 0; k < 5000; k++)
        [body appendString:@"Some text with eq:main and more filler text here to make the line long enough, as lines in a thesis are.\n"];
    NSUInteger parts = getenv("TEXROOT_PARTS") ? (NSUInteger)atoi(getenv("TEXROOT_PARTS")) : 25;
    for (NSUInteger f = 0; f < parts; f++)
        Write([NSString stringWithFormat:@"big/part%02lu.tex", (unsigned long)f], [@"% !TEX root = ../thesis.tex\n" stringByAppendingString:body]);
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    controller.settings.replaceString = @"eq:central";
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets4"] isDirectory:YES];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
    window.replaceAllHandler = ^(TSTeXRootSearchWindowController *c) {};
    DelayRunsAtOnce = YES;
    __block TSTeXRootSearchModel *model = nil;
    NSTimeInterval opening = LongestPause(^{
        [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeReplace setName:nil];
        model = window.model;
    }, ^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project && model.resultGeneration == model.generation && model.numberOfItems > 0; });
    printf("main thread: opening and listing %lu items: longest pause %.0f ms\n", (unsigned long)model.numberOfItems, opening * 1000);
    if (getenv("TEXROOT_PROFILE")) {
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        NSUInteger n = model.numberOfIncludedItems;
        CFAbsoluteTime t1 = CFAbsoluteTimeGetCurrent();
        NSArray *r = model.results;
        CFAbsoluteTime t2 = CFAbsoluteTimeGetCurrent();
        [window.resultsList reload];
        CFAbsoluteTime t3 = CFAbsoluteTimeGetCurrent();
        [window.fileTree reload];
        CFAbsoluteTime t4 = CFAbsoluteTimeGetCurrent();
        [window updateFromModel];
        CFAbsoluteTime t5 = CFAbsoluteTimeGetCurrent();
        printf("profile: included %lu %.0f ms, results %lu %.0f ms, list reload %.0f ms, tree %.0f ms, update %.0f ms\n", (unsigned long)n, (t1-t0)*1000, (unsigned long)r.count, (t2-t1)*1000, (t3-t2)*1000, (t4-t3)*1000, (t5-t4)*1000);
    }
    Check(model.numberOfItems == MIN(parts * 5000 + 6, model.maximumItems), [NSString stringWithFormat:@"the big files have their matches (%lu)", (unsigned long)model.numberOfItems]);
    Check(opening < 0.1, [NSString stringWithFormat:@"opening keeps the main thread free (%.0f ms)", opening * 1000]);
    NSTimeInterval changing = LongestPause(^{ controller.settings.replaceString = @"eq:other"; },
                                           ^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; });
    printf("main thread: searching again: longest pause %.0f ms\n", changing * 1000);
    Check(changing < 0.1, [NSString stringWithFormat:@"searching again keeps the main thread free (%.0f ms)", changing * 1000]);
    TSTeXRootSearchFileResult *part = nil;
    for (TSTeXRootSearchFileResult *file in model.results)
        if (file.items.count >= 5000)
            part = file;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    [model setItems:@[part.items[5]] inFile:part included:NO];
    [window updateFromModel];
    NSTimeInterval toggling = CFAbsoluteTimeGetCurrent() - start;
    printf("main thread: one item off in a list of %lu: %.0f ms\n", (unsigned long)model.numberOfItems, toggling * 1000);
    Check(toggling < 0.1, [NSString stringWithFormat:@"turning an item off keeps the main thread free (%.0f ms)", toggling * 1000]);
    // Most of the rows chosen, then the files searched again (a file opens or closes): the rows are chosen again in
    // the new list without stopping the main thread (Codex audits of the list chosen again, 1st F1 and 2nd F1).
    {
        NSTableView *table = window.resultsList.tableView;
        NSIndexSet *items = ItemRows(window);
        NSMutableIndexSet *half = [NSMutableIndexSet indexSet];
        NSMutableIndexSet *allButFirst = [items mutableCopy];
        [allButFirst removeIndex:items.firstIndex];
        __block BOOL odd = NO;
        [items enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
            if ((odd = !odd))
                [half addIndex:row];
        }];
        // The same texts: the same items, chosen at once.
        for (NSIndexSet *chosen in @[[NSIndexSet indexSet], half, allButFirst]) {
            [window updateFromModel];
            [table selectRowIndexes:chosen byExtendingSelection:NO];
            id before = [window.resultsList objectAtRow:1];
            NSTimeInterval again = LongestPause(^{ [model documentsDidChange]; }, ^BOOL {
                return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != before;
            });
            printf("main thread: %lu rows chosen, listed again: longest pause %.0f ms\n", (unsigned long)chosen.count, again * 1000);
            Check([table.selectedRowIndexes isEqualToIndexSet:chosen], [NSString stringWithFormat:@"the %lu rows chosen are chosen again (%lu)", (unsigned long)chosen.count, (unsigned long)table.selectedRowIndexes.count]);
            Check(again < 0.1, [NSString stringWithFormat:@"choosing %lu rows again keeps the main thread free (%.0f ms)", (unsigned long)chosen.count, again * 1000]);
        }
        // Every text changed after its matches: the items are looked for on a background queue, and chosen then.
        void (^changeTexts)(NSString *) = ^(NSString *end) {
            for (NSUInteger f = 0; f < parts; f++)
                OpenTexts[[NSString stringWithFormat:@"big/part%02lu.tex", (unsigned long)f]] = [NSString stringWithFormat:@"%% !TEX root = ../thesis.tex\n%@%% %@\n", body, end];
        };
        [table selectRowIndexes:allButFirst byExtendingSelection:NO];
        NSString *lastKey = RowKey(window, table.selectedRow);
        id before = [window.resultsList objectAtRow:1];
        changeTexts(@"one");
        NSTimeInterval changed = LongestPause(^{ [model documentsDidChange]; }, ^BOOL {
            return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != before
                   && table.selectedRowIndexes.count >= allButFirst.count;
        });
        printf("main thread: %lu rows chosen, texts changed: longest pause %.0f ms\n", (unsigned long)allButFirst.count, changed * 1000);
        Check([table.selectedRowIndexes isEqualToIndexSet:allButFirst] && [RowKey(window, table.selectedRow) isEqualToString:lastKey],
              [NSString stringWithFormat:@"the %lu items chosen are found again in the texts changed (%lu)", (unsigned long)allButFirst.count, (unsigned long)table.selectedRowIndexes.count]);
        Check(changed < 0.1, [NSString stringWithFormat:@"finding them again keeps the main thread free (%.0f ms)", changed * 1000]);

        // Other rows chosen while they are looked for: they stay as chosen.
        TSTeXRootSearchResultsList.testHoldChoosingAgain = YES;
        before = [window.resultsList objectAtRow:1];
        changeTexts(@"two");
        [model documentsDidChange];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != before; }, 30);
        Check(table.selectedRowIndexes.count < 100, [NSString stringWithFormat:@"so many items are looked for on a background queue, not at once (only those of the texts not changed) (%lu chosen at once)", (unsigned long)table.selectedRowIndexes.count]);
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:items.firstIndex] byExtendingSelection:NO];
        TSTeXRootSearchResultsList.testHoldChoosingAgain = NO;
        Spin(^BOOL { return NO; }, 0.5);
        Check([table.selectedRowIndexes isEqualToIndexSet:[NSIndexSet indexSetWithIndex:items.firstIndex]],
              [NSString stringWithFormat:@"a row chosen while the items are looked for stays the only one chosen (%lu)", (unsigned long)table.selectedRowIndexes.count]);

        // While they are looked for (Codex 3rd audit of the list chosen again, F1 and F2): ↓ then ↑ back to the same
        // row is a choice of its own; the appearance changing, or the files listed again with rows moved, looks for
        // them again in the new list.
        NSString *(^listAgainChoosing)(NSString *, NSIndexSet *, void (^)(void)) = ^NSString *(NSString *end, NSIndexSet *chosen, void (^meanwhile)(void)) {
            [table selectRowIndexes:chosen byExtendingSelection:NO];
            NSString *key = RowKey(window, table.selectedRow);
            id first = [window.resultsList objectAtRow:1];
            // Held until `meanwhile` is done: what it does always comes before the rows are found.
            TSTeXRootSearchResultsList.testHoldChoosingAgain = YES;
            changeTexts(end);
            [model documentsDidChange];
            Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != first; }, 30);
            meanwhile();
            TSTeXRootSearchResultsList.testHoldChoosingAgain = NO;
            Spin(^BOOL { return table.selectedRowIndexes.count >= chosen.count - 1; }, 3);
            Spin(^BOOL { return NO; }, 0.5);
            return key;
        };
        NSString *(^listAgain)(NSString *, void (^)(void)) = ^NSString *(NSString *end, void (^meanwhile)(void)) {
            return listAgainChoosing(end, allButFirst, meanwhile);
        };
        __block NSIndexSet *atOnce = nil;
        __block NSInteger keyed = -1;
        listAgain(@"three", ^{
            atOnce = [table.selectedRowIndexes copy];
            PressKey(table, NSDownArrowFunctionKey, 0);
            PressKey(table, NSUpArrowFunctionKey, 0);
            keyed = table.selectedRow;
        });
        Check(table.selectedRowIndexes.count == 1 && table.selectedRow == keyed,
              [NSString stringWithFormat:@"↓ then ↑ while the items are looked for: only the row reached is chosen (%lu)", (unsigned long)table.selectedRowIndexes.count]);
        NSString *lastKey3 = listAgain(@"four", ^{ [TSAdvancedFindFieldStyle styleDidChange]; });
        Check([table.selectedRowIndexes isEqualToIndexSet:allButFirst] && [RowKey(window, table.selectedRow) isEqualToString:lastKey3],
              [NSString stringWithFormat:@"the appearance changing while they are looked for: they are still found (%lu)", (unsigned long)table.selectedRowIndexes.count]);

        // Codex 4th audit of the list chosen again: with a single row chosen at once, ↓ ↑ back to it (the same rows
        // chosen as before), a press on it (nothing chosen changes) and a drag still held (the selection is changing,
        // not changed yet) are choices of their own. A press on a heading is not.
        Check(atOnce.count >= 2, [NSString stringWithFormat:@"rows of the texts not changed are chosen at once (%lu)", (unsigned long)atOnce.count]);
        NSMutableIndexSet *oneAtOnce = [allButFirst mutableCopy];
        [oneAtOnce removeIndexes:atOnce];
        [oneAtOnce addIndex:atOnce.firstIndex];
        __block NSIndexSet *provisional = nil;
        listAgainChoosing(@"six", oneAtOnce, ^{
            provisional = [table.selectedRowIndexes copy];
            PressKey(table, NSDownArrowFunctionKey, 0);
            PressKey(table, NSUpArrowFunctionKey, 0);
            keyed = table.selectedRow;
        });
        Check(provisional.count == 1 && [table.selectedRowIndexes isEqualToIndexSet:provisional] && table.selectedRow == keyed,
              [NSString stringWithFormat:@"↓ then ↑ back to the single row chosen at once: only that row stays chosen (%lu at once, %lu)",
               (unsigned long)provisional.count, (unsigned long)table.selectedRowIndexes.count]);
        listAgainChoosing(@"seven", oneAtOnce, ^{
            provisional = [table.selectedRowIndexes copy];
            keyed = table.selectedRow;
            ClickRow(table, keyed);
        });
        Check(provisional.count == 1 && [table.selectedRowIndexes isEqualToIndexSet:provisional] && table.selectedRow == keyed,
              [NSString stringWithFormat:@"a press on the single row chosen at once: only that row stays chosen (%lu at once, %lu)",
               (unsigned long)provisional.count, (unsigned long)table.selectedRowIndexes.count]);
        listAgain(@"eight", ^{
            provisional = [table.selectedRowIndexes copy];
            [[NSNotificationCenter defaultCenter] postNotificationName:NSTableViewSelectionIsChangingNotification object:table];
        });
        Check([table.selectedRowIndexes isEqualToIndexSet:provisional],
              [NSString stringWithFormat:@"rows being chosen by a drag while the items are looked for: they are not chosen over it (%lu, %lu before)",
               (unsigned long)table.selectedRowIndexes.count, (unsigned long)provisional.count]);
        NSString *lastKey9 = listAgain(@"nine", ^{ [window.resultsList rowPressed:0]; });
        Check([table.selectedRowIndexes isEqualToIndexSet:allButFirst] && [RowKey(window, table.selectedRow) isEqualToString:lastKey9],
              [NSString stringWithFormat:@"a press on a heading while they are looked for: they are still found (%lu)", (unsigned long)table.selectedRowIndexes.count]);
        // Codex 5th audit of the list chosen again: with none chosen at once, a click below the rows chooses none, which
        // changes nothing chosen.
        NSMutableIndexSet *noneAtOnce = [allButFirst mutableCopy];
        [noneAtOnce removeIndexes:atOnce];
        __block NSUInteger chosenMeanwhile = NSNotFound;
        __block NSInteger pressedRow = 0;
        listAgainChoosing(@"ten", noneAtOnce, ^{
            chosenMeanwhile = table.selectedRowIndexes.count;
            NSRect below = NSMakeRect(0, NSMaxY([table rectOfRow:table.numberOfRows - 1]) + 2, 40, 4);
            pressedRow = [table rowAtPoint:NSMakePoint(NSMidX(below), NSMidY(below))];
            ClickRow(table, -1);
        });
        Check(chosenMeanwhile == 0 && pressedRow == -1 && table.selectedRowIndexes.count == 0,
              [NSString stringWithFormat:@"a click below the rows while none is chosen at once: none is chosen after (%lu at once, row %ld, %lu)",
               (unsigned long)chosenMeanwhile, (long)pressedRow, (unsigned long)table.selectedRowIndexes.count]);

        // Only rows of the texts changed chosen: none is chosen at once, so the list made anew while they are looked for
        // chooses nothing new either, and only its own number tells that the rows found before are not for it. The rows
        // for the list before are found first.
        __block NSUInteger inserted = NSNotFound;
        chosenMeanwhile = NSNotFound;
        NSString *lastKey4 = listAgainChoosing(@"five", noneAtOnce, ^{
            chosenMeanwhile = table.selectedRowIndexes.count;
            id first = [window.resultsList objectAtRow:1];
            OpenTexts[@"big/part00.tex"] = [NSString stringWithFormat:@"%% !TEX root = ../thesis.tex\neq:main first\n%@%% five\n", body];
            [model documentsDidChange];
            Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != first; }, 30);
            inserted = (NSUInteger)[window.resultsList rowOfObject:ResultNamed(model, @"big/part00.tex")] + 1;
        });
        // The lines of part00 are all alike: after the new line, each item is the same as the one of the line before
        // it then; only the first, now the new item's line, is gone.
        Check(chosenMeanwhile == 0 && table.selectedRowIndexes.count == noneAtOnce.count - 1 && ![table.selectedRowIndexes containsIndex:inserted]
              && [RowKey(window, table.selectedRow) isEqualToString:lastKey4],
              [NSString stringWithFormat:@"listed again with rows moved while they are looked for: the same items are chosen, not the rows before (%lu at once, %lu, the new item %@)",
               (unsigned long)chosenMeanwhile, (unsigned long)table.selectedRowIndexes.count, [table.selectedRowIndexes containsIndex:inserted] ? @"chosen" : @"not chosen"]);
        (void)atOnce;

        // The replacement changed: no item is the same; the main thread is not stopped looking for them.
        [table selectRowIndexes:allButFirst byExtendingSelection:NO];
        before = [window.resultsList objectAtRow:1];
        NSTimeInterval replaced = LongestPause(^{ controller.settings.replaceString = @"eq:changed"; }, ^BOOL {
            return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation && [window.resultsList objectAtRow:1] != before;
        });
        Spin(^BOOL { return NO; }, 0.5);
        printf("main thread: %lu rows chosen, the replacement changed: longest pause %.0f ms\n", (unsigned long)allButFirst.count, replaced * 1000);
        Check(table.selectedRowIndexes.count == 0, [NSString stringWithFormat:@"with another replacement no item is chosen again (%lu)", (unsigned long)table.selectedRowIndexes.count]);
        Check(replaced < 0.1, [NSString stringWithFormat:@"looking for them keeps the main thread free (%.0f ms)", replaced * 1000]);
        [table deselectAll:nil];
        [OpenTexts removeAllObjects];
    }
    // An open 10 MB document with 100,000 matches (spec §2.9): listed up to the limit per file without stopping.
    NSMutableString *bigOpen = [NSMutableString stringWithString:@"% !TEX root = ../thesis.tex\n"];
    while (bigOpen.length < 10000000)
        [bigOpen appendString:@"eq:main eq:main eq:main eq:main eq:main eq:main eq:main eq:main eq:main eq:main and some more text\n"];
    OpenTexts[@"chapters/three.tex"] = bigOpen;
    NSTimeInterval openDocument = LongestPause(^{ [model documentsDidChange]; },
                                               ^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation; });
    printf("main thread: an open 10 MB document with 100,000 matches: longest pause %.0f ms\n", openDocument * 1000);
    Check(openDocument < 0.1, [NSString stringWithFormat:@"an open 10 MB document keeps the main thread free (%.0f ms)", openDocument * 1000]);
    [OpenTexts removeAllObjects];
    start = CFAbsoluteTimeGetCurrent();
    [window.fileTree toggleRow:[window.fileTree.outlineView numberOfRows] - 1];
    [window updateFromModel];
    NSTimeInterval fileOff = CFAbsoluteTimeGetCurrent() - start;
    printf("main thread: one file off: %.0f ms\n", fileOff * 1000);
    Check(fileOff < 0.1, [NSString stringWithFormat:@"turning a file off keeps the main thread free (%.0f ms)", fileOff * 1000]);
    [window close];

    // The whole change of one item 20,000 lines long (Codex 3b F5): built without stopping the main thread.
    {
        NSMutableString *longText = [NSMutableString stringWithString:@"BEGIN\n"];
        for (NSUInteger k = 0; k < 20000; k++)
            [longText appendFormat:@"line %lu of a long environment\n", (unsigned long)k];
        [longText appendString:@"END"];
        OpenTexts[@"chapters/three.tex"] = [NSString stringWithFormat:@"%% !TEX root = ../thesis.tex\n%@\n", longText];
        TSTeXRootSearchWindowController *longWindow = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
        controller.settings.options = TSRegexFindRegularExpression;
        controller.settings.findString = @"(?s)BEGIN.*?END";
        controller.settings.replaceString = @"$0!";
        [longWindow openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeReplace setName:nil];
        TSTeXRootSearchModel *longModel = longWindow.model;
        Spin(^BOOL { return longModel.activity == TSTeXRootSearchActivityIdle && longModel.project && longModel.resultGeneration == longModel.generation && longModel.numberOfItems > 0; }, 60);
        [longWindow updateFromModel];
        TSTeXRootSearchFileResult *longFile = longModel.results.firstObject;
        NSInteger longRow = [longWindow.resultsList rowOfObject:longFile.items.firstObject];
        __block NSViewController *whole = nil;
        __block BOOL made = NO;
        NSTimeInterval showing = LongestPause(^{
            [longWindow.resultsList makeWholeChangeViewControllerForRow:longRow completion:^(NSViewController *controller) {
                // Shown as the popover shows it: in a window, laid out and drawn (offscreen).
                NSWindow *shown = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, controller.preferredContentSize.width, controller.preferredContentSize.height)
                                                              styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
                shown.contentView = controller.view;
                [controller.view layoutSubtreeIfNeeded];
                [shown displayIfNeeded];
                whole = controller;
                made = YES;
            }];
        }, ^BOOL { return made; });
        NSString *afterText = nil;
        for (NSView *view in AllViews(whole.view))
            if ([view isKindOfClass:[NSTextView class]] && [view.accessibilityLabel isEqualToString:@"After"])
                afterText = ((NSTextView *)view).string;
        printf("main thread: the whole change of 20,000 lines: longest pause %.0f ms\n", showing * 1000);
        Check(showing < 0.1 && [afterText hasSuffix:@"END!"] && afterText.length > 500000,
              [NSString stringWithFormat:@"the whole change of 20,000 lines keeps the main thread free (%.0f ms) and has every line", showing * 1000]);
        [longWindow close];
        [OpenTexts removeAllObjects];
        controller.settings.options = 0;
        controller.settings.findString = @"eq:main";
        controller.settings.replaceString = @"eq:central";
    }

    // 1,000 files in folders 20 deep (spec §2.9): collected and searched without stopping the main thread.
    NSString *deep = @"deep";
    for (NSUInteger level = 0; level < 20; level++)
        deep = [deep stringByAppendingPathComponent:[NSString stringWithFormat:@"level%02lu", (unsigned long)level]];
    for (NSUInteger f = 0; f < 1000; f++) {
        NSString *folder = deep;
        for (NSUInteger cut = 0; cut < f % 20; cut++)
            folder = folder.stringByDeletingLastPathComponent;
        NSUInteger depth = folder.pathComponents.count;
        NSMutableString *up = [NSMutableString string];
        for (NSUInteger k = 0; k < depth; k++)
            [up appendString:@"../"];
        Write([folder stringByAppendingPathComponent:[NSString stringWithFormat:@"f%04lu.tex", (unsigned long)f]],
              [NSString stringWithFormat:@"%% !TEX root = %@thesis.tex\neq:main here\n", up]);
    }
    TSTeXRootSearchWindowController *deepWindow = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
    __block TSTeXRootSearchModel *deepModel = nil;
    NSTimeInterval collecting = LongestPause(^{
        [deepWindow openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
        deepModel = deepWindow.model;
    }, ^BOOL { return deepModel.activity == TSTeXRootSearchActivityIdle && deepModel.project && deepModel.resultGeneration == deepModel.generation; });
    printf("main thread: collecting %lu files 20 folders deep: longest pause %.0f ms\n", (unsigned long)deepModel.project.files.count, collecting * 1000);
    Check(deepModel.project.files.count > 1000 && collecting < 0.1, [NSString stringWithFormat:@"1,000 files 20 deep keep the main thread free (%.0f ms)", collecting * 1000]);
    [deepWindow close];
    DelayRunsAtOnce = NO;
}

#pragma mark The key kept on the list while a file opens

static NSDate *KeeperNow;
static BOOL KeeperListShown;
static NSWindow *KeeperKey;
static NSUInteger KeeperGives;
/// The windows on screen, the frontmost first.
static NSMutableArray<NSWindow *> *KeeperOrder;

static NSWindow *KeeperWindow(void)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    return window;
}

/// The keeper made last: ended when the next is made, so that it does not answer what the next one is tested with.
static __weak TSTeXRootSearchKeyKeeper *KeeperLast;

static TSTeXRootSearchKeyKeeper *Keeper(NSWindow *list)
{
    [KeeperLast stopKeeping];
    TSTeXRootSearchKeyKeeper *keeper = [[TSTeXRootSearchKeyKeeper alloc] initWithListWindow:list];
    KeeperLast = keeper;
    keeper.clock = ^NSDate *{ return KeeperNow; };
    keeper.listWindowIsShown = ^BOOL(NSWindow *window) { return KeeperListShown; };
    keeper.currentKeyWindow = ^NSWindow *_Nullable { return KeeperKey; };
    keeper.giveKeyBack = ^(NSWindow *window) {
        KeeperGives++;
        KeeperKey = window;
    };
    keeper.windowsFrontToBack = ^NSArray<NSWindow *> * { return [KeeperOrder copy]; };
    keeper.orderBehindList = ^(NSWindow *window, NSWindow *listWindow) {
        [KeeperOrder removeObject:window];
        NSUInteger index = [KeeperOrder indexOfObject:listWindow];
        if (index != NSNotFound)
            [KeeperOrder insertObject:window atIndex:index + 1];
    };
    KeeperOrder = [NSMutableArray arrayWithObject:list];
    KeeperNow = [NSDate dateWithTimeIntervalSinceReferenceDate:1000];
    KeeperListShown = YES;
    KeeperKey = list;
    KeeperGives = 0;
    return keeper;
}

/// The window takes the key (as AppKit tells it), and the main queue runs.
static void KeeperTakeKey(NSWindow *window)
{
    KeeperKey = window;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:window];
    Spin(^BOOL { return NO; }, 0.05);
}

static BOOL KeeperOrderIs(NSArray<NSWindow *> *order)
{
    return [KeeperOrder isEqualToArray:order];
}

/// The windows of a file opened with a click or Return go just behind the list, which stays in front to be used;
/// the order of the others does not change.
static void TestKeyKeeperOrder(NSWindow *list, NSWindow *source, NSWindow *other, NSWindow *preview)
{
    BOOL (^opened)(NSWindow *) = ^BOOL(NSWindow *window) { return window == source || window == preview; };

    // The file opens with its source key and its Preview, both in front of the list.
    TSTeXRootSearchKeyKeeper *keeper = Keeper(list);
    NSUInteger choice = [keeper beginChoiceInFront:NO];
    KeeperOrder = [NSMutableArray arrayWithArray:@[source, preview, list, other]];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    Check(KeeperOrderIs(@[list, source, preview, other]), @"the opened file's windows go just behind the list, in their order");
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == list && KeeperOrderIs(@[list, source, preview, other]), @"the list keeps the key and stays in front");
    // TeXShop brings the source forward again later, with the key: back behind the list.
    KeeperNow = [KeeperNow dateByAddingTimeInterval:0.5];
    [KeeperOrder removeObject:source];
    [KeeperOrder insertObject:source atIndex:0];
    KeeperTakeKey(source);
    Check(KeeperKey == list && KeeperOrderIs(@[list, source, preview, other]), @"a window of the file brought forward again goes behind the list");
    // The Preview brought forward without the key: behind the list too, within a tenth of a second or so.
    [KeeperOrder removeObject:preview];
    [KeeperOrder insertObject:preview atIndex:0];
    Spin(^BOOL { return KeeperOrderIs(@[list, preview, source, other]); }, 1);
    Check(KeeperOrderIs(@[list, preview, source, other]), @"a window of the file brought forward without the key goes behind the list");
    // After the interval, the file's windows stay where they are put.
    KeeperNow = [KeeperNow dateByAddingTimeInterval:2.0];
    [KeeperOrder removeObject:source];
    [KeeperOrder insertObject:source atIndex:0];
    [keeper keepWindowsBehindList];
    Spin(^BOOL { return NO; }, 0.3);
    Check(KeeperOrderIs(@[source, list, preview, other]), @"the file's windows stay in front once the keeping ended");

    // A window of the file given the key back goes behind the list at once, before the next tenth of a second.
    keeper = Keeper(list);
    keeper.orderInterval = 60;
    choice = [keeper beginChoiceInFront:NO];
    KeeperOrder = [NSMutableArray arrayWithArray:@[list, source]];
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    KeeperOrder = [NSMutableArray arrayWithArray:@[source, list]];
    KeeperTakeKey(source);
    Check(KeeperKey == list && KeeperOrderIs(@[list, source]), @"a window of the file that takes the key goes behind the list at once");

    // Other windows in front of the list, and the file's windows already behind it, stay where they are.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    KeeperOrder = [NSMutableArray arrayWithArray:@[other, source, list, preview]];
    KeeperKey = list;
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperOrderIs(@[other, list, source, preview]), @"only the file's windows in front of the list move");
    KeeperOrder = [NSMutableArray arrayWithArray:@[list, other, preview]];
    [keeper keepWindowsBehindList];
    Check(KeeperOrderIs(@[list, other, preview]), @"the file's windows already behind the list do not move");

    // A double click brings the file to the front: nothing goes behind the list.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper beginChoiceInFront:YES];
    KeeperOrder = [NSMutableArray arrayWithArray:@[source, preview, list]];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperOrderIs(@[source, preview, list]), @"a double click leaves the file's windows in front");
    // A click in the file's window ends it too.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    KeeperOrder = [NSMutableArray arrayWithArray:@[list, source]];
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    [keeper mouseDownInWindow:source];
    KeeperOrder = [NSMutableArray arrayWithArray:@[source, list]];
    KeeperTakeKey(source);
    Check(KeeperOrderIs(@[source, list]), @"a click in the opened file's window brings it in front");
    // The list's window not on screen: the file's windows stay in front.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    KeeperListShown = NO;
    KeeperOrder = [NSMutableArray arrayWithArray:@[source, list]];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperOrderIs(@[source, list]), @"nothing goes behind a list's window not on screen");

    // A window ordered front with no notification at all (not key, not main, the list still partly seen).
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    KeeperOrder = [NSMutableArray arrayWithArray:@[list, source, preview]];
    KeeperKey = list;
    [keeper keepKeyFromWindowsOfChoice:choice opened:opened];
    KeeperOrder = [NSMutableArray arrayWithArray:@[preview, list, source]];
    Spin(^BOOL { return KeeperOrderIs(@[list, preview, source]); }, 1);
    Check(KeeperOrderIs(@[list, preview, source]), @"a window of the file ordered front with no notification goes behind the list");
    // Once the keeping ended, nothing is put behind any more.
    KeeperNow = [KeeperNow dateByAddingTimeInterval:2.0];
    KeeperOrder = [NSMutableArray arrayWithArray:@[preview, list, source]];
    Spin(^BOOL { return NO; }, 0.3);
    Check(KeeperOrderIs(@[preview, list, source]), @"nothing is put behind the list once the keeping ended");
    keeper = nil;
}

static TSTeXRootSearchOpenedDocument *OpenedDocument(NSArray<NSWindow *> *windows, NSString *name)
{
    return [[TSTeXRootSearchOpenedDocument alloc] initWithDocument:name windows:windows];
}

/// The windows of a file opened for a choice: its own, its tabs, and those of a document opened after it that TeXShop
/// added to its tabs (its Preview too) and of the root that one opened, not those of a document opened otherwise
/// (nor its root) nor the other windows of a document open before that is in its tabs.
static void TestKeyKeeperOpenedWindows(void)
{
    NSWindow *source = KeeperWindow(), *preview = KeeperWindow(), *tabbedSource = KeeperWindow(), *tabbedPreview = KeeperWindow();
    NSWindow *otherSource = KeeperWindow(), *otherPreview = KeeperWindow(), *beforeSource = KeeperWindow(), *beforePreview = KeeperWindow();
    NSWindow *rootSource = KeeperWindow(), *rootPreview = KeeperWindow(), *otherRootSource = KeeperWindow();
    NSArray<NSWindow *> *_Nullable (^tabs)(NSWindow *) = ^NSArray<NSWindow *> *_Nullable (NSWindow *window) {
        return window == source ? @[source, tabbedSource, beforeSource] : nil;
    };
    // A opened; a second later B opened into its tabs, and R opened by B as its root; U opened otherwise, opening V as
    // its root. R comes before B, as the documents may be listed. A also names a root it does not open (P, opened
    // later for another reason).
    NSArray<TSTeXRootSearchOpenedDocument *> *opened = @[OpenedDocument(@[source, preview], @"A")];
    NSWindow *unopenedRoot = KeeperWindow();
    NSArray<TSTeXRootSearchOpenedDocument *> *later = @[OpenedDocument(@[rootSource, rootPreview], @"R"),
                                                         OpenedDocument(@[otherSource, otherPreview], @"U"),
                                                         OpenedDocument(@[otherRootSource], @"V"),
                                                         OpenedDocument(@[unopenedRoot], @"P"),
                                                         OpenedDocument(@[tabbedSource, tabbedPreview], @"B")];
    NSDictionary<NSString *, NSString *> *opensRoot = @{@"B": @"R", @"U": @"V"};
    BOOL (^of)(NSWindow *) = ^BOOL(NSWindow *window) {
        return [TSTeXRootSearchKeyKeeper window:window ofOpened:opened later:later tabs:tabs opensRoot:^BOOL(NSObject *document, NSObject *root) {
            return [opensRoot[(NSString *)document] isEqual:root];
        }];
    };
    Check(of(source) && of(preview), @"the opened file's windows are its");
    Check(of(tabbedSource) && of(tabbedPreview), @"a document opened later into the file's tabs is its, with its Preview");
    Check(of(rootSource) && of(rootPreview), @"the root opened by a document opened later into the file's tabs is the file's");
    Check(!of(otherSource) && !of(otherPreview) && !of(otherRootSource), @"a document opened later otherwise, and its root, are not the file's");
    Check(!of(unopenedRoot), @"a document opened later that no counted document opens as its root is not the file's");
    Check(of(beforeSource) && !of(beforePreview), @"of a document open before, only the window in the file's tabs is the file's");
}

static void TestKeyKeeper(void)
{
    NSWindow *list = KeeperWindow(), *source = KeeperWindow(), *other = KeeperWindow(), *second = KeeperWindow();
    BOOL (^isSource)(NSWindow *) = ^BOOL(NSWindow *window) { return window == source; };

    // A click on an item of a closed file: it opens with its window key; the key goes back to the list.
    TSTeXRootSearchKeyKeeper *keeper = Keeper(list);
    NSUInteger choice = [keeper beginChoiceInFront:NO];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    Spin(^BOOL { return KeeperKey == list; }, 1);
    Check(KeeperKey == list && KeeperGives == 1 && keeper.keeping, @"the key goes back to the list when a clicked file opens");
    // TeXShop brings the document's windows forward again later (up to a second): the key goes back again.
    KeeperNow = [KeeperNow dateByAddingTimeInterval:1.2];
    KeeperTakeKey(source);
    Check(KeeperKey == list && KeeperGives == 2, @"the key goes back when the opened file's window takes it again");
    // Another window is not the opened file's.
    KeeperTakeKey(other);
    Check(KeeperKey == other && KeeperGives == 2, @"another window keeps the key it takes");
    // After the interval, the opened file's window keeps the key.
    KeeperKey = list;
    KeeperNow = [KeeperNow dateByAddingTimeInterval:1.0];
    KeeperTakeKey(source);
    Check(KeeperKey == source && KeeperGives == 2 && !keeper.keeping, @"the key is kept only for a while after the file opened");

    // The key taken again before the main queue runs: given back only from the window that still has it.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    KeeperKey = source;
    [keeper windowDidBecomeKey:source];
    KeeperKey = other;
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == other && KeeperGives == 0, @"the key is not taken from a window that took it meanwhile");

    // A double click (in front) after the click: the file's window keeps the key.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper beginChoiceInFront:YES];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"a double click while the file opens leaves the key to it");
    // ... also once the keeping began.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [keeper beginChoiceInFront:YES];
    KeeperTakeKey(source);
    Check(KeeperKey == source && KeeperGives == 0, @"a double click ends the keeping");

    // Another click in the list (an open file's item) while the first file opens: the first is still kept.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper beginChoiceInFront:NO];
    [keeper mouseDownInWindow:list];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    Spin(^BOOL { return KeeperKey == list; }, 1);
    Check(KeeperKey == list && KeeperGives == 1, @"a later click in the list keeps the key on it");
    // Two files opened one after the other: both are kept.
    NSUInteger next = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:next opened:^BOOL(NSWindow *window) { return window == second; }];
    KeeperTakeKey(second);
    KeeperTakeKey(source);
    Check(KeeperKey == list && KeeperGives == 3, @"the windows of two files opened are both kept");

    // A click in another window ends the keeping, also before the file opened.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [keeper mouseDownInWindow:source];
    KeeperTakeKey(source);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"a click in the opened file's window keeps the key there");
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper mouseDownInWindow:other];
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == source && KeeperGives == 0, @"a click elsewhere while the file opens leaves the key to it");

    // The list's window closed: nothing is given back to it.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:list];
    KeeperTakeKey(source);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"the closing of the list's window ends the keeping");
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    KeeperListShown = NO;
    KeeperKey = source;
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"a list's window not on screen does not take the key");
    // A command of a menu (also with its key) that leaves the key in another window ends the keeping: a window
    // chosen in the Window menu, a new document. One that leaves the key on the list (Copy) does not.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [keeper menuDidSendAction];
    Check(keeper.keeping, @"a menu command that leaves the key on the list keeps the keeping");
    KeeperKey = source;
    [keeper windowDidBecomeKey:source];
    [keeper menuDidSendAction];
    Spin(^BOOL { return NO; }, 0.05);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"a window chosen with a menu command keeps the key");
    // Command-` ends it too; Command-Y in the list does not.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [keeper keyDownWithKeyCode:16 modifierFlags:NSEventModifierFlagCommand];
    Check(keeper.keeping, @"Command-Y in the list keeps the keeping");
    [keeper keyDownWithKeyCode:50 modifierFlags:NSEventModifierFlagCommand | NSEventModifierFlagShift];
    KeeperTakeKey(source);
    Check(KeeperKey == source && KeeperGives == 0 && !keeper.keeping, @"Command-` ends the keeping");
    // Another application made active ends it.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:isSource];
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
    Check(!keeper.keeping, @"another application made active ends the keeping");
    // A window that becomes one of the file's only after it took the key (added to its tabs): given back.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    __block BOOL tabbed = NO;
    [keeper keepKeyFromWindowsOfChoice:choice opened:^BOOL(NSWindow *window) { return window == source || (tabbed && window == other); }];
    KeeperKey = other;
    [keeper windowDidBecomeKey:other];
    tabbed = YES;
    Spin(^BOOL { return KeeperKey == list; }, 1);
    Check(KeeperKey == list && KeeperGives == 1, @"a window added to the opened file's tabs gives the key back");

    // The list's own window is never given back to itself.
    keeper = Keeper(list);
    choice = [keeper beginChoiceInFront:NO];
    [keeper keepKeyFromWindowsOfChoice:choice opened:^BOOL(NSWindow *window) { return YES; }];
    KeeperTakeKey(list);
    Check(KeeperGives == 0, @"the list's window is not given the key from itself");
    keeper = nil;

    TestKeyKeeperOrder(list, source, other, second);
    TestKeyKeeperOpenedWindows();
}

#pragma mark Light and dark

static NSColor *RGB(CGFloat r, CGFloat g, CGFloat b) { return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1]; }

static BOOL SameRGB(NSColor *_Nullable a, NSColor *_Nullable b)
{
    NSColor *x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace], *y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return x && y && fabs(x.redComponent - y.redComponent) < 0.01 && fabs(x.greenComponent - y.greenComponent) < 0.01
           && fabs(x.blueComponent - y.blueComponent) < 0.01;
}

/// Both fields and both boxes are in the colors given, and the boxes' appearance is that of the background.
static void CheckFieldColors(TSTeXRootSearchWindowController *window, NSColor *text, NSColor *background, NSColor *insertion,
                             NSColor *selection, BOOL dark, NSString *label)
{
    for (TSAdvancedFindFieldView *field in @[window.findFieldView, window.replaceFieldView]) {
        Check(SameRGB(field.textColor, text), [label stringByAppendingString:@": the text color of a field"]);
        Check(SameRGB(field.backgroundColor, background), [label stringByAppendingString:@": the background of a field"]);
        Check(SameRGB(field.insertionPointColor, insertion), [label stringByAppendingString:@": the insertion point of a field"]);
        Check(SameRGB(field.selectedTextAttributes[NSBackgroundColorAttributeName], selection), [label stringByAppendingString:@": the selection of a field"]);
    }
    for (TSAdvancedFindInputBox *box in @[window.findBox, window.replaceBox]) {
        Check(SameRGB(box.fillColor, background), [label stringByAppendingString:@": the fill of a box"]);
        Check(box.appearance && TSAdvancedFindAppearanceIsDark(box.appearance) == dark, [label stringByAppendingString:@": the appearance of a box"]);
    }
}

/// The fields follow the light or dark appearance of the application (System Settings) and of the window at once,
/// as those of the Advanced Find panel and of the Multiple Replace window do; also while the window is closed.
static void TestFieldAppearance(void)
{
    NSColor *lightText = RGB(0.1, 0.2, 0.5), *lightBackground = RGB(1, 0.957, 0.769), *lightInsertion = RGB(0.8, 0.1, 0.1), *lightSelection = RGB(0.7, 0.85, 1);
    NSColor *darkText = RGB(0.576, 0.631, 0.631), *darkBackground = RGB(0, 0.169, 0.212), *darkInsertion = RGB(0.9, 0.9, 0.2), *darkSelection = RGB(0.2, 0.3, 0.5);
    __block BOOL lightHasBackground = YES;
    TSAdvancedFindFieldStyle *_Nullable (^saved)(BOOL) = TSAdvancedFindFieldStyle.provider;
    TSAdvancedFindFieldStyle.provider = ^TSAdvancedFindFieldStyle *_Nullable (BOOL dark) {
        return [[TSAdvancedFindFieldStyle alloc] initWithScheme:nil texOptions:[TSSyntaxTeXOptions new] font:nil textColor:dark ? darkText : lightText
                                                backgroundColor:dark ? darkBackground : lightHasBackground ? lightBackground : nil
                                            insertionPointColor:dark ? darkInsertion : lightInsertion selectionColor:dark ? darkSelection : lightSelection];
    };
    NSAppearance *before = NSApp.appearance;
    NSAppearance *aqua = [NSAppearance appearanceNamed:NSAppearanceNameAqua], *darkAqua = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSApp.appearance = darkAqua;
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    controller.settings.replaceString = @"eq:central";
    controller.settings.options = 0;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:library];
    DelayRunsAtOnce = YES;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeReplace setName:nil];
    Spin(^BOOL { return window.model.activity == TSTeXRootSearchActivityIdle && window.model.project; }, 30);
    [window updateFromModel];
    CheckFieldColors(window, darkText, darkBackground, darkInsertion, darkSelection, YES, @"opened dark");

    // The rows chosen in the list stay chosen when the appearance changes: ⌘Y, Return and Space act on them.
    NSTableView *table = window.resultsList.tableView;
    NSInteger rows = table.numberOfRows;
    Check(rows > 3, @"the list has rows to choose");
    // Two items (no heading: headings are never chosen), chosen upwards below.
    NSIndexSet *items = ItemRows(window);
    NSUInteger upper = items.firstIndex, lower = [items indexGreaterThanIndex:upper];
    NSMutableIndexSet *chosen = [NSMutableIndexSet indexSetWithIndex:upper];
    [chosen addIndex:lower];
    [table selectRowIndexes:chosen byExtendingSelection:NO];
    NSApp.appearance = aqua;
    Check([table.selectedRowIndexes isEqualToIndexSet:chosen] && table.numberOfRows == rows, @"the rows chosen stay chosen when the application turns light");
    NSApp.appearance = darkAqua;
    Check([table.selectedRowIndexes isEqualToIndexSet:chosen], @"the rows chosen stay chosen when the application turns dark again");
    // Chosen upwards, the row chosen last (the one Return and ⌘Y act on) is not the highest: it stays the last.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:lower] byExtendingSelection:NO];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:upper] byExtendingSelection:YES];
    Check(table.selectedRow == (NSInteger)upper, @"the row chosen last is the upper one");
    NSApp.appearance = aqua;
    Check(table.selectedRow == (NSInteger)upper && [table.selectedRowIndexes isEqualToIndexSet:chosen], @"the row chosen last stays the last when the application turns light");
    window.window.appearance = darkAqua;
    Check(table.selectedRow == (NSInteger)upper && [table.selectedRowIndexes isEqualToIndexSet:chosen], @"the row chosen last stays the last when the window turns dark");
    window.window.appearance = nil;
    [TSAdvancedFindFieldStyle styleDidChange];
    Check(table.selectedRow == (NSInteger)upper && [table.selectedRowIndexes isEqualToIndexSet:chosen], @"the row chosen last stays the last when the theme changes");
    NSApp.appearance = darkAqua;
    [table deselectAll:nil];

    // System Settings turns light, then dark again (build 3435: the dark navy stayed).
    NSApp.appearance = aqua;
    CheckFieldColors(window, lightText, lightBackground, lightInsertion, lightSelection, NO, @"the application turns light");
    NSApp.appearance = darkAqua;
    CheckFieldColors(window, darkText, darkBackground, darkInsertion, darkSelection, YES, @"the application turns dark again");

    // The window's own appearance comes first, and the application's changes leave it.
    window.window.appearance = aqua;
    CheckFieldColors(window, lightText, lightBackground, lightInsertion, lightSelection, NO, @"the window is made light in a dark application");
    NSApp.appearance = aqua;
    NSApp.appearance = darkAqua;
    CheckFieldColors(window, lightText, lightBackground, lightInsertion, lightSelection, NO, @"a light window stays light");
    window.window.appearance = nil;
    CheckFieldColors(window, darkText, darkBackground, darkInsertion, darkSelection, YES, @"the window follows the application again");

    // Closed, the appearance changes; opened again, the fields are in the new one.
    [window close];
    NSApp.appearance = aqua;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
    Spin(^BOOL { return window.model.activity == TSTeXRootSearchActivityIdle; }, 30);
    CheckFieldColors(window, lightText, lightBackground, lightInsertion, lightSelection, NO, @"opened again after the application turned light");

    // A light style without a background: the boxes are not left dark.
    NSApp.appearance = darkAqua;
    lightHasBackground = NO;
    NSApp.appearance = aqua;
    Check(window.findBox.appearance == nil && window.replaceBox.appearance == nil,
          @"a style without a background gives the boxes the window's appearance");
    Check(window.findBox.fillColor == nil, @"a style without a background leaves no dark fill");
    lightHasBackground = YES;
    [window close];

    // A controller that goes away stops observing: the appearance changes afterwards without a crash.
    __weak TSTeXRootSearchWindowController *gone = nil;
    @autoreleasepool {
        gone = [[TSTeXRootSearchWindowController alloc] initWithFindController:MakeController() library:library];
    }
    Check(gone == nil, @"a window controller no longer used goes away");
    NSApp.appearance = darkAqua;
    NSApp.appearance = aqua;

    NSApp.appearance = before;
    TSAdvancedFindFieldStyle.provider = saved;
}

/// The item of a row: its file's path, its line and its column (the objects of a new list are new).
/// A click of the mouse on a row (-1: below the rows), as the table gets it: the press, then the release waiting in the
/// queue.
static void ClickRow(NSTableView *table, NSInteger row)
{
    NSRect rect = row >= 0 ? [table rectOfRow:row] : NSMakeRect(0, NSMaxY([table rectOfRow:table.numberOfRows - 1]) + 2, 40, 4);
    NSPoint point = [table convertPoint:NSMakePoint(NSMidX(rect), NSMidY(rect)) toView:nil];
    NSEvent *(^event)(NSEventType) = ^NSEvent *(NSEventType type) {
        return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:table.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:type == NSEventTypeLeftMouseDown ? 1 : 0];
    };
    [NSApp postEvent:event(NSEventTypeLeftMouseUp) atStart:NO];
    [table mouseDown:event(NSEventTypeLeftMouseDown)];
}

static NSString *RowKey(TSTeXRootSearchWindowController *window, NSInteger row)
{
    id object = row >= 0 ? [window.resultsList objectAtRow:row] : nil;
    if ([object isKindOfClass:[TSTeXRootSearchFileResult class]])
        return ((TSTeXRootSearchFileResult *)object).source.file.relativePath;
    if (![object isKindOfClass:[TSTeXRootSearchItem class]])
        return @"(none)";
    NSInteger heading = row;
    while (heading > 0 && ![[window.resultsList objectAtRow:heading] isKindOfClass:[TSTeXRootSearchFileResult class]])
        heading--;
    TSTeXRootSearchItem *item = object;
    return [NSString stringWithFormat:@"%@:%lu:%lu", RowKey(window, heading), (unsigned long)item.lineNumber, (unsigned long)item.range.location];
}

static NSArray<NSString *> *SelectedKeys(TSTeXRootSearchWindowController *window)
{
    NSMutableArray *keys = [NSMutableArray array];
    [window.resultsList.tableView.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        [keys addObject:RowKey(window, (NSInteger)row)];
    }];
    return keys;
}

/// The rows of the items, not the headings of the files.
static NSIndexSet *ItemRows(TSTeXRootSearchWindowController *window)
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSTableView *table = window.resultsList.tableView;
    for (NSInteger row = 0; row < table.numberOfRows; row++)
        if ([[window.resultsList objectAtRow:row] isKindOfClass:[TSTeXRootSearchItem class]])
            [rows addIndex:(NSUInteger)row];
    return rows;
}

static void SpinUntilListed(TSTeXRootSearchWindowController *window)
{
    TSTeXRootSearchModel *model = window.model;
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project && model.resultGeneration == model.generation; }, 30);
    // The window follows the model one turn of the run loop later.
    Spin(^BOOL { return NO; }, 0.05);
    [window updateFromModel];
}

/// A file chosen in the list opens (§341, build 3567): the files are collected again and listed anew, and the row
/// chosen stays chosen, on the same item, so that ⌘Y and the arrows go on from it. So when other rows come before it.
static void TestSelectionKeptWhenListedAgain(void)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    controller.settings.replaceString = @"eq:central";
    controller.settings.options = 0;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:library];
    DelayRunsAtOnce = YES;
    [OpenTexts removeAllObjects];
    [ReadOnly removeAllObjects];
    NSString *savedSignature = DocumentsSignature;
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
    TSTeXRootSearchModel *model = window.model;
    SpinUntilListed(window);
    NSTableView *table = window.resultsList.tableView;
    NSInteger chosenRow = -1;
    for (NSInteger row = 0; row < table.numberOfRows; row++)
        if ([RowKey(window, row) hasPrefix:@"chapters/two.tex:"])
            chosenRow = row;
    Check(chosenRow > 0, @"the list has an item of chapters/two.tex");
    NSString *chosen = RowKey(window, chosenRow);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)chosenRow] byExtendingSelection:NO];

    // The file chosen opens: the open documents changed, and the files are collected again.
    OpenTexts[@"chapters/two.tex"] = [NSString stringWithContentsOfFile:[Folder stringByAppendingPathComponent:@"chapters/two.tex"] encoding:NSUTF8StringEncoding error:NULL];
    DocumentsSignature = @"two opened";
    NSUInteger collections = model.numberOfCollections;
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check(model.numberOfCollections > collections, @"opening a file collects the files again");
    Check([SelectedKeys(window) isEqualToArray:@[chosen]],
          [NSString stringWithFormat:@"the item chosen stays chosen when the files are listed again (%@ → %@)", chosen, SelectedKeys(window)]);
    Check(table.selectedRow >= 0 && [RowKey(window, table.selectedRow) isEqualToString:chosen], @"and it is the row chosen last");

    // Rows that come before it: it is still the same item that is chosen, on its new row.
    Write(@"chapters/one.tex", @"% !TEX root = ../thesis.tex\n\\begin{equation}\\label{eq:main}\nwhich proves \\eqref{eq:main} for all $t$.\n% old: \\label{eq:main}\neq:main again\n");
    DocumentsSignature = @"one written";
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check([SelectedKeys(window) isEqualToArray:@[chosen]] && table.selectedRow > chosenRow,
          [NSString stringWithFormat:@"the item chosen stays chosen on its new row (%@ → %@)", chosen, SelectedKeys(window)]);

    // Two rows chosen in two files, the earlier one last: both stay, and it is the row chosen last.
    NSInteger earlier = [window.resultsList rowOfObject:ResultNamed(model, @"chapters/one.tex")] + 1;
    NSInteger item = table.selectedRow;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)item] byExtendingSelection:NO];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)earlier] byExtendingSelection:YES];
    NSString *earlierKey = RowKey(window, earlier);
    NSArray *both = SelectedKeys(window);
    // Closed, and changed after them on the disk: they are looked for among the items found again.
    NSString *two = [NSString stringWithContentsOfFile:[Folder stringByAppendingPathComponent:@"chapters/two.tex"] encoding:NSUTF8StringEncoding error:NULL];
    Write(@"chapters/two.tex", [two stringByAppendingString:@"% a line added at the end\n"]);
    DocumentsSignature = @"two closed";
    [OpenTexts removeObjectForKey:@"chapters/two.tex"];
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check([SelectedKeys(window) isEqualToArray:both] && [RowKey(window, table.selectedRow) isEqualToString:earlierKey],
          @"rows chosen stay chosen, and the row chosen last stays the last");

    // Every row chosen (⌘A): every row of the new list is chosen.
    [table selectAll:nil];
    DocumentsSignature = @"two opened again";
    OpenTexts[@"chapters/two.tex"] = [NSString stringWithContentsOfFile:[Folder stringByAppendingPathComponent:@"chapters/two.tex"] encoding:NSUTF8StringEncoding error:NULL];
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check(table.numberOfRows > 0 && [table.selectedRowIndexes isEqualToIndexSet:ItemRows(window)], @"every row chosen stays chosen");

    // Every row chosen, the row chosen last in the middle: it stays the row chosen last (Codex 1st audit, F2).
    NSInteger middle = [window.resultsList rowOfObject:ResultNamed(model, @"chapters/one.tex")] + 1;
    [table deselectRow:middle];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)middle] byExtendingSelection:YES];
    NSString *middleKey = RowKey(window, table.selectedRow);
    Check([table.selectedRowIndexes isEqualToIndexSet:ItemRows(window)] && table.selectedRow == middle && table.selectedRow < table.numberOfRows - 1,
          @"every row is chosen, the last one in the middle");
    DocumentsSignature = @"two closed again";
    [OpenTexts removeObjectForKey:@"chapters/two.tex"];
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check([table.selectedRowIndexes isEqualToIndexSet:ItemRows(window)] && [RowKey(window, table.selectedRow) isEqualToString:middleKey],
          [NSString stringWithFormat:@"every row stays chosen, and the row chosen last stays the last (%@ → %@)", middleKey, RowKey(window, table.selectedRow)]);
    // Only the appearance changes (the same items): the same.
    [NSNotificationCenter.defaultCenter postNotificationName:TSAdvancedFindFieldStyleDidChangeNotification object:nil];
    Check([table.selectedRowIndexes isEqualToIndexSet:ItemRows(window)] && [RowKey(window, table.selectedRow) isEqualToString:middleKey],
          @"and so when the appearance changes");

    // An item that is gone: nothing else is chosen in its place.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:ResultNamed(model, @"chapters/one.tex")] + 4] byExtendingSelection:NO];
    NSString *gone = RowKey(window, table.selectedRow);
    Check([gone hasPrefix:@"chapters/one.tex:"], @"the item of the added line is chosen");
    Write(@"chapters/one.tex", @"% !TEX root = ../thesis.tex\n\\begin{equation}\\label{eq:main}\nwhich proves \\eqref{eq:main} for all $t$.\n% old: \\label{eq:main}\n");
    DocumentsSignature = @"one written back";
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check(table.selectedRowIndexes.count == 0, [NSString stringWithFormat:@"an item gone leaves nothing chosen (%@)", SelectedKeys(window)]);

    // Other matches in the same texts (the find string changed): nothing is chosen in place of the item chosen.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:ResultNamed(model, @"chapters/one.tex")] + 1] byExtendingSelection:NO];
    controller.settings.findString = @"q:main";
    SpinUntilListed(window);
    Check(table.numberOfRows > 0 && table.selectedRowIndexes.count == 0,
          [NSString stringWithFormat:@"other matches of the same texts are not chosen in place of the item (%@)", SelectedKeys(window)]);
    Write(@"chapters/two.tex", two);

    [window close];
    DocumentsSignature = savedSignature;
}

/// Rows are not chosen again on other items (Codex 2nd audit of the list chosen again, F2 and its notes): a match and a
/// hunk of the same range (Replace and Multiple Replace), and the same matches with another replacement.
static void TestSelectionNotKeptForOtherItems(void)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"abc\n";
    controller.settings.replaceString = @"axc\n";
    controller.settings.options = 0;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets6"] isDirectory:YES];
    TSMultipleReplaceLibrary *library = [[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory];
    TSRegexReplacementRule *rule = [[TSRegexReplacementRule alloc] initWithFindString:@"abc\n" replaceString:@"axc\n" usesRegularExpression:NO ignoresCase:NO enabled:YES note:nil];
    [library saveSet:[[TSRegexMultipleReplace alloc] initWithRules:@[rule] textualOptions:0 regularExpressionOptions:0 replacementSyntax:TSRegexReplacementSyntaxICU] named:@"ABC" error:NULL];
    Write(@"chapters/abc.tex", @"% !TEX root = ../thesis.tex\nabc\nunchanged\n");
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:library];
    DelayRunsAtOnce = YES;
    [OpenTexts removeAllObjects];
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeReplace setName:@"ABC"];
    TSTeXRootSearchModel *model = window.model;
    SpinUntilListed(window);
    NSTableView *table = window.resultsList.tableView;
    void (^switchTo)(NSInteger) = ^(NSInteger mode) {
        window.modeControl.selectedSegment = mode;
        [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
        SpinUntilListed(window);
    };
    TSTeXRootSearchFileResult *abc = ResultNamed(model, @"chapters/abc.tex");
    Check(abc.items.count == 1 && model.mode == TSTeXRootSearchModeReplace, @"Replace: one match in abc.tex");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:abc] + 1] byExtendingSelection:NO];
    switchTo(2);
    abc = ResultNamed(model, @"chapters/abc.tex");
    Check(model.mode == TSTeXRootSearchModeMultipleReplace && abc.items.count == 1, @"Multiple Replace: one hunk in abc.tex");
    Check(table.selectedRowIndexes.count == 0, [NSString stringWithFormat:@"a hunk of the same range is not the match chosen (%@)", SelectedKeys(window)]);
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:abc] + 1] byExtendingSelection:NO];
    switchTo(1);
    Check(table.selectedRowIndexes.count == 0, [NSString stringWithFormat:@"nor is the match the hunk chosen (%@)", SelectedKeys(window)]);

    // The same matches with another replacement: not the items chosen.
    abc = ResultNamed(model, @"chapters/abc.tex");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:abc] + 1] byExtendingSelection:NO];
    controller.settings.replaceString = @"ayc\n";
    SpinUntilListed(window);
    Check(ResultNamed(model, @"chapters/abc.tex").items.count == 1 && table.selectedRowIndexes.count == 0,
          [NSString stringWithFormat:@"the same match with another replacement is not the item chosen (%@)", SelectedKeys(window)]);
    // And with the replacement as it was, in a text changed after it: it is.
    abc = ResultNamed(model, @"chapters/abc.tex");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[window.resultsList rowOfObject:abc] + 1] byExtendingSelection:NO];
    Write(@"chapters/abc.tex", @"% !TEX root = ../thesis.tex\nabc\nunchanged\nand more\n");
    [model openDocumentsDidChange];
    SpinUntilListed(window);
    Check(table.selectedRowIndexes.count == 1 && [[window.resultsList objectAtRow:table.selectedRow] isKindOfClass:[TSTeXRootSearchItem class]],
          @"the same match in a text changed after it is chosen again");

    [window close];
    [[NSFileManager defaultManager] removeItemAtPath:[Folder stringByAppendingPathComponent:@"chapters/abc.tex"] error:NULL];
}

static void PressKey(NSTableView *table, unichar key, NSEventModifierFlags modifiers)
{
    NSString *characters = [NSString stringWithCharacters:&key length:1];
    unsigned short code = key == NSDownArrowFunctionKey ? 125 : key == NSUpArrowFunctionKey ? 126 : key == ' ' ? 49 : key == '\r' ? 36 : 16;
    if (key == NSDownArrowFunctionKey || key == NSUpArrowFunctionKey)
        modifiers |= NSEventModifierFlagFunction | NSEventModifierFlagNumericPad;
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers timestamp:0
                                  windowNumber:table.window.windowNumber context:nil characters:characters
                       charactersIgnoringModifiers:characters isARepeat:NO keyCode:code];
    [table keyDown:event];
}

/// Whether no heading is chosen, and the rows chosen are `rows` (nil: any), the last one `last` (-1: any).
static BOOL ChosenItems(TSTeXRootSearchWindowController *window, NSIndexSet *_Nullable rows, NSInteger last)
{
    NSTableView *table = window.resultsList.tableView;
    NSIndexSet *chosen = table.selectedRowIndexes;
    return chosen.count > 0 && [ItemRows(window) containsIndexes:chosen] && (!rows || [chosen isEqualToIndexSet:rows])
           && (last < 0 || table.selectedRow == last);
}

/// The headings of the files are never chosen (§341, the user's decision of 12-06): the arrows go from item to item,
/// over the headings, and a click, ⌘-click, Shift and ⌘A choose only items. Space, Return and ⌘Y act on items.
static void TestHeadingsNeverChosen(void)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = @"eq:main";
    controller.settings.replaceString = @"eq:central";
    controller.settings.options = 0;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:[Folder stringByAppendingPathComponent:@".sets5"] isDirectory:YES];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
    DelayRunsAtOnce = YES;
    [OpenTexts removeAllObjects];
    __block NSUInteger shows = 0, wholes = 0;
    window.showItemHandler = ^(TSTeXRootSearchFileResult *file, TSTeXRootSearchItem *item, BOOL front) { shows++; };
    [window openForRootURL:RootURL() environment:Environment() mode:TSTeXRootSearchModeFind setName:nil];
    window.resultsList.wholeChangeShowHandler = ^(NSViewController *controller, NSInteger row) { wholes++; };
    TSTeXRootSearchModel *model = window.model;
    SpinUntilListed(window);
    NSTableView *table = window.resultsList.tableView;
    id<NSTableViewDelegate> delegate = table.delegate;
    NSIndexSet *items = ItemRows(window);
    NSInteger rows = table.numberOfRows;
    Check(model.results.count >= 3 && items.count + model.results.count == (NSUInteger)rows, @"several files, each a heading and its items");
    NSUInteger first = items.firstIndex, last = items.lastIndex;
    Check(first == 1 && last == (NSUInteger)rows - 1, @"the list begins with a heading and ends with an item");

    // The arrows: from nothing to the first item, over every heading, and not past the first or the last item.
    [table deselectAll:nil];
    PressKey(table, NSDownArrowFunctionKey, 0);
    Check(ChosenItems(window, [NSIndexSet indexSetWithIndex:first], (NSInteger)first), @"↓ with nothing chosen chooses the first item, not the first heading");
    NSMutableArray<NSNumber *> *visited = [NSMutableArray arrayWithObject:@(first)];
    for (NSInteger k = 0; k < rows; k++) {
        PressKey(table, NSDownArrowFunctionKey, 0);
        Check(ChosenItems(window, nil, -1) && table.selectedRowIndexes.count == 1, [NSString stringWithFormat:@"↓ chooses an item (%@)", SelectedKeys(window)]);
        if (table.selectedRow != visited.lastObject.integerValue)
            [visited addObject:@(table.selectedRow)];
    }
    NSMutableArray<NSNumber *> *every = [NSMutableArray array];
    [items enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) { [every addObject:@(row)]; }];
    Check([visited isEqualToArray:every], [NSString stringWithFormat:@"↓ goes through every item in order, over the headings (%@)", visited]);
    Check(table.selectedRow == (NSInteger)last, @"↓ on the last item stays on it");
    for (NSInteger k = 0; k < rows; k++) {
        PressKey(table, NSUpArrowFunctionKey, 0);
        Check(ChosenItems(window, nil, -1) && table.selectedRowIndexes.count == 1, [NSString stringWithFormat:@"↑ chooses an item (%@)", SelectedKeys(window)]);
    }
    Check(table.selectedRow == (NSInteger)first, @"↑ stops on the first item, under the first heading");

    // Shift and the arrows: the items between, no heading.
    NSUInteger second = [items indexGreaterThanIndex:first];
    NSUInteger afterHeading = NSNotFound;
    for (NSUInteger row = first; row != NSNotFound; row = [items indexGreaterThanIndex:row])
        if (![items containsIndex:row - 1] && row != first) {
            afterHeading = row;
            break;
        }
    Check(afterHeading != NSNotFound, @"an item right after a heading other than the first");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:afterHeading - 2] byExtendingSelection:NO];
    PressKey(table, NSDownArrowFunctionKey, NSEventModifierFlagShift);
    PressKey(table, NSDownArrowFunctionKey, NSEventModifierFlagShift);
    Check(ChosenItems(window, nil, -1) && [table.selectedRowIndexes containsIndex:afterHeading] && ![table.selectedRowIndexes containsIndex:afterHeading - 1],
          [NSString stringWithFormat:@"Shift-↓ over a heading chooses the items on both sides, not the heading (%@)", SelectedKeys(window)]);

    // A click on a heading, ⌘-click on a heading, Shift-click over headings, ⌘A: what the list makes of them.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:second] byExtendingSelection:NO];
    NSIndexSet *proposed = [delegate tableView:table selectionIndexesForProposedSelection:[NSIndexSet indexSetWithIndex:afterHeading - 1]];
    Check([proposed isEqualToIndexSet:[NSIndexSet indexSetWithIndex:second]], @"a click on a heading leaves the rows chosen as they are");
    NSMutableIndexSet *withHeading = [NSMutableIndexSet indexSetWithIndex:second];
    [withHeading addIndex:0];
    Check([[delegate tableView:table selectionIndexesForProposedSelection:withHeading] isEqualToIndexSet:[NSIndexSet indexSetWithIndex:second]],
          @"⌘-click on the first heading does not add it");
    NSIndexSet *span = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)rows)];
    Check([[delegate tableView:table selectionIndexesForProposedSelection:span] isEqualToIndexSet:items], @"Shift-click from the first heading to the last item chooses the items only");
    Check([[delegate tableView:table selectionIndexesForProposedSelection:[NSIndexSet indexSet]] count] == 0, @"a click on nothing still chooses nothing");
    [table selectAll:nil];
    Check(ChosenItems(window, items, -1), [NSString stringWithFormat:@"⌘A chooses every item and no heading (%lu of %ld rows)", (unsigned long)table.selectedRowIndexes.count, (long)rows]);

    // Return and ⌘Y on the item reached by the arrows.
    [table deselectAll:nil];
    PressKey(table, NSDownArrowFunctionKey, 0);
    PressKey(table, '\r', 0);
    Check(shows == 1, @"Return shows the first item reached by ↓");
    PressKey(table, 'y', NSEventModifierFlagCommand);
    Spin(^BOOL { return wholes > 0; }, 10);
    Check(wholes == 1, @"⌘Y shows all the lines of the item reached by ↓");

    // The replacing modes: the check boxes are on the items only; Space on items chosen by ⌘A turns them off and on.
    window.modeControl.selectedSegment = 1;
    [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
    SpinUntilListed(window);
    items = ItemRows(window);
    NSInteger checks = [table columnWithIdentifier:@"check"];
    Check(checks >= 0 && ![table tableColumnWithIdentifier:@"check"].hidden, @"the check boxes are shown when replacing");
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        NSView *view = [table viewAtColumn:checks row:row makeIfNecessary:YES];
        BOOL box = NO;
        for (NSView *each in AllViews(view))
            box = box || ([each isKindOfClass:[NSButton class]] && [each.identifier isEqualToString:@"checkBox"]);
        box = box || ([view isKindOfClass:[NSButton class]] && [view.identifier isEqualToString:@"checkBox"]);
        if (![items containsIndex:(NSUInteger)row])
            Check(!box, @"a heading has no check box");
    }
    [table deselectAll:nil];
    PressKey(table, NSDownArrowFunctionKey, 0);
    Check(ChosenItems(window, [NSIndexSet indexSetWithIndex:items.firstIndex], (NSInteger)items.firstIndex), @"replacing, ↓ chooses the first item too");
    [table selectAll:nil];
    Check(ChosenItems(window, items, -1), @"replacing, ⌘A chooses the items only");
    PressKey(table, ' ', 0);
    BOOL anyOn = NO;
    for (TSTeXRootSearchFileResult *file in model.results)
        for (TSTeXRootSearchItem *item in file.items)
            anyOn = anyOn || [model isItemIncluded:item inFile:file];
    Check(!anyOn, @"Space on every item turns them all off");
    PressKey(table, ' ', 0);

    // One file only: its heading is not chosen either.
    controller.settings.findString = @"lem:a";
    window.modeControl.selectedSegment = 0;
    [window.modeControl sendAction:window.modeControl.action to:window.modeControl.target];
    SpinUntilListed(window);
    Check(model.results.count == 1 && table.numberOfRows == 2, [NSString stringWithFormat:@"one file with one item (%ld rows)", (long)table.numberOfRows]);
    [table deselectAll:nil];
    PressKey(table, NSUpArrowFunctionKey, 0);
    Check(table.selectedRowIndexes.count == 0 || ChosenItems(window, [NSIndexSet indexSetWithIndex:1], 1), @"one file: ↑ never chooses the heading");
    PressKey(table, NSDownArrowFunctionKey, 0);
    Check(ChosenItems(window, [NSIndexSet indexSetWithIndex:1], 1), @"one file: ↓ chooses its item");
    PressKey(table, NSUpArrowFunctionKey, 0);
    Check(ChosenItems(window, [NSIndexSet indexSetWithIndex:1], 1), @"one file: ↑ on its item stays on it");
    [table selectAll:nil];
    Check(ChosenItems(window, [NSIndexSet indexSetWithIndex:1], -1), @"one file: ⌘A chooses its item only");

    [window close];
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        NSString *mode = argc > 1 ? @(argv[1]) : @"behavior";
        NSString *images = argc > 2 && argv[2][0] != '-' ? @(argv[2]) : nil;
        Pending = [NSMutableArray array];
        OpenTexts = [NSMutableDictionary dictionary];
        ReadOnly = [NSMutableSet set];
        SourceRequests = [NSMutableArray array];
        MakeProject();
        if ([mode isEqualToString:@"behavior"]) {
            TestModel();
            TestWindow(images);
            TestWindowWithoutSets();
            TestFieldAppearance();
            TestSelectionKeptWhenListedAgain();
            TestHeadingsNeverChosen();
            TestSelectionNotKeptForOtherItems();
            TestEntry();
            TestKeyKeeper();
        } else if ([mode isEqualToString:@"language"]) {
            TestLanguage();
        } else if ([mode isEqualToString:@"main-thread"]) {
            TestMainThread();
        }
        chmod([Folder stringByAppendingPathComponent:@"chapters/locked.tex"].fileSystemRepresentation, 0644);
        [NSFileManager.defaultManager removeItemAtPath:Folder error:NULL];
        if (failures)
            return 1;
        printf("PASS %s (%s)\n", mode.UTF8String, (NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en").UTF8String);
    }
    return 0;
}
