// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationGuard.m
 */

#import "TSAnnotationGuard.h"
#import "TSExternalPDFReload.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#include <sys/stat.h>
#include <errno.h>

const TSAnnotationToken TSAnnotationTokenNone = 0;
const TSAnnotationToken TSAnnotationTokenClose = 1;
const TSAnnotationToken TSAnnotationTokenQuit = 2;
const TSAnnotationToken TSAnnotationTokenRefresh = 3;
static const TSAnnotationToken TSAnnotationTokenTypesetBase = 16;

TSAnnotationToken TSAnnotationTokenForTypeset(NSUInteger request)
{
    return TSAnnotationTokenTypesetBase + request;
}

#pragma mark The state of a PDF

// The annotations differ from those of the content `base` in nothing but the annotations `added`.
@interface TSAnnotationAdditions : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithBase:(NSUInteger)base added:(NSArray<PDFAnnotation *> *)added
                       pages:(NSArray<PDFPage *> *)pages orders:(NSArray<NSArray<PDFAnnotation *> *> *)orders NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) NSUInteger base;
@property (nonatomic, readonly, copy) NSArray<PDFAnnotation *> *added;
// The pages they were added to, and the annotations each had at `base`.
@property (nonatomic, readonly, copy) NSArray<PDFPage *> *pages;
@property (nonatomic, readonly, copy) NSArray<NSArray<PDFAnnotation *> *> *orders;
@end

@implementation TSAnnotationAdditions

- (instancetype)initWithBase:(NSUInteger)base added:(NSArray<PDFAnnotation *> *)added
                       pages:(NSArray<PDFPage *> *)pages orders:(NSArray<NSArray<PDFAnnotation *> *> *)orders
{
    self = [super init];
    if (self != nil) {
        _base = base;
        _added = [added copy];
        _pages = [pages copy];
        _orders = [orders copy];
    }
    return self;
}

@end

@interface TSAnnotationState : NSObject
// Goes on with every change: an edit, an undo, a redo.
@property NSUInteger editGeneration;
@property NSUInteger savedGeneration;
// The annotations as they are: a new number for each edit; Undo and Redo bring back an earlier one.
@property NSUInteger content;
@property NSUInteger lastContent;
@property NSUInteger savedContent;
// The content at each generation a save may have started at.
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *contentAtGeneration;
// For a content: what was added to an earlier one.
@property (nonatomic, strong, nullable) NSMutableDictionary<NSNumber *, TSAnnotationAdditions *> *additions;
@property TSAnnotationToken discardToken;
@property NSUInteger discardGeneration;
@property BOOL busy;
@property TSAnnotationToken lockOwner;
@property (nonatomic, strong, nullable) TSAnnotationWrittenFile *savedFile;
@end

@implementation TSAnnotationState
@end

NSNotificationName const TSAnnotationsDidChangeNotification = @"TSAnnotationsDidChangeNotification";

static char TSAnnotationStateKey;

static TSAnnotationState *TSStateOf(PDFDocument *model, BOOL create)
{
    if (model == nil)
        return nil;
    TSAnnotationState *state = objc_getAssociatedObject(model, &TSAnnotationStateKey);
    if (state == nil && create) {
        state = [[TSAnnotationState alloc] init];
        objc_setAssociatedObject(model, &TSAnnotationStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static void TSAnnotationSetContent(TSAnnotationState *state, NSUInteger content)
{
    state.editGeneration += 1;
    state.content = content;
    if (state.contentAtGeneration == nil)
        state.contentAtGeneration = [NSMutableDictionary dictionary];
    state.contentAtGeneration[@(state.editGeneration)] = @(content);
}

// A new content, which differs from an earlier one in `additions`, where that is known.
static void TSNoteEditLeaving(PDFDocument *model, TSAnnotationAdditions *_Nullable additions)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    if (state == nil)
        return;
    state.lastContent += 1;
    if (additions != nil) {
        if (state.additions == nil)
            state.additions = [NSMutableDictionary dictionary];
        state.additions[@(state.lastContent)] = additions;
    }
    TSAnnotationSetContent(state, state.lastContent);
    [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:model];
}

void TSAnnotationNoteEdit(PDFDocument *model)
{
    TSNoteEditLeaving(model, nil);
}

void TSAnnotationForgetAdditions(PDFDocument *model)
{
    TSStateOf(model, NO).additions = nil;
}

static BOOL TSHas(NSArray *_Nullable list, NSObject *object)
{
    return list != nil && [list indexOfObjectIdenticalTo:object] != NSNotFound;
}

static NSArray<PDFAnnotation *> *TSWithout(NSArray<PDFAnnotation *> *order, NSArray<PDFAnnotation *> *others)
{
    NSMutableArray<PDFAnnotation *> *rest = [NSMutableArray array];
    for (PDFAnnotation *annotation in order)
        if (!TSHas(others, annotation))
            [rest addObject:annotation];
    return rest;
}

// The very same annotations in the same order.
static BOOL TSSameOrder(NSArray<PDFAnnotation *> *a, NSArray<PDFAnnotation *> *b)
{
    if (a.count != b.count)
        return NO;
    for (NSUInteger i = 0; i < a.count; i++)
        if (a[i] != b[i])
            return NO;
    return YES;
}

void TSAnnotationNoteAddition(PDFDocument *model, PDFAnnotation *annotation, PDFPage *page, NSArray<PDFAnnotation *> *orderBefore)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    NSArray<PDFAnnotation *> *now = page.annotations;
    // A note may come with its popup.
    NSArray<PDFAnnotation *> *coming = TSWithout(now, orderBefore);
    if (page.document != model || !TSHas(coming, annotation) || !TSSameOrder(TSWithout(now, coming), orderBefore)) {
        TSAnnotationNoteEdit(model);
        return;
    }
    // From a saved PDF on, only what is added to that counts.
    TSAnnotationAdditions *before = state.content == state.savedContent ? nil : state.additions[@(state.content)];
    NSArray<PDFPage *> *pages = before.pages ?: @[];
    NSArray<NSArray<PDFAnnotation *> *> *orders = before.orders ?: @[];
    if (!TSHas(pages, page)) {
        pages = [pages arrayByAddingObject:page];
        orders = [orders arrayByAddingObject:[orderBefore copy]];
    }
    TSNoteEditLeaving(model, [[TSAnnotationAdditions alloc] initWithBase:before ? before.base : state.content
        added:[before.added ?: @[] arrayByAddingObjectsFromArray:coming] pages:pages orders:orders]);
}

void TSAnnotationNoteChange(PDFDocument *model, PDFAnnotation *annotation)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    TSAnnotationAdditions *additions = state.additions[@(state.content)];
    TSNoteEditLeaving(model, annotation != nil && TSHas(additions.added, annotation) ? additions : nil);
}

void TSAnnotationNoteRemoval(PDFDocument *model, PDFAnnotation *annotation, PDFPage *page, NSArray<PDFAnnotation *> *orderBefore)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    TSAnnotationAdditions *before = state.additions[@(state.content)];
    NSArray<PDFAnnotation *> *now = page.annotations;
    NSArray<PDFAnnotation *> *gone = TSWithout(orderBefore, now);
    // One that was there before went, or something else happened to the page.
    BOOL known = before != nil && TSHas(before.pages, page) && TSHas(gone, annotation) && TSWithout(gone, before.added).count == 0
        && TSSameOrder(TSWithout(orderBefore, gone), now);
    if (!known) {
        TSAnnotationNoteEdit(model);
        return;
    }
    NSArray<PDFAnnotation *> *left = TSWithout(before.added, gone);
    BOOL allBack = left.count == 0;
    for (NSUInteger i = 0; allBack && i < before.pages.count; i++)
        allBack = TSSameOrder(before.pages[i].annotations, before.orders[i]);
    if (allBack)
        TSAnnotationRestoreContent(model, before.base);
    else
        TSNoteEditLeaving(model, left.count == 0 ? nil
            : [[TSAnnotationAdditions alloc] initWithBase:before.base added:left pages:before.pages orders:before.orders]);
}

NSUInteger TSAnnotationContent(PDFDocument *model)
{
    return TSStateOf(model, NO).content;
}

void TSAnnotationRestoreContent(PDFDocument *model, NSUInteger content)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    if (state == nil)
        return;
    TSAnnotationSetContent(state, content);
    [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:model];
}

void TSAnnotationNoteLoss(PDFDocument *model)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    if (state == nil)
        return;
    // A save started before the edit does not count either.
    state.savedGeneration = state.editGeneration;
    state.savedContent = NSNotFound;
    state.additions = nil;
}

TSAnnotationWrittenFile *TSAnnotationSavedFile(PDFDocument *model)
{
    return TSStateOf(model, NO).savedFile;
}

void TSAnnotationForgetSave(PDFDocument *model)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    if (state == nil)
        return;
    state.savedFile = nil;
    // A PDF never changed since it was opened has nothing to lose; one changed back to that has, where it
    // was saved over its own file.
    BOOL untouched = state.lastContent == 0;
    state.savedContent = untouched ? 0 : NSNotFound;
    state.additions = nil;
    // A new generation, so that saving the same annotations again counts.
    TSAnnotationRestoreContent(model, state.content);
}

NSUInteger TSAnnotationEditGeneration(PDFDocument *model)
{
    return TSStateOf(model, NO).editGeneration;
}

BOOL TSAnnotationIsDirty(PDFDocument *model)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    return state != nil && state.content != state.savedContent;
}

void TSAnnotationNoteFullSave(PDFDocument *model, NSUInteger generation)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    // A save started earlier does not take back a later one.
    if (generation > state.savedGeneration) {
        state.savedGeneration = generation;
        NSNumber *content = state.contentAtGeneration[@(generation)];
        state.savedContent = content ? content.unsignedIntegerValue : (generation == 0 ? 0 : state.content);
    }
}

void TSAnnotationApproveDiscard(PDFDocument *model, TSAnnotationToken token)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    state.discardToken = token;
    state.discardGeneration = state.editGeneration;
}

void TSAnnotationRevokeDiscard(PDFDocument *model, TSAnnotationToken token)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    if (state != nil && state.discardToken == token && token != TSAnnotationTokenNone)
        state.discardToken = TSAnnotationTokenNone;
}

BOOL TSAnnotationMayDiscard(PDFDocument *model, TSAnnotationToken token)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    if (state == nil || state.content == state.savedContent)
        return YES;
    return token != TSAnnotationTokenNone && state.discardToken == token
        && state.discardGeneration == state.editGeneration;
}

BOOL TSAnnotationIsBusy(PDFDocument *model)
{
    return TSStateOf(model, NO).busy;
}

void TSAnnotationSetBusy(PDFDocument *model, BOOL busy)
{
    TSStateOf(model, YES).busy = busy;
}

void TSAnnotationLockEditing(PDFDocument *model, TSAnnotationToken owner)
{
    TSStateOf(model, YES).lockOwner = owner;
}

void TSAnnotationUnlockEditing(PDFDocument *model, TSAnnotationToken owner)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    if (state != nil && state.lockOwner == owner)
        state.lockOwner = TSAnnotationTokenNone;
}

TSAnnotationToken TSAnnotationEditingLockOwner(PDFDocument *model)
{
    return TSStateOf(model, NO).lockOwner;
}

BOOL TSAnnotationEditingAllowed(PDFDocument *model)
{
    TSAnnotationState *state = TSStateOf(model, NO);
    return state == nil || (!state.busy && state.lockOwner == TSAnnotationTokenNone);
}

#pragma mark Files

// A new URL each time: NSURL keeps the resource values it read.
static NSURL *TSFreshFileURL(NSURL *url)
{
    return [NSURL fileURLWithPath:url.path];
}

static NSArray<NSString *> *TSResolvedComponents(NSURL *url)
{
    NSURL *standard = TSFreshFileURL(url).URLByStandardizingPath;
    NSURL *resolved = standard.URLByResolvingSymlinksInPath ?: standard;
    return resolved.pathComponents;
}

// Volumes may ignore case: names that differ only in case count as the same, which keeps more.
static BOOL TSSameComponents(NSArray<NSString *> *a, NSArray<NSString *> *b, NSUInteger count)
{
    for (NSUInteger i = 0; i < count; i++)
        if ([a[i] compare:b[i] options:NSCaseInsensitiveSearch] != NSOrderedSame)
            return NO;
    return YES;
}

BOOL TSAnnotationSameFile(NSURL *a, NSURL *b)
{
    id first = nil, second = nil;
    NSURL *freshA = TSFreshFileURL(a), *freshB = TSFreshFileURL(b);
    if ([freshA getResourceValue:&first forKey:NSURLFileResourceIdentifierKey error:NULL] && first
        && [freshB getResourceValue:&second forKey:NSURLFileResourceIdentifierKey error:NULL] && second
        && [first isEqual:second])
        return YES;
    NSArray<NSString *> *ca = TSResolvedComponents(a), *cb = TSResolvedComponents(b);
    return ca.count == cb.count && TSSameComponents(ca, cb, ca.count);
}

NSString *TSAnnotationCopyName(NSString *name, BOOL allPages, NSURL *directory)
{
    NSString *base = name.stringByDeletingPathExtension;
    NSString *suffix = allPages ? @"-Annotated" : @"-AnnotatedPages";
    static NSRegularExpression *copy;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        copy = [NSRegularExpression regularExpressionWithPattern:@"^(.+?)(-Annotated(Pages)?)(?:-([1-9][0-9]{0,5}))?$"
                                                         options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators error:NULL];
    });
    NSTextCheckingResult *match = [copy firstMatchInString:base options:0 range:NSMakeRange(0, base.length)];
    if (match == nil)
        return [NSString stringWithFormat:@"%@%@.pdf", base, suffix];
    NSString *stem = [base substringWithRange:[match rangeAtIndex:1]];
    BOOL copyOfPages = [match rangeAtIndex:3].location != NSNotFound;
    NSInteger number = 0;
    // A copy of some pages stays one; the pages taken from a full copy start a series of their own.
    if (copyOfPages || allPages) {
        suffix = [base substringWithRange:[match rangeAtIndex:2]];
        NSRange digits = [match rangeAtIndex:4];
        number = digits.location == NSNotFound ? 1 : [base substringWithRange:digits].integerValue;
    }
    for (;;) {
        number++;
        NSString *numbered = number == 1 ? @"" : [NSString stringWithFormat:@"-%ld", (long)number];
        NSString *candidate = [NSString stringWithFormat:@"%@%@%@.pdf", stem, suffix, numbered];
        NSString *path = [directory URLByAppendingPathComponent:candidate].path;
        if (path == nil || ![NSFileManager.defaultManager fileExistsAtPath:path])
            return candidate;
    }
}

BOOL TSAnnotationDirectoryHoldsFile(NSURL *directory, NSURL *file)
{
    NSArray<NSString *> *cd = TSResolvedComponents(directory), *cf = TSResolvedComponents(file);
    return cd.count < cf.count && TSSameComponents(cd, cf, cd.count);
}

BOOL TSAnnotationFilterProtected(NSArray<NSString *> *candidates, NSArray<NSURL *> *protectedFiles,
                                 NSArray<NSString *> **kept)
{
    *kept = nil;
    NSMutableArray<NSURL *> *existing = [NSMutableArray array];
    for (NSURL *file in protectedFiles) {
        NSURL *fresh = TSFreshFileURL(file);
        // Gone: nothing to keep. Any other reason it cannot be looked at: nothing may be removed.
        struct stat info;
        if (lstat(fresh.fileSystemRepresentation, &info) != 0) {
            if (errno == ENOENT || errno == ENOTDIR)
                continue;
            return NO;
        }
        id identifier = nil;
        if (![fresh getResourceValue:&identifier forKey:NSURLFileResourceIdentifierKey error:NULL] || identifier == nil)
            return NO;
        [existing addObject:fresh];
    }
    NSMutableArray<NSString *> *result = [NSMutableArray arrayWithCapacity:candidates.count];
    for (NSString *path in candidates) {
        NSURL *candidate = [NSURL fileURLWithPath:path];
        BOOL protect = NO;
        for (NSURL *file in existing)
            if (TSAnnotationSameFile(candidate, file) || TSAnnotationDirectoryHoldsFile(candidate, file)) {
                protect = YES;
                break;
            }
        if (!protect)
            [result addObject:path];
    }
    *kept = result;
    return YES;
}

static NSData *TSDigestOf(NSData *data)
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    __block CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    [data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) {
        for (NSUInteger done = 0; done < range.length; ) {
            CC_LONG part = (CC_LONG)MIN(range.length - done, (NSUInteger)1 << 30);
            CC_SHA256_Update(&context, (const char *)bytes + done, part);
            done += part;
        }
    }];
    CC_SHA256_Final(digest, &context);
    return [NSData dataWithBytes:digest length:sizeof digest];
}

@implementation TSAnnotationWrittenFile {
    NSString *_state;
    NSString *_changeTime;
    NSData *_digest;
    // Follows the file when it is renamed or moved.
    NSURL *_reference;
}

// nil if the file has another content than what was written: another put its own there meanwhile.
- (nullable instancetype)initWithURL:(NSURL *)url data:(NSData *)data
{
    if ((self = [super init])) {
        _url = [url copy];
        NSString *changeTime = nil;
        _state = TSExternalPDFState(url.path, &changeTime);
        _changeTime = changeTime;
        NSData *written = _state == nil ? nil : [NSData dataWithContentsOfFile:url.path options:NSDataReadingMappedIfSafe error:NULL];
        if (![written isEqualToData:data])
            return nil;
        _digest = TSDigestOf(data);
        _reference = url.URLByResolvingSymlinksInPath.fileReferenceURL;
    }
    return self;
}

- (BOOL)isKept
{
    NSFileManager *files = NSFileManager.defaultManager;
    BOOL isFolder = NO;
    if ([files fileExistsAtPath:_url.path isDirectory:&isFolder])
        return !isFolder;
    NSURL *moved = _reference.filePathURL;
    NSString *state = TSExternalPDFSignature(moved.path);
    if (state == nil || ![[state substringFromIndex:moved.path.length] isEqualToString:[_state substringFromIndex:_url.path.length]])
        return NO;
    NSURLRelationship trash = NSURLRelationshipOther;
    return ![files getRelationship:&trash ofDirectory:NSTrashDirectory inDomain:0 toItemAtURL:moved error:NULL]
        || trash != NSURLRelationshipContains;
}

- (BOOL)isUnchanged
{
    NSString *changeTime = nil;
    NSString *state = TSExternalPDFState(_url.path, &changeTime);
    if (state == nil || ![state isEqualToString:_state])
        return NO;
    // Where times are kept in whole seconds, another file may have the same ones.
    BOOL wholeSeconds = [changeTime hasSuffix:@".000000000"];
    if ([changeTime isEqualToString:_changeTime] && !wholeSeconds)
        return YES;
    // Attributes set by a sync client change this time too: the content tells.
    NSData *now = [NSData dataWithContentsOfFile:_url.path options:NSDataReadingMappedIfSafe error:NULL];
    if (now == nil || ![TSDigestOf(now) isEqualToData:_digest])
        return NO;
    _changeTime = changeTime;
    return YES;
}

@end

NSArray<NSNumber *> *TSAnnotationRotations(PDFDocument *document)
{
    NSMutableArray<NSNumber *> *rotations = [NSMutableArray array];
    for (NSUInteger i = 0; i < document.pageCount; i++)
        [rotations addObject:@([document pageAtIndex:i].rotation)];
    return rotations;
}

// The PDF with its pages turned as given, whatever way they are turned in the document. The pages
// shown are not touched: they are turned in a copy.
static NSData *_Nullable TSDataOfPDF(PDFDocument *document, NSArray<NSNumber *> *_Nullable rotations)
{
    NSData *data = [document dataRepresentation];
    if (rotations == nil || data.length == 0 || [TSAnnotationRotations(document) isEqualToArray:rotations])
        return data;
    PDFDocument *copy = [[PDFDocument alloc] initWithData:data];
    // One that asks for a password is written as it is shown.
    if (copy == nil || copy.isLocked || copy.pageCount != rotations.count)
        return data;
    for (NSUInteger i = 0; i < rotations.count; i++) {
        PDFPage *page = [copy pageAtIndex:i];
        if (page.rotation != rotations[i].integerValue)
            page.rotation = rotations[i].integerValue;
    }
    return [copy dataRepresentation];
}

// Where the volume has no room, -[PDFDocument writeToURL:] may delete the file it replaces, or write
// a part of the PDF and still answer YES. The PDF is written here instead, and a file that is there
// is replaced only once the new one is complete; its permissions and other attributes are kept.
// The place is checked once more just before, and what is there afterwards has to be what was written.
static TSAnnotationWrittenFile *TSWritePDF(PDFDocument *document, NSURL *url, NSArray<NSNumber *> *_Nullable rotations, BOOL (^mayReplace)(NSURL *url))
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *place = TSFreshFileURL(url).URLByResolvingSymlinksInPath;
    NSString *before = TSExternalPDFSignature(place.path);
    BOOL isFolder = NO;
    BOOL there = [files fileExistsAtPath:place.path isDirectory:&isFolder];
    if ((mayReplace && !mayReplace(url)) || isFolder)
        return nil;
    @autoreleasepool {
        NSData *data = TSDataOfPDF(document, rotations);
        if (data.length == 0)
            return nil;
        BOOL (^asBefore)(void) = ^BOOL {
            NSString *now = TSExternalPDFSignature(place.path);
            return (mayReplace == nil || mayReplace(url)) && there == [files fileExistsAtPath:place.path]
                && (now == before || [now isEqualToString:before]);
        };
        NSURL *folder = there
            ? [files URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:place create:YES error:NULL] : nil;
        BOOL written = NO;
        if (folder == nil)
            written = asBefore() && [data writeToURL:place options:NSDataWritingAtomic error:NULL];
        else {
            NSURL *complete = [folder URLByAppendingPathComponent:place.lastPathComponent];
            written = [data writeToURL:complete options:0 error:NULL] && asBefore()
                && [files replaceItemAtURL:place withItemAtURL:complete backupItemName:nil options:0 resultingItemURL:NULL error:NULL];
            [files removeItemAtURL:folder error:NULL];
        }
        return written ? [[TSAnnotationWrittenFile alloc] initWithURL:url data:data] : nil;
    }
}

BOOL TSAnnotationWriteVerified(PDFDocument *document, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url))
{
    return TSWritePDF(document, url, nil, mayReplace) != nil;
}

BOOL TSAnnotationWriteAllPages(PDFDocument *model, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url))
{
    return TSAnnotationWriteAllPagesTurned(model, url, nil, mayReplace);
}

BOOL TSAnnotationWriteAllPagesTurned(PDFDocument *model, NSURL *url, NSArray<NSNumber *> *_Nullable rotations,
                                     BOOL (^ _Nullable mayReplace)(NSURL *url))
{
    NSUInteger generation = TSAnnotationEditGeneration(model);
    TSAnnotationWrittenFile *file = TSWritePDF(model, url, rotations, mayReplace);
    if (file == nil)
        return NO;
    TSAnnotationNoteFullSave(model, generation);
    TSStateOf(model, YES).savedFile = file;
    return YES;
}

#pragma mark The question

@implementation TSAnnotationSaveTarget

- (instancetype)init
{
    if ((self = [super init])) {
        _shownName = @"";
        _fileName = @"";
        _forbiddenURLs = @[];
        _cancellable = YES;
    }
    return self;
}

@end

static BOOL TSURLIsForbidden(NSURL *url, NSArray<NSURL *> *forbidden)
{
    for (NSURL *other in forbidden)
        if (TSAnnotationSameFile(url, other))
            return YES;
    return NO;
}

TSAnnotationGuardResult TSAnnotationGuardRun(PDFDocument *model, TSAnnotationToken token, BOOL interactive,
                                             TSAnnotationSaveTarget *target, id<TSAnnotationGuardUI> ui)
{
    if (model == nil)
        return TSAnnotationGuardContinue;
    if (TSAnnotationIsBusy(model))
        return TSAnnotationGuardRefused;
    if (TSAnnotationMayDiscard(model, token))
        return TSAnnotationGuardContinue;
    if (!interactive)
        return TSAnnotationGuardRefused;

    TSAnnotationSetBusy(model, YES);
    TSAnnotationGuardResult result = TSAnnotationGuardCancelled;
    @try {
        // An action that cannot be cancelled asks again until the annotations are saved or let go.
        NSString *name = target.fileName;
        NSURL *directory = target.directory;
        do {
            TSAnnotationAnswer answer = [ui askToSaveAnnotationsOf:target.shownName cancellable:target.cancellable];
            if (answer == TSAnnotationAnswerDontSave) {
                TSAnnotationApproveDiscard(model, token);
                result = TSAnnotationGuardDiscardApproved;
            } else if (answer == TSAnnotationAnswerSave) {
                for (;;) {
                    NSURL *url = [ui chooseURLWithName:name inDirectory:directory];
                    if (url == nil)
                        break;
                    name = url.lastPathComponent;
                    directory = url.URLByDeletingLastPathComponent;
                    if (target.isProtected && target.isProtected(url)) {
                        if ([ui respondsToSelector:@selector(reportProtectedURL:)])
                            [ui reportProtectedURL:url];
                        else
                            [ui reportForbiddenURL:url];
                        continue;
                    }
                    if (TSURLIsForbidden(url, target.forbiddenURLs)) {
                        [ui reportForbiddenURL:url];
                        continue;
                    }
                    BOOL (^mayReplace)(NSURL *) = ^BOOL(NSURL *place) {
                        return !(target.isProtected && target.isProtected(place)) && !TSURLIsForbidden(place, target.forbiddenURLs);
                    };
                    if (TSAnnotationWriteAllPages(model, url, mayReplace)) {
                        target.savedURL = url;
                        // Edits made while the panel was up are still unsaved: ask again.
                        result = TSAnnotationMayDiscard(model, token) ? TSAnnotationGuardContinue : TSAnnotationGuardCancelled;
                    } else
                        [ui reportFailureToWriteURL:url];
                    break;
                }
            }
        } while (!target.cancellable && result == TSAnnotationGuardCancelled);
    }
    @finally {
        TSAnnotationSetBusy(model, NO);
    }
    return result;
}
