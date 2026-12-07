// SPDX-License-Identifier: GPL-2.0-or-later
// Replace All of the window "Find in TeX Sources with the Same Root File" (spec §2.5): check 1 and the confirmation sheet, the run, and the
// report.
#import "TSTeXRootSearchWindowController+Private.h"

#define TSLocalized TSAdvancedFindLocalized

/// What Replace All was approved with, kept until its report.
@interface TSTeXRootApproval : NSObject
@property (nonatomic, strong) TSTeXRootSearchModel *model;
@property (nonatomic, strong) TSTeXRootProject *listed;
@property (nonatomic, copy) NSArray<TSTeXRootSearchFileResult *> *results;
@property (nonatomic, copy) BOOL (^isItemIncluded)(TSTeXRootSearchItem *item, TSTeXRootSearchFileResult *file);
/// The identities of the files on in the tree.
@property (nonatomic, copy) NSSet *filesOn;
@property (nonatomic, strong, nullable) TSTeXRootReplacePlan *plan;
@property (nonatomic) NSUInteger request;
/// The replacement as the recent searches list it, made when Replace All is pressed; nil for a multiple replacement.
@property (nonatomic, strong, nullable) TSAdvancedFindRecentSearch *search;
/// The text storage of each open document of the plan when the confirmation is shown.
@property (nonatomic, strong, nullable) NSMapTable<TSTeXRootReplaceFile *, NSTextStorage *> *storages;
@end

@implementation TSTeXRootApproval
@end

/// Moves on when Replace All is pressed or stopped: a check that comes back for an older press is dropped.
static NSUInteger TSReplaceRequest;

@implementation TSTeXRootSearchWindowController (ReplaceAll)

#pragma mark Sheets

- (void)presentAlert:(NSAlert *)alert answer:(nullable void (^)(NSModalResponse response))answer
{
    void (^handler)(NSModalResponse) = answer ?: ^(NSModalResponse response) {};
    if (self.alertPresenter) {
        self.alertPresenter(alert, handler);
        return;
    }
    NSWindow *window = self.window;
    if (window)
        [alert beginSheetModalForWindow:window completionHandler:handler];
    else
        handler([alert runModal]);
}

/// The names of files, as a list in the user's language ("a.tex, b.tex and c.tex").
- (NSString *)listOfPaths:(NSArray<NSString *> *)paths
{
    return [NSListFormatter localizedStringByJoiningStrings:paths] ?: @"";
}

/// A long text goes in a scroll view under the message, so that the sheet keeps a size that fits the window.
- (void)setText:(NSString *)text ofAlert:(NSAlert *)alert
{
    NSUInteger lines = [text componentsSeparatedByString:@"\n"].count;
    if (text.length < 600 && lines <= 8) {
        alert.informativeText = text;
        return;
    }
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 360, 180)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    NSTextView *view = [[NSTextView alloc] initWithFrame:scroll.bounds];
    view.editable = NO;
    view.string = text;
    view.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    view.textContainerInset = NSMakeSize(4, 4);
    view.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = view;
    alert.accessoryView = scroll;
}

#pragma mark Replace All

- (void)beginReplaceAll
{
    TSTeXRootSearchModel *model = self.model;
    TSTeXRootSourceCodec *codec = model.environment.codec;
    TSTeXRootProject *project = model.project;
    if (!model || !model.canReplaceAll || self.replacing || TSTeXRootReplaceGuard.isRunning || !project || !codec) {
        NSBeep();
        return;
    }
    TSTeXRootApproval *approval = [TSTeXRootApproval new];
    approval.model = model;
    approval.listed = project;
    approval.results = model.results;
    approval.isItemIncluded = [model inclusionSnapshot];
    NSMutableSet *filesOn = [NSMutableSet set];
    for (TSTeXRootProjectFile *file in approval.listed.files)
        if ([model isFileIncluded:file])
            [filesOn addObject:file.identifier];
    approval.filesOn = filesOn;
    approval.request = ++TSReplaceRequest;
    if (model.mode == TSTeXRootSearchModeReplace)
        approval.search = [self.findController.settings currentSearchReplacing:YES];
    self.replacing = YES;
    [self updateFromModel];

    // Check 1 (spec §2.5.1): the files collected again and compared with the list, and the plan made from the list,
    // on a background queue.
    TSTeXRootSearchEnvironment *environment = model.environment;
    TSTeXRootProjectCollector *collector = environment.collectorForRoot(model.rootURL);
    void (^prepare)(TSTeXRootProjectCollector *) = environment.prepareCollector;
    self.checkCollector = collector;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (prepare)
            prepare(collector);
        TSTeXRootProject *now = [collector collect];
        NSError *error = nil;
        TSTeXRootReplacePlan *plan = [TSTeXRootReplacePlan planWithResults:approval.results isIncluded:approval.isItemIncluded codec:codec error:&error];
        NSArray<NSString *> *changed = now ? TSTeXRootChangedFiles(approval.listed, now, ^BOOL(TSTeXRootProjectFile *file) {
            return [filesOn containsObject:file.identifier];
        }) : @[approval.listed.rootURL.lastPathComponent ?: @""];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) controller = weakSelf;
            if (!controller || approval.request != TSReplaceRequest || controller.model != model)
                return; // stopped meanwhile (and already ended), or the window was tied to another root
            controller.checkCollector = nil;
            approval.plan = plan;
            if (changed.count) {
                [controller showChangedFiles:changed];
                return;
            }
            if (!plan) {
                [controller endReplacingWithFailure:error];
                return;
            }
            [controller confirmApproval:approval codec:codec];
        });
    });
}

/// Nothing was replaced: the files changed since the list was made, which is made again (spec §2.7.4, decision 34).
- (void)showChangedFiles:(NSArray<NSString *> *)paths
{
    self.replacing = NO;
    [self.model collect];
    [self updateFromModel];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = TSLocalized(@"TeXRootSearch.Changed.Title", @"Nothing was replaced");
    [self setText:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Changed.Text", @"%@ changed. The list was made again."), [self listOfPaths:paths]] ofAlert:alert];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    [self presentAlert:alert answer:nil];
}

- (void)endReplacingWithFailure:(nullable NSError *)error
{
    self.replacing = NO;
    [self updateFromModel];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = TSLocalized(@"TeXRootSearch.Changed.Title", @"Nothing was replaced");
    NSURL *url = error.userInfo[NSURLErrorKey];
    NSString *reason = [self reasonOfError:error];
    alert.informativeText = url ? [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.FileReason", @"%1$@ (%2$@)"), [self pathOfURL:url], reason] : reason;
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    [self presentAlert:alert answer:nil];
}

/// The confirmation sheet, as the Human Interface Guidelines ask: Replace is the default button (Return) on the trailing
/// side, Cancel (Escape) is on its leading side. Replace is not marked destructive, since the user chose it. Any answer
/// but Replace, the window closing included, replaces nothing.
- (void)confirmApproval:(TSTeXRootApproval *)approval codec:(TSTeXRootSourceCodec *)codec
{
    TSTeXRootReplacePlan *plan = approval.plan;
    if (!plan) {
        // Not reached: the check ends with a failure when there is no plan. Should it happen, the window still leaves
        // the replacing state.
        [self endReplacingWithFailure:nil];
        return;
    }
    // What is approved is the text storage of each open document now (Codex 4b F8).
    NSMapTable<TSTeXRootReplaceFile *, NSTextStorage *> *storages = [NSMapTable strongToWeakObjectsMapTable];
    for (TSTeXRootReplaceFile *file in plan.files) {
        NSTextStorage *storage = file.openDocument && self.textViewForFile ? self.textViewForFile(file).textStorage : nil;
        if (storage)
            [storages setObject:storage forKey:file];
    }
    approval.storages = storages;
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString localizedStringWithFormat:TSLocalized(@"TeXRootSearch.Confirm.Title", @"Replace %1$lu matches in %2$lu files?"),
                         (unsigned long)plan.numberOfItems, (unsigned long)plan.files.count];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    // Only when files are written on the disk: replacements in open documents can be undone.
    if (plan.numberOfFilesOnDisk > 0)
        [lines addObject:[NSString localizedStringWithFormat:TSLocalized(@"TeXRootSearch.Confirm.Disk",
            @"%lu files that are not open will be changed on the disk. You can’t undo this action."), (unsigned long)plan.numberOfFilesOnDisk]];
    NSUInteger unreadable = approval.listed.unreadableItems.count;
    if (unreadable > 0)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.UnreadableButton", @"Files not read: %lu"), (unsigned long)unreadable]];
    alert.informativeText = [lines componentsJoinedByString:@"\n"];
    NSButton *replace = [alert addButtonWithTitle:TSLocalized(@"TeXRootSearch.Confirm.Replace", @"Replace")];
    replace.keyEquivalent = @"\r";
    NSButton *cancel = [alert addButtonWithTitle:TSLocalized(@"AdvancedFind.Cancel", @"Cancel")];
    cancel.keyEquivalent = @"\e";
    __weak typeof(self) weakSelf = self;
    [self presentAlert:alert answer:^(NSModalResponse response) {
        typeof(self) controller = weakSelf;
        if (!controller)
            return;
        if (response != NSAlertFirstButtonReturn || approval.request != TSReplaceRequest || controller.model != approval.model) {
            controller.replacing = NO;
            [controller updateFromModel];
            return;
        }
        [controller runApproval:approval codec:codec];
    }];
}

#pragma mark The run

- (void)runApproval:(TSTeXRootApproval *)approval codec:(TSTeXRootSourceCodec *)codec
{
    TSTeXRootSearchModel *model = approval.model;
    TSTeXRootReplacePlan *plan = approval.plan;
    if (!plan) {
        [self endReplacingWithFailure:nil]; // not reached, as in confirmApproval:codec:
        return;
    }
    TSTeXRootReplaceRun *run = [[TSTeXRootReplaceRun alloc] initWithPlan:plan listedProject:approval.listed codec:codec];
    if (self.backupBox.state == NSControlStateValueOn)
        run.backupFolder = approval.listed.folderURL;
    TSTeXRootSearchEnvironment *environment = model.environment;
    NSURL *rootURL = model.rootURL;
    run.makeCollector = ^TSTeXRootProjectCollector *_Nullable { return environment.collectorForRoot(rootURL); };
    run.prepareCollector = environment.prepareCollector;
    NSSet *filesOn = approval.filesOn;
    run.isIncluded = ^BOOL(TSTeXRootProjectFile *file) { return [filesOn containsObject:file.identifier]; };
    NSTextView *_Nullable (^textViewForFile)(TSTeXRootReplaceFile *) = self.textViewForFile;
    if (textViewForFile)
        run.textViewForFile = textViewForFile;
    NSURL *_Nullable (^documentURLForFile)(TSTeXRootReplaceFile *) = self.documentURLForFile;
    if (documentURLForFile)
        run.documentURLForFile = documentURLForFile;
    run.approvedTextStorages = approval.storages;
    NSData *_Nullable (^_Nonnull (^backupEncoder)(TSTeXRootReplaceFile *))(BOOL *) = self.backupEncoderForOpenDocument;
    if (backupEncoder)
        run.backupEncoderForOpenDocument = backupEncoder;
    run.actionName = TSLocalized(@"AdvancedFind.ReplaceAllAction", @"Replace All");
    self.run = run;
    if (self.runMade)
        self.runMade(run);
    [self updateFromModel];
    __weak typeof(self) weakSelf = self;
    [run runWithCompletion:^(TSTeXRootReplaceReport *report) {
        [weakSelf finishApproval:approval report:report];
    }];
}

- (void)finishApproval:(TSTeXRootApproval *)approval report:(TSTeXRootReplaceReport *)report
{
    self.run = nil;
    if (report.changedFiles.count) {
        [self showChangedFiles:report.changedFiles];
        return;
    }
    NSError *backupError = report.backupError;
    if (backupError) {
        self.replacing = NO;
        [self updateFromModel];
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = TSLocalized(@"TeXRootSearch.BackupFailed.Title", @"The backup could not be saved");
        NSError *error = backupError;
        NSURL *url = error.userInfo[NSURLErrorKey];
        NSString *reason = [self reasonOfError:error];
        NSString *what = url ? [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.FileReason", @"%1$@ (%2$@)"), [self pathOfURL:url], reason] : reason;
        alert.informativeText = [NSString stringWithFormat:TSLocalized(@"TeXRootSearch.BackupFailed.Text", @"%@. Nothing was replaced."), what];
        [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
        [self presentAlert:alert answer:nil];
        return;
    }
    // Only a replacement that was made somewhere goes into the recent searches.
    if (report.numberOfAppliedItems > 0)
        [self.findController.settings noteSearch:approval.search];
    // Where the items that were off are in the files replaced in (spec §2.6), worked out on a background queue.
    NSMutableDictionary<NSString *, TSTeXRootSearchFileResult *> *resultByPath = [NSMutableDictionary dictionary];
    for (TSTeXRootSearchFileResult *result in approval.results)
        resultByPath[result.source.file.relativePath] = result;
    NSArray<TSTeXRootReplaceRecord *> *records = report.records;
    BOOL (^included)(TSTeXRootSearchItem *, TSTeXRootSearchFileResult *) = approval.isItemIncluded;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSString *, NSArray<NSValue *> *> *rangesOff = [NSMutableDictionary dictionary];
        for (TSTeXRootReplaceRecord *record in records) {
            if (record.status != TSTeXRootReplaceStatusApplied)
                continue;
            NSString *path = record.file.file.relativePath;
            TSTeXRootSearchFileResult *result = resultByPath[path];
            NSMutableArray<NSValue *> *off = [NSMutableArray array];
            for (TSTeXRootSearchItem *item in result.items)
                if (!included(item, result))
                    [off addObject:[NSValue valueWithRange:item.range]];
            rangesOff[path] = [TSTeXRootReplaceMapping ranges:off afterReplacements:record.file.replacements];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) controller = weakSelf;
            if (!controller)
                return;
            controller.replacing = NO;
            NSString *message = nil;
            if (report.numberOfAppliedFiles > 0)
                message = [NSString localizedStringWithFormat:TSLocalized(@"TeXRootSearch.Status.Replaced", @"Replaced %1$lu matches in %2$lu files"),
                           (unsigned long)report.numberOfAppliedItems, (unsigned long)report.numberOfAppliedFiles];
            else if (report.stopped)
                message = TSLocalized(@"TeXRootSearch.Status.Stopped", @"Stopped");
            if (controller.model == approval.model)
                [approval.model searchAgainAfterReplacingWithRangesOff:rangesOff message:message];
            [controller updateFromModel];
            // Every file replaced in: a sheet only when a backup had to be saved in UTF-8 (spec §2.5.5), headed with
            // what was done.
            if (!report.allApplied || report.backupNotes.count)
                [controller showReport:report title:report.allApplied ? message : nil];
        });
    });
}

#pragma mark The report

- (NSString *)pathOfURL:(NSURL *)url
{
    NSString *folder = self.model.project.folderURL.path;
    NSString *path = url.path ?: @"";
    if (folder.length && [path hasPrefix:[folder stringByAppendingString:@"/"]])
        return [path substringFromIndex:folder.length + 1];
    return url.lastPathComponent ?: path;
}

- (NSString *)reasonOfError:(nullable NSError *)error
{
    if ([error.domain isEqualToString:TSTeXRootReplaceErrorDomain]) {
        switch ((TSTeXRootReplaceError)error.code) {
            case TSTeXRootReplaceErrorChanged:
                return TSLocalized(@"TeXRootSearch.Outcome.FileChanged", @"the file had changed");
            case TSTeXRootReplaceErrorUnencodable:
                return TSLocalized(@"TeXRootSearch.Outcome.Unencodable", @"the file’s encoding cannot hold the text replaced");
            case TSTeXRootReplaceErrorAttributes:
                return TSLocalized(@"TeXRootSearch.Outcome.Attributes", @"its permissions or other attributes could not be kept");
            case TSTeXRootReplaceErrorVerification:
                return TSLocalized(@"TeXRootSearch.Outcome.Verification", @"what was written does not read back as meant");
            case TSTeXRootReplaceErrorStopped:
                return TSLocalized(@"TeXRootSearch.Outcome.Stopped", @"stopped");
            case TSTeXRootReplaceErrorBackup:
            case TSTeXRootReplaceErrorWrite:
                break;
        }
        NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
        if (underlying.localizedDescription.length)
            return underlying.localizedDescription;
        return TSLocalized(@"TeXRootSearch.Outcome.Write", @"it could not be written");
    }
    return error.localizedDescription ?: @"";
}

- (NSString *)reasonOfRecord:(TSTeXRootReplaceRecord *)record
{
    switch (record.reason) {
        case TSTeXRootReplaceReasonStopped:
            return TSLocalized(@"TeXRootSearch.Outcome.Stopped", @"stopped");
        case TSTeXRootReplaceReasonAfterFailure:
            return TSLocalized(@"TeXRootSearch.Outcome.NotReached", @"not reached");
        case TSTeXRootReplaceReasonChanged:
            return TSLocalized(@"TeXRootSearch.Outcome.DocumentChanged", @"the document was closed or edited");
        case TSTeXRootReplaceReasonNotEditable:
            return TSLocalized(@"TeXRootSearch.Outcome.NotEditable", @"the document could not be edited");
        case TSTeXRootReplaceReasonNotWritable:
            return TSLocalized(@"TeXRootSearch.Outcome.Write", @"it could not be written");
        case TSTeXRootReplaceReasonRefused:
            return TSLocalized(@"TeXRootSearch.Outcome.Refused", @"the document did not accept the change");
        case TSTeXRootReplaceReasonUnexpectedChange:
            return TSLocalized(@"TeXRootSearch.Outcome.UnexpectedChange", @"its text was changed meanwhile");
        case TSTeXRootReplaceReasonError:
            return [self reasonOfError:record.error];
        case TSTeXRootReplaceReasonNone:
            break;
    }
    return @"";
}

/// What was replaced and what was not (spec §2.5.5), with the backup's folder.
- (void)showReport:(TSTeXRootReplaceReport *)report title:(nullable NSString *)title
{
    NSMutableArray<NSString *> *replaced = [NSMutableArray array], *notReplaced = [NSMutableArray array], *partly = [NSMutableArray array];
    NSMutableArray<TSTeXRootReplaceFile *> *partlyFiles = [NSMutableArray array];
    NSString *withReason = TSLocalized(@"TeXRootSearch.Report.FileReason", @"%1$@ (%2$@)");
    for (TSTeXRootReplaceRecord *record in report.records) {
        NSString *path = record.file.file.relativePath;
        switch (record.status) {
            case TSTeXRootReplaceStatusApplied:
                [replaced addObject:path];
                break;
            case TSTeXRootReplaceStatusPartial:
                [partly addObject:[NSString stringWithFormat:withReason, path, [self reasonOfRecord:record]]];
                [partlyFiles addObject:record.file];
                break;
            case TSTeXRootReplaceStatusNotApplied:
            case TSTeXRootReplaceStatusFailed:
                [notReplaced addObject:[NSString stringWithFormat:withReason, path, [self reasonOfRecord:record]]];
                break;
        }
    }
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title ?: ((replaced.count || partly.count) ? TSLocalized(@"TeXRootSearch.Report.SomeTitle", @"Some files could not be replaced in")
                                                                 : TSLocalized(@"TeXRootSearch.Changed.Title", @"Nothing was replaced"));
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (replaced.count && !title)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.Replaced", @"Replaced: %@"), [self listOfPaths:replaced]]];
    if (partly.count)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.Partly", @"Partly replaced: %@"), [self listOfPaths:partly]]];
    if (notReplaced.count)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.NotReplaced", @"Not replaced: %@"), [self listOfPaths:notReplaced]]];
    NSURL *backup = report.backupFolder;
    if (backup)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.Backup", @"Backup: %@"), [self pathOfURL:backup]]];
    if (report.backupNotes.count)
        [lines addObject:[NSString stringWithFormat:TSLocalized(@"TeXRootSearch.Report.BackupUTF8", @"Backed up in UTF-8: %@"), [self listOfPaths:report.backupNotes]]];
    [self setText:[lines componentsJoinedByString:@"\n"] ofAlert:alert];
    [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
    NSModalResponse finder = 0, original = 0, next = NSAlertSecondButtonReturn;
    if (backup) {
        [alert addButtonWithTitle:TSLocalized(@"TeXRootSearch.ShowInFinder", @"Show in Finder")];
        finder = next++;
    }
    if (partlyFiles.count && self.openTextHandler) {
        [alert addButtonWithTitle:TSLocalized(@"TeXRootSearch.OpenOriginal", @"Open the Original Text in a New Document")];
        original = next++;
    }
    __weak typeof(self) weakSelf = self;
    [self presentAlert:alert answer:^(NSModalResponse response) {
        if (finder && response == finder) {
            [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[backup]];
        } else if (original && response == original) {
            // The texts as approved, kept until now (spec §2.5.3a).
            for (TSTeXRootReplaceFile *file in partlyFiles)
                weakSelf.openTextHandler(file.originalText);
        }
    }];
}

@end

@implementation TSTeXRootSearchWindowController (ReplaceAllPrivate)

#pragma mark While it runs

/// ■, Escape and ⌘. while Replace All runs: before the confirmation, check 1 is dropped; afterwards the run stops.
- (void)stopReplacing
{
    if (self.run) {
        [self.run stop];
        return;
    }
    // Check 1: its collection is cancelled (a download it waits for, too) and its result dropped (Codex 4b F2).
    [self.checkCollector cancel];
    self.checkCollector = nil;
    TSReplaceRequest++;
    self.replacing = NO;
    [self updateFromModel];
}

- (void)updateControlsForReplacing
{
    BOOL free = !self.replacing && self.model != nil;
    self.modeControl.enabled = free;
    self.refreshButton.enabled = free;
    self.findFieldView.editable = free;
    self.replaceFieldView.editable = free;
    self.regexBox.enabled = free;
    self.ignoreCaseBox.enabled = free;
    self.moreOptionsButton.enabled = free;
    self.setPopUp.enabled = free && self.setPopUp.numberOfItems > 0;
    self.editSetButton.enabled = free; // with no set it opens the Multiple Replace window to make one
    self.backupBox.enabled = free;
    self.fileTree.outlineView.enabled = free;
    self.resultsList.tableView.enabled = free;
    if (self.replacing)
        self.replaceAllButton.enabled = NO;
}

@end
