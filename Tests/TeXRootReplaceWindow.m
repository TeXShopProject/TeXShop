// SPDX-License-Identifier: GPL-2.0-or-later
// Replace All of the window "Find in TeX Sources with the Same Root File" (Issue #45, spec §2.5, §2.9): check 1 and the confirmation sheet,
// check 2, the backup, the files on the disk, the open documents a part at a time with one Undo, stopping, the
// report, the controls while it runs, the guard TSDocument asks, Show All Lines against the file Replace All leaves,
// and the main thread kept free. Open documents are text views with an undo manager. Built by
// Tests/run-texroot-replace-window.py; nothing is shown and the defaults stay in memory.
#import "TestAppKitIsolation.h"
#import "TSTeXRootSearchWindowController.h"
#import "TSTeXRootDocumentApplier.h"
#import "TSTeXRootReplaceRun.h"
#import "TSTeXRootEntryRules.h"
#import "TSRootFileResolver.h"
#include <sys/stat.h>
#import <objc/runtime.h>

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

static NSTimeInterval LongestPause(void (^start)(void), BOOL (^done)(void))
{
    __block CFAbsoluteTime last = CFAbsoluteTimeGetCurrent();
    __block NSTimeInterval longest = 0;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.005 repeats:YES block:^(NSTimer *t) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        longest = MAX(longest, now - last);
        last = now;
    }];
    [NSRunLoop.currentRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    last = CFAbsoluteTimeGetCurrent();
    start();
    Spin(done, 300);
    longest = MAX(longest, CFAbsoluteTimeGetCurrent() - last);
    [timer invalidate];
    return longest;
}

#pragma mark Documents

/// An open document: a text view whose undo manager is its own, as a document's is, in a window as in TeXShop (never
/// shown). AppKit offers Writing Tools for a text view that has no window as if the pointer were over them, and copies
/// the whole text for that: some 100 ms on the main thread for 10 MB, which no part of Replace All takes.
@interface TestDocument : NSObject <NSTextViewDelegate>
@property (nonatomic, strong) NSTextView *view;
@property (nonatomic, strong) NSUndoManager *undo;
@property (nonatomic, strong) NSWindow *window;
/// The identity of its file as the collector found it, kept while it is open (as TeXShop keeps it).
@property (nonatomic, strong, nullable) id<NSObject, NSCopying> identifier;
@end

@implementation TestDocument
- (NSUndoManager *)undoManagerForTextView:(NSTextView *)view { return self.undo; }
@end

static NSString *Folder;
static NSMutableDictionary<NSString *, TestDocument *> *Documents;
/// A slow file system while a collector is prepared (a download waited for), and the collectors made.
static useconds_t PrepareDelay;
static NSMutableArray<TSTeXRootProjectCollector *> *Collectors;
/// Called when a collector is made (TeXShop refreshes its list of open documents there).
static void (^OnCollect)(void);

static NSString *PathOf(NSString *relative) { return [Folder stringByAppendingPathComponent:relative]; }

static void Write(NSString *relative, NSString *text)
{
    NSString *path = PathOf(relative);
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
}

static NSString *Read(NSString *relative)
{
    return [NSString stringWithContentsOfFile:PathOf(relative) encoding:NSUTF8StringEncoding error:NULL];
}

static TestDocument *Open(NSString *relative)
{
    TestDocument *document = [TestDocument new];
    document.undo = [NSUndoManager new];
    document.view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    document.view.layoutManager.allowsNonContiguousLayout = YES;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:document.view.frame];
    scroll.documentView = document.view;
    document.window = [[NSWindow alloc] initWithContentRect:scroll.frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    document.window.releasedWhenClosed = NO;
    document.window.contentView = scroll;
    document.view.allowsUndo = YES;
    document.view.delegate = document;
    [document.view.textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:Read(relative)];
    Documents[relative] = document;
    return document;
}

static TSTeXRootSourceCodec *Codec(void)
{
    return [[TSTeXRootSourceCodec alloc] initWithEncodingForData:^NSStringEncoding(NSData *data, NSURL *url) { return NSUTF8StringEncoding; }
                                                  textForEditing:^NSString *(NSString *text, NSStringEncoding encoding) { return text; }
                                                   textForSaving:^NSString *(NSString *text, NSStringEncoding encoding) { return text; }];
}

static id Identity(NSString *relative)
{
    id identifier = nil;
    [[NSURL fileURLWithPath:PathOf(relative)] getResourceValue:&identifier forKey:NSURLFileResourceIdentifierKey error:NULL];
    return identifier;
}

/// The open document of a file of the project, found as TeXShop finds it: by the identity found for its file.
static NSArray<TestDocument *> *DocumentsOf(TSTeXRootProjectFile *file)
{
    NSMutableArray<TestDocument *> *found = [NSMutableArray array];
    for (NSString *relative in [Documents.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        TestDocument *document = Documents[relative];
        if (document.identifier && [document.identifier isEqual:file.identifier])
            [found addObject:document];
    }
    return found;
}

static TestDocument *DocumentOf(TSTeXRootProjectFile *file)
{
    return DocumentsOf(file).firstObject;
}

/// Called once on the collecting thread before the files of the root's folder are listed (then cleared).
static void (^BeforeListing)(void);

/// The environment of TeXShop, with the documents above: their texts are taken when the files are collected.
static TSTeXRootSearchEnvironment *Environment(void)
{
    TSTeXRootSearchEnvironment *environment = [TSTeXRootSearchEnvironment new];
    environment.codec = Codec();
    environment.collectorForRoot = ^TSTeXRootProjectCollector *(NSURL *rootURL) {
        if (OnCollect)
            OnCollect();
        TSTeXRootProjectCollector *collector = [[TSTeXRootProjectCollector alloc] initWithRootURL:rootURL codec:Codec() allowsSourceDoc:NO jobNameToken:@"\\jobname"];
        // As TeXShop gives them: each text with its file and the identity found for it before.
        NSMutableArray<TSTeXRootOpenText *> *texts = [NSMutableArray array];
        NSMutableArray<TestDocument *> *documents = [NSMutableArray array];
        for (NSString *relative in Documents) {
            TestDocument *document = Documents[relative];
            [texts addObject:[[TSTeXRootOpenText alloc] initWithURL:[NSURL fileURLWithPath:PathOf(relative)] text:[document.view.string copy]
                                                         identifier:document.identifier]];
            [documents addObject:document];
        }
        [collector setOpenTexts:texts identitiesHandler:^{
            [texts enumerateObjectsUsingBlock:^(TSTeXRootOpenText *text, NSUInteger index, BOOL *stop) {
                documents[index].identifier = text.identifier;
            }];
        }];
        [Collectors addObject:collector];
        return collector;
    };
    environment.prepareCollector = ^(TSTeXRootProjectCollector *collector) {
        if (PrepareDelay)
            usleep(PrepareDelay);
        // Set here, after the window's model has set its own (which it still gets).
        void (^progress)(NSUInteger, NSUInteger, NSString *) = collector.progressHandler;
        collector.progressHandler = ^(NSUInteger folders, NSUInteger files, NSString *folder) {
            void (^before)(void) = nil;
            @synchronized (Collectors) {
                before = BeforeListing;
                BeforeListing = nil;
            }
            if (before)
                before();
            if (progress)
                progress(folders, files, folder);
        };
    };
    environment.sourcesForFiles = ^NSArray<TSTeXRootSearchSource *> *(NSArray<TSTeXRootProjectFile *> *files) {
        NSMutableArray *sources = [NSMutableArray array];
        for (TSTeXRootProjectFile *file in files) {
            // As TeXShop decides it for an open document (TSTeXRootSearchEntry): a file shown by two documents is only searched.
            NSArray<TestDocument *> *open = DocumentsOf(file);
            TestDocument *document = open.firstObject;
            TSTeXRootSearchOnlyReason reason = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:file.url numberOfDocuments:open.count editable:document.view.isEditable];
            [sources addObject:document ? [[TSTeXRootSearchSource alloc] initWithFile:file openDocumentText:[document.view.string copy] lineEnding:@"\n"
                                                                     searchOnlyReason:reason]
                                        : [[TSTeXRootSearchSource alloc] initWithFile:file]];
        }
        return sources;
    };
    environment.performAfterDelay = ^(NSTimeInterval delay, dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); };
    return environment;
}

/// The root, three files on the disk with matches, one open document with two, a file without one.
static void MakeProject(void)
{
    if (Folder) {
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:PathOf(@"TeXShop Backups") error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:Folder error:NULL];
    }
    Folder = [[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] stringByResolvingSymlinksInPath];
    Documents = [NSMutableDictionary dictionary];
    NSString *head = @"% !TEX root = ../thesis.tex\n";
    Write(@"thesis.tex", @"\\documentclass{book}\n% eq:main\n\\input{chapters/one}\n");
    Write(@"chapters/one.tex", [head stringByAppendingString:@"\\label{eq:main}\nsee \\eqref{eq:main}\n"]);
    Write(@"chapters/two.tex", [head stringByAppendingString:@"By \\eqref{eq:main} and eq:main again,\n"]);
    Write(@"chapters/three.tex", [head stringByAppendingString:@"nothing here\n"]);
    Write(@"auxiliary/conventions.tex", [head stringByAppendingString:@"see \\eqref{eq:main}.\n"]);
    Open(@"chapters/two.tex");
}

static TSAdvancedFindController *MakeController(void)
{
    TSAdvancedFindSettings *settings = [[TSAdvancedFindSettings alloc] initWithDefaults:[TSMemoryDefaults new] findPasteboard:[NSPasteboard pasteboardWithUniqueName]];
    return [[TSAdvancedFindController alloc] initWithSettings:settings];
}

#pragma mark The window

/// The URLs the open documents save to, when not the files' own (a symbolic link in another folder).
static NSMutableDictionary<NSString *, NSURL *> *DocumentURLs;

/// The sheets shown, and how the next ones are answered (by default: Replace in the confirmation, OK otherwise).
static NSMutableArray<NSAlert *> *Alerts;
static NSModalResponse (^Answer)(NSAlert *alert);
static NSMutableArray<NSString *> *OpenedTexts;

/// The confirmation of Replace All: Replace first (the default button, on the trailing side), then Cancel.
static BOOL IsConfirmation(NSAlert *alert)
{
    return alert.buttons.count == 2 && [alert.buttons[0].title isEqualToString:TSAdvancedFindLocalized(@"TeXRootSearch.Confirm.Replace", @"")]
        && [alert.buttons[1].title isEqualToString:TSAdvancedFindLocalized(@"AdvancedFind.Cancel", @"")];
}
static const NSModalResponse ReplaceAnswer = NSAlertFirstButtonReturn, CancelAnswer = NSAlertSecondButtonReturn;

static TSTeXRootSearchWindowController *OpenWindowFinding(BOOL backups, NSString *find, NSString *replace, TSRegexFindOptions options)
{
    TSAdvancedFindController *controller = MakeController();
    controller.settings.findString = find;
    controller.settings.replaceString = replace;
    controller.settings.options = options;
    NSURL *libraryDirectory = [NSURL fileURLWithPath:PathOf(@".sets") isDirectory:YES];
    TSTeXRootSearchWindowController *window = [[TSTeXRootSearchWindowController alloc] initWithFindController:controller
                                                                                                       library:[[TSMultipleReplaceLibrary alloc] initWithDirectory:libraryDirectory]];
    window.replaceAllHandler = ^(TSTeXRootSearchWindowController *c) { [c beginReplaceAll]; };
    window.textViewForFile = ^NSTextView *(TSTeXRootReplaceFile *file) { return DocumentOf(file.file).view; };
    window.documentURLForFile = ^NSURL *(TSTeXRootReplaceFile *file) { return DocumentURLs[file.file.relativePath] ?: file.file.url; };
    window.openTextHandler = ^(NSString *text) { [OpenedTexts addObject:text]; };
    // As a sheet: answered in a later turn of the run loop.
    window.alertPresenter = ^(NSAlert *alert, void (^answer)(NSModalResponse)) {
        [Alerts addObject:alert];
        NSModalResponse response = Answer ? Answer(alert) : (IsConfirmation(alert) ? ReplaceAnswer : NSAlertFirstButtonReturn);
        dispatch_async(dispatch_get_main_queue(), ^{ answer(response); });
    };
    [window openForRootURL:[NSURL fileURLWithPath:PathOf(@"thesis.tex")] environment:Environment() mode:TSTeXRootSearchModeReplace setName:nil];
    window.backupBox.state = backups ? NSControlStateValueOn : NSControlStateValueOff;
    TSTeXRootSearchModel *model = window.model;
    Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project && model.resultGeneration == model.generation && model.canReplaceAll; }, 30);
    return window;
}

static TSTeXRootSearchWindowController *OpenWindow(BOOL backups)
{
    return OpenWindowFinding(backups, @"eq:main", @"eq:central", 0);
}

static BOOL Idle(TSTeXRootSearchWindowController *window)
{
    TSTeXRootSearchModel *model = window.model;
    return !window.replacing && model.activity == TSTeXRootSearchActivityIdle && model.resultGeneration == model.generation;
}

static TSTeXRootSearchFileResult *ResultOf(TSTeXRootSearchModel *model, NSString *relative)
{
    for (TSTeXRootSearchFileResult *file in model.results)
        if ([file.source.file.relativePath isEqualToString:relative])
            return file;
    return nil;
}

static NSString *Replaced(NSString *text) { return [text stringByReplacingOccurrencesOfString:@"eq:main" withString:@"eq:central"]; }

#pragma mark Replace All

static void TestReplaceAll(void)
{
    MakeProject();
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(YES);
    TSTeXRootSearchModel *model = window.model;
    Check(model.numberOfItems == 6 && window.replaceAllButton.enabled, [NSString stringWithFormat:@"listed: %lu matches", (unsigned long)model.numberOfItems]);
    // One match off: "eq:main again" in the open document.
    TSTeXRootSearchFileResult *two = ResultOf(model, @"chapters/two.tex");
    [model setItems:@[two.items[1]] inFile:two included:NO];
    Spin(^BOOL { return model.canReplaceAll; }, 5);
    NSString *one = Read(@"chapters/one.tex"), *thesis = Read(@"thesis.tex"), *conventions = Read(@"auxiliary/conventions.tex");
    NSString *twoText = [Documents[@"chapters/two.tex"].view.string copy];

    // Cancel: nothing.
    Answer = ^NSModalResponse(NSAlert *alert) { return CancelAnswer; };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count == 1 && Idle(window); }, 30);
    NSAlert *confirm = Alerts.firstObject;
    Check([confirm.messageText isEqualToString:@"Replace 5 matches in 4 files?"]
          && [confirm.informativeText isEqualToString:@"3 files that are not open will be changed on the disk. You can’t undo this action."],
          [NSString stringWithFormat:@"the confirmation: %@ / %@", confirm.messageText, confirm.informativeText]);
    // As the Human Interface Guidelines ask: Replace is the first button (the default, on the trailing side) with Return,
    // Cancel the second (on its leading side) with Escape; Replace is not red, since the user chose it.
    Check(IsConfirmation(confirm) && [confirm.buttons[0].title isEqualToString:@"Replace"] && [confirm.buttons[1].title isEqualToString:@"Cancel"],
          [NSString stringWithFormat:@"the buttons in order: Replace, Cancel (%@)", [[confirm.buttons valueForKey:@"title"] componentsJoinedByString:@", "]]);
    Check([confirm.buttons[0].keyEquivalent isEqualToString:@"\r"] && confirm.buttons[0].keyEquivalentModifierMask == 0
          && [confirm.buttons[1].keyEquivalent isEqualToString:@"\e"] && confirm.buttons[1].keyEquivalentModifierMask == 0,
          @"Return presses Replace, Escape presses Cancel");
    Check(!confirm.buttons[0].hasDestructiveAction && !confirm.buttons[1].hasDestructiveAction, @"Replace is not marked destructive");
    Check(confirm.alertStyle == NSAlertStyleWarning, @"the confirmation keeps the warning style");
    Check([Read(@"chapters/one.tex") isEqualToString:one] && [Documents[@"chapters/two.tex"].view.string isEqualToString:twoText] && !window.replacing
          && ![NSFileManager.defaultManager fileExistsAtPath:PathOf(@"TeXShop Backups")], @"Cancel replaces nothing and saves no backup");
    // Escape, the window closing and any other answer but Replace (the first button) replace nothing either.
    for (NSNumber *other in @[@(NSModalResponseCancel), @(NSModalResponseAbort), @(NSModalResponseStop), @(NSModalResponseOK), @(NSAlertThirdButtonReturn)]) {
        [Alerts removeAllObjects];
        Answer = ^NSModalResponse(NSAlert *alert) { return IsConfirmation(alert) ? other.integerValue : NSAlertFirstButtonReturn; };
        [window replaceAll:nil];
        Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 30);
        Check(Alerts.count == 1 && IsConfirmation(Alerts.firstObject) && [Read(@"chapters/one.tex") isEqualToString:one]
              && [Documents[@"chapters/two.tex"].view.string isEqualToString:twoText] && !window.replacing && window.replaceAllButton.enabled,
              [NSString stringWithFormat:@"the answer %ld replaces nothing", (long)other.integerValue]);
    }
    Answer = ^NSModalResponse(NSAlert *alert) { return CancelAnswer; };
    TSAdvancedFindSettings *settings = window.findController.settings;
    Check(settings.recentSearches.count == 0 && settings.replaceHistory.count == 0, @"a cancelled Replace All goes into no recent searches (#94)");

    // Replace.
    Answer = nil;
    [Alerts removeAllObjects];
    __block BOOL lockedMeanwhile = NO, guardedMeanwhile = NO, controlsOff = NO, closeRefused = NO;
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.maximumReplacements = 1; // a part for each replacement
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) {
                NSTextView *view = Documents[@"chapters/two.tex"].view;
                lockedMeanwhile = !view.isEditable;
                guardedMeanwhile = [TSTeXRootReplaceGuard isApplyingToTextStorage:view.textStorage] && [TSTeXRootReplaceGuard locksTextStorage:view.textStorage]
                    && TSTeXRootReplaceGuard.isRunning;
                controlsOff = !window.findField.isEditable && !window.refreshButton.enabled && !window.replaceAllButton.enabled && !window.stopButton.hidden
                    && !window.fileTree.outlineView.enabled && !window.resultsList.tableView.enabled && !window.backupBox.enabled && !window.modeControl.enabled;
                closeRefused = ![(id<NSWindowDelegate>)window windowShouldClose:(NSWindow *)window.window];
            };
        };
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections >= 2; }, 60);
    window.runMade = nil;
    Check(Alerts.count == 1, [NSString stringWithFormat:@"only the confirmation is shown when every file was replaced in (%lu sheets)", (unsigned long)Alerts.count]);
    TSAdvancedFindRecentSearch *noted = settings.recentSearches.firstObject;
    Check(settings.recentSearches.count == 1 && [noted.findString isEqualToString:@"eq:main"] && [noted.replaceString isEqualToString:@"eq:central"]
          && noted.options == 0 && [settings.replaceHistory isEqualToArray:@[@"eq:central"]], @"the replacement made goes into the recent searches (#94)");
    Check([Read(@"chapters/one.tex") isEqualToString:Replaced(one)] && [Read(@"thesis.tex") isEqualToString:Replaced(thesis)]
          && [Read(@"auxiliary/conventions.tex") isEqualToString:Replaced(conventions)], @"the files on the disk are replaced in");
    NSString *expected = [twoText stringByReplacingOccurrencesOfString:@"\\eqref{eq:main}" withString:@"\\eqref{eq:central}"];
    TestDocument *document = Documents[@"chapters/two.tex"];
    Check([document.view.string isEqualToString:expected], [@"the open document is replaced in, the match off left: " stringByAppendingString:document.view.string]);
    Check(lockedMeanwhile && guardedMeanwhile && controlsOff && closeRefused, [NSString stringWithFormat:@"meanwhile: read-only %d, guard %d, controls %d, close refused %d",
                                                                            lockedMeanwhile, guardedMeanwhile, controlsOff, closeRefused]);
    Check(document.view.isEditable && !TSTeXRootReplaceGuard.isRunning && ![TSTeXRootReplaceGuard locksTextStorage:document.view.textStorage]
          && window.findField.isEditable && window.refreshButton.enabled, @"afterwards the document is editable again and the window can be used");
    Check([model.eventMessage isEqualToString:@"Replaced 5 matches in 4 files"] && [window.statusField.stringValue isEqualToString:@"Replaced 5 matches in 4 files"],
          [NSString stringWithFormat:@"the status says what was done: %@", window.statusField.stringValue]);
    TSTeXRootSearchFileResult *twoAfter = ResultOf(model, @"chapters/two.tex");
    Check(model.numberOfItems == 1 && twoAfter.items.count == 1 && ![model isItemIncluded:twoAfter.items[0] inFile:twoAfter] && !model.canReplaceAll,
          @"searched again: the match that was off is the only one, and stays off");
    // The backup: every file as approved, the open document's text too.
    NSArray *folders = [NSFileManager.defaultManager contentsOfDirectoryAtPath:PathOf(@"TeXShop Backups") error:NULL];
    NSString *backup = [@"TeXShop Backups" stringByAppendingPathComponent:folders.firstObject ?: @""];
    Check(folders.count == 1 && [Read([backup stringByAppendingPathComponent:@"chapters/one.tex"]) isEqualToString:one]
          && [Read([backup stringByAppendingPathComponent:@"chapters/two.tex"]) isEqualToString:twoText]
          && [Read([backup stringByAppendingPathComponent:@"thesis.tex"]) isEqualToString:thesis], @"the backup has the files and the open text as approved");
    // One Undo takes the document's replacements back; Redo puts them in again.
    Check(document.undo.canUndo && [document.undo.undoActionName isEqualToString:@"Replace All"], @"one Undo, named Replace All");
    [document.undo undo];
    Check([document.view.string isEqualToString:twoText] && document.undo.canRedo, @"Undo takes the replacements back");
    [document.undo redo];
    Check([document.view.string isEqualToString:expected], @"Redo puts them in again");
}

#pragma mark Show All Lines

/// The text view of one side of a whole change ("Before" or "After").
static NSTextView *_Nullable WholeSide(NSViewController *_Nullable controller, NSString *label)
{
    NSMutableArray<NSView *> *views = controller ? [NSMutableArray arrayWithObject:controller.view] : [NSMutableArray array];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:[NSTextView class]] && [view.accessibilityLabel isEqualToString:label])
            return (NSTextView *)view;
        [views addObjectsFromArray:view.subviews];
    }
    return nil;
}

/// How the `occurrence`-th `piece` (from 0) is marked in a side: "on" (a background), "off" (dimmed, underlined with
/// dots), or "plain".
static NSString *MarkOf(NSTextView *_Nullable view, NSString *piece, NSUInteger occurrence)
{
    NSString *text = view.string ?: @"";
    NSRange range = NSMakeRange(0, 0);
    NSUInteger from = 0;
    for (NSUInteger k = 0; k <= occurrence; k++) {
        range = [text rangeOfString:piece options:0 range:NSMakeRange(from, text.length - from)];
        if (range.location == NSNotFound)
            return @"missing";
        from = NSMaxRange(range);
    }
    NSDictionary *attributes = [view.textStorage attributesAtIndex:range.location effectiveRange:NULL];
    BOOL background = attributes[NSBackgroundColorAttributeName] != nil, dotted = [attributes[NSUnderlineStyleAttributeName] integerValue] != 0;
    return background && !dotted ? @"on" : dotted && !background ? @"off" : !background && !dotted ? @"plain" : @"both";
}

/// The before and after sides of the whole change of an item, as shown.
static NSArray<NSString *> *WholeOf(TSTeXRootSearchWindowController *window, TSTeXRootSearchItem *item, NSTextView *_Nullable *_Nullable before,
                                    NSTextView *_Nullable *_Nullable after)
{
    NSViewController *controller = [window.resultsList wholeChangeViewControllerForRow:[window.resultsList rowOfObject:item]];
    NSTextView *left = WholeSide(controller, @"Before"), *right = WholeSide(controller, @"After");
    if (before)
        *before = left;
    if (after)
        *after = right;
    return @[left.string ?: @"(none)", right.string ?: @"(none)"];
}

/// `lines` stand as whole lines in `text`: somewhere they start where a line starts, and end where a line's contents
/// or the line itself ends (CR, LF, CRLF, NEL, U+2028 and U+2029 alike, never inside a CRLF).
static BOOL HasLines(NSString *text, NSString *lines)
{
    for (NSUInteger from = 0; from <= text.length;) {
        NSRange found = [text rangeOfString:lines options:NSLiteralSearch range:NSMakeRange(from, text.length - from)];
        if (found.location == NSNotFound)
            return NO;
        NSUInteger start = 0, lastEnd = 0, lastContentsEnd = 0;
        [text getLineStart:&start end:NULL contentsEnd:NULL forRange:NSMakeRange(found.location, 0)];
        [text getLineStart:NULL end:&lastEnd contentsEnd:&lastContentsEnd forRange:NSMakeRange(MAX(NSMaxRange(found), (NSUInteger)1) - 1, 0)];
        if (start == found.location && (NSMaxRange(found) == lastEnd || NSMaxRange(found) == lastContentsEnd))
            return YES;
        from = found.location + 1;
    }
    return NO;
}

/// The whole change (⌘Y) shows the whole lines of an item as Replace All leaves them: every match on in them replaced,
/// the matches off left (and dimmed), whichever row it is asked from, the same text as the file after Replace All.
static void TestWholeLines(void)
{
    NSString *head = @"% !TEX root = ../thesis.tex\n";
    struct { NSString *find, *replace; TSRegexFindOptions options; NSString *text; NSArray<NSNumber *> *off; NSArray<NSArray<NSString *> *> *expected; } cases[] = {
        // On, off, on in a line, then a line with one match.
        {@"eq:main", @"eq:central", 0, @"A eq:main B eq:main C eq:main D\nonly eq:main here\nend\n", @[@1],
         @[@[@"A eq:main B eq:main C eq:main D", @"A eq:central B eq:main C eq:central D"], @[@"A eq:main B eq:main C eq:main D", @"A eq:central B eq:main C eq:central D"],
           @[@"A eq:main B eq:main C eq:main D", @"A eq:central B eq:main C eq:central D"], @[@"only eq:main here", @"only eq:central here"]]},
        // Back references, case ignored; the second match off.
        {@"([a-z]+)=([a-z]+)", @"$2=$1", TSRegexFindRegularExpression | TSRegexFindIgnoreCase, @"x=Y p=Q m=N\nsolo=One\n", @[@1],
         @[@[@"x=Y p=Q m=N", @"Y=x p=Q N=m"], @[@"x=Y p=Q m=N", @"Y=x p=Q N=m"], @[@"x=Y p=Q m=N", @"Y=x p=Q N=m"], @[@"solo=One", @"One=solo"]]},
        // A line break replaced joins the next line; the last match off keeps its line break.
        {@",\n", @", ", 0, @"first,\nsecond,\nthird\n", @[@1],
         @[@[@"first,\nsecond,\nthird", @"first, second,\nthird"], @[@"first,\nsecond,\nthird", @"first, second,\nthird"]]},
        // The last line break replaced, and an empty match at the end of the text after it (a thin mark before).
        {@"(?<=a)\\n|\\z", @"X", TSRegexFindRegularExpression, @"a\n", @[],
         @[@[@"a\n\u258F", @"aXX"], @[@"a\n\u258F", @"aXX"]]},
        // An LF put in at the start of a line that follows a lone CR: the two make one CRLF, so the line before is taken in.
        {@"qq", @"\nX", 0, @"a\rqq\n", @[],
         @[@[@"a\rqq", @"a\r\nX"]]},
    };
    for (size_t c = 0; c < sizeof cases / sizeof cases[0]; c++) {
        MakeProject();
        Alerts = [NSMutableArray array];
        Write(@"chapters/lines.tex", [head stringByAppendingString:cases[c].text]);
        TSTeXRootSearchWindowController *window = OpenWindowFinding(NO, cases[c].find, cases[c].replace, cases[c].options);
        TSTeXRootSearchModel *model = window.model;
        TSTeXRootSearchFileResult *lines = ResultOf(model, @"chapters/lines.tex");
        NSArray<NSArray<NSString *> *> *expected = cases[c].expected;
        Check(lines.items.count == expected.count, [NSString stringWithFormat:@"case %zu: %lu matches", c, (unsigned long)lines.items.count]);
        if (lines.items.count != expected.count)
            continue;
        NSMutableArray<TSTeXRootSearchItem *> *off = [NSMutableArray array];
        for (NSNumber *k in cases[c].off)
            [off addObject:lines.items[k.unsignedIntegerValue]];
        [model setItems:off inFile:lines included:NO];
        [window updateFromModel];
        NSMutableArray<NSString *> *shownAfter = [NSMutableArray array];
        for (NSUInteger k = 0; k < lines.items.count; k++) {
            NSArray<NSString *> *shown = WholeOf(window, lines.items[k], NULL, NULL);
            [shownAfter addObject:shown[1]];
            Check([shown isEqualToArray:expected[k]], [NSString stringWithFormat:@"case %zu, item %lu (%@): the whole lines before and after: %@ / %@",
                                                       c, (unsigned long)k, [cases[c].off containsObject:@(k)] ? @"off" : @"on", shown[0], shown[1]]);
        }
        if (c == 0) {
            // Asked from the row that is off: the matches on are marked, the one off is dimmed, before and after.
            NSTextView *before = nil, *after = nil;
            WholeOf(window, lines.items[1], &before, &after);
            NSString *marks = [@[MarkOf(before, @"eq:main", 0), MarkOf(before, @"eq:main", 1), MarkOf(before, @"eq:main", 2),
                                 MarkOf(after, @"eq:central", 0), MarkOf(after, @"eq:main", 0), MarkOf(after, @"eq:central", 1),
                                 MarkOf(after, @" B ", 0)] componentsJoinedByString:@" "];
            Check([marks isEqualToString:@"on off on on off on plain"], [@"the marks of the matches on and off: " stringByAppendingString:marks]);
        }
        // Replace All: the file has the lines the whole change showed.
        [window replaceAll:nil];
        Spin(^BOOL { return Idle(window) && model.numberOfCollections >= 2; }, 60);
        NSString *replaced = Read(@"chapters/lines.tex");
        for (NSString *after in shownAfter)
            Check(HasLines(replaced, after), [NSString stringWithFormat:@"case %zu: Replace All leaves the lines shown: %@ in %@", c, after, replaced]);
    }
}

#pragma mark Checks 1 and 2

static void TestChecks(void)
{
    // Check 1: a file changed after the list was made.
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    NSUInteger collections = model.numberOfCollections;
    Write(@"chapters/three.tex", @"% !TEX root = ../thesis.tex\nnow eq:main here\n");
    NSString *one = Read(@"chapters/one.tex");
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window) && model.numberOfCollections > collections; }, 30);
    Check(Alerts.count == 1 && [Alerts[0].messageText isEqualToString:@"Nothing was replaced"]
          && [Alerts[0].informativeText isEqualToString:@"chapters/three.tex changed. The list was made again."] && [Read(@"chapters/one.tex") isEqualToString:one],
          [NSString stringWithFormat:@"check 1: a file without a match changed: %@ / %@", Alerts.firstObject.messageText, Alerts.firstObject.informativeText]);
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    Check(model.numberOfItems == 7, @"check 1: the list is made again, with the new match");

    // Check 1: a file added, and an open document edited.
    [Alerts removeAllObjects];
    Write(@"chapters/four.tex", @"% !TEX root = ../thesis.tex\nfour\n");
    NSTextStorage *storage = Documents[@"chapters/two.tex"].view.textStorage;
    [storage replaceCharactersInRange:NSMakeRange(storage.length, 0) withString:@"typed"];
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 30);
    Check(Alerts.count == 1 && [Alerts[0].informativeText isEqualToString:@"chapters/two.tex and chapters/four.tex changed. The list was made again."],
          [@"check 1: a file added and an open document edited: " stringByAppendingString:Alerts.firstObject.informativeText ?: @""]);

    // Check 2: a file changed while the confirmation is shown.
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    [Alerts removeAllObjects];
    one = Read(@"chapters/one.tex");
    NSString *thesis = Read(@"thesis.tex");
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (alert.buttons.count > 1) {
            Write(@"auxiliary/conventions.tex", @"% !TEX root = ../thesis.tex\nchanged meanwhile\n");
            return ReplaceAnswer;
        }
        return NSAlertFirstButtonReturn;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 30);
    Answer = nil;
    Check(Alerts.count == 2 && [Alerts[1].informativeText isEqualToString:@"auxiliary/conventions.tex changed. The list was made again."]
          && [Read(@"chapters/one.tex") isEqualToString:one] && [Read(@"thesis.tex") isEqualToString:thesis],
          [@"check 2: a change while the confirmation is shown: nothing is replaced: " stringByAppendingString:Alerts.lastObject.informativeText ?: @""]);

    // Stopped during check 1: nothing is shown.
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    [Alerts removeAllObjects];
    [window replaceAll:nil];
    Check(window.replacing && !window.stopButton.hidden, @"■ is shown while Replace All checks the files");
    [window cancelOperation:nil];
    Spin(^BOOL { return NO; }, 0.5);
    Check(!window.replacing && Alerts.count == 0 && [Read(@"chapters/one.tex") isEqualToString:one], @"Escape during check 1: no sheet, nothing replaced");
}

#pragma mark An open document saved

/// Saving a document safely writes a new file, which has another identity.
static void Save(NSString *relative)
{
    [Documents[relative].view.string writeToFile:PathOf(relative) atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

/// An open document replaced in is saved afterwards (TeXShop autosaves it in place), then the files are searched
/// again with other conditions and a match turned off: the next Replace All goes on, as the document's text is the one
/// listed (6.00 RC6, #45). An open document edited after its save is still a change.
static void TestSavedOpenDocument(void)
{
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TestDocument *two = Documents[@"chapters/two.tex"];
    [window replaceAll:nil];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections >= 2 && ![two.view.string containsString:@"eq:main"]; }, 60);
    Check(Alerts.count == 1 && [Read(@"chapters/one.tex") containsString:@"eq:central"], @"saved document: the first Replace All replaces");
    id before = Identity(@"chapters/two.tex");
    Save(@"chapters/two.tex");
    Check(before && ![Identity(@"chapters/two.tex") isEqual:before], @"saved document: the save gives the file another identity");

    // Other conditions: searched again, and the files are not collected again.
    NSUInteger collections = model.numberOfCollections;
    model.findString = @"eq:central";
    model.replaceString = @"eq:third";
    Spin(^BOOL { return Idle(window) && model.canReplaceAll && model.numberOfItems == 6; }, 30);
    TSTeXRootSearchFileResult *result = ResultOf(model, @"chapters/two.tex");
    Check(model.numberOfCollections == collections && result.items.count == 2, @"saved document: searched again with the list made before the save");
    if (result.items.count == 2)
        [model setItems:@[result.items[1]] inFile:result included:NO];
    Spin(^BOOL { return model.canReplaceAll; }, 5);
    [Alerts removeAllObjects];
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window) && model.numberOfCollections > collections; }, 60);
    Check(Alerts.count == 1 && [Alerts[0].messageText isEqualToString:@"Replace 5 matches in 4 files?"],
          [NSString stringWithFormat:@"saved document: the second Replace All is confirmed, not refused: %@ / %@", Alerts.firstObject.messageText, Alerts.firstObject.informativeText]);
    Check([two.view.string containsString:@"\\eqref{eq:third}"] && [two.view.string containsString:@"eq:central again"]
          && [Read(@"chapters/one.tex") containsString:@"eq:third"], [@"saved document: replaced in, the match off left: " stringByAppendingString:two.view.string]);

    // Saved again and listed with its new identity kept: found and checked as before.
    Save(@"chapters/two.tex");
    collections = model.numberOfCollections;
    model.findString = @"eq:";
    model.replaceString = @"EQ:";
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    [Alerts removeAllObjects];
    NSTextStorage *storage = two.view.textStorage;
    [storage replaceCharactersInRange:NSMakeRange(storage.length, 0) withString:@"typed"];
    NSString *one = Read(@"chapters/one.tex");
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window) && model.numberOfCollections > collections; }, 60);
    Check(Alerts.count == 1 && [Alerts[0].informativeText isEqualToString:@"chapters/two.tex changed. The list was made again."] && [Read(@"chapters/one.tex") isEqualToString:one],
          [@"saved document: typed in after the save, it is a change: " stringByAppendingString:Alerts.firstObject.informativeText ?: @""]);
}

/// A document open on a file outside the root's folder that is a hard link of a file of the project: the file is
/// listed as a file on the disk (only searched while it has two names), never as the document. Saved apart, the file
/// is replaced on the disk, not in the document.
static void TestHardLinkWrittenApart(void)
{
    MakeProject();
    NSString *outside = [NSString stringWithFormat:@"../%@-outside.tex", NSUUID.UUID.UUIDString];
    Write(outside, [NSString stringWithFormat:@"%% !TEX root = %@\nsee eq:main outside\n", PathOf(@"thesis.tex")]);
    link(PathOf(outside).fileSystemRepresentation, PathOf(@"chapters/link.tex").fileSystemRepresentation);
    TestDocument *document = Open(outside);
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TSTeXRootSearchFileResult *linked = ResultOf(model, @"chapters/link.tex");
    Check(!document.identifier && linked && !linked.source.isOpenDocument && linked.source.searchOnlyReason == TSTeXRootSearchOnlyReasonHardLink,
          @"hard link: the linked file is read from the disk and only searched");
    Save(outside);
    Check(![Identity(outside) isEqual:Identity(@"chapters/link.tex")], @"hard link: written apart");
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections > collections && model.canReplaceAll; }, 30);
    TSTeXRootSearchFileResult *link = ResultOf(model, @"chapters/link.tex");
    Check(!link.source.isOpenDocument && !document.identifier && !DocumentOf(link.source.file),
          @"hard link written apart: the linked file is read from the disk, and the document is not taken for it");
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window) && model.numberOfCollections > collections + 1; }, 60);
    Check([Read(@"chapters/link.tex") containsString:@"eq:central"] && [document.view.string containsString:@"eq:main"],
          [@"hard link written apart: the file is replaced in, not the document: " stringByAppendingString:document.view.string]);
    [NSFileManager.defaultManager removeItemAtPath:PathOf(outside) error:NULL];
}

/// An open document saved while check 1 collects the files, after its file was identified and before the folder is
/// listed: its text is the one listed, so Replace All goes on to the confirmation.
static void TestSavedDuringCheck(void)
{
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    id before = Identity(@"chapters/two.tex");
    __block BOOL saved = NO;
    BeforeListing = ^{
        dispatch_sync(dispatch_get_main_queue(), ^{ Save(@"chapters/two.tex"); });
        saved = YES;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 60);
    BeforeListing = nil;
    Check(saved && ![Identity(@"chapters/two.tex") isEqual:before], @"saved during check 1: saved after the file was identified");
    Check([Alerts.firstObject.messageText hasPrefix:@"Replace "], [NSString stringWithFormat:@"saved during check 1: confirmed, not refused: %@ / %@",
                                                                   Alerts.firstObject.messageText, Alerts.firstObject.informativeText]);
}

/// Another name of an open document's file in the folder (a hard link), written apart by a save, and a new name of the
/// file saved: the listed name of the saved file is the document's, and the old file, changed on the disk, is only that
/// file. Replacing in it alone changes it on the disk, not the document.
static void TestHardLinksInFolder(void)
{
    MakeProject();
    link(PathOf(@"chapters/two.tex").fileSystemRepresentation, PathOf(@"chapters/original.tex").fileSystemRepresentation);
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TestDocument *two = Documents[@"chapters/two.tex"];
    Save(@"chapters/two.tex");
    link(PathOf(@"chapters/two.tex").fileSystemRepresentation, PathOf(@"chapters/aaa.tex").fileSystemRepresentation);
    Write(@"chapters/original.tex", @"% !TEX root = ../thesis.tex\nCLOSED eq:main disk text\n");
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections > collections && model.canReplaceAll; }, 30);
    TSTeXRootSearchFileResult *original = ResultOf(model, @"chapters/original.tex"), *result = ResultOf(model, @"chapters/two.tex");
    Check(original && !original.source.isOpenDocument && !DocumentOf(original.source.file) && result.source.isOpenDocument
          && DocumentOf(result.source.file) == two && !ResultOf(model, @"chapters/aaa.tex"),
          @"hard links in the folder: two.tex is the document's, original.tex the disk's, aaa.tex not listed");
    NSMutableArray<TSTeXRootProjectFile *> *others = [NSMutableArray array];
    for (TSTeXRootProjectFile *file in model.project.files)
        if (![file.relativePath isEqualToString:@"chapters/original.tex"])
            [others addObject:file];
    [model setFiles:others included:NO];
    Spin(^BOOL { return model.canReplaceAll; }, 5);
    NSString *text = [two.view.string copy];
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window) && model.numberOfCollections > collections + 1; }, 60);
    Check([Read(@"chapters/original.tex") containsString:@"CLOSED eq:central"] && [two.view.string isEqualToString:text],
          [NSString stringWithFormat:@"hard links in the folder: original.tex is replaced on the disk, the document is left: %@", Alerts.firstObject.informativeText]);
}

/// Two names of one file open in two documents, after one was saved: one name is listed, shown by both documents, so
/// it is only searched.
static void TestTwoNamesOpen(void)
{
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    Save(@"chapters/two.tex");
    link(PathOf(@"chapters/two.tex").fileSystemRepresentation, PathOf(@"chapters/aaa.tex").fileSystemRepresentation);
    Open(@"chapters/aaa.tex");
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections > collections; }, 30);
    TSTeXRootSearchFileResult *result = ResultOf(model, @"chapters/aaa.tex");
    Check(result && !ResultOf(model, @"chapters/two.tex") && DocumentsOf(result.source.file).count == 2
          && result.source.searchOnlyReason == TSTeXRootSearchOnlyReasonOpenTwice,
          [NSString stringWithFormat:@"two names open: one is listed, shown by both documents, only searched (%lu documents)",
                                     (unsigned long)DocumentsOf(result.source.file).count]);
}

/// While the files are collected, an open document is saved, which writes it apart from another name of its file in
/// the folder, and that other file gets a text of its own: it is not taken for the document.
static void TestHardLinkWrittenApartWhileCollecting(void)
{
    MakeProject();
    link(PathOf(@"chapters/two.tex").fileSystemRepresentation, PathOf(@"chapters/aaa.tex").fileSystemRepresentation);
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    __block BOOL saved = NO;
    BeforeListing = ^{
        dispatch_sync(dispatch_get_main_queue(), ^{
            Save(@"chapters/two.tex");
            Write(@"chapters/aaa.tex", @"a file of its own, naming no root\n");
        });
        saved = YES;
    };
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections > collections; }, 30);
    BeforeListing = nil;
    TSTeXRootSearchFileResult *result = ResultOf(model, @"chapters/two.tex");
    Check(saved && !ResultOf(model, @"chapters/aaa.tex") && result.source.isOpenDocument && result.items.count == 2,
          @"written apart while collecting: aaa.tex is not listed with the document's text, two.tex is the document's");
}

/// The open root saved while check 1 collects the files: the files that name it still do.
static void TestRootSavedDuringCheck(void)
{
    MakeProject();
    Open(@"thesis.tex");
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    id before = Identity(@"thesis.tex");
    __block BOOL saved = NO;
    BeforeListing = ^{
        dispatch_sync(dispatch_get_main_queue(), ^{ Save(@"thesis.tex"); });
        saved = YES;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 60);
    BeforeListing = nil;
    Check(saved && ![Identity(@"thesis.tex") isEqual:before] && [Alerts.firstObject.messageText hasPrefix:@"Replace "],
          [NSString stringWithFormat:@"root saved during check 1: confirmed, not refused: %@ / %@", Alerts.firstObject.messageText, Alerts.firstObject.informativeText]);
}

/// The root and another name of it (a hard link), and a file that names that other name: the root is saved while the
/// files are collected, which writes the two names apart. The file that names the old name no longer belongs, and the
/// old name, which names the root by its path, now belongs as a file of its own.
static void TestRootLinkWrittenApartWhileCollecting(void)
{
    MakeProject();
    Write(@"thesis.tex", @"% !TEX root = thesis.tex\nroot eq:main\n");
    Open(@"thesis.tex");
    link(PathOf(@"thesis.tex").fileSystemRepresentation, PathOf(@"old-root.tex").fileSystemRepresentation);
    Write(@"chapters/old-child.tex", @"% !TEX root = ../old-root.tex\nold child eq:main\n");
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    Check(ResultOf(model, @"chapters/old-child.tex") != nil && ResultOf(model, @"old-root.tex") == nil,
          @"root link: the file naming the other name belongs before the save");
    NSString *text = [Documents[@"thesis.tex"].view.string copy];
    __block BOOL saved = NO;
    BeforeListing = ^{
        dispatch_sync(dispatch_get_main_queue(), ^{ Save(@"thesis.tex"); });
        saved = YES;
    };
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return saved && Idle(window) && model.numberOfCollections > collections; }, 30);
    BeforeListing = nil;
    Check(![Identity(@"thesis.tex") isEqual:Identity(@"old-root.tex")] && [Documents[@"thesis.tex"].view.string isEqual:text],
          @"root link: the save writes the two names apart and keeps the text");
    Check(ResultOf(model, @"chapters/old-child.tex") == nil, @"root link: the file naming the old name no longer belongs");
    Check(ResultOf(model, @"old-root.tex") != nil, @"root link: the old name, which names the root, belongs");
}

/// The identity of the root, as check 2 reads it last: the root is saved right after, when a save is armed.
static IMP ReadRootIdentity;
static BOOL SaveRootAfterRead;
static NSUInteger RootReads;
static id ReadRootIdentityThenSave(id self, SEL selector)
{
    id identity = ((id (*)(id, SEL))ReadRootIdentity)(self, selector);
    if (SaveRootAfterRead && ++RootReads == 2) {   // the read at the end of collecting, not the one at the start
        SaveRootAfterRead = NO;
        dispatch_sync(dispatch_get_main_queue(), ^{ Save(@"thesis.tex"); });
    }
    return identity;
}

/// As TestRootLinkWrittenApartWhileCollecting, but the root is saved after check 2 has read its identity the last
/// time: no file is replaced in, as a file of the plan may name the root's other name, which no longer is the root.
static void TestRootLinkWrittenApartAfterCheck(void)
{
    MakeProject();
    Write(@"thesis.tex", @"% !TEX root = thesis.tex\nroot eq:main\n");
    Open(@"thesis.tex");
    link(PathOf(@"thesis.tex").fileSystemRepresentation, PathOf(@"old-root.tex").fileSystemRepresentation);
    Write(@"chapters/old-child.tex", @"% !TEX root = ../old-root.tex\nold child eq:main\n");
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    Check(ResultOf(window.model, @"chapters/old-child.tex") != nil, @"root link after check 2: the file naming the other name belongs");
    NSString *child = Read(@"chapters/old-child.tex"), *one = Read(@"chapters/one.tex");
    id before = Identity(@"thesis.tex");
    Method method = class_getInstanceMethod(TSTeXRootProjectCollector.class, NSSelectorFromString(@"currentRootIdentifier"));
    ReadRootIdentity = method_setImplementation(method, (IMP)ReadRootIdentityThenSave);
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (!IsConfirmation(alert))
            return NSAlertFirstButtonReturn;
        RootReads = 0;
        SaveRootAfterRead = YES;
        return ReplaceAnswer;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    method_setImplementation(method, ReadRootIdentity);
    SaveRootAfterRead = NO;
    Answer = nil;
    Check(![Identity(@"thesis.tex") isEqual:before], @"root link after check 2: the root was saved");
    Check([Read(@"chapters/old-child.tex") isEqual:child] && [Read(@"chapters/one.tex") isEqual:one],
          @"root link after check 2: no file is replaced in");
}

typedef NS_ENUM(NSInteger, RootChange) {
    RootSaved,               // the root saved; the later document names it by its path
    RootSavedFromItsLink,    // the root saved; the later document names another name of it (a hard link)
    RootMoved,               // the root moved away
    RootLinkRemoved,         // the other name (a hard link) the later document names removed
    RootSymbolicLinkMoved,   // the symbolic link the later document names pointed to another file
};

/// The root, open, is changed on the disk while the open documents are replaced in, after chapters/two.tex has
/// begun. A later open document that no longer belongs then is not replaced in; when it still belongs (the root only
/// saved), every document is replaced in.
static void TestRootChangedBetweenOpenDocuments(RootChange change)
{
    MakeProject();
    Write(@"thesis.tex", @"% !TEX root = thesis.tex\nroot without matches\n");
    Open(@"thesis.tex");
    NSString *named = change == RootSaved || change == RootMoved ? @"thesis.tex" : @"old-root.tex";
    if (change == RootSymbolicLinkMoved) {
        Write(@"different.tex", @"another file, which names no root\n");
        symlink("thesis.tex", PathOf(@"old-root.tex").fileSystemRepresentation);
    } else if (![named isEqualToString:@"thesis.tex"]) {
        link(PathOf(@"thesis.tex").fileSystemRepresentation, PathOf(@"old-root.tex").fileSystemRepresentation);
    }
    Write(@"chapters/zzz-child.tex", [NSString stringWithFormat:@"%% !TEX root = ../%@\nlater child eq:main\n", named]);
    TestDocument *child = Open(@"chapters/zzz-child.tex");
    NSString *before = [child.view.string copy];
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    NSString *label = [NSString stringWithFormat:@"root changed between documents (%ld)", (long)change];
    Check(ResultOf(window.model, @"chapters/zzz-child.tex").source.isOpenDocument, [label stringByAppendingString:@": the later child belongs"]);
    __block BOOL changed = NO;
    __block TSTeXRootReplaceRun *made = nil;
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        made = run;
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            if (changed || applier.textView != Documents[@"chapters/two.tex"].view)
                return;
            changed = YES;
            switch (change) {
                case RootSaved:
                case RootSavedFromItsLink:
                    Save(@"thesis.tex");
                    break;
                case RootMoved:
                    rename(PathOf(@"thesis.tex").fileSystemRepresentation, PathOf(@"moved-root.tex").fileSystemRepresentation);
                    break;
                case RootLinkRemoved:
                    unlink(PathOf(@"old-root.tex").fileSystemRepresentation);
                    break;
                case RootSymbolicLinkMoved:
                    unlink(PathOf(@"old-root.tex").fileSystemRepresentation);
                    symlink("different.tex", PathOf(@"old-root.tex").fileSystemRepresentation);
                    break;
            }
        };
    };
    [window beginReplaceAll];
    Spin(^BOOL { return changed && Idle(window) && Alerts.count >= 2; }, 60);
    window.runMade = nil;
    made.applierMade = nil;
    TSTeXRootReplaceReport *report = [made valueForKey:@"report"];
    Check(changed && [Documents[@"chapters/two.tex"].view.string containsString:@"eq:central"],
          [label stringByAppendingString:@": the document begun is replaced in"]);
    if (change == RootSaved)
        Check(![child.view.string isEqual:before] && report.allApplied,
              [NSString stringWithFormat:@"%@: the child, which still belongs, is replaced in (%@)", label, child.view.string]);
    else
        Check([child.view.string isEqual:before] && !report.allApplied,
              [NSString stringWithFormat:@"%@: the child, which no longer belongs, is not replaced in (%@)", label, child.view.string]);
}

/// The root a file names is read in its whole text (the old "%SourceDoc " may be at its end): while Replace All
/// runs, never on the main thread, so that a long open document does not hold it.
static IMP ReadSpecifier;
static BOOL WatchMainReads;
static NSUInteger MainReads;
static id ReadSpecifierCounted(id self, SEL selector, NSString *source, BOOL allowingSourceDoc)
{
    if (WatchMainReads && NSThread.isMainThread)
        MainReads++;
    return ((id (*)(id, SEL, NSString *, BOOL))ReadSpecifier)(self, selector, source, allowingSourceDoc);
}

static void TestRootNotReadOnMainThread(void)
{
    MakeProject();
    TestDocument *two = Documents[@"chapters/two.tex"];
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    Method method = class_getClassMethod(TSRootFileResolver.class, @selector(specifierInSource:allowingSourceDoc:));
    ReadSpecifier = method_setImplementation(method, (IMP)ReadSpecifierCounted);
    MainReads = 0;
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (!IsConfirmation(alert))
            return NSAlertFirstButtonReturn;
        WatchMainReads = YES;
        return ReplaceAnswer;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    WatchMainReads = NO;
    method_setImplementation(method, ReadSpecifier);
    Answer = nil;
    Check([two.view.string containsString:@"eq:central"] && MainReads == 0,
          [NSString stringWithFormat:@"the root an open document names is not read on the main thread while replacing (%lu)", (unsigned long)MainReads]);
}

/// A file of the project open, and a hard link of it outside the root's folder: the document is saved, which writes
/// them apart, then the link is opened. The two documents show two files, so neither is taken for the other, nor for
/// a file open twice.
static void TestHardLinkOpenedAfterSave(void)
{
    MakeProject();
    NSString *outside = [NSString stringWithFormat:@"../%@-outside.tex", NSUUID.UUID.UUIDString];
    link(PathOf(@"chapters/two.tex").fileSystemRepresentation, PathOf(outside).fileSystemRepresentation);
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TestDocument *two = Documents[@"chapters/two.tex"];
    Save(@"chapters/two.tex");
    Write(outside, @"another text, which names no root\n");
    TestDocument *other = Open(outside);
    Check(![Identity(outside) isEqual:Identity(@"chapters/two.tex")], @"hard link opened after the save: written apart");
    NSUInteger collections = model.numberOfCollections;
    [model collect];
    Spin(^BOOL { return Idle(window) && model.numberOfCollections > collections; }, 30);
    TSTeXRootSearchFileResult *result = ResultOf(model, @"chapters/two.tex");
    NSArray<TestDocument *> *documents = DocumentsOf(result.source.file);
    Check(documents.count == 1 && documents.firstObject == two && result.source.isOpenDocument
          && result.source.searchOnlyReason == TSTeXRootSearchOnlyReasonNone && ![other.identifier isEqual:two.identifier],
          [NSString stringWithFormat:@"hard link opened after the save: two.tex is shown by its own document only (%lu documents, reason %ld)",
                                     (unsigned long)documents.count, (long)result.source.searchOnlyReason]);
    [NSFileManager.defaultManager removeItemAtPath:PathOf(outside) error:NULL];
}

/// A collector given texts and the handler of their identities.
static TSTeXRootProjectCollector *Collector(NSArray<TSTeXRootOpenText *> *texts, NSUInteger *handled)
{
    TSTeXRootProjectCollector *collector = [[TSTeXRootProjectCollector alloc] initWithRootURL:[NSURL fileURLWithPath:PathOf(@"thesis.tex")] codec:Codec()
                                                                              allowsSourceDoc:NO jobNameToken:@"\\jobname"];
    [collector setOpenTexts:texts identitiesHandler:^{ (*handled)++; }];
    return collector;
}

static TSTeXRootOpenText *Text(NSString *relative, id<NSObject, NSCopying> identifier)
{
    return [[TSTeXRootOpenText alloc] initWithURL:[NSURL fileURLWithPath:PathOf(relative)] text:Read(relative) identifier:identifier];
}

static NSDictionary<NSString *, TSTeXRootProjectFile *> *FilesOf(TSTeXRootProject *project)
{
    NSMutableDictionary<NSString *, TSTeXRootProjectFile *> *files = [NSMutableDictionary dictionary];
    for (TSTeXRootProjectFile *file in project.files)
        files[file.relativePath] = file;
    return files;
}

/// The identity a collector gives an open document's file: the one given, kept after a save; the one it has now when
/// none was given, or when another file of the project has the one given (a file system that numbers files again,
/// two documents given the same). The identities are taken on the main thread, not those of a cancelled collection
/// nor those of an older one after a newer.
static void TestKeptIdentities(void)
{
    MakeProject();
    NSData *kept = [@"kept identity" dataUsingEncoding:NSUTF8StringEncoding];
    TSTeXRootOpenText *keptText = Text(@"chapters/two.tex", kept), *rootText = Text(@"thesis.tex", nil);
    TSTeXRootOpenText *taken = Text(@"chapters/one.tex", Identity(@"chapters/three.tex"));
    NSUInteger handled = 0;
    TSTeXRootProjectCollector *collector = Collector(@[keptText, rootText, taken], &handled);
    NSDictionary<NSString *, TSTeXRootProjectFile *> *files = FilesOf([collector collect]);
    Check(handled == 0, @"identities: not taken on the collecting thread");
    Spin(^BOOL { return handled > 0; }, 5);
    Check(handled == 1, @"identities: taken once, on the main thread");
    Check([files[@"chapters/two.tex"].identifier isEqual:kept] && files[@"chapters/two.tex"].isOpen && [keptText.identifier isEqual:kept],
          @"identities: an open document's file keeps the identity given");
    Check([files[@"thesis.tex"].identifier isEqual:Identity(@"thesis.tex")] && [rootText.identifier isEqual:Identity(@"thesis.tex")] && files[@"thesis.tex"].isOpen,
          @"identities: none given: the one the file has now");
    Check([files[@"chapters/one.tex"].identifier isEqual:Identity(@"chapters/one.tex")] && [taken.identifier isEqual:Identity(@"chapters/one.tex")]
          && [files[@"chapters/three.tex"].identifier isEqual:Identity(@"chapters/three.tex")],
          @"identities: one that a file on the disk has is not kept");

    // Two documents given the same identity: neither keeps it.
    TSTeXRootOpenText *first = Text(@"chapters/one.tex", kept), *second = Text(@"auxiliary/conventions.tex", kept);
    handled = 0;
    files = FilesOf([Collector(@[first, second], &handled) collect]);
    Check([files[@"chapters/one.tex"].identifier isEqual:Identity(@"chapters/one.tex")] && [first.identifier isEqual:Identity(@"chapters/one.tex")]
          && [files[@"auxiliary/conventions.tex"].identifier isEqual:Identity(@"auxiliary/conventions.tex")]
          && [second.identifier isEqual:Identity(@"auxiliary/conventions.tex")], @"identities: one given twice is kept by neither");
    Spin(^BOOL { return handled > 0; }, 5);

    // An older collection ending after a newer one, and a cancelled one: their identities are not taken.
    NSUInteger older = 0, newer = 0, cancelled = 0;
    TSTeXRootProjectCollector *olderCollector = Collector(@[Text(@"chapters/two.tex", nil)], &older);
    TSTeXRootProjectCollector *newerCollector = Collector(@[Text(@"chapters/two.tex", nil)], &newer);
    TSTeXRootProjectCollector *cancelledCollector = Collector(@[Text(@"chapters/two.tex", nil)], &cancelled);
    [cancelledCollector cancel];
    Check([cancelledCollector collect] == nil, @"identities: a cancelled collection gives nothing");
    [newerCollector collect];
    Spin(^BOOL { return newer > 0; }, 5);
    [olderCollector collect];
    Spin(^BOOL { return NO; }, 0.3);
    Check(newer == 1 && older == 0 && cancelled == 0, [NSString stringWithFormat:@"identities: newer taken %lu, older %lu, cancelled %lu",
                                                                              (unsigned long)newer, (unsigned long)older, (unsigned long)cancelled]);
}

#pragma mark Failures and stops

static void TestFailures(void)
{
    // A file that cannot be written: nothing after it; the report.
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    NSString *twoText = [Documents[@"chapters/two.tex"].view.string copy];
    window.runMade = ^(TSTeXRootReplaceRun *run) { run.writer.failsCopyingAttributes = YES; };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    window.runMade = nil;
    NSAlert *report = Alerts.lastObject;
    Check(Alerts.count == 2 && [report.messageText isEqualToString:@"Nothing was replaced"]
          && [report.informativeText isEqualToString:@"Not replaced: thesis.tex (its permissions or other attributes could not be kept), auxiliary/conventions.tex (not reached), "
                                                    @"chapters/one.tex (not reached), and chapters/two.tex (not reached)"]
          && [Documents[@"chapters/two.tex"].view.string isEqualToString:twoText],
          [NSString stringWithFormat:@"a file that cannot be written: %@ / %@", report.messageText, report.informativeText]);

    // A backup that cannot be saved: nothing is replaced.
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    [Alerts removeAllObjects];
    window.backupBox.state = NSControlStateValueOn;
    [NSFileManager.defaultManager createDirectoryAtPath:PathOf(@"TeXShop Backups") withIntermediateDirectories:YES attributes:nil error:NULL];
    chmod(PathOf(@"TeXShop Backups").fileSystemRepresentation, 0555);
    NSString *one = Read(@"chapters/one.tex");
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    chmod(PathOf(@"TeXShop Backups").fileSystemRepresentation, 0755);
    Check(Alerts.count == 2 && [Alerts[1].messageText isEqualToString:@"The backup could not be saved"] && [Alerts[1].informativeText hasSuffix:@"Nothing was replaced."]
          && [Read(@"chapters/one.tex") isEqualToString:one], [@"a backup that cannot be saved: " stringByAppendingString:Alerts.lastObject.informativeText ?: @""]);

    // Stopped in the open document: what is in is taken back; the files on the disk stay replaced.
    window.backupBox.state = NSControlStateValueOff;
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    [Alerts removeAllObjects];
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.maximumReplacements = 1;
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) { [window stop:nil]; };
        };
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    window.runMade = nil;
    report = Alerts.lastObject;
    TestDocument *document = Documents[@"chapters/two.tex"];
    Check([document.view.string isEqualToString:twoText] && [Read(@"chapters/one.tex") isEqualToString:Replaced(one)]
          && [report.messageText isEqualToString:@"Some files could not be replaced in"] && [report.informativeText containsString:@"Not replaced: chapters/two.tex (stopped)"]
          && [report.informativeText hasPrefix:@"Replaced: "], [NSString stringWithFormat:@"stopped in the open document: %@ / %@", report.messageText, report.informativeText]);
    Check(!document.undo.canUndo && document.view.isEditable, @"stopped: no Undo left behind, the document editable again");

    // Something else changes the open document meanwhile: partly replaced, the original text can be opened.
    MakeProject();
    Alerts = [NSMutableArray array];
    OpenedTexts = [NSMutableArray array];
    window = OpenWindow(NO);
    model = window.model;
    document = Documents[@"chapters/two.tex"];
    twoText = [document.view.string copy];
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.maximumReplacements = 1;
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) {
                [document.view.textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"Z"];
            };
        };
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    window.runMade = nil;
    report = Alerts.lastObject;
    Check([report.informativeText containsString:@"Partly replaced: chapters/two.tex (its text was changed meanwhile)"] && report.buttons.count == 2
          && [report.buttons[1].title isEqualToString:@"Open the Original Text in a New Document"] && [document.view.string hasPrefix:@"Z"] && !document.undo.canUndo,
          [NSString stringWithFormat:@"changed meanwhile: %@", report.informativeText]);
    // The report's second button opens the text as approved.
    [Alerts removeAllObjects];
    Answer = ^NSModalResponse(NSAlert *alert) { return IsConfirmation(alert) ? ReplaceAnswer : NSAlertSecondButtonReturn; }; // Replace, then the report's second button
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.maximumReplacements = 1;
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) { [document.view.textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"Y"]; };
        };
    };
    NSString *approved = [document.view.string copy];
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    window.runMade = nil;
    Answer = nil;
    Check(OpenedTexts.count == 1 && [OpenedTexts.firstObject isEqualToString:approved], @"\"Open the Original Text in a New Document\" opens the text as approved");
}

#pragma mark A file that cannot be written

static void SetLocked(NSString *relative, BOOL readOnly, BOOL immutable)
{
    [NSFileManager.defaultManager setAttributes:@{NSFileImmutable: @NO} ofItemAtPath:PathOf(relative) error:NULL];
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: readOnly ? @0444 : @0644} ofItemAtPath:PathOf(relative) error:NULL];
    if (immutable)
        [NSFileManager.defaultManager setAttributes:@{NSFileImmutable: @YES} ofItemAtPath:PathOf(relative) error:NULL];
}

static void TestNotWritableOpenDocument(void)
{
    // An open document whose file is read only, or locked (as the Finder and the document's Lock do), is search only
    // like a file that is not open: Replace All leaves it as it is.
    for (NSUInteger variant = 0; variant < 2; variant++) {
        MakeProject();
        Alerts = [NSMutableArray array];
        SetLocked(@"chapters/two.tex", variant == 0, variant == 1);
        TSTeXRootSearchWindowController *window = OpenWindow(NO);
        TSTeXRootSearchModel *model = window.model;
        TestDocument *two = Documents[@"chapters/two.tex"];
        NSString *twoText = [two.view.string copy];
        TSTeXRootSearchFileResult *result = ResultOf(model, @"chapters/two.tex");
        Check(result.searchOnlyReason == TSTeXRootSearchOnlyReasonNotWritable && ![model isItemIncluded:result.items[0] inFile:result]
              && [model searchOnlyReasonOfFile:result.source.file] == TSTeXRootSearchOnlyReasonNotWritable,
              [NSString stringWithFormat:@"an open document whose file is %@ is search only, as the file that cannot be written", variant ? @"locked" : @"read only"]);
        [window replaceAll:nil];
        Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 60);
        Check([two.view.string isEqualToString:twoText] && [Read(@"chapters/one.tex") containsString:@"eq:central"],
              @"Replace All leaves the document of a file that cannot be written as it is, and replaces in the others");

        // Unlocked (the document's Unlock, or the Finder), then ↻: it can be replaced in again.
        SetLocked(@"chapters/two.tex", NO, NO);
        [window collectAgain:nil];
        Spin(^BOOL { return model.activity == TSTeXRootSearchActivityIdle && model.project && model.resultGeneration == model.generation; }, 30);
        result = ResultOf(model, @"chapters/two.tex");
        Check(result.searchOnlyReason == TSTeXRootSearchOnlyReasonNone && [model isItemIncluded:result.items[0] inFile:result],
              @"unlocked, then collected again: the document can be replaced in");
    }

    // Locked while the confirmation is shown (after the list was made): not replaced in, and the report says why.
    MakeProject();
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TestDocument *two = Documents[@"chapters/two.tex"];
    NSString *twoText = [two.view.string copy];
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (IsConfirmation(alert)) {
            SetLocked(@"chapters/two.tex", NO, YES);
            return ReplaceAnswer;
        }
        return NSAlertFirstButtonReturn;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    Answer = nil;
    Check([two.view.string isEqualToString:twoText] && two.view.isEditable && [Alerts.lastObject.messageText isEqualToString:@"Some files could not be replaced in"]
          && [Alerts.lastObject.informativeText containsString:@"Not replaced: chapters/two.tex (it could not be written)"],
          [NSString stringWithFormat:@"locked meanwhile: not replaced in, and told (%@)", Alerts.lastObject.informativeText]);
    SetLocked(@"chapters/two.tex", NO, NO);

    // The document saves through a symbolic link in another folder, which can no longer be entered once the list is
    // made: the document could not be saved, so it is not replaced in, though its file itself can be written.
    MakeProject();
    Alerts = [NSMutableArray array];
    NSString *detour = PathOf(@"detour");
    [NSFileManager.defaultManager createDirectoryAtPath:detour withIntermediateDirectories:YES attributes:nil error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:[detour stringByAppendingPathComponent:@"link.tex"] withDestinationPath:PathOf(@"chapters/two.tex") error:NULL];
    DocumentURLs = [NSMutableDictionary dictionaryWithObject:[NSURL fileURLWithPath:[detour stringByAppendingPathComponent:@"link.tex"]] forKey:@"chapters/two.tex"];
    window = OpenWindow(NO);
    two = Documents[@"chapters/two.tex"];
    twoText = [two.view.string copy];
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (IsConfirmation(alert)) {
            [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0000} ofItemAtPath:detour error:NULL];
            return ReplaceAnswer;
        }
        return NSAlertFirstButtonReturn;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    Answer = nil;
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:detour error:NULL];
    DocumentURLs = nil;
    Check([two.view.string isEqualToString:twoText] && [Alerts.lastObject.informativeText containsString:@"Not replaced: chapters/two.tex (it could not be written)"],
          [NSString stringWithFormat:@"the way the document saves to its file closed meanwhile: not replaced in, and told (%@)", Alerts.lastObject.informativeText]);
}

#pragma mark Codex 4b round 1

static void TestRoundOne(void)
{
    // F7: a document made read-only while the confirmation is shown is not replaced in, nor made editable.
    MakeProject();
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TestDocument *two = Documents[@"chapters/two.tex"];
    NSString *twoText = [two.view.string copy];
    Answer = ^NSModalResponse(NSAlert *alert) {
        if (IsConfirmation(alert)) {
            two.view.editable = NO;
            return ReplaceAnswer;
        }
        return NSAlertFirstButtonReturn;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    Answer = nil;
    Check([two.view.string isEqualToString:twoText] && !two.view.isEditable && [Alerts.lastObject.messageText isEqualToString:@"Some files could not be replaced in"]
          && [Alerts.lastObject.informativeText containsString:@"Not replaced: chapters/two.tex (the document could not be edited)"],
          [NSString stringWithFormat:@"made read-only meanwhile: not replaced in, still read-only (%@)", Alerts.lastObject.informativeText]);
    two.view.editable = YES;

    // F8: the document opened again while the confirmation is shown (another text storage with the same text, read-only
    // or editable), or during check 2 after the run locked the documents: the new one is not replaced in. It is found by
    // the identity of its file, as TeXShop finds it once the file is identified again, so only the text storage approved
    // keeps it apart.
    for (NSUInteger variant = 0; variant < 3; variant++) {
        MakeProject();
        Alerts = [NSMutableArray array];
        window = OpenWindow(NO);
        NSString *approvedText = [Documents[@"chapters/two.tex"].view.string copy];
        __block TestDocument *reopened = nil, *closed = Documents[@"chapters/two.tex"];
        void (^reopen)(void) = ^{
            reopened = Open(@"chapters/two.tex");
            reopened.identifier = closed.identifier;
            reopened.view.editable = variant == 1;
        };
        Answer = ^NSModalResponse(NSAlert *alert) {
            if (IsConfirmation(alert)) {
                if (variant < 2)
                    reopen();
                else
                    OnCollect = ^{ if (!reopened) { reopen(); reopened.view.editable = YES; } };
                return ReplaceAnswer;
            }
            return NSAlertFirstButtonReturn;
        };
        [window replaceAll:nil];
        Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
        Answer = nil;
        OnCollect = nil;
        NSArray *names = @[@"opened again read-only", @"opened again editable", @"opened again during check 2"];
        BOOL editableAsBefore = reopened.view.isEditable == (variant != 0);
        Check(reopened && [reopened.view.string isEqualToString:approvedText] && editableAsBefore && [closed.view.string isEqualToString:approvedText]
              && [Alerts.lastObject.informativeText containsString:@"Not replaced: chapters/two.tex (the document was closed or edited)"]
              && [Read(@"chapters/one.tex") containsString:@"eq:central"],
              [NSString stringWithFormat:@"%@: the new text storage is not replaced in (%@)", names[variant], Alerts.lastObject.informativeText]);
    }

    // F3: every file replaced in, a backup in UTF-8: said in a sheet headed with what was done. F6: the bytes are
    // made off the main thread.
    MakeProject();
    Alerts = [NSMutableArray array];
    window = OpenWindow(YES);
    model = window.model;
    __block BOOL encodedOnMain = NO;
    window.backupEncoderForOpenDocument = ^NSData *(^(TSTeXRootReplaceFile *file))(BOOL *) {
        NSString *text = file.originalText;
        return ^NSData *(BOOL *usedUTF8) {
            encodedOnMain |= NSThread.isMainThread;
            *usedUTF8 = YES;
            return [text dataUsingEncoding:NSUTF8StringEncoding];
        };
    };
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 2 && Idle(window); }, 60);
    NSAlert *done = Alerts.lastObject;
    Check(Alerts.count == 2 && [done.messageText isEqualToString:@"Replaced 6 matches in 4 files"] && [done.informativeText containsString:@"Backed up in UTF-8: chapters/two.tex"]
          && ![done.informativeText containsString:@"Replaced:"] && done.buttons.count == 2 && [done.buttons[1].title isEqualToString:@"Show in Finder"],
          [NSString stringWithFormat:@"a backup in UTF-8 is told: %@ / %@", done.messageText, done.informativeText]);
    Check(!encodedOnMain, @"the open document's backup is made into bytes off the main thread");

    // F2: stopped while check 2 waits for a slow file system: it ends at once, the collection is cancelled.
    MakeProject();
    Alerts = [NSMutableArray array];
    Collectors = [NSMutableArray array];
    window = OpenWindow(NO);
    model = window.model;
    NSString *one = Read(@"chapters/one.tex");
    Answer = ^NSModalResponse(NSAlert *alert) {
        PrepareDelay = 2000000;
        return IsConfirmation(alert) ? ReplaceAnswer : NSAlertFirstButtonReturn;
    };
    [window replaceAll:nil];
    Spin(^BOOL { return window.run != nil; }, 30);
    Spin(^BOOL { return NO; }, 0.1);
    NSUInteger shown = Alerts.count;
    TSTeXRootProjectCollector *checking = Collectors.lastObject;
    [window stop:nil];
    CFAbsoluteTime stopped = CFAbsoluteTimeGetCurrent();
    Spin(^BOOL { return !window.replacing; }, 1);
    double waited = CFAbsoluteTimeGetCurrent() - stopped;
    Check(!window.replacing && !TSTeXRootReplaceGuard.isRunning && waited < 0.3 && checking.isCancelled && [Read(@"chapters/one.tex") isEqualToString:one]
          && Documents[@"chapters/two.tex"].view.isEditable, [NSString stringWithFormat:@"stopped during check 2: ended in %.0f ms, collection cancelled %d", waited * 1000, checking.isCancelled]);
    Answer = nil;
    PrepareDelay = 0;
    Spin(^BOOL { return NO; }, 2.5); // the slow preparation ends; its result is dropped
    Check([Read(@"chapters/one.tex") isEqualToString:one] && Alerts.count <= shown + 1, @"the late result of check 2 replaces nothing");
    // Check 1 the same.
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 30);
    PrepareDelay = 2000000;
    [window replaceAll:nil];
    Spin(^BOOL { return NO; }, 0.1);
    checking = Collectors.lastObject;
    [window stop:nil];
    Check(!window.replacing && checking.isCancelled, @"stopped during check 1: the collection is cancelled");
    PrepareDelay = 0;
    Spin(^BOOL { return NO; }, 2.5);

    // F1, F5: two open documents. What waits for the end (Quit) runs once the whole Replace All is over, never between
    // two documents; meanwhile the files of the root are not typeset, other files are.
    for (NSUInteger stopping = 0; stopping < 2; stopping++) {
        MakeProject();
        Open(@"auxiliary/conventions.tex");
        Alerts = [NSMutableArray array];
        window = OpenWindow(NO);
        __block NSUInteger waits = 0, firedBusy = 0, fired = 0;
        __block BOOL projectGuarded = NO, otherFree = NO;
        window.runMade = ^(TSTeXRootReplaceRun *run) {
            run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
                applier.maximumReplacements = 1;
                applier.betweenParts = ^(TSTeXRootDocumentApplier *a) {
                    projectGuarded = [TSTeXRootReplaceGuard isApplyingInProjectOfURL:[NSURL fileURLWithPath:PathOf(@"thesis.tex")]];
                    otherFree = ![TSTeXRootReplaceGuard isApplyingInProjectOfURL:[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"other.tex"]]];
                    if (waits++ == 0)
                        [TSTeXRootReplaceGuard performWhenNotApplying:^{
                            fired++;
                            if (TSTeXRootReplaceGuard.isApplying || TSTeXRootReplaceGuard.isRunning)
                                firedBusy++;
                        }];
                    if (stopping && waits == 3)
                        [window stop:nil];
                };
            };
        };
        [window replaceAll:nil];
        Spin(^BOOL { return Idle(window) && fired > 0; }, 60);
        window.runMade = nil;
        Check(fired == 1 && firedBusy == 0 && projectGuarded && otherFree && ![TSTeXRootReplaceGuard isApplyingInProjectOfURL:[NSURL fileURLWithPath:PathOf(@"thesis.tex")]],
              [NSString stringWithFormat:@"%@: the wait ends with the Replace All (fired %lu, while busy %lu), typesetting is refused for the root's files only",
               stopping ? @"stopped" : @"two documents", (unsigned long)fired, (unsigned long)firedBusy]);
    }
}

#pragma mark The main thread

/// Show All Lines of a match in a line with 2,000 matches, every other one off, keeps the main thread free. (Each item of
/// the list keeps the lines it touches, so many more matches in one line make the search itself long.)
static void TestWholeLinesMainThread(void)
{
    MakeProject();
    NSMutableString *line = [NSMutableString stringWithString:@"% !TEX root = ../thesis.tex\n"];
    for (NSUInteger k = 0; k < 2000; k++)
        [line appendString:@"eq:main and "];
    [line appendString:@"\n"];
    Write(@"chapters/long.tex", line);
    Alerts = [NSMutableArray array];
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    TSTeXRootSearchModel *model = window.model;
    TSTeXRootSearchFileResult *file = ResultOf(model, @"chapters/long.tex");
    Check(file != nil, [NSString stringWithFormat:@"the long line is listed (%lu matches, limit reached %d)", (unsigned long)model.numberOfItems, model.reachedLimit]);
    if (!file)
        return;
    NSMutableArray<TSTeXRootSearchItem *> *off = [NSMutableArray array];
    for (NSUInteger k = 1; k < file.items.count; k += 2)
        [off addObject:file.items[k]];
    [model setItems:off inFile:file included:NO];
    [window updateFromModel];
    // The list lays out its rows (each with the whole line) in the turns that follow: not what is measured here.
    NSDate *settled = [NSDate dateWithTimeIntervalSinceNow:1.5];
    Spin(^BOOL { return settled.timeIntervalSinceNow < 0; }, 2);
    NSInteger row = [window.resultsList rowOfObject:file.items.lastObject];
    __block NSViewController *made = nil;
    __block BOOL finished = NO;
    NSTimeInterval pause = LongestPause(^{
        [window.resultsList makeWholeChangeViewControllerForRow:row completion:^(NSViewController *controller) {
            made = controller;
            finished = YES;
        }];
    }, ^BOOL { return finished; });
    NSString *after = WholeSide(made, @"After").string;
    printf("main thread: Show All Lines of a line with %lu matches: longest pause %.0f ms\n", (unsigned long)file.items.count, pause * 1000);
    Check(file.items.count == 2000 && after.length == 24000 + 1000 * 3 && pause < 0.1,
          [NSString stringWithFormat:@"Show All Lines of a line with 2,000 matches keeps the main thread free (%lu characters after)", (unsigned long)after.length]);
}

static void TestMainThread(void)
{
    // A 10 MB open document with 100,000 matches, and a file on the disk with a 2 MB insertion (spec §2.9).
    // The first NSAlert of a process takes AppKit some 110 ms to make, whatever the alert, and the confirmation is
    // the first alert of this one; in TeXShop alerts and sheets have been shown before. Made once here, so that the
    // pauses measured are those of Replace All.
    (void)[NSAlert new];
    MakeProject();
    NSMutableString *big = [NSMutableString stringWithString:@"% !TEX root = ../thesis.tex\n"];
    while (big.length < 10000000)
        [big appendString:@"Lorem ipsum eq:main dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna.\n"];
    Write(@"chapters/big.tex", big);
    Open(@"chapters/big.tex");
    Alerts = [NSMutableArray array];
    Answer = nil;
    TSTeXRootSearchWindowController *window = OpenWindow(YES);
    TSTeXRootSearchModel *model = window.model;
    model.maximumItems = 500000;
    model.maximumItemsPerFile = 200000;
    [model searchNow];
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 120);
    NSUInteger items = model.numberOfItems;
    NSTimeInterval replacing = LongestPause(^{ [window replaceAll:nil]; }, ^BOOL { return Idle(window) && model.numberOfCollections >= 2; });
    TestDocument *document = Documents[@"chapters/big.tex"];
    printf("main thread: Replace All of %lu matches, 10 MB open: longest pause %.0f ms\n", (unsigned long)items, replacing * 1000);
    Check(items > 70000 && replacing < 0.1 && ![document.view.string containsString:@"eq:main"], @"Replace All in a 10 MB open document keeps the main thread free");
    // Stopped half way: the parts are taken back, a part at a time too.
    [document.undo undo];
    [model collect];
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 120);
    NSUInteger shown = Alerts.count;
    NSString *before = [document.view.string copy];
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) { if (a.numberOfParts == 20) [window stop:nil]; };
        };
    };
    NSTimeInterval stopping = LongestPause(^{ [window replaceAll:nil]; }, ^BOOL { return Idle(window) && Alerts.count >= shown + 2; });
    window.runMade = nil;
    printf("main thread: stopped and taken back: longest pause %.0f ms\n", stopping * 1000);
    Check(stopping < 0.1 && [document.view.string isEqualToString:before], @"stopping in a 10 MB document takes it back without holding the main thread");

    // A 2 MB insertion, in lines.
    MakeProject();
    Alerts = [NSMutableArray array];
    TestDocument *small = Documents[@"chapters/two.tex"];
    window = OpenWindow(NO);
    model = window.model;
    NSMutableString *insertion = [NSMutableString string];
    while (insertion.length < 2000000)
        [insertion appendString:@"a line of the inserted text, of about eighty characters, ending with a break\n"];
    model.replaceString = insertion;
    Spin(^BOOL { return Idle(window) && model.canReplaceAll; }, 120);
    __block NSUInteger parts = 0;
    window.runMade = ^(TSTeXRootReplaceRun *run) {
        run.applierMade = ^(TSTeXRootDocumentApplier *applier) {
            applier.betweenParts = ^(TSTeXRootDocumentApplier *a) { parts = a.numberOfParts; };
        };
    };
    NSTimeInterval inserting = LongestPause(^{ [window replaceAll:nil]; }, ^BOOL { return Idle(window) && model.numberOfCollections >= 2; });
    window.runMade = nil;
    printf("main thread: 2 MB inserted twice in an open document: longest pause %.0f ms, %lu parts\n", inserting * 1000, (unsigned long)parts);
    // Each 2 MB string goes in by pieces of at most 50,000 characters (spec §2.9).
    Check(inserting < 0.1 && small.view.string.length > 4000000 && parts >= 80, @"a 2 MB insertion goes in by pieces and keeps the main thread free");
}

#pragma mark Languages

static void TestLanguage(void)
{
    NSArray<NSString *> *keys = @[@"TeXRootSearch.Confirm.Title", @"TeXRootSearch.Confirm.Disk", @"TeXRootSearch.Changed.Title", @"TeXRootSearch.Changed.Text",
        @"TeXRootSearch.BackupFailed.Title", @"TeXRootSearch.BackupFailed.Text", @"TeXRootSearch.Report.SomeTitle", @"TeXRootSearch.Report.Replaced",
        @"TeXRootSearch.Report.NotReplaced", @"TeXRootSearch.Report.Partly", @"TeXRootSearch.Report.Backup", @"TeXRootSearch.Report.BackupUTF8",
        @"TeXRootSearch.Report.FileReason", @"TeXRootSearch.Outcome.Stopped", @"TeXRootSearch.Outcome.NotReached", @"TeXRootSearch.Outcome.DocumentChanged",
        @"TeXRootSearch.Outcome.Refused", @"TeXRootSearch.Outcome.UnexpectedChange", @"TeXRootSearch.Outcome.FileChanged", @"TeXRootSearch.Outcome.Attributes",
        @"TeXRootSearch.Outcome.Verification", @"TeXRootSearch.Outcome.Write", @"TeXRootSearch.Outcome.Unencodable", @"TeXRootSearch.ShowInFinder",
        @"TeXRootSearch.OpenOriginal", @"TeXRootSearch.Confirm.Replace", @"TeXRootSearch.Outcome.NotEditable", @"TeXRootSearch.Status.Replacing", @"TeXRootSearch.Status.Replaced", @"TeXRootSearch.ScriptRefused"];
    for (NSString *key in keys)
        Check(![TSAdvancedFindLocalized(key, @"\u2400") isEqualToString:@"\u2400"], [@"missing: " stringByAppendingString:key]);
    // Every count: the numbers are in, with no format left.
    for (NSNumber *n in @[@1, @2, @5, @21, @100]) {
        unsigned long count = n.unsignedLongValue;
        NSString *title = [NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Confirm.Title", @""), count, count];
        NSString *disk = [NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Confirm.Disk", @""), count];
        NSString *done = [NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Status.Replaced", @""), count, count];
        for (NSString *text in @[title, disk, done])
            Check(![text containsString:@"%"] && [text containsString:n.stringValue] && text.length > 4, [NSString stringWithFormat:@"%@ with %lu", text, count]);
    }
    // The confirmation's buttons as the sheet shows them: in Japanese 「置換」 then 「キャンセル」.
    MakeProject();
    Alerts = [NSMutableArray array];
    Answer = ^NSModalResponse(NSAlert *alert) { return IsConfirmation(alert) ? CancelAnswer : NSAlertFirstButtonReturn; };
    TSTeXRootSearchWindowController *window = OpenWindow(NO);
    [window replaceAll:nil];
    Spin(^BOOL { return Alerts.count >= 1 && Idle(window); }, 30);
    Answer = nil;
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject;
    Check(IsConfirmation(Alerts.firstObject) && Alerts.firstObject.buttons[0].title.length && Alerts.firstObject.buttons[1].title.length
          && ![Alerts.firstObject.buttons[0].title isEqualToString:Alerts.firstObject.buttons[1].title]
          && (![language isEqualToString:@"ja"] || ([Alerts.firstObject.buttons[0].title isEqualToString:@"置換"] && [Alerts.firstObject.buttons[1].title isEqualToString:@"キャンセル"])),
          [@"the confirmation's buttons: " stringByAppendingString:[[Alerts.firstObject.buttons valueForKey:@"title"] componentsJoinedByString:@", "] ?: @""]);
    Check([Alerts.firstObject.buttons[0].keyEquivalent isEqualToString:@"\r"] && [Alerts.firstObject.buttons[1].keyEquivalent isEqualToString:@"\e"],
          [@"Return and Escape in " stringByAppendingString:language ?: @""]);
    if ([language isEqualToString:@"en"]) {
        Check([[NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Confirm.Title", @""), 1UL, 1UL] isEqualToString:@"Replace 1 match in 1 file?"]
              && [[NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Confirm.Disk", @""), 1UL] hasPrefix:@"1 file that is not open will be changed"]
              && [[NSString localizedStringWithFormat:TSAdvancedFindLocalized(@"TeXRootSearch.Status.Replaced", @""), 2UL, 1UL] isEqualToString:@"Replaced 2 matches in 1 file"],
              @"English singular and plural");
    }
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TSInstallAppKitIsolation();
        [NSApplication sharedApplication];
        Collectors = [NSMutableArray array];
        NSString *mode = argc > 1 ? @(argv[1]) : @"behavior";
        if ([mode isEqualToString:@"behavior"]) {
            TestReplaceAll();
            TestWholeLines();
            TestChecks();
            TestFailures();
            TestRoundOne();
            TestNotWritableOpenDocument();
            TestSavedOpenDocument();
            TestHardLinkWrittenApart();
            TestSavedDuringCheck();
            TestHardLinkOpenedAfterSave();
            TestHardLinksInFolder();
            TestTwoNamesOpen();
            TestHardLinkWrittenApartWhileCollecting();
            TestRootSavedDuringCheck();
            TestRootLinkWrittenApartWhileCollecting();
            TestRootLinkWrittenApartAfterCheck();
            TestRootChangedBetweenOpenDocuments(RootSaved);
            TestRootChangedBetweenOpenDocuments(RootSavedFromItsLink);
            TestRootChangedBetweenOpenDocuments(RootMoved);
            TestRootChangedBetweenOpenDocuments(RootLinkRemoved);
            TestRootChangedBetweenOpenDocuments(RootSymbolicLinkMoved);
            TestRootNotReadOnMainThread();
            TestKeptIdentities();
        } else if ([mode isEqualToString:@"main-thread"]) {
            TestMainThread();
            TestWholeLinesMainThread();
        } else if ([mode isEqualToString:@"language"]) {
            TestLanguage();
        }
        if (Folder) {
            SetLocked(@"chapters/two.tex", NO, NO);
            [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:PathOf(@"TeXShop Backups") error:NULL];
            [NSFileManager.defaultManager removeItemAtPath:Folder error:NULL];
        }
        if (failures)
            return 1;
        printf("PASS %s (%s)\n", mode.UTF8String, (NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en").UTF8String);
    }
    return 0;
}
