// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationGuard.m
 */

#include <sys/acl.h>
#include <sys/stat.h>
#import "TSAnnotationGuard.h"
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
@property TSAnnotationToken discardToken;
@property NSUInteger discardGeneration;
@property BOOL busy;
@property TSAnnotationToken lockOwner;
@end

@implementation TSAnnotationState
@end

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

void TSAnnotationNoteEdit(PDFDocument *model)
{
    TSAnnotationState *state = TSStateOf(model, YES);
    if (state == nil)
        return;
    state.lastContent += 1;
    TSAnnotationSetContent(state, state.lastContent);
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

// The PDF is made in memory and read back with all its pages; it goes to a file of another name beside
// the one chosen, which only the user may read while it is written (no access list), and then takes the
// place of the file at once: a file replaced keeps its permissions and other attributes, and stays as it
// was if anything fails. The place is checked once more just before. A link, or a file the user may not
// write, is not replaced.
BOOL TSAnnotationWriteVerified(PDFDocument *document, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url))
{
    NSString *path = url.path;
    NSString *folder = path.stringByDeletingLastPathComponent;
    NSData *data = document.dataRepresentation;
    if (path == nil || folder.length == 0 || data.length == 0)
        return NO;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    CGPDFDocumentRef check = provider ? CGPDFDocumentCreateWithProvider(provider) : NULL;
    BOOL whole = check && (NSUInteger)CGPDFDocumentGetNumberOfPages(check) == document.pageCount;
    if (check)
        CGPDFDocumentRelease(check);
    if (provider)
        CGDataProviderRelease(provider);
    if (!whole || (mayReplace && !mayReplace(url)))
        return NO;
    struct stat info;
    BOOL exists = lstat(path.fileSystemRepresentation, &info) == 0;
    if (exists && (!S_ISREG(info.st_mode) || access(path.fileSystemRepresentation, W_OK) != 0))
        return NO;
    NSString *temporary = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@".annotated-%@.pdf", NSUUID.UUID.UUIDString]];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0)
        return NO;
    acl_t none = acl_init(0);
    if (none) {
        acl_set_fd(fd, none);
        acl_free(none);
    }
    BOOL good = fchmod(fd, 0600) == 0;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger done = 0; good && done < data.length; ) {
        ssize_t written = write(fd, bytes + done, data.length - done);
        if (written < 0 && errno == EINTR)
            continue;
        good = written > 0;
        if (good)
            done += (NSUInteger)written;
    }
    good = good && fsync(fd) == 0;
    good = close(fd) == 0 && good;
    // Checked once more, just before it is put in place.
    good = good && (mayReplace == nil || mayReplace(url));
    if (good && exists)
        good = [NSFileManager.defaultManager replaceItemAtURL:url withItemAtURL:[NSURL fileURLWithPath:temporary]
                                               backupItemName:nil options:0 resultingItemURL:NULL error:NULL];
    else if (good)
        good = rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation) == 0 &&
            chmod(path.fileSystemRepresentation, 0644) == 0;
    if (!good)
        unlink(temporary.fileSystemRepresentation);
    return good;
}

BOOL TSAnnotationWriteAllPages(PDFDocument *model, NSURL *url, BOOL (^ _Nullable mayReplace)(NSURL *url))
{
    NSUInteger generation = TSAnnotationEditGeneration(model);
    if (!TSAnnotationWriteVerified(model, url, mayReplace))
        return NO;
    TSAnnotationNoteFullSave(model, generation);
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
