//
//  TSSpreadCombineJob.m
//  TeXShop
//

#import "TSSpreadCombineJob.h"
#include <signal.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <sys/acl.h>
#include <sys/clonefile.h>
#include <copyfile.h>
#import <PDFKit/PDFKit.h>

// The jobs running: a job lives until it has finished, also when its document has gone.
static NSMutableSet *TSSpreadCombineRunningJobs;

// The folders this process made, each with the device and inode it was made with.
static NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *TSSpreadCombineOwnFolders;

NSString *TSSpreadCombinePDFTeXInFolder(NSString *folder)
{
    if (folder.length == 0)
        return nil;
    NSString *expanded = folder.stringByExpandingTildeInPath;
    if (![expanded hasPrefix:@"/"])
        return nil;
    NSString *path = [expanded stringByAppendingPathComponent:@"pdftex"];
    struct stat info;
    // A link to pdftex, as TeX Live installs it, counts as the file it leads to.
    if (stat(path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode))
        return nil;
    return access(path.fileSystemRepresentation, X_OK) == 0 ? path : nil;
}

// A folder only the user may change: the user's or the system's, nobody else may write in it (a
// shared folder with the sticky bit lets nobody else rename or remove what is the user's), and it has
// no access list.
static BOOL TSSpreadCombineFolderIsPrivate(NSString *path, BOOL stickyAllowed)
{
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) != 0 || !S_ISDIR(info.st_mode) || (info.st_uid != getuid() && info.st_uid != 0))
        return NO;
    if ((info.st_mode & 022) && !(stickyAllowed && (info.st_mode & S_ISVTX)))
        return NO;
    acl_t list = acl_get_link_np(path.fileSystemRepresentation, ACL_TYPE_EXTENDED);
    if (list == NULL)
        return errno == ENOENT;
    acl_entry_t entry;
    BOOL listed = acl_get_entry(list, ACL_FIRST_ENTRY, &entry) == 0;
    acl_free(list);
    return !listed;
}

// Whether a folder opens as the folders of the combined PDFs are opened.
static BOOL TSSpreadCombineCanOpenFolder(NSString *path)
{
    int folder = open(path.fileSystemRepresentation, O_RDONLY | O_DIRECTORY);
    if (folder < 0)
        return NO;
    close(folder);
    return YES;
}

// The temporary folder: TMPDIR, or that of the system. Used only when it and every folder above it can
// be changed by the user alone (or the system).
static NSString *TSSpreadCombineTemporaryFolder(void)
{
    static NSString *chosen;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // TMPDIR first, then the temporary folder of the system: the first the user alone may change.
        const char *tmp = getenv("TMPDIR");
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        if (tmp && tmp[0] == '/')
            [candidates addObject:[NSFileManager.defaultManager stringWithFileSystemRepresentation:tmp length:strlen(tmp)]];
        [candidates addObject:NSTemporaryDirectory()];
        for (NSString *given in candidates) {
            char real[PATH_MAX];
            NSString *resolved = realpath(given.fileSystemRepresentation, real)
                ? [NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)] : nil;
            struct stat info;
            // The folder itself is the user's alone, and so is every folder above it but the system's.
            // and the user may make the folders in it.
            BOOL private = resolved != nil && lstat(resolved.fileSystemRepresentation, &info) == 0 && info.st_uid == getuid() &&
                access(resolved.fileSystemRepresentation, R_OK | W_OK | X_OK) == 0 && TSSpreadCombineCanOpenFolder(resolved) &&
                TSSpreadCombineFolderIsPrivate(resolved, NO);
            for (NSString *above = resolved.stringByDeletingLastPathComponent; private && above.length > 1; above = above.stringByDeletingLastPathComponent)
                private = TSSpreadCombineFolderIsPrivate(above, YES);
            if (private) {
                chosen = resolved;
                break;
            }
        }
    });
    return chosen;
}

NSURL *TSSpreadCombineRoot(void)
{
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop";
    // With no folder of the user's alone, a root that never opens.
    NSString *temporary = TSSpreadCombineTemporaryFolder() ?: @"/nonexistent";
    NSString *path = [[temporary stringByAppendingPathComponent:identifier] stringByAppendingPathComponent:@"Combined PDFs"];
    return [NSURL fileURLWithPath:path isDirectory:YES];
}

static void TSSpreadCombineRemoveOwnFoldersAtExit(void)
{
    @autoreleasepool { TSSpreadCombineRemoveOwnFolders(); }
}

// A folder in an open folder, made if asked and missing, opened without following a link, and the
// user's; -1 when it is not.
static int TSSpreadCombineOpenOwnFolder(int parent, const char *name, BOOL make)
{
    if (make && mkdirat(parent, name, 0700) != 0 && errno != EEXIST)
        return -1;
    int folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    struct stat info;
    if (folder >= 0 && (fstat(folder, &info) != 0 || !S_ISDIR(info.st_mode) || info.st_uid != getuid())) {
        close(folder);
        folder = -1;
    }
    return folder;
}

// An open folder only the user may enter and change: no permission for others and no access list,
// set so when asked.
static BOOL TSSpreadCombineMakePrivate(int folder, BOOL make)
{
    if (make) {
        acl_t none = acl_init(0);
        if (none) {
            acl_set_fd(folder, none);
            acl_free(none);
        }
        fchmod(folder, 0700);
    }
    struct stat info;
    acl_t list = acl_get_fd_np(folder, ACL_TYPE_EXTENDED);
    acl_entry_t entry;
    // No list, or one with no entry; a list that cannot be read counts as one.
    BOOL listed = list ? acl_get_entry(list, ACL_FIRST_ENTRY, &entry) == 0 : errno != ENOENT;
    if (list)
        acl_free(list);
    return !listed && fstat(folder, &info) == 0 && (info.st_mode & 077) == 0;
}

// The root, opened through the folder of the application in the temporary folder, neither through a
// link and both the user's. Only the user enters the root: no permission for others and no access
// list, set when it is made ready; so nothing in it changes but by the user's own processes.
// -1 when it cannot be.
static int TSSpreadCombineOpenRoot(BOOL make)
{
    NSString *root = TSSpreadCombineRoot().path;
    NSString *temporary = root.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    int top = open(temporary.fileSystemRepresentation, O_RDONLY | O_DIRECTORY);
    if (top < 0)
        return -1;
    int application = TSSpreadCombineOpenOwnFolder(top, root.stringByDeletingLastPathComponent.lastPathComponent.fileSystemRepresentation, make);
    close(top);
    if (application < 0)
        return -1;
    if (!TSSpreadCombineMakePrivate(application, make)) {
        close(application);
        return -1;
    }
    int rootFolder = TSSpreadCombineOpenOwnFolder(application, root.lastPathComponent.fileSystemRepresentation, make);
    close(application);
    if (rootFolder < 0)
        return -1;
    if (!TSSpreadCombineMakePrivate(rootFolder, make)) {
        close(rootFolder);
        return -1;
    }
    return rootFolder;
}

// Removes a folder in an open folder: the folder opened once, checked (the user's, and the device and
// inode expected), and emptied through what was opened. Only then its name goes, which removes an
// empty folder only.
static BOOL TSSpreadCombineRemoveFolderAt(int parent, const char *name, const struct stat * _Nullable expected)
{
    int folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (folder < 0)
        return NO;
    struct stat info;
    if (fstat(folder, &info) != 0 || !S_ISDIR(info.st_mode) || info.st_uid != getuid() ||
        (expected && (info.st_dev != expected->st_dev || info.st_ino != expected->st_ino))) {
        close(folder);
        return NO;
    }
    int listing = dup(folder);
    DIR *entries = listing >= 0 ? fdopendir(listing) : NULL;
    BOOL emptied = entries != NULL;
    struct dirent *entry;
    while (entries && (entry = readdir(entries))) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
            continue;
        struct stat item;
        if (fstatat(folder, entry->d_name, &item, AT_SYMLINK_NOFOLLOW) != 0)
            emptied = NO;
        else if (S_ISDIR(item.st_mode))
            emptied = TSSpreadCombineRemoveFolderAt(folder, entry->d_name, NULL) && emptied;
        else if (unlinkat(folder, entry->d_name, 0) != 0)
            emptied = NO;
    }
    if (entries)
        closedir(entries);
    else if (listing >= 0)
        close(listing);
    close(folder);
    return emptied && unlinkat(parent, name, AT_REMOVEDIR) == 0;
}

// Removes a work folder this process made, the very folder it made.
static BOOL TSSpreadCombineRemoveOwnFolder(NSString *folder, NSArray<NSNumber *> *identity)
{
    if (![folder.stringByDeletingLastPathComponent isEqualToString:TSSpreadCombineRoot().path ?: @""] || identity.count != 2)
        return NO;
    int root = TSSpreadCombineOpenRoot(NO);
    if (root < 0)
        return NO;
    struct stat expected;
    expected.st_dev = (dev_t)identity[0].longLongValue;
    expected.st_ino = (ino_t)identity[1].unsignedLongLongValue;
    BOOL removed = TSSpreadCombineRemoveFolderAt(root, folder.lastPathComponent.fileSystemRepresentation, &expected);
    close(root);
    return removed;
}

NSURL *TSSpreadCombineNewWorkFolder(NSError **error)
{
    int root = TSSpreadCombineOpenRoot(YES);
    if (root < 0) {
        if (error)
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EPERM userInfo:nil];
        return nil;
    }
    NSString *name = [NSString stringWithFormat:@"%d-%@", getpid(), NSUUID.UUID.UUIDString];
    // mkdirat fails on a name that is there: the folder is new and this process's, and in the root only
    // the user's processes change anything.
    struct stat made;
    BOOL known = NO;
    if (mkdirat(root, name.fileSystemRepresentation, 0700) == 0) {
        int opened = openat(root, name.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
        known = opened >= 0 && fstat(opened, &made) == 0 && made.st_uid == getuid();
        if (opened >= 0)
            close(opened);
        if (!known)
            unlinkat(root, name.fileSystemRepresentation, AT_REMOVEDIR);
    }
    int failure = errno;
    close(root);
    if (!known) {
        if (error)
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:failure ?: EPERM userInfo:nil];
        return nil;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        TSSpreadCombineOwnFolders = [NSMutableDictionary dictionary];
        atexit(TSSpreadCombineRemoveOwnFoldersAtExit);
    });
    NSURL *folder = [TSSpreadCombineRoot() URLByAppendingPathComponent:name isDirectory:YES];
    NSString *own = folder.path;
    if (own)
        @synchronized (TSSpreadCombineOwnFolders) { TSSpreadCombineOwnFolders[own] = @[@((long long)made.st_dev), @((unsigned long long)made.st_ino)]; }
    return folder;
}

// The real path of the part of a path that exists (/var is /private/var), the rest as given.
static NSString *TSResolvedPath(NSString *path)
{
    NSString *existing = path.stringByStandardizingPath;
    NSMutableArray<NSString *> *rest = [NSMutableArray array];
    char real[PATH_MAX];
    while (existing.length > 1 && realpath(existing.fileSystemRepresentation, real) == NULL) {
        [rest insertObject:existing.lastPathComponent atIndex:0];
        existing = existing.stringByDeletingLastPathComponent;
    }
    NSString *resolved = realpath(existing.fileSystemRepresentation, real)
        ? [NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)] : existing;
    for (NSString *component in rest)
        resolved = [resolved stringByAppendingPathComponent:component];
    return resolved;
}

BOOL TSSpreadCombineURLIsTemporary(NSURL *url)
{
    if (!url.isFileURL)
        return NO;
    NSString *root = TSResolvedPath(TSSpreadCombineRoot().path);
    NSString *path = TSResolvedPath(url.path);
    return [path hasPrefix:[root stringByAppendingString:@"/"]];
}

void TSSpreadCombineRemoveWorkFolderOfURL(NSURL *url)
{
    if (!url.isFileURL || TSSpreadCombineOwnFolders == nil)
        return;
    NSString *folder = url.path.stringByDeletingLastPathComponent;
    BOOL own = NO;
    @synchronized (TSSpreadCombineOwnFolders) {
        for (NSString *candidate in TSSpreadCombineOwnFolders.allKeys)
            if ([TSResolvedPath(candidate) isEqualToString:TSResolvedPath(folder)]) {
                folder = candidate;
                own = YES;
                break;
            }
    }
    if (!own)
        return;
    NSArray<NSNumber *> *identity;
    @synchronized (TSSpreadCombineOwnFolders) { identity = TSSpreadCombineOwnFolders[folder]; }
    // A folder that cannot be removed now is removed when TeXShop quits or at the next launch.
    if (TSSpreadCombineRemoveOwnFolder(folder, identity))
        @synchronized (TSSpreadCombineOwnFolders) { [TSSpreadCombineOwnFolders removeObjectForKey:folder]; }
}

void TSSpreadCombineRemoveOwnFolders(void)
{
    if (TSSpreadCombineOwnFolders == nil)
        return;
    NSDictionary<NSString *, NSArray<NSNumber *> *> *folders;
    @synchronized (TSSpreadCombineOwnFolders) { folders = [TSSpreadCombineOwnFolders copy]; }
    [folders enumerateKeysAndObjectsUsingBlock:^(NSString *folder, NSArray<NSNumber *> *identity, BOOL *stop) {
        TSSpreadCombineRemoveOwnFolder(folder, identity);
    }];
}

// Folders are named <pid>-<UUID>; atexit does not run after a crash. Only real folders of the user whose
// process is gone; links are not followed.
void TSSpreadCombineRemoveStaleFolders(void)
{
    int root = TSSpreadCombineOpenRoot(NO);
    if (root < 0)
        return;
    int listing = dup(root);
    DIR *entries = listing >= 0 ? fdopendir(listing) : NULL;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    struct dirent *entry;
    while (entries && (entry = readdir(entries))) {
        NSString *name = [NSString stringWithUTF8String:entry->d_name];
        if (name)
            [names addObject:name];
    }
    if (entries)
        closedir(entries);
    else if (listing >= 0)
        close(listing);
    NSCharacterSet *nonDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    for (NSString *name in names) {
        NSRange separator = [name rangeOfString:@"-"];
        if (separator.location == NSNotFound || separator.location == 0 || separator.location > 9)
            continue;
        NSString *pidString = [name substringToIndex:separator.location];
        if ([pidString rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
            ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:NSMaxRange(separator)]])
            continue;
        pid_t pid = (pid_t)pidString.intValue;
        if (pid <= 0 || pid == getpid() || kill(pid, 0) == 0 || errno == EPERM)
            continue;
        // Through the root as opened and checked, the folder as opened.
        TSSpreadCombineRemoveFolderAt(root, name.fileSystemRepresentation, NULL);
    }
    close(root);
}

NSString *TSSpreadCombineFileName(NSString *sourceName, NSString *words, NSString *pages)
{
    NSString *base = sourceName.stringByDeletingPathExtension;
    if (base.length == 0)
        base = sourceName.length ? sourceName : @"PDF";
    // A name holds no slash; a colon shows as a slash in the Finder.
    base = [[base stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    NSString *tail = [@" " stringByAppendingString:words];
    if (pages.length)
        tail = [tail stringByAppendingFormat:@" %@", pages];
    tail = [tail stringByAppendingString:@".pdf"];
    // A name holds no slash; a colon shows as a slash in the Finder.
    tail = [[tail stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    const NSUInteger limit = 255;
    NSUInteger tailBytes = [tail lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    // Shortened at the end of a character as it is seen (a letter with its accents, an emoji).
    while (base.length && [base lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + tailBytes > limit) {
        NSRange last = [base rangeOfComposedCharacterSequenceAtIndex:base.length - 1];
        base = [base substringToIndex:last.location];
    }
    return [base stringByAppendingString:tail];
}

NSString *TSSpreadCombineFirstError(NSString *log)
{
    NSArray<NSString *> *lines = [log componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    for (NSUInteger i = 0; i < lines.count; i++) {
        if (![lines[i] hasPrefix:@"!"])
            continue;
        NSMutableString *text = [lines[i] mutableCopy];
        // TeX wraps its log at 79 characters: a line that long goes on in the next.
        NSUInteger j = i;
        while (lines[j].length >= 79 && j + 1 < lines.count) {
            j++;
            [text appendString:lines[j]];
        }
        NSString *trimmed = [[text substringFromIndex:1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (trimmed.length > 200)
            trimmed = [[trimmed substringToIndex:[trimmed rangeOfComposedCharacterSequenceAtIndex:199].location] stringByAppendingString:@"…"];
        return trimmed.length ? trimmed : nil;
    }
    return nil;
}

// pdfTeX for the job.tex of a work folder.
static NSTask *TSSpreadCombineTask(NSString *pdftex, NSURL *folder, NSString *searchPath)
{
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:pdftex];
    task.arguments = @[@"-ini", @"-interaction=nonstopmode", @"-halt-on-error", @"-no-shell-escape", @"./job.tex"];
    task.currentDirectoryURL = folder;
    // Only what pdfTeX needs: no TEXINPUTS or other settings of TeX from TeXShop's environment.
    NSDictionary<NSString *, NSString *> *inherited = NSProcessInfo.processInfo.environment;
    NSMutableDictionary<NSString *, NSString *> *environment = [NSMutableDictionary dictionary];
    environment[@"PATH"] = searchPath;
    environment[@"HOME"] = inherited[@"HOME"] ?: NSHomeDirectory();
    environment[@"TMPDIR"] = inherited[@"TMPDIR"] ?: NSTemporaryDirectory();
    environment[@"LANG"] = @"C";
    task.environment = environment;
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    return task;
}

// The PDF pdfTeX wrote in this job: a file of its own, a page for each sheet, at the size and the turn of
// the sheet.
static BOOL TSSpreadCombineCheckPDF(NSURL *url, NSArray<TSSpreadCombineSheet *> *sheets)
{
    struct stat info;
    if (lstat(url.path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode) || info.st_uid != getuid() || info.st_nlink != 1)
        return NO;
    // PDFKit, which shows it, reads it with the same pages.
    PDFDocument *shown = [[PDFDocument alloc] initWithURL:url];
    if (shown == nil || shown.pageCount != sheets.count)
        return NO;
    CGPDFDocumentRef document = CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
    if (document == NULL)
        return NO;
    BOOL good = (NSUInteger)CGPDFDocumentGetNumberOfPages(document) == sheets.count;
    for (NSUInteger i = 0; good && i < sheets.count; i++) {
        CGPDFPageRef page = CGPDFDocumentGetPage(document, i + 1);
        CGRect box = page ? CGPDFPageGetBoxRect(page, kCGPDFMediaBox) : CGRectNull;
        CGSize want = sheets[i].size;
        good = page != NULL && CGPDFPageGetRotationAngle(page) == sheets[i].turn &&
            fabs(box.size.width - want.width) <= 0.01 && fabs(box.size.height - want.height) <= 0.01;
    }
    CGPDFDocumentRelease(document);
    return good;
}

#pragma mark - A PDF as it is

BOOL TSSpreadCombineCopyPDF(NSURL *source, NSURL *copy)
{
    const char *from = source.path.fileSystemRepresentation, *to = copy.path.fileSystemRepresentation;
    if (from == NULL || to == NULL)
        return NO;
    int in = open(from, O_RDONLY);
    if (in < 0)
        return NO;
    struct stat info;
    BOOL copied = NO;
    if (fstat(in, &info) == 0 && S_ISREG(info.st_mode)) {
        // Only the bytes: not the permissions, a lock or the attributes of the file.
        if (fclonefileat(in, AT_FDCWD, to, CLONE_NOOWNERCOPY) == 0) {
            copied = lchflags(to, 0) == 0 && chmod(to, 0600) == 0;
            if (!copied)
                unlink(to);
        } else if (errno != EEXIST) {
            int out = open(to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
            if (out >= 0) {
                copied = fcopyfile(in, out, NULL, COPYFILE_DATA) == 0;
                if (close(out) != 0)
                    copied = NO;
                if (!copied)
                    unlink(to);
            }
        }
    }
    close(in);
    return copied;
}

NSURL *TSSpreadCombineTurnedPDF(NSURL *source, NSArray<NSNumber *> *turns, NSString *pdftex, NSString *searchPath)
{
    NSURL *folder = TSSpreadCombineNewWorkFolder(NULL);
    if (folder == nil)
        return nil;
    NSURL *input = [folder URLByAppendingPathComponent:@"input.pdf"], *written = [folder URLByAppendingPathComponent:@"job.pdf"];
    NSArray<TSSpreadCombineSheet *> *sheets = nil;
    CGPDFDocumentRef file = TSSpreadCombineCopyPDF(source, input) ? CGPDFDocumentCreateWithURL((__bridge CFURLRef)input) : NULL;
    size_t count = file ? CGPDFDocumentGetNumberOfPages(file) : 0;
    if (count > 0 && count == turns.count) {
        NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(TSSpreadCombinePage)];
        TSSpreadCombinePage *pages = data.mutableBytes;
        for (size_t i = 0; i < count; i++) {
            CGPDFPageRef page = CGPDFDocumentGetPage(file, i + 1);
            pages[i].mediaBox = page ? CGPDFPageGetBoxRect(page, kCGPDFMediaBox) : CGRectZero;
            pages[i].fileTurn = page ? CGPDFPageGetRotationAngle(page) : 0;
            pages[i].shownTurn = turns[i].integerValue;
        }
        sheets = TSSpreadCombineTurnedSheets(pages, count);
    }
    CGPDFDocumentRelease(file);
    BOOL good = NO;
    NSURL *tex = [folder URLByAppendingPathComponent:@"job.tex"];
    if (sheets && tex && [TSSpreadCombineTeXSource(sheets) writeToURL:tex atomically:NO encoding:NSUTF8StringEncoding error:NULL]) {
        NSTask *task = TSSpreadCombineTask(pdftex, folder, searchPath);
        task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
        task.standardError = [NSFileHandle fileHandleWithNullDevice];
        dispatch_semaphore_t ended = dispatch_semaphore_create(0);
        task.terminationHandler = ^(NSTask *done) { dispatch_semaphore_signal(ended); };
        if ([task launchAndReturnError:NULL]) {
            if (dispatch_semaphore_wait(ended, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)) == 0)
                good = task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0 &&
                    TSSpreadCombineCheckPDF(written, sheets);
            else
                kill(task.processIdentifier, SIGKILL);
        }
    }
    if (good)
        return written;
    TSSpreadCombineRemoveWorkFolderOfURL(input);
    return nil;
}

NSString *TSSpreadCombineFileState(NSURL *url)
{
    const char *path = url.path.fileSystemRepresentation;
    struct stat info;
    if (path == NULL || lstat(path, &info) != 0)
        return nil;
    return [NSString stringWithFormat:@"%d:%llu:%lld:%lld.%ld:%lld.%ld", info.st_dev, (unsigned long long)info.st_ino, (long long)info.st_size,
            (long long)info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, (long long)info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec];
}

// A new file only the user may open, from the moment it is made: without the access list files take over
// from their folder. Open to write, or -1; a file that is there is not opened.
static int TSSpreadCombineOpenNewFile(const char *path)
{
    const int how = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW;
    int file = -1;
    mode_t mode = 0600;
    filesec_t security = filesec_init();
    acl_t none = acl_init(1);
    acl_flagset_t flags;
    if (security && none && acl_get_flagset_np(none, &flags) == 0 && acl_add_flag_np(flags, ACL_FLAG_NO_INHERIT) == 0 &&
        filesec_set_property(security, FILESEC_MODE, &mode) == 0 && filesec_set_property(security, FILESEC_ACL, &none) == 0) {
        file = openx_np(path, how, security);
        // Refused by a volume without access lists: used only when the file is known to have none.
        if (file < 0 && (errno == EINVAL || errno == ENOTSUP || errno == EOPNOTSUPP) && (file = open(path, how, mode)) >= 0) {
            errno = 0;
            acl_t list = acl_get_fd_np(file, ACL_TYPE_EXTENDED);
            acl_entry_t entry;
            BOOL known = list ? acl_get_entry(list, ACL_FIRST_ENTRY, &entry) != 0 && errno == EINVAL
                : errno == ENOENT || errno == ENOTSUP || errno == EOPNOTSUPP;
            if (!known) {
                close(file);
                unlink(path);
                file = -1;
            }
            if (list)
                acl_free(list);
        }
    }
    if (none)
        acl_free(none);
    if (security)
        filesec_free(security);
    return file;
}

// Puts a PDF, a file or the data of one, at url.
static BOOL TSSpreadCombinePut(NSURL *pdf, NSData *data, NSURL *url, BOOL (^mayReplace)(NSURL *))
{
    const char *place = url.path.fileSystemRepresentation;
    if (place == NULL)
        return NO;
    // Made ready on the volume of the place first, then put there at once: in the system's folder for that, or on
    // a volume without one beside the place. Written, and given its permissions, through the file as opened:
    // whatever is put under its name meanwhile gets neither.
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = [files URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:url create:YES error:NULL];
    NSURL *copy = folder ? [folder URLByAppendingPathComponent:@"ready.pdf"]
        : [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.pdf", NSUUID.UUID.UUIDString]];
    const char *ready = copy.path.fileSystemRepresentation, *from = pdf.path.fileSystemRepresentation;
    int file = -1;
    BOOL copied = NO, put = NO;
    if (ready && folder && pdf && TSSpreadCombineCopyPDF(pdf, copy)) {
        // In the folder of the user's alone, a clone when it can be.
        file = open(ready, O_RDONLY | O_NOFOLLOW);
        copied = file >= 0;
    } else if (ready && (file = TSSpreadCombineOpenNewFile(ready)) >= 0) {
        if (data) {
            NSFileHandle *handle = [[NSFileHandle alloc] initWithFileDescriptor:file closeOnDealloc:NO];
            copied = [handle writeData:data error:NULL];
        } else {
            int in = from ? open(from, O_RDONLY) : -1;
            copied = in >= 0 && fcopyfile(in, file, NULL, COPYFILE_DATA) == 0;
            if (in >= 0)
                close(in);
        }
    }
    struct stat made, old, now;
    BOOL known = file >= 0 && fstat(file, &made) == 0;
    if (copied && known) {
        BOOL replaces = lstat(place, &old) == 0;
        if (replaces) {
            put = S_ISREG(old.st_mode) && access(place, W_OK) == 0 && mayReplace(url) &&
                [files replaceItemAtURL:url withItemAtURL:copy backupItemName:nil options:0 resultingItemURL:NULL error:NULL];
            // The permissions as they were, for the same owner and group only.
            if (put && lstat(place, &now) == 0 && S_ISREG(now.st_mode)) {
                if (now.st_gid != old.st_gid && lchown(place, (uid_t)-1, old.st_gid) == 0)
                    now.st_gid = old.st_gid;
                if (now.st_uid == old.st_uid && now.st_gid == old.st_gid && (now.st_mode & 0777) != (old.st_mode & 0777))
                    lchmod(place, old.st_mode & 0777);
            }
        } else if (mayReplace(url)) {
            put = renamex_np(ready, place, RENAME_EXCL) == 0;
            // A volume without such a rename: a file that is there is not replaced by this either.
            if (!put && (errno == ENOTSUP || errno == EINVAL))
                put = [files moveItemAtURL:copy toURL:url error:NULL];
            // Once it is in its place, the permissions new files get. It is saved also when they cannot be set.
            mode_t mask = umask(0);
            umask(mask);
            if (put)
                fchmod(file, 0666 & ~mask);
        }
    }
    if (file >= 0)
        close(file);
    if (folder)
        [files removeItemAtURL:folder error:NULL];
    else if (known && !put && lstat(ready, &now) == 0 && now.st_dev == made.st_dev && now.st_ino == made.st_ino)
        // Only while the name still is that of the file made.
        unlink(ready);
    return put;
}

BOOL TSSpreadCombinePutPDF(NSURL *pdf, NSURL *url, BOOL (^mayReplace)(NSURL *))
{
    return TSSpreadCombinePut(pdf, nil, url, mayReplace);
}

BOOL TSSpreadCombinePutPDFData(NSData *data, NSURL *url, BOOL (^mayReplace)(NSURL *))
{
    return data.length > 0 && TSSpreadCombinePut(nil, data, url, mayReplace);
}

@interface TSSpreadCombineJob ()
@property (nonatomic, readwrite) BOOL finished;
@end

@implementation TSSpreadCombineJob {
    NSString *_pdftex;
    NSURL *_workFolder;
    NSArray<TSSpreadCombineSheet *> *_sheets;
    NSString *_searchPath;
    NSString *_outputName;
    NSTask *_task;
    NSMutableData *_pending;        // a line of the output not yet ended
    BOOL _cancelled;
    void (^_completion)(TSSpreadCombineOutcome, NSURL *, NSString *);
    dispatch_group_t _reading;
    NSUInteger _reported;
    BOOL _checking;         // the result is being read
}

- (instancetype)initWithPDFTeX:(NSString *)pdftex workFolder:(NSURL *)workFolder sheets:(NSArray<TSSpreadCombineSheet *> *)sheets
                    searchPath:(NSString *)searchPath outputName:(NSString *)outputName
{
    self = [super init];
    if (self) {
        _pdftex = [pdftex copy];
        _workFolder = workFolder;
        _sheets = [sheets copy];
        _searchPath = [searchPath copy];
        _outputName = [outputName copy];
        _pending = [NSMutableData data];
    }
    return self;
}

- (NSUInteger)sheetCount
{
    return _sheets.count;
}

- (void)finishWithOutcome:(TSSpreadCombineOutcome)outcome output:(NSURL *)output detail:(NSString *)detail
{
    if (self.finished)
        return;
    self.finished = YES;
    if (outcome != TSSpreadCombineSucceeded)
        TSSpreadCombineRemoveWorkFolderOfURL([_workFolder URLByAppendingPathComponent:@"input.pdf"]);
    void (^completion)(TSSpreadCombineOutcome, NSURL *, NSString *) = _completion;
    _completion = nil;
    self.progress = nil;
    self.otherInput = nil;
    if (completion)
        completion(outcome, output, detail);
    [TSSpreadCombineRunningJobs removeObject:self];
}

- (void)startWithCompletion:(void (^)(TSSpreadCombineOutcome, NSURL *, NSString *))completion
{
    _completion = [completion copy];
    if (TSSpreadCombineRunningJobs == nil)
        TSSpreadCombineRunningJobs = [NSMutableSet set];
    [TSSpreadCombineRunningJobs addObject:self];
    if (_cancelled) {
        [self finishWithOutcome:TSSpreadCombineCancelled output:nil detail:nil];
        return;
    }
    [self run];
}

// pdfTeX did not make the PDF: once more from another input.pdf, when there is one.
- (void)runWithOtherInputOrFail:(NSString *)detail
{
    NSArray<TSSpreadCombineSheet *> *(^otherInput)(void) = self.otherInput;
    self.otherInput = nil;
    NSArray<TSSpreadCombineSheet *> *sheets = otherInput ? otherInput() : nil;
    if (sheets.count == 0) {
        [self finishWithOutcome:TSSpreadCombineFailed output:nil detail:detail];
        return;
    }
    _sheets = [sheets copy];
    _pending.length = 0;
    _reported = 0;
    _checking = NO;
    NSURL *failed = [_workFolder URLByAppendingPathComponent:@"job.pdf"];
    if (failed)
        [NSFileManager.defaultManager removeItemAtURL:failed error:NULL];
    [self run];
}

- (void)run
{
    NSURL *source = [_workFolder URLByAppendingPathComponent:@"job.tex"];
    NSError *error = nil;
    if (![TSSpreadCombineTeXSource(_sheets) writeToURL:source atomically:NO encoding:NSUTF8StringEncoding error:&error]) {
        [self finishWithOutcome:TSSpreadCombineFailed output:nil detail:nil];
        return;
    }
    NSTask *task = TSSpreadCombineTask(_pdftex, _workFolder, _searchPath);
    NSPipe *output = [NSPipe pipe], *errors = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = errors;
    dispatch_group_t reading = dispatch_group_create();
    _reading = reading;
    __weak TSSpreadCombineJob *weakSelf = self;
    __weak NSTask *weakTask = task;
    // Both pipes are read to their end, so that pdfTeX never waits on a full pipe; only the lines
    // of the progress are kept.
    dispatch_group_enter(reading);
    output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        if (data.length == 0) {
            handle.readabilityHandler = nil;
            dispatch_group_leave(reading);
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf takeOutput:data ofTask:weakTask]; });
    };
    dispatch_group_enter(reading);
    errors.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        if (handle.availableData.length == 0) {
            handle.readabilityHandler = nil;
            dispatch_group_leave(reading);
        }
    };
    task.terminationHandler = ^(NSTask *ended) {
        // The output is read to its end before the result is looked at; a process pdfTeX left behind
        // holding the pipes is not waited for more than two seconds, nor after a cancel.
        dispatch_group_notify(reading, dispatch_get_main_queue(), ^{
            [weakSelf taskEnded:ended];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            TSSpreadCombineJob *job = weakSelf;
            if (job && job->_cancelled)
                [job taskEnded:ended];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [weakSelf taskEnded:ended];
        });
    };
    _task = task;
    if (![task launchAndReturnError:&error]) {
        output.fileHandleForReading.readabilityHandler = nil;
        errors.fileHandleForReading.readabilityHandler = nil;
        _task = nil;
        [self finishWithOutcome:TSSpreadCombineFailed output:nil detail:nil];
    }
}

- (void)takeOutput:(NSData *)data ofTask:(NSTask *)task
{
    // Not of a pdfTeX that ended before this one was started.
    if (self.finished || task == nil || task != _task)
        return;
    [_pending appendData:data];
    const char *bytes = _pending.bytes;
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < _pending.length; i++) {
        if (bytes[i] != '\n')
            continue;
        NSString *line = [[NSString alloc] initWithBytes:bytes + start length:i - start encoding:NSUTF8StringEncoding];
        start = i + 1;
        if (![line hasPrefix:@"TSCOMBINE "])
            continue;
        NSInteger done = [line substringFromIndex:10].integerValue;
        if (done > 0 && (NSUInteger)done <= _sheets.count && (NSUInteger)done > _reported) {
            _reported = (NSUInteger)done;
            if (self.progress)
                self.progress(_reported, _sheets.count);
        }
    }
    [_pending replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
    // A line longer than any progress line is not kept.
    if (_pending.length > 4096)
        _pending.length = 0;
}

- (void)taskEnded:(NSTask *)task
{
    // Told more than once of the same end, also after pdfTeX was started again.
    if (self.finished || task == nil || task != _task)
        return;
    _task = nil;
    if (_cancelled) {
        [self finishWithOutcome:TSSpreadCombineCancelled output:nil detail:nil];
        return;
    }
    NSURL *log = [_workFolder URLByAppendingPathComponent:@"job.log"];
    if (task.terminationReason != NSTaskTerminationReasonExit || task.terminationStatus != 0) {
        // The end of the log, where TeX stopped: at most 64 KB of it.
        NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:log error:NULL];
        unsigned long long size = 0;
        NSData *data = nil;
        if (handle && [handle seekToEndReturningOffset:&size error:NULL] &&
            [handle seekToOffset:size > 65536 ? size - 65536 : 0 error:NULL])
            data = [handle readDataUpToLength:65536 error:NULL];
        [handle closeAndReturnError:NULL];
        NSString *text = data ? ([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?:
                                 [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding]) : nil;
        [self runWithOtherInputOrFail:text ? TSSpreadCombineFirstError(text) : nil];
        return;
    }
    NSURL *written = [_workFolder URLByAppendingPathComponent:@"job.pdf"];
    NSURL *final = [_workFolder URLByAppendingPathComponent:_outputName];
    NSString *folder = _workFolder.path ?: @"";
    NSArray<TSSpreadCombineSheet *> *sheets = _sheets;
    _checking = YES;
    // The PDF is read away from the main thread; a cancel meanwhile still counts.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL good = TSSpreadCombineCheckPDF(written, sheets) &&
            rename(written.path.fileSystemRepresentation, final.path.fileSystemRepresentation) == 0;
        if (good)
            for (NSString *name in @[@"input.pdf", @"job.tex", @"job.log"])
                [NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_cancelled)
                [self finishWithOutcome:TSSpreadCombineCancelled output:nil detail:nil];
            else if (good)
                [self finishWithOutcome:TSSpreadCombineSucceeded output:final detail:nil];
            else
                [self runWithOtherInputOrFail:nil];
        });
    });
}

- (void)stopNow
{
    if (self.finished)
        return;
    _cancelled = YES;
    NSTask *task = _task;
    if (task.running) {
        kill(task.processIdentifier, SIGKILL);
        [task waitUntilExit];
    }
    [self finishWithOutcome:TSSpreadCombineCancelled output:nil detail:nil];
}

- (void)cancel
{
    if (self.finished || _cancelled)
        return;
    _cancelled = YES;
    NSTask *task = _task;
    if (task == nil || !task.running) {
        // Not started: cancelled now. Ended, its result not yet taken: the end is a cancel.
        if (task == nil && !_checking)
            [self finishWithOutcome:TSSpreadCombineCancelled output:nil detail:nil];
        return;
    }
    [task terminate];
    // A pdfTeX that does not stop is stopped after two seconds.
    pid_t pid = task.processIdentifier;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (task.running)
            kill(pid, SIGKILL);
    });
}

@end
