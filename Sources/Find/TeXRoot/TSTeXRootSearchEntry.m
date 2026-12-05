// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSTeXRootSearchEntry.h"
#import "TSTeXRootSearchKeyKeeper.h"
#import "TSHelpAnchor.h"
#import "TSDocument.h"
#import "TSEncodingSupport.h"
#import "TSRootFileResolver.h"
#import "TSSourceMagicComments.h"
#import "TSTeXRootProject.h"
#import "TSMultipleReplaceMenu.h"
#import "TSAdvancedFindTextView.h"
#import "TSRegexTextFind.h"
#import "globals.h"
#import <objc/runtime.h>

#define TSLocalized TSAdvancedFindLocalized

static NSString *const TSFindItemIdentifier = @"TSShortcut.showTeXRootSearch:.0";
static TSTeXRootSearchEntry *TSSharedEntry;
/// The open documents and their texts taken for a collector on the main thread, which its preparation takes.
static char TSOpenDocumentsSnapshotKey;

/// An open document as the window sees it: its text, the file it shows, and whether it can be edited.
@interface TSTeXRootOpenDocument : NSObject
@property (nonatomic, weak) TSDocument *document;
@property (nonatomic, copy) NSURL *url;
/// The identity of its file, found on the background queue when the files are collected (nil until then): the main
/// thread never waits for the file system to tell it (spec §2.9).
@property (nonatomic, strong, nullable) id<NSObject, NSCopying> identifier;
@property (nonatomic, weak) NSTextStorage *storage;
@end

@implementation TSTeXRootOpenDocument
@end

@interface TSTeXRootSearchEntry ()
@property (nonatomic, readonly) TSAdvancedFindController *findController;
@property (nonatomic, readonly) TSMultipleReplaceLibrary *library;
@property (nonatomic, strong, nullable) TSTeXRootSearchWindowController *madeWindowController;
/// The open documents and the files they show, kept while the window is open; `signature` tells when they change.
@property (nonatomic, copy) NSArray<TSTeXRootOpenDocument *> *openDocuments;
@property (nonatomic, copy, nullable) NSArray *signature;
@property (nonatomic, copy, nullable) NSArray *editableSignature;
/// The menus' states of documents in the external editor mode, read in the background, by file.
@property (nonatomic, strong) NSMutableDictionary<NSURL *, NSNumber *> *externalStates;
@property (nonatomic, strong) NSMutableSet<NSURL *> *pendingExternalStates;
/// Moves on with each choice of an item: only the last one opens the window.
@property (nonatomic) NSUInteger openRequest;
/// Keeps the key on the window while a file chosen in its list opens (made with the window).
@property (nonatomic, strong, nullable) TSTeXRootSearchKeyKeeper *keyKeeper;

@end

@implementation TSTeXRootSearchEntry

+ (nullable TSTeXRootSearchEntry *)sharedEntry
{
    return TSSharedEntry;
}

+ (void)installInMainMenu:(NSMenu *)mainMenu findController:(TSAdvancedFindController *)findController library:(TSMultipleReplaceLibrary *)library
{
    if (!TSSharedEntry)
        TSSharedEntry = [[TSTeXRootSearchEntry alloc] initWithFindController:findController library:library];
    TSAdvancedFindController.texRootSearchTarget = TSSharedEntry;
    // The Find submenu: after "Multiple Replace" ▸ (or at the end), where a key can be given in Settings › Keyboard.
    NSMenu *findMenu = nil;
    NSMutableArray<NSMenu *> *menus = [NSMutableArray arrayWithObject:mainMenu];
    while (menus.count && !findMenu) {
        NSMenu *menu = menus.lastObject;
        [menus removeLastObject];
        for (NSMenuItem *item in menu.itemArray) {
            if ([item.identifier isEqualToString:TSFindItemIdentifier])
                return;
            if ([item.identifier isEqualToString:@"TSShortcut.showMultipleReplace:.0"] || item.action == @selector(centerSelectionInVisibleArea:))
                findMenu = menu;
            NSMenu *submenu = item.submenu;
            if (submenu)
                [menus addObject:submenu];
        }
    }
    if (!findMenu)
        return;
    NSInteger index = findMenu.numberOfItems;
    for (NSInteger i = 0; i < findMenu.numberOfItems; i++) {
        NSMenuItem *item = [findMenu itemAtIndex:i];
        if (item.action == @selector(applySet:) && item.submenu)
            index = i + 1;
    }
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[TSTeXRootEntryRules titleForState:TSTeXRootEntryStateChild applying:NO]
                                                  action:@selector(showTeXRootSearch:) keyEquivalent:@""];
    item.identifier = TSFindItemIdentifier;
    item.target = TSSharedEntry;
    [findMenu insertItem:item atIndex:index];
}

- (instancetype)initWithFindController:(TSAdvancedFindController *)findController library:(TSMultipleReplaceLibrary *)library
{
    if (!(self = [super init]))
        return nil;
    _findController = findController;
    _library = library;
    _openDocuments = @[];
    _externalStates = [NSMutableDictionary dictionary];
    _pendingExternalStates = [NSMutableSet set];
    return self;
}

- (TSTeXRootSearchWindowController *)windowController
{
    TSTeXRootSearchWindowController *controller = self.madeWindowController;
    if (!controller) {
        controller = [[TSTeXRootSearchWindowController alloc] initWithFindController:self.findController library:self.library];
        __weak typeof(self) weakSelf = self;
        controller.showItemHandler = ^(TSTeXRootSearchFileResult *file, TSTeXRootSearchItem *item, BOOL front) { [weakSelf showItem:item inFile:file front:front]; };
        controller.openHelpHandler = ^{
            [TSHelpAnchor openAnchor:@"texroot_search"];
        };
        controller.editSetHandler = ^(NSString *_Nullable name) {
            TSMultipleReplaceWindowController *window = TSMultipleReplaceMenu.sharedMenu.windowController;
            [window reloadSets];
            if (name) {
                NSString *shown = name;
                [window selectSetNamed:shown];
            }
            [window showWindow:nil];
        };
        controller.replaceAllHandler = ^(TSTeXRootSearchWindowController *window) { [window beginReplaceAll]; };
        controller.textViewForFile = ^NSTextView *(TSTeXRootReplaceFile *file) { return [weakSelf textViewOfOpenFile:file]; };
        controller.documentURLForFile = ^NSURL *(TSTeXRootReplaceFile *file) { return [weakSelf documentURLOfOpenFile:file]; };
        controller.backupEncoderForOpenDocument = ^NSData *_Nullable (^(TSTeXRootReplaceFile *file))(BOOL *) {
            return [weakSelf backupEncoderOfOpenFile:file];
        };
        controller.openTextHandler = ^(NSString *text) { [weakSelf openUntitledDocumentWithText:text]; };
        self.madeWindowController = controller;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(applicationDidUpdate:) name:NSApplicationDidUpdateNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(projectTextDidChange:) name:NSTextStorageDidProcessEditingNotification object:nil];
    }
    return controller;
}

#pragma mark States and titles

/// The document of the main window, which the panel and the Multiple Replace window act on.
- (nullable TSDocument *)targetDocument
{
    NSTextView *view = TSAdvancedFindController.targetTextView;
    NSWindow *window = view.window ?: NSApp.mainWindow;
    NSDocument *document = window ? [NSDocumentController.sharedDocumentController documentForWindow:window] : nil;
    return [document isKindOfClass:[TSDocument class]] ? (TSDocument *)document : nil;
}

/// What gives a document's text as typesetting reads it for the root: a copy of the text on screen, taken now on the
/// main thread, or for the external editor mode its file, read when the loader is called (on a background queue).
- (NSString *_Nullable (^)(void))textLoaderOfDocument:(TSDocument *)document
{
    if (!document.externalEditor) {
        NSString *text = [document.textStorage.string copy];
        return ^NSString *{ return text; };
    }
    NSURL *url = document.fileURL;
    TSTeXRootSourceCodec *codec = [self makeCodec];
    return ^NSString *{
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        return data ? [codec readData:data url:url verifyingRoundTrip:NO].text : nil;
    };
}

/// The menus' state of a document, without waiting for a disk: from the text on screen; for the external editor mode
/// from what was last read of its file (it is read again in the background, and the menu shows the new state the next
/// time it opens; meanwhile it reads as a child, which only names the item).
- (TSTeXRootEntryState)menuStateOfDocument:(nullable TSDocument *)document
{
    if (!document)
        return TSTeXRootEntryStateNoDocument;
    BOOL allows = [SUD boolForKey:UseOldHeadingCommandsKey];
    NSURL *url = document.fileURL;
    if (!document.externalEditor || !url || ![url.pathExtension isEqualToString:@"tex"])
        return [TSTeXRootEntryRules menuStateForDocumentURL:url text:document.externalEditor ? nil : document.textStorage.string allowingSourceDoc:allows];
    NSNumber *known = self.externalStates[url];
    if (![self.pendingExternalStates containsObject:url]) {
        [self.pendingExternalStates addObject:url];
        __weak typeof(self) weakSelf = self;
        [TSTeXRootEntryRules menuStateForDocumentURL:url textLoader:[self textLoaderOfDocument:document] allowingSourceDoc:allows
                                          completion:^(TSTeXRootEntryState state) {
            weakSelf.externalStates[url] = @(state);
            [weakSelf.pendingExternalStates removeObject:url];
        }];
    }
    return known ? (TSTeXRootEntryState)known.integerValue : TSTeXRootEntryStateChild;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    BOOL applying = item.action == @selector(applySetToTeXRootSources:);
    if (item.action != @selector(showTeXRootSearch:) && !applying)
        return YES;
    TSTeXRootEntryState state = [self menuStateOfDocument:[self targetDocument]];
    item.title = [TSTeXRootEntryRules titleForState:state applying:applying];
    if (state != TSTeXRootEntryStateChild && state != TSTeXRootEntryStateRoot)
        return NO;
    // The window is not tied to another root while a Replace All runs (spec §2.5.1a).
    if (self.madeWindowController.replacing)
        return NO;
    if (applying)
        return TSMultipleReplaceMenu.sharedMenu.windowController.selectedSetName != nil;
    return YES;
}

#pragma mark Opening

- (IBAction)showTeXRootSearch:(nullable id)sender
{
    [self openWithMode:TSTeXRootSearchModeFind setName:nil sender:sender];
}

- (IBAction)applySetToTeXRootSources:(nullable id)sender
{
    NSString *name = TSMultipleReplaceMenu.sharedMenu.windowController.selectedSetName;
    if (!name) {
        NSBeep();
        return;
    }
    [self openWithMode:TSTeXRootSearchModeMultipleReplace setName:name sender:sender];
}

/// The root is found and checked on a background queue (the file system may be slow, or the file not yet downloaded);
/// then the window opens, or the warning is shown.
- (void)openWithMode:(TSTeXRootSearchMode)mode setName:(nullable NSString *)name sender:(nullable id)sender
{
    TSDocument *document = [self targetDocument];
    NSURL *documentURL = document.fileURL;
    if (!document || !documentURL || ![documentURL.pathExtension isEqualToString:@"tex"] || self.madeWindowController.replacing) {
        NSBeep();
        return;
    }
    NSUInteger request = ++self.openRequest;
    __weak typeof(self) weakSelf = self;
    __weak TSDocument *weakDocument = document;
    [TSTeXRootEntryRules resolveRootForDocumentURL:documentURL textLoader:[self textLoaderOfDocument:document]
                                 allowingSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]
                                      jobNameToken:[document filterBackslashes:@"\\jobname"] ?: @"\\jobname"
                                        completion:^(TSTeXRootEntryState state, NSURL *rootURL, TSTeXRootProblem problem) {
        typeof(self) entry = weakSelf;
        if (!entry || entry.openRequest != request) // chosen again meanwhile
            return;
        if (entry.madeWindowController.replacing) { // a Replace All began meanwhile
            NSBeep();
            return;
        }
        if ((state != TSTeXRootEntryStateChild && state != TSTeXRootEntryStateRoot) || !rootURL) {
            NSBeep();
            return;
        }
        if (problem != TSTeXRootProblemNone) {
            NSAlert *alert = [NSAlert new];
            alert.alertStyle = NSAlertStyleWarning;
            alert.messageText = [TSTeXRootEntryRules messageForProblem:problem];
            alert.informativeText = rootURL.path ?: @"";
            NSWindow *window = NSApp.keyWindow ?: [weakDocument textWindow];
            if (window)
                [alert beginSheetModalForWindow:window completionHandler:nil];
            else
                [alert runModal];
            return;
        }
        TSTeXRootSearchWindowController *controller = entry.windowController;
        controller.mentionsSourceDoc = [SUD boolForKey:UseOldHeadingCommandsKey];
        [entry refreshOpenDocuments];
        [controller openForRootURL:rootURL environment:[entry makeEnvironment] mode:mode setName:name];
        [controller showWindow:sender];
    }];
}

#pragma mark What the window needs from TeXShop

/// Reading and writing files as TeXShop opens and saves them, with the settings of now.
- (TSTeXRootSourceCodec *)makeCodec
{
    TSEncodingSupport *support = [TSEncodingSupport sharedInstance];
    BOOL useOld = [SUD boolForKey:UseOldHeadingCommandsKey];
    BOOL detects = !([SUD objectForKey:EncodingAutoDetectionKey] && ![SUD boolForKey:EncodingAutoDetectionKey]);
    NSStringEncoding preferred = [support defaultEncoding];
    return [[TSTeXRootSourceCodec alloc] initWithEncodingForData:^NSStringEncoding(NSData *data, NSURL *url) {
        // As -[TSDocument dataEncoding:] and -encodingForUnmarkedData:URL: choose it for a file opened anew.
        NSString *name = [TSSourceMagicComments encodingNameInHeaderText:[TSSourceMagicComments headerTextOfData:data] allowingOldHeading:useOld];
        if (name)
            return [support stringEncodingForKey:name];
        return detects ? [support detectedEncodingForData:data fileURL:url preferredEncoding:preferred] : preferred;
    } textForEditing:^NSString *(NSString *text, NSStringEncoding encoding) {
        return [support textForEditing:text encoding:encoding];
    } textForSaving:^NSString *(NSString *text, NSStringEncoding encoding) {
        return [support textForSaving:text encoding:encoding];
    }];
}

+ (nullable id)identifierOfURL:(nullable NSURL *)url
{
    if (!url)
        return nil;
    id identifier = nil;
    [url.URLByResolvingSymlinksInPath getResourceValue:&identifier forKey:NSURLFileResourceIdentifierKey error:NULL];
    return identifier;
}

/// The open TeX documents with a file, not in the external editor mode, and their files: what tells whether the texts
/// taken from open documents still stand. Nothing is read from the disk.
- (NSArray *)currentSignature
{
    NSMutableArray *signature = [NSMutableArray array];
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents) {
        NSURL *url = document.fileURL;
        if (![document isKindOfClass:[TSDocument class]] || !url)
            continue;
        TSDocument *source = (TSDocument *)document;
        if (source.externalEditor || !source.textStorage)
            continue;
        [signature addObject:@[[NSValue valueWithNonretainedObject:source], url]];
    }
    return signature;
}

/// The open TeX documents with a file, not in the external editor mode (whose text is the file's). Nothing is read
/// from the disk: a document already known on the same file keeps the identity found for it.
- (void)refreshOpenDocuments
{
    NSMutableArray<TSTeXRootOpenDocument *> *open = [NSMutableArray array];
    NSMutableArray *editable = [NSMutableArray array];
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents) {
        NSURL *url = document.fileURL;
        if (![document isKindOfClass:[TSDocument class]] || !url)
            continue;
        TSDocument *source = (TSDocument *)document;
        if (source.externalEditor || !source.textStorage)
            continue;
        TSTeXRootOpenDocument *entry = nil;
        for (TSTeXRootOpenDocument *known in self.openDocuments)
            if (known.document == source && [known.url isEqual:url])
                entry = known;
        if (!entry) {
            entry = [TSTeXRootOpenDocument new];
            entry.document = source;
            entry.url = url;
        }
        entry.storage = source.textStorage;
        [open addObject:entry];
        NSTextView *view = [source textView];
        [editable addObject:@(view.isEditable)];
    }
    self.openDocuments = open;
    self.signature = [self currentSignature];
    self.editableSignature = editable;
}

- (NSArray<TSTeXRootOpenDocument *> *)openDocumentsWithIdentifier:(id)identifier
{
    NSMutableArray<TSTeXRootOpenDocument *> *found = [NSMutableArray array];
    for (TSTeXRootOpenDocument *open in self.openDocuments)
        if (open.document && [open.identifier isEqual:identifier])
            [found addObject:open];
    return found;
}

- (TSTeXRootSearchEnvironment *)makeEnvironment
{
    TSTeXRootSearchEnvironment *environment = [TSTeXRootSearchEnvironment new];
    TSTeXRootSourceCodec *codec = [self makeCodec];
    __weak typeof(self) weakEntry = self;
    environment.documentsSignature = ^id<NSObject> {
        return [weakEntry currentSignature] ?: @[];
    };
    environment.codec = codec;
    __weak typeof(self) weakSelf = self;
    environment.collectorForRoot = ^TSTeXRootProjectCollector *(NSURL *rootURL) {
        TSTeXRootProjectCollector *collector = [[TSTeXRootProjectCollector alloc] initWithRootURL:rootURL codec:codec
                                                                                  allowsSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]
                                                                                     jobNameToken:[weakSelf jobNameToken]];
        [weakSelf refreshOpenDocuments];
        // The open documents' texts are taken now; their files' identities are found before collecting (below).
        NSMutableArray *snapshot = [NSMutableArray array];
        for (TSTeXRootOpenDocument *open in weakSelf.openDocuments)
            if (open.storage)
                [snapshot addObject:@[open, [open.storage.string copy]]];
        // Given with the collector: the background queue takes it after this (dispatch_async orders the two).
        objc_setAssociatedObject(collector, &TSOpenDocumentsSnapshotKey, snapshot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return collector;
    };
    environment.prepareCollector = ^(TSTeXRootProjectCollector *collector) {
        // On the background queue: the identities of the open documents' files, then their texts by identity.
        NSArray *snapshot = objc_getAssociatedObject(collector, &TSOpenDocumentsSnapshotKey);
        NSMutableDictionary *texts = [NSMutableDictionary dictionary];
        NSMutableArray *found = [NSMutableArray array];
        for (NSArray *pair in snapshot) {
            TSTeXRootOpenDocument *open = pair[0];
            id identifier = [TSTeXRootSearchEntry identifierOfURL:open.url];
            if (!identifier)
                continue;
            [found addObject:@[open, identifier]];
            if (!texts[identifier])
                texts[identifier] = pair[1];
        }
        collector.openDocumentTexts = texts;
        // Before the collector's result reaches the main thread (the main queue keeps the order).
        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSArray *pair in found)
                ((TSTeXRootOpenDocument *)pair[0]).identifier = pair[1];
        });
    };
    environment.sourcesForFiles = ^NSArray<TSTeXRootSearchSource *> *(NSArray<TSTeXRootProjectFile *> *files) {
        NSMutableArray<TSTeXRootSearchSource *> *sources = [NSMutableArray array];
        NSString *lineEnding = [SUD boolForKey:ConvertLFKey] ? @"\n" : nil;
        for (TSTeXRootProjectFile *file in files) {
            NSArray<TSTeXRootOpenDocument *> *open = [weakSelf openDocumentsWithIdentifier:file.identifier];
            TSTeXRootOpenDocument *first = open.firstObject;
            NSTextStorage *storage = first.storage;
            if (!first || !storage) {
                [sources addObject:[[TSTeXRootSearchSource alloc] initWithFile:file]];
                continue;
            }
            NSTextView *view = [first.document textView];
            TSTeXRootSearchOnlyReason reason = [TSTeXRootEntryRules searchOnlyReasonOfOpenDocumentAtURL:first.url numberOfDocuments:open.count
                                                                                              editable:view.isEditable];
            [sources addObject:[[TSTeXRootSearchSource alloc] initWithFile:file openDocumentText:[storage.string copy] lineEnding:lineEnding searchOnlyReason:reason]];
        }
        return sources;
    };
    return environment;
}

- (NSString *)jobNameToken
{
    TSDocument *document = [self targetDocument] ?: self.openDocuments.firstObject.document;
    return document ? [document filterBackslashes:@"\\jobname"] : @"\\jobname";
}

#pragma mark Following the documents

/// Documents opened, closed or renamed: the files are collected again, since a closed document's file must be read
/// from the disk; a document that became read-only or editable: the files are searched again.
- (void)applicationDidUpdate:(NSNotification *)notification
{
    TSTeXRootSearchModel *model = self.madeWindowController.model;
    // While a Replace All runs, its own changes are not followed: the files are collected again at its end.
    if (!model || !self.madeWindowController.window.isVisible || TSTeXRootReplaceGuard.isRunning)
        return;
    NSArray *oldSignature = self.signature, *oldEditable = self.editableSignature;
    [self refreshOpenDocuments];
    if (![oldSignature isEqual:self.signature])
        [model openDocumentsDidChange]; // also while collecting: the model checks the signature again before listing
    else if (![oldEditable isEqual:self.editableSignature])
        [model documentsDidChange];
}

/// An open document of the project was edited: only it is searched again (after the pause).
- (void)projectTextDidChange:(NSNotification *)notification
{
    NSTextStorage *storage = notification.object;
    TSTeXRootSearchModel *model = self.madeWindowController.model;
    if (!model.project || !(storage.editedMask & NSTextStorageEditedCharacters) || TSTeXRootReplaceGuard.isRunning)
        return;
    for (TSTeXRootOpenDocument *open in self.openDocuments) {
        id<NSObject, NSCopying> identifier = open.identifier;
        if (open.storage == storage && identifier) {
            [model textDidChangeForFileWithIdentifier:identifier];
            return;
        }
    }
}

#pragma mark Replace All

/// The view of the open document of a file of the plan; nil when it was closed since, or now shows another file.
- (nullable NSTextView *)textViewOfOpenFile:(TSTeXRootReplaceFile *)file
{
    for (TSTeXRootOpenDocument *open in [self openDocumentsWithIdentifier:file.file.identifier]) {
        TSDocument *document = open.document;
        if (document && !document.externalEditor && [document.fileURL isEqual:open.url])
            return [document textView];
    }
    return nil;
}

/// The URL the open document of a file of the plan saves to; nil when it was closed since, or now shows another file.
- (nullable NSURL *)documentURLOfOpenFile:(TSTeXRootReplaceFile *)file
{
    for (TSTeXRootOpenDocument *open in [self openDocumentsWithIdentifier:file.file.identifier]) {
        TSDocument *document = open.document;
        NSURL *url = document.fileURL;
        if (document && !document.externalEditor && [url isEqual:open.url])
            return url;
    }
    return nil;
}

/// The text approved, as the document would save it in its encoding (read here, on the main thread); in UTF-8 when
/// that encoding cannot hold it. The bytes are made by the block returned, on a background queue.
- (NSData *_Nullable (^)(BOOL *))backupEncoderOfOpenFile:(TSTeXRootReplaceFile *)file
{
    TSDocument *document = nil;
    for (TSTeXRootOpenDocument *open in [self openDocumentsWithIdentifier:file.file.identifier])
        document = document ?: open.document;
    NSStringEncoding encoding = document ? [document encoding] : NSUTF8StringEncoding;
    TSEncodingSupport *support = [TSEncodingSupport sharedInstance];
    NSString *text = file.originalText;
    return ^NSData *(BOOL *usedUTF8) {
        NSData *data = [[support textForSaving:text encoding:encoding] dataUsingEncoding:encoding allowLossyConversion:NO];
        if (data)
            return data;
        *usedUTF8 = YES;
        return [text dataUsingEncoding:NSUTF8StringEncoding];
    };
}

- (void)openUntitledDocumentWithText:(NSString *)text
{
    NSError *error = nil;
    NSDocument *document = [NSDocumentController.sharedDocumentController openUntitledDocumentAndDisplay:YES error:&error];
    if (![document isKindOfClass:[TSDocument class]]) {
        if (error)
            [NSApp presentError:error];
        return;
    }
    NSTextView *view = [(TSDocument *)document textView];
    if ([view shouldChangeTextInRange:NSMakeRange(0, view.string.length) replacementString:text]) {
        [view.textStorage replaceCharactersInRange:NSMakeRange(0, view.string.length) withString:text];
        [view didChangeText];
    }
}

#pragma mark Showing an item

- (void)selectItem:(TSTeXRootSearchItem *)item inFile:(TSTeXRootSearchFileResult *)file document:(TSDocument *)document front:(BOOL)front
{
    NSTextView *view = [document textView];
    NSString *text = view.string;
    NSRange range = item.range;
    if (!file.source.isOpenDocument) {
        // The file was searched as it is on the disk; the document shows it with its line endings perhaps changed
        // (ConvertLF): the place is found again from the line and the column.
        NSString *source = file.source.text;
        NSUInteger sourceLineStart = 0;
        [source getLineStart:&sourceLineStart end:NULL contentsEnd:NULL forRange:NSMakeRange(item.range.location, 0)];
        NSUInteger column = item.range.location - sourceLineStart;
        NSString *matched = [source substringWithRange:item.range];
        NSUInteger start = 0, line = 1;
        while (line < item.lineNumber && start < text.length) {
            NSUInteger end = 0;
            [text getLineStart:NULL end:&end contentsEnd:NULL forRange:NSMakeRange(start, 0)];
            start = end;
            line++;
        }
        NSString *lineEnding = [SUD boolForKey:ConvertLFKey] ? @"\n" : nil;
        NSUInteger length = lineEnding ? TSRegexStringByReplacingLineEndings(matched, lineEnding).length : matched.length;
        range = NSMakeRange(start + column, length);
    }
    if (NSMaxRange(range) > text.length) {
        NSBeep();
        return;
    }
    view.selectedRange = range;
    [view scrollRangeToVisible:range];
    if (front) {
        [view.window makeKeyAndOrderFront:nil];
        [view.window makeFirstResponder:view];
    } else if (!view.window.isVisible) {
        // Shown just behind the list, which stays in front to be used (as the windows of a file opened from it).
        NSWindow *list = self.madeWindowController.window;
        if (list.isVisible && !list.isMiniaturized)
            [view.window orderWindow:NSWindowBelow relativeTo:list.windowNumber];
        else
            [view.window orderFront:nil];
    }
    if (view.window.isVisible)
        [view showFindIndicatorForRange:range];
}

/// The windows of a document, its sheets and panels left out.
+ (NSArray<NSWindow *> *)windowsOfDocument:(TSDocument *)document
{
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    NSWindow *text = [document textWindow], *oneWindow = [document fullSplitWindow], *preview = document.pdfKitWindow;
    if (text)
        [windows addObject:text];
    if (oneWindow)
        [windows addObject:oneWindow];
    if (preview)
        [windows addObject:preview];
    for (NSWindowController *controller in document.windowControllers) {
        NSWindow *window = controller.window;
        if (window)
            [windows addObject:window];
    }
    return windows;
}

/// A document for the keeper: its windows, its file and the root its text names, read once (`roots`).
- (TSTeXRootSearchOpenedDocument *)openedDocument:(TSDocument *)document roots:(NSMapTable<TSDocument *, NSURL *> *)roots
{
    NSURL *file = document.fileURL.URLByResolvingSymlinksInPath;
    NSURL *root = [roots objectForKey:document];
    NSTextView *view = [document textView];
    NSString *text = view.string;
    if (!root && file && text.length > 0) {
        NSURL *named = nil;
        TSTeXRootEntryState state = [TSTeXRootEntryRules stateForDocumentURL:file text:text
                                                           allowingSourceDoc:[SUD boolForKey:UseOldHeadingCommandsKey]
                                                                jobNameToken:[document filterBackslashes:@"\\jobname"] ?: @"\\jobname"
                                                                     rootURL:&named];
        // The document itself when it names no root (read again while its text is not loaded yet).
        NSURL *found = file;
        if (state == TSTeXRootEntryStateChild && named)
            found = named.URLByResolvingSymlinksInPath;
        [roots setObject:found forKey:document];
        root = found;
    }
    return [[TSTeXRootSearchOpenedDocument alloc] initWithWindows:[TSTeXRootSearchEntry windowsOfDocument:document] fileURL:file
                                                          rootURL:[root.path isEqual:file.path] ? nil : root];
}

/// Whether the window is one of the documents opened for a choice, or of their tabs, or of a document opened after
/// them that TeXShop added to their tabs (it adds the windows of other documents to a source's tabs, opening them if
/// needed, a second after it opens) or the root that one opened, with its other windows.
- (BOOL)window:(NSWindow *)window ofOpened:(NSArray<TSDocument *> *)opened openBefore:(NSHashTable<NSDocument *> *)openBefore
         roots:(NSMapTable<TSDocument *, NSURL *> *)roots
{
    NSMutableArray<TSTeXRootSearchOpenedDocument *> *openedDocuments = [NSMutableArray array], *laterDocuments = [NSMutableArray array];
    for (TSDocument *document in opened)
        [openedDocuments addObject:[self openedDocument:document roots:roots]];
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents)
        if ([document isKindOfClass:[TSDocument class]] && ![openBefore containsObject:document] && ![opened containsObject:(TSDocument *)document])
            [laterDocuments addObject:[self openedDocument:(TSDocument *)document roots:roots]];
    return [TSTeXRootSearchKeyKeeper window:window ofOpened:openedDocuments later:laterDocuments
                                       tabs:^NSArray<NSWindow *> *_Nullable (NSWindow *own) { return own.tabbedWindows; }];
}

- (void)showItem:(TSTeXRootSearchItem *)item inFile:(TSTeXRootSearchFileResult *)file front:(BOOL)front
{
    NSWindow *listWindow = self.madeWindowController.window;
    if (listWindow && self.keyKeeper.listWindow != listWindow)
        self.keyKeeper = [[TSTeXRootSearchKeyKeeper alloc] initWithListWindow:listWindow];
    NSUInteger choice = [self.keyKeeper beginChoiceInFront:front];
    for (TSTeXRootOpenDocument *open in [self openDocumentsWithIdentifier:file.source.file.identifier]) {
        TSDocument *document = open.document;
        if (document) {
            [self selectItem:item inFile:file document:document front:front];
            return;
        }
    }
    // Opened, the file's windows take the key and come to the front; when it was chosen with a click or Return, the
    // key goes back to the list as when the file is open, and the windows go just behind the list (also those of the
    // documents opened with it, like its root, the one-window window, the Preview and tabs).
    NSHashTable<NSDocument *> *openBefore = [NSHashTable weakObjectsHashTable];
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents)
        [openBefore addObject:document];
    __weak typeof(self) weakSelf = self;
    [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:file.source.file.url display:YES
                                                               completionHandler:^(NSDocument *document, BOOL alreadyOpen, NSError *error) {
        typeof(self) entry = weakSelf;
        if (!entry || ![document isKindOfClass:[TSDocument class]])
            return;
        TSDocument *opened = (TSDocument *)document;
        [entry selectItem:item inFile:file document:opened front:front];
        if (front)
            return;
        NSHashTable<TSDocument *> *openedWith = [NSHashTable weakObjectsHashTable];
        [openedWith addObject:opened];
        for (NSDocument *other in NSDocumentController.sharedDocumentController.documents)
            if ([other isKindOfClass:[TSDocument class]] && ![openBefore containsObject:other])
                [openedWith addObject:(TSDocument *)other];
        NSMapTable<TSDocument *, NSURL *> *roots = [NSMapTable weakToStrongObjectsMapTable];
        __weak TSTeXRootSearchEntry *weakEntry = entry;
        [entry.keyKeeper keepKeyFromWindowsOfChoice:choice opened:^BOOL(NSWindow *window) {
            TSTeXRootSearchEntry *strongEntry = weakEntry;
            return strongEntry && [strongEntry window:window ofOpened:openedWith.allObjects openBefore:openBefore roots:roots];
        }];
    }];
}

@end
