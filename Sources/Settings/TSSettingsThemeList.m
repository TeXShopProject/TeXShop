// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsThemeList.h"
#import "TSThemeFileStore.h"
#import "TSSettingsThemePreview.h"
#import "TSListBottomBar.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static const NSInteger TSThemeListVisibleRows = 8;
static const CGFloat TSThemeListRowHeight = 24;

/// The space the inset style keeps at each side of the rows.
static CGFloat TSThemeListInset(NSTableView *table)
{
    return table.effectiveStyle == NSTableViewStyleInset ? 10 : 0;
}

/// Whether two names of themes, either of which may be missing, are the same.
static BOOL TSThemeListSameTitle(NSString *_Nullable a, NSString *_Nullable b)
{
    if (a == nil || b == nil) return a == nil && b == nil;
    NSString *first = a, *second = b;
    return [first isEqualToString:second];
}

/// While the sample of a theme is shown: its file, the folder of themes and the folder that holds that one (TeXShop's
/// folder in the Library), watched. The file may be written into, replaced (as an atomic save does: the file watched
/// is then deleted), renamed or deleted; either folder may be moved, deleted or unmounted, as when a backup is put in
/// its place. A change to another file of either folder is not heard. `changed` is called on the main queue.
@interface TSSettingsThemeWatch : NSObject
@property (readonly, copy) NSString *title;
/// Whether the file watched is the one at its path now, and each folder watched the one at its path.
@property (readonly) BOOL fileIsCurrent, foldersAreCurrent;
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithTitle:(NSString *)title file:(NSURL *)file folder:(NSURL *)folder
                               changed:(void (^)(TSSettingsThemeWatch *watch, BOOL folder))changed NS_DESIGNATED_INITIALIZER;
/// Watches the file at its path now in place of the one watched; NO when it cannot be.
- (BOOL)watchFileAgain;
- (void)cancel;
@end

/// A source of events of a file or folder at a path, on the main queue; the descriptor is closed when it is cancelled.
static dispatch_source_t _Nullable TSThemeWatchSource(NSURL *url, unsigned long mask, int *descriptorOut, dispatch_block_t handler)
{
    const char *path = url.fileSystemRepresentation;
    int descriptor = open(path, O_EVTONLY | O_CLOEXEC);
    if (descriptor < 0) return nil;
    dispatch_source_t _Nullable created = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)descriptor, mask, dispatch_get_main_queue());
    if (created == nil) {
        close(descriptor);
        return nil;
    }
    dispatch_source_t source = created;
    dispatch_source_set_event_handler(source, handler);
    dispatch_source_set_cancel_handler(source, ^{
        close(descriptor);
    });
    *descriptorOut = descriptor;
    dispatch_resume(source);
    return source;
}

static void TSThemeWatchCancel(dispatch_source_t _Nullable source)
{
    if (source == nil) return;
    dispatch_source_t cancelled = source;
    dispatch_source_cancel(cancelled);
}

/// Whether the descriptor is open on what the path names now.
static BOOL TSThemeWatchIsCurrent(int descriptor, NSURL *url)
{
    struct stat opened, named;
    if (fstat(descriptor, &opened) != 0 || stat(url.fileSystemRepresentation, &named) != 0) return NO;
    return opened.st_dev == named.st_dev && opened.st_ino == named.st_ino;
}

@interface TSSettingsThemeWatch ()
@property (copy) NSURL *file;
@property (copy) void (^changed)(TSSettingsThemeWatch *, BOOL);
@property (strong, nullable) dispatch_source_t fileSource;
@property int fileDescriptor;
/// The folders watched, their sources and their descriptors, in the same order.
@property (copy) NSArray<NSURL *> *folders;
@property (strong) NSMutableArray<dispatch_source_t> *folderSources;
@property (strong) NSMutableArray<NSNumber *> *folderDescriptors;
@end

@implementation TSSettingsThemeWatch

- (nullable instancetype)initWithTitle:(NSString *)title file:(NSURL *)file folder:(NSURL *)folder
                               changed:(void (^)(TSSettingsThemeWatch *, BOOL))changed
{
    if (!(self = [super init])) return nil;
    _title = [title copy];
    _file = [file copy];
    _changed = [changed copy];
    _fileDescriptor = -1;
    NSURL *_Nullable aboveOrNil = folder.URLByDeletingLastPathComponent;
    NSMutableArray<NSURL *> *folders = [NSMutableArray arrayWithObject:folder];
    if (aboveOrNil != nil) {
        NSURL *above = aboveOrNil;
        [folders addObject:above];
    }
    _folders = [folders copy];
    _folderSources = [NSMutableArray array];
    _folderDescriptors = [NSMutableArray array];
    __weak TSSettingsThemeWatch *weakSelf = self;
    for (NSURL *watched in _folders) {
        int descriptor = -1;
        dispatch_source_t _Nullable source = TSThemeWatchSource(watched, DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, &descriptor, ^{
            [weakSelf sawChangeOfFolder:YES];
        });
        if (source == nil) {
            [self cancel];
            return nil;
        }
        dispatch_source_t opened = source;
        [_folderSources addObject:opened];
        [_folderDescriptors addObject:@(descriptor)];
    }
    if (![self watchFileAgain]) {
        [self cancel];
        return nil;
    }
    return self;
}

- (BOOL)watchFileAgain
{
    TSThemeWatchCancel(self.fileSource);
    self.fileSource = nil;
    __weak TSSettingsThemeWatch *weakSelf = self;
    int descriptor = -1;
    self.fileSource = TSThemeWatchSource(self.file, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE,
                                         &descriptor, ^{
        [weakSelf sawChangeOfFolder:NO];
    });
    self.fileDescriptor = descriptor;
    return self.fileSource != nil;
}

- (void)sawChangeOfFolder:(BOOL)folder
{
    if (self.fileSource == nil || self.folderSources.count == 0) return;
    self.changed(self, folder);
}

- (BOOL)fileIsCurrent
{
    return self.fileSource != nil && TSThemeWatchIsCurrent(self.fileDescriptor, self.file);
}

- (BOOL)foldersAreCurrent
{
    if (self.folderSources.count != self.folders.count) return NO;
    for (NSUInteger index = 0; index < self.folders.count; index++)
        if (!TSThemeWatchIsCurrent(self.folderDescriptors[index].intValue, self.folders[index])) return NO;
    return YES;
}

- (void)cancel
{
    TSThemeWatchCancel(self.fileSource);
    self.fileSource = nil;
    for (dispatch_source_t source in self.folderSources) dispatch_source_cancel(source);
    [self.folderSources removeAllObjects];
    [self.folderDescriptors removeAllObjects];
}

- (void)dealloc
{
    [self cancel];
}

@end

/// A table that offers files dropped on it to the list, and whose contextual menu names the row clicked. The Space bar
/// and Escape are the list's, for the sample of the selected theme.
@interface TSSettingsThemeTable : NSTableView
@property (weak, nullable) TSSettingsThemeList *list;
@end

/// The outer view of the list: a press of the Space bar that the table left to the next responder ends here.
@interface TSSettingsThemeListView : NSView
@property (weak, nullable) TSSettingsThemeList *list;
@end

@interface TSSettingsThemeList () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate, NSMenuItemValidation>
@property (weak) id<TSSettingsThemeListOwner> owner;
@property (strong) TSThemeFileStore *store;
@property (copy, nullable) NSURL *bundledDirectory;
@property (copy) NSString *(^text)(NSString *);
@property (readwrite, copy) NSArray<NSString *> *titles;
@property (strong) NSMenu *contextMenu;
@property BOOL reloading;
@property (readwrite, strong) TSSettingsThemePreview *preview;
/// While the table handles a key, the sample waits: the key may change the selection and scroll the list, in either
/// order, and the sample is placed once both are done.
@property BOOL handlingKey;
/// The row selected and where the list was scrolled to before the table handled the key.
@property NSInteger rowBeforeKey;
@property NSPoint scrollOriginBeforeKey;
/// The press of the Space bar the table is handling, and whether it went into a name being typed to select its row.
@property (strong, nullable) NSEvent *spaceBeingHandled;
@property BOOL typedNameTookSpace;
/// Where the list was scrolled to when the sample was placed.
@property NSPoint previewScrollOrigin;
/// The clip views around the list (Settings scrolls its pane), and where they were scrolled to when the sample was
/// placed.
@property (copy) NSArray<NSClipView *> *outerClips;
@property (copy) NSArray<NSValue *> *outerOriginsAtPreview;
/// The theme that the name just taken from the list renamed, and its new name.
@property (copy, nullable) NSString *renamedFrom, *renamedTo;
/// While a sample is shown: the watch of its theme's file and of the folder of themes.
@property (strong, nullable) TSSettingsThemeWatch *themeWatch;
/// While the list scrolls to bring a row into view for the sample.
@property BOOL placingSample;
- (void)tableWillHandleKey:(NSEvent *)event;
- (void)tableDidHandleKey:(NSEvent *)event;
@end

@implementation TSSettingsThemeTable

- (void)keyDown:(NSEvent *)event
{
    TSSettingsThemeList *_Nullable list = self.list;
    if (list == nil) {
        [super keyDown:event];
        return;
    }
    NSEventModifierFlags modifiers = event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand);
    NSString *characters = event.charactersIgnoringModifiers ?: @"";
    if (modifiers == 0 && [characters isEqualToString:@"\e"] && list.preview.shownTitle != nil) {
        [list.preview close];
        return;
    }
    // The Space bar goes to the table first, as every other key: it belongs to a name while one is being typed to
    // select its row. The list learns from the table whether it did, and shows or closes the sample when it did not.
    list.spaceBeingHandled = modifiers == 0 && [characters isEqualToString:@" "] ? event : nil;
    [list tableWillHandleKey:event];
    [super keyDown:event];
    [list tableDidHandleKey:event];
}

- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow
{
    [super viewWillMoveToWindow:newWindow];
    if (newWindow == nil) [self.list.preview close];
}

- (void)viewDidHide
{
    [super viewDidHide];
    [self.list.preview close];
}

@end

@implementation TSSettingsThemeListView

- (void)keyDown:(NSEvent *)event
{
    TSSettingsThemeList *_Nullable list = self.list;
    if (list != nil && list.spaceBeingHandled == event) return;
    [super keyDown:event];
}

@end

@implementation TSSettingsThemeList

- (instancetype)initWithStore:(TSThemeFileStore *)store bundledDirectory:(NSURL *)bundledDirectory
                        owner:(id<TSSettingsThemeListOwner>)owner text:(NSString *(^)(NSString *))text
{
    if (!(self = [super init])) return nil;
    _store = store;
    _bundledDirectory = [bundledDirectory copy];
    _owner = owner;
    _text = [text copy];
    _titles = @[];
    _outerClips = @[];
    _outerOriginsAtPreview = @[];
    _preview = [TSSettingsThemePreview new];
    __weak TSSettingsThemeList *weakSelf = self;
    _preview.sampleDidClose = ^{
        [weakSelf stopWatching];
    };
    [self buildView];
    return self;
}

#pragma mark View

- (void)buildView
{
    TSSettingsThemeTable *table = [[TSSettingsThemeTable alloc] initWithFrame:NSZeroRect];
    table.list = self;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.minWidth = 40;
    column.width = 40;
    column.title = self.text(@"group.appearance.1.title");
    [table addTableColumn:column];
    table.headerView = nil;
    table.style = NSTableViewStyleInset;
    table.rowHeight = TSThemeListRowHeight;
    table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    table.allowsEmptySelection = NO;
    table.backgroundColor = NSColor.clearColor;
    table.dataSource = self;
    table.delegate = self;
    table.identifier = @"settings.theme-list.table";
    table.accessibilityLabel = self.text(@"group.appearance.1.title");
    [table registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    [table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    self.contextMenu = [[NSMenu alloc] initWithTitle:@""];
    self.contextMenu.delegate = self;
    table.menu = self.contextMenu;
    _tableView = table;

    NSScrollView *scroll = [NSScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.automaticallyAdjustsContentInsets = NO;
    scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    scroll.documentView = table;
    // The names take the visible width of the list, never more: the list never scrolls sideways.
    scroll.contentView.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitColumn) name:NSViewFrameDidChangeNotification object:scroll.contentView];
    // The sample of a theme stands beside its row: it closes when the row moves away.
    scroll.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listDidScroll:) name:NSViewBoundsDidChangeNotification object:scroll.contentView];

    TSListBottomBar *bar = [[TSListBottomBar alloc] initWithTarget:self
                                                         addAction:@selector(addTheme:) addToolTip:self.text(@"theme.list.add")
                                                      removeAction:@selector(deleteTheme:) removeToolTip:self.text(@"theme.list.remove")
                                                    actionsToolTip:self.text(@"theme.list.actions")];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.actionsButton.menu.delegate = self;
    _addButton = bar.addButton;
    _removeButton = bar.removeButton;
    _actionsButton = bar.actionsButton;
    _addButton.identifier = @"settings.theme-list.add";
    _removeButton.identifier = @"settings.theme-list.remove";
    _actionsButton.identifier = @"settings.theme-list.actions";

    // The rounded frame around the list and its bar.
    NSView *frame = [TSListFrameView new];
    frame.translatesAutoresizingMaskIntoConstraints = NO;
    frame.identifier = @"settings.theme-list.frame";
    [frame addSubview:scroll];
    [frame addSubview:bar];
    CGFloat height = TSThemeListVisibleRows * TSThemeListRowHeight + 12;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:frame.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor],
        [scroll.heightAnchor constraintEqualToConstant:height],
        [bar.topAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:frame.bottomAnchor],
    ]];
    // Settings places the list by its outer view and removes that view's own constraints (the frame's stay with it),
    // then fits the frame to the outer view again (TSSettingsPaneComposer).
    TSSettingsThemeListView *view = [TSSettingsThemeListView new];
    view.list = self;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.identifier = @"settings.theme-list";
    [view addSubview:frame];
    [self fitFrameToView:view];
    _view = view;
}

- (void)fitFrameToView:(NSView *)view
{
    NSView *frame = view.subviews.firstObject;
    if (frame == nil) return;
    [NSLayoutConstraint activateConstraints:@[
        [frame.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [frame.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [frame.topAnchor constraintEqualToAnchor:view.topAnchor],
        [frame.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
    ]];
}

- (void)fitColumn
{
    NSTableColumn *column = self.tableView.tableColumns.firstObject;
    NSClipView *clip = self.tableView.enclosingScrollView.contentView;
    if (column == nil || clip == nil) return;
    CGFloat visible = NSWidth(clip.bounds);
    CGFloat width = MAX(column.minWidth, visible - self.tableView.intercellSpacing.width - 2 * TSThemeListInset(self.tableView));
    if (fabs(column.width - width) > 0.5) column.width = width;
    if (fabs(NSWidth(self.tableView.frame) - visible) > 0.5) [self.tableView setFrameSize:NSMakeSize(visible, NSHeight(self.tableView.frame))];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_preview close];
    [self stopWatching];
}

#pragma mark State

// As TSBundledThemeNameIsUsersOwnInDirectory (TSLibraryRepair) reads it from the folder's record: names in any case and
// Unicode form.
static BOOL TSSettingsThemeTitleIsUsersOwn(NSURL *directory, NSString *title)
{
    NSURL *recordURL = [directory URLByAppendingPathComponent:@".BundledThemes.plist"];
    if (recordURL == nil) return NO;
    NSData *data = [NSData dataWithContentsOfURL:recordURL];
    id record = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    id names = [record isKindOfClass:NSDictionary.class] ? record[@"UsersOwn"] : nil;
    if (![names isKindOfClass:NSArray.class]) return NO;
    NSString *key = title.precomposedStringWithCanonicalMapping.lowercaseString;
    for (id name in names)
        if ([name isKindOfClass:NSString.class] && [[name precomposedStringWithCanonicalMapping].lowercaseString isEqualToString:key]) return YES;
    return NO;
}

- (BOOL)isBundledTitle:(NSString *)title
{
    if (title.length > 0 && (self.titleIsUsersOwn != nil ? self.titleIsUsersOwn(title) : TSSettingsThemeTitleIsUsersOwn(self.store.directory, title))) return NO;
    NSURL *url = [self bundledURLForTitle:title];
    return url != nil && [NSFileManager.defaultManager fileExistsAtPath:url.path ?: @""];
}

- (nullable NSURL *)bundledURLForTitle:(NSString *)title
{
    if (self.bundledDirectory == nil || title.length == 0 || [title containsString:@"/"]) return nil;
    return [self.bundledDirectory URLByAppendingPathComponent:[title stringByAppendingPathExtension:@"plist"] ?: title];
}

- (nullable NSDictionary<NSString *, id> *)bundledColorsForTitle:(NSString *)title
{
    NSURL *url = [self isBundledTitle:title] ? [self bundledURLForTitle:title] : nil;
    NSData *data = url != nil ? [NSData dataWithContentsOfURL:url] : nil;
    id colors = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    return [colors isKindOfClass:NSDictionary.class] ? colors : nil;
}

/// A color the copy has and TeXShop's has too, but different. A color missing from either is not counted: TeXShop
/// gives a missing color its default, and older copies lack the colors added since.
- (BOOL)isChangedTitle:(NSString *)title
{
    NSDictionary<NSString *, id> *bundled = [self bundledColorsForTitle:title];
    NSDictionary<NSString *, id> *colors = bundled != nil ? [self.store readTitle:title] : nil;
    if (colors == nil) return NO;
    for (NSString *key in colors) {
        if ([key isEqualToString:@"Title"]) continue;
        id mine = colors[key], original = bundled[key];
        if (original == nil) continue;
        if ([mine isKindOfClass:NSArray.class] && [original isKindOfClass:NSArray.class]) {
            NSArray *a = mine, *b = original;
            if (a.count != b.count) return YES;
            for (NSUInteger i = 0; i < a.count; i++) {
                if (![a[i] isKindOfClass:NSNumber.class] || ![b[i] isKindOfClass:NSNumber.class]) {
                    if (![a[i] isEqual:b[i]]) return YES;
                } else if (fabs([a[i] doubleValue] - [b[i] doubleValue]) > 0.5 / 255) return YES;
            }
        } else if (![mine isEqual:original]) return YES;
    }
    return NO;
}

- (void)reload
{
    [self.preview close];
    self.reloading = YES;
    self.titles = [self.store titles];
    [self.tableView reloadData];
    NSString *editing = self.owner.editingThemeTitle;
    NSUInteger row = editing != nil ? [self.titles indexOfObject:editing] : NSNotFound;
    if (row != NSNotFound) {
        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        [self.tableView scrollRowToVisible:(NSInteger)row];
    } else [self.tableView deselectAll:nil];
    self.reloading = NO;
    [self updateButtons];
}

- (nullable NSString *)selectedTitle
{
    NSInteger row = self.tableView.selectedRow;
    return row >= 0 && (NSUInteger)row < self.titles.count ? self.titles[(NSUInteger)row] : nil;
}

/// The row of the contextual menu, else the selected row.
- (nullable NSString *)targetTitle
{
    NSInteger row = self.tableView.clickedRow;
    if (row >= 0 && (NSUInteger)row < self.titles.count) return self.titles[(NSUInteger)row];
    return [self selectedTitle];
}

- (void)updateButtons
{
    NSString *title = [self selectedTitle];
    self.removeButton.enabled = title != nil && ![self isBundledTitle:title];
}

- (void)selectTitle:(NSString *)title
{
    NSUInteger row = [self.titles indexOfObject:title];
    if (row == NSNotFound) return;
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self.tableView scrollRowToVisible:(NSInteger)row];
}

/// The owner learns of the change first, so that the rows show the themes of Light and Dark Mode as they now are.
- (void)changedTitle:(nullable NSString *)oldTitle to:(nullable NSString *)newTitle select:(nullable NSString *)select
{
    [self.owner themeListDidChangeTitle:oldTitle to:newTitle];
    [self.preview close];
    self.reloading = YES;
    self.titles = [self.store titles];
    [self.tableView reloadData];
    self.reloading = NO;
    NSString *_Nullable chosen = select;
    BOOL selected = NO;
    if (chosen != nil) {
        NSString *title = chosen;
        if ([self.titles containsObject:title]) {
            [self selectTitle:title];
            selected = YES;
        }
    }
    if (!selected) [self reload];
    [self updateButtons];
}

- (void)showError:(NSError *)error title:(NSString *)title
{
    NSString *message = nil;
    if ([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileWriteFileExistsError)
        message = [NSString stringWithFormat:self.text(@"theme.list.nameTaken"), title];
    else if ([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileWriteInvalidFileNameError)
        message = [NSString stringWithFormat:self.text(@"theme.list.badName"), title];
    else if ([error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadCorruptFileError)
        message = [NSString stringWithFormat:self.text(@"theme.list.notTheme"), title];
    else if ([error.domain isEqualToString:NSCocoaErrorDomain] && (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError) &&
             [self errorIsAboutTheme:error title:title])
        message = [NSString stringWithFormat:self.text(@"theme.list.missing"), title];
    [self.owner themeListShowError:message ?: error.localizedDescription ?: title];
}

// The error is about the theme's own file in the Themes folder, not a file elsewhere (where it was to be exported,
// or a file to import): only then is the theme "no longer in the Themes folder".
- (BOOL)errorIsAboutTheme:(NSError *)error title:(NSString *)title
{
    NSString *path = error.userInfo[NSFilePathErrorKey];
    if (path == nil) path = [error.userInfo[NSURLErrorKey] path];
    if (path == nil) return NO;
    if ([path isEqualToString:title]) return YES; // TSThemeFileStore names the theme by its title
    NSString *own = [self.store URLForTitle:title].path.stringByStandardizingPath;
    return own != nil && [path.stringByStandardizingPath isEqualToString:own];
}

- (void)refreshTitle:(NSString *)title
{
    NSUInteger row = [self.titles indexOfObject:title];
    if (row == NSNotFound) return;
    // Its sample shows the colors as they were.
    if (TSThemeListSameTitle(self.preview.shownTitle, title)) [self.preview close];
    [self.tableView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:row] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

- (void)themeWentMissing:(NSString *)title
{
    [self.owner themeListShowError:[NSString stringWithFormat:self.text(@"theme.list.missing"), title]];
    [self.owner themeListDidChangeTitle:title to:nil];
    NSArray<NSString *> *remaining = [self.store titles];
    NSString *next = [remaining containsObject:self.owner.lightThemeTitle ?: @""] ? self.owner.lightThemeTitle : remaining.firstObject;
    [self.owner themeListDidChooseTitle:next];
    [self reload];
}

- (void)themeCannotBeRead:(NSString *)title
{
    [self.owner themeListShowError:[NSString stringWithFormat:self.text(@"theme.list.notTheme"), title]];
    NSString *next = nil;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSString *_Nullable lightTitle = self.owner.lightThemeTitle;
    if (lightTitle != nil) {
        NSString *light = lightTitle;
        [candidates addObject:light];
    }
    [candidates addObjectsFromArray:[self.store titles]];
    for (NSString *candidate in candidates)
        if (![candidate isEqualToString:title] && [self.store readTitle:candidate] != nil) { next = candidate; break; }
    [self.owner themeListDidChooseTitle:next];
    [self reload];
}

#pragma mark Actions

- (IBAction)addTheme:(id)sender
{
    NSDictionary<NSString *, id> *colors = self.owner.newThemeColors;
    if (colors == nil) return;
    NSString *untitled = self.text(@"theme.list.untitled");
    NSError *error = nil;
    NSString *title = [self.store addColors:colors title:untitled error:&error];
    if (title == nil) {
        [self showError:error title:untitled];
        return;
    }
    [self changedTitle:nil to:title select:title];
    [self beginEditingTitle:title];
}

- (IBAction)duplicateTheme:(id)sender
{
    NSString *title = [self targetTitle];
    NSDictionary<NSString *, id> *colors = title != nil ? [self.store readTitle:title] : nil;
    if (colors == nil) return;
    NSString *proposed = [NSString stringWithFormat:self.text(@"theme.list.copy"), title];
    NSError *error = nil;
    NSString *copy = [self.store addColors:colors title:proposed error:&error];
    if (copy == nil) {
        [self showError:error title:proposed];
        return;
    }
    [self changedTitle:nil to:copy select:copy];
}

- (IBAction)renameTheme:(id)sender
{
    NSString *title = [self targetTitle];
    if (title == nil || [self isBundledTitle:title]) return;
    [self selectTitle:title];
    [self beginEditingTitle:title];
}

- (void)beginEditingTitle:(NSString *)title
{
    NSUInteger row = [self.titles indexOfObject:title];
    if (row == NSNotFound || self.tableView.window == nil) return;
    // The sample is of a theme under its name: it does not stay while the name is typed.
    [self.preview close];
    [self.tableView editColumn:0 row:(NSInteger)row withEvent:nil select:YES];
}

- (IBAction)restoreTheme:(id)sender
{
    NSString *title = [self targetTitle];
    NSDictionary<NSString *, id> *bundled = title != nil ? [self bundledColorsForTitle:title] : nil;
    if (bundled == nil) return;
    NSError *error = nil;
    if (![self.store writeColors:bundled title:title error:&error]) {
        [self showError:error title:title];
        return;
    }
    [self changedTitle:title to:title select:self.selectedTitle];
}

- (IBAction)deleteTheme:(id)sender
{
    NSString *title = [self targetTitle];
    NSWindow *window = self.owner.themeListWindow;
    if (title == nil || [self isBundledTitle:title]) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:self.text(@"theme.list.deleteQuestion"), title];
    // The user chose to delete: Move to Trash is the default button, not red (Human Interface Guidelines, Alerts).
    [alert addButtonWithTitle:self.text(@"theme.list.moveToTrash")];
    [alert addButtonWithTitle:self.text(@"theme.list.cancel")].keyEquivalent = @"\e";
    void (^answer)(NSModalResponse) = ^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        [self trashTitle:title];
    };
    if (window != nil) [alert beginSheetModalForWindow:window completionHandler:answer];
}

- (void)trashTitle:(NSString *)title
{
    NSUInteger row = [self.titles indexOfObject:title];
    NSError *error = nil;
    if (![self.store trashTitle:title error:&error]) {
        [self showError:error title:title];
        return;
    }
    // The theme after it takes its place, or the one before it at the end of the list.
    NSString *next = nil;
    NSArray<NSString *> *remaining = [self.store titles];
    if (remaining.count > 0 && row != NSNotFound) next = remaining[MIN(row, remaining.count - 1)];
    BOOL wasEditing = [self.owner.editingThemeTitle isEqualToString:title];
    [self.owner themeListDidChangeTitle:title to:nil];
    if (wasEditing) [self.owner themeListDidChooseTitle:next];
    [self reload];
}

- (IBAction)exportTheme:(id)sender
{
    NSString *title = [self targetTitle];
    NSWindow *window = self.owner.themeListWindow;
    if (title == nil || window == nil) return;
    // Exported is what can be imported again. A theme that is gone, cannot be opened, or is not one (changed
    // elsewhere, or without a color) is not offered, and the reason is told.
    NSURL *source = [self.store URLForTitle:title];
    NSError *readError = nil;
    NSData *_Nullable dataOrNil = nil;
    if (source != nil) {
        NSURL *sourceURL = source;
        dataOrNil = [NSData dataWithContentsOfURL:sourceURL options:0 error:&readError];
    }
    if (dataOrNil == nil) {
        [self showError:readError ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:@{NSFilePathErrorKey: title}] title:title];
        return;
    }
    NSData *data = dataOrNil;
    if ([self.store readTitle:title] == nil || ![self exportable:data]) {
        [self.owner themeListShowError:[NSString stringWithFormat:self.text(@"theme.list.notTheme"), title]];
        return;
    }
    NSSavePanel *save = [NSSavePanel savePanel];
    save.nameFieldStringValue = [title stringByAppendingPathExtension:@"plist"] ?: title;
    [save beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        NSError *error = nil;
        NSURL *url = save.URL;
        if (response == NSModalResponseOK && url != nil && ![self.store exportTitle:title toURL:url check:^BOOL(NSData *exported) { return [self exportable:exported]; } error:&error])
            [self showError:error title:title];
    }];
}

// What an import of the file would require (themeListAcceptsData:).
- (BOOL)exportable:(NSData *)data
{
    id<TSSettingsThemeListOwner> owner = self.owner;
    return ![owner respondsToSelector:@selector(themeListAcceptsData:)] || [owner themeListAcceptsData:data];
}

- (IBAction)importThemes:(id)sender
{
    NSWindow *window = self.owner.themeListWindow;
    if (window == nil) return;
    NSOpenPanel *open = [NSOpenPanel openPanel];
    open.allowsMultipleSelection = YES;
    [open beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self importURLs:open.URLs];
    }];
}

- (NSArray<NSString *> *)importURLs:(NSArray<NSURL *> *)urls
{
    NSMutableArray<NSString *> *imported = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSError *error = nil;
        id<TSSettingsThemeListOwner> owner = self.owner;
        NSString *title = [self.store importFileAtURL:url check:^BOOL(NSData *data) {
            return ![owner respondsToSelector:@selector(themeListAcceptsData:)] || [owner themeListAcceptsData:data];
        } error:&error];
        if (title == nil) {
            [self showError:error title:url.lastPathComponent ?: @""];
            continue;
        }
        [imported addObject:title];
        [self.owner themeListDidChangeTitle:nil to:title];
    }
    [self reload];
    if (imported.lastObject != nil) [self selectTitle:imported.lastObject];
    return imported;
}

- (IBAction)showThemeInFinder:(id)sender
{
    NSString *title = [self targetTitle];
    NSURL *url = title != nil ? [self.store URLForTitle:title] : nil;
    if (url != nil) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
}

#pragma mark Quick Look

- (BOOL)offersQuickLook
{
    id<TSSettingsThemeListOwner> owner = self.owner;
    return owner != nil && [owner respondsToSelector:@selector(themeListStyleForColors:)];
}

/// Whether the name of a theme is being edited in the list.
- (BOOL)isEditingName
{
    NSResponder *_Nullable responder = self.tableView.window.firstResponder;
    NSTextView *_Nullable editor = [responder isKindOfClass:NSTextView.class] ? (NSTextView *)responder : nil;
    if (editor == nil || !editor.fieldEditor) return NO;
    id _Nullable delegate = editor.delegate;
    NSView *_Nullable field = [delegate isKindOfClass:NSView.class] ? delegate : nil;
    return field != nil && [field isDescendantOf:self.tableView];
}

/// Shows the sample of a theme beside the part of its row that is in view, in the colors its file has now. The file
/// and the folders above it are watched first; then the name of the file is checked and the file read: a change that
/// ends in between is heard. A theme whose file has not that very name now (renamed elsewhere, in case only too)
/// shows none: the list shows the new name when it is read again. A theme that cannot be read, or a row out of view,
/// shows none; while the sample of the same theme is shown, a file that cannot be read now (being written) leaves it
/// as it is.
- (void)showPreviewOfTitle:(NSString *)title bringingRowIntoView:(BOOL)scrolls
{
    id<TSSettingsThemeListOwner> owner = self.owner;
    if (![self.titles containsObject:title] || ![self offersQuickLook] || owner == nil || self.tableView.window == nil) {
        [self closeSample];
        return;
    }
    TSSettingsThemeWatch *_Nullable watch = [self watchForTitle:title];
    if (watch == nil || !TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {
        [self closeSample];
        return;
    }
    NSDictionary<NSString *, id> *_Nullable read = [self.store readTitle:title];
    if (read == nil) {
        if (!TSThemeListSameTitle(self.preview.shownTitle, title)) [self closeSample];
        return;
    }
    NSDictionary<NSString *, id> *colors = read;
    [self placePreviewOfTitle:title colors:colors bringingRowIntoView:scrolls];
}

/// Shows the sample of a theme in the colors given (read from its file) beside the part of its row that is in view,
/// after bringing the row into view if asked to. A row out of view shows none.
- (void)placePreviewOfTitle:(NSString *)title colors:(NSDictionary<NSString *, id> *)colors bringingRowIntoView:(BOOL)scrolls
{
    id<TSSettingsThemeListOwner> owner = self.owner;
    NSTableView *table = self.tableView;
    NSUInteger row = [self.titles indexOfObject:title];
    if (row == NSNotFound || owner == nil || table.window == nil) {
        [self closeSample];
        return;
    }
    if (scrolls) [self bringRowIntoView:(NSInteger)row];
    NSRect rect = NSIntersectionRect(NSInsetRect([table rectOfRow:(NSInteger)row], TSThemeListInset(table), 0), table.visibleRect);
    if (NSIsEmptyRect(rect)) {
        [self closeSample];
        return;
    }
    BOOL currentLine = [owner respondsToSelector:@selector(themeListHighlightsCurrentLine)] && owner.themeListHighlightsCurrentLine;
    self.previewScrollOrigin = table.enclosingScrollView.contentView.bounds.origin;
    [self observeOuterScrolling];
    self.outerOriginsAtPreview = [self outerScrollOrigins];
    [self.preview showTitle:title colors:colors style:[owner themeListStyleForColors:colors] highlightsCurrentLine:currentLine
             relativeToRect:rect ofView:table];
}

/// Brings a row into view as far as needed: in the list, then in each view around it that scrolls (the pane of
/// Settings). The sample is placed again after it: these scrolls do not close it.
- (void)bringRowIntoView:(NSInteger)row
{
    NSTableView *table = self.tableView;
    self.placingSample = YES;
    [table scrollRowToVisible:row];
    NSRect rect = [table rectOfRow:row];
    for (NSScrollView *_Nullable outer = table.enclosingScrollView.enclosingScrollView; outer != nil; outer = outer.enclosingScrollView) {
        NSView *_Nullable document = outer.documentView;
        if (document == nil) break;
        [document scrollRectToVisible:[document convertRect:rect fromView:table]];
    }
    self.placingSample = NO;
}

- (void)closeSample
{
    [self.preview close];
    [self stopWatching];
}

/// The watch of the theme shown when it still watches the files that have its paths, else a new one, which replaces
/// it. Nil when the theme's file cannot be watched.
- (nullable TSSettingsThemeWatch *)watchForTitle:(NSString *)title
{
    TSSettingsThemeWatch *_Nullable current = self.themeWatch;
    if (current != nil && TSThemeListSameTitle(current.title, title) && current.foldersAreCurrent && current.fileIsCurrent) return current;
    [self stopWatching];
    NSURL *_Nullable file = [self.store URLForTitle:title];
    if (file == nil) return nil;
    __weak TSSettingsThemeList *weakSelf = self;
    TSSettingsThemeWatch *_Nullable watch = [[TSSettingsThemeWatch alloc] initWithTitle:title file:file folder:self.store.directory
                                                                                changed:^(TSSettingsThemeWatch *changed, BOOL folder) {
        [weakSelf themeWatch:changed sawChangeOfFolder:folder];
    }];
    self.themeWatch = watch;
    return watch;
}

- (void)stopWatching
{
    TSSettingsThemeWatch *_Nullable watch = self.themeWatch;
    self.themeWatch = nil;
    [watch cancel];
}

/// What the watch of the theme shown saw. A change heard after the sample has given way to another is not that
/// sample's. The folder of themes or the one that holds it moved, deleted or unmounted, or the theme's file gone under
/// its very name (renamed or deleted, in case only too), closes the sample. Else the file that has the name now
/// (another one after an atomic save) is watched, and then read: other colors are shown as read; the same colors, or a
/// file that cannot be read as a theme now (being written), leave the sample as it is until the next change.
- (void)themeWatch:(TSSettingsThemeWatch *)watch sawChangeOfFolder:(BOOL)folder
{
    if (watch != self.themeWatch || !TSThemeListSameTitle(self.preview.shownTitle, watch.title)) return;
    NSString *title = watch.title;
    if (folder || !watch.foldersAreCurrent) {
        [self closeSample];
        return;
    }
    if (!TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) {
        [self closeSample];
        return;
    }
    if (!watch.fileIsCurrent && ![watch watchFileAgain]) {
        [self closeSample];
        return;
    }
    NSDictionary<NSString *, id> *_Nullable read = [self.store readTitle:title];
    NSDictionary<NSString *, id> *_Nullable shown = self.preview.shownColors;
    if (read == nil || [read isEqualToDictionary:shown ?: @{}]) return;
    NSDictionary<NSString *, id> *colors = read;
    [self placePreviewOfTitle:title colors:colors bringingRowIntoView:NO];
}

/// While a sample is shown, it is the selected theme's, beside its row, in the colors its file has now; a row that a
/// key selected is brought into view for it. It does not stay while a name is edited.
- (void)previewFollowsSelectionBringingRowIntoView:(BOOL)scrolls
{
    if (self.preview.shownTitle == nil) return;
    NSString *_Nullable title = [self selectedTitle];
    if (title == nil || [self isEditingName]) {
        [self.preview close];
        return;
    }
    [self showPreviewOfTitle:title bringingRowIntoView:scrolls];
}

- (void)tableWillHandleKey:(NSEvent *)event
{
    self.handlingKey = YES;
    self.typedNameTookSpace = NO;
    self.rowBeforeKey = self.tableView.selectedRow;
    self.scrollOriginBeforeKey = self.tableView.enclosingScrollView.contentView.bounds.origin;
}

/// AppKit asks this with each key that may go into a name typed to select its row, and gives the name typed so far:
/// nil when none is being typed, which is also when the pause after the last character has ended the name. AppKit
/// ends it itself with a delayed perform on the run loop that each key schedules again (-[_NSTypeSelectData
/// _typeSelectEndCurrentSearch], 0.625 seconds after the key on macOS 27.2, whatever the double-click and key repeat
/// settings are). So the list keeps no clock of its own to tell a Space bar inside a name from one pressed alone,
/// and the two agree whatever that pause becomes. The table never begins a name with a space: it leaves that press to
/// the next responder.
- (BOOL)tableView:(NSTableView *)tableView shouldTypeSelectForEvent:(NSEvent *)event withCurrentSearchString:(nullable NSString *)searchString
{
    if (event != self.spaceBeingHandled) return YES;
    NSString *typed = searchString ?: @"";
    if (typed.length == 0) return NO;
    self.typedNameTookSpace = YES;
    return YES;
}

- (void)tableDidHandleKey:(NSEvent *)event
{
    self.handlingKey = NO;
    BOOL space = self.spaceBeingHandled == event;
    self.spaceBeingHandled = nil;
    // The Space bar pressed alone shows the sample of the selected theme or closes it; held down it does so once.
    if (space && !self.typedNameTookSpace) {
        if (!event.isARepeat) [self toggleQuickLook:self.tableView];
        return;
    }
    if (self.preview.shownTitle == nil) return;
    // The key scrolled the list and left the selection where it was (Page Down, End): the row has moved away from
    // the sample. A key that moved the selection may have scrolled the list for it: the sample follows.
    NSPoint origin = self.tableView.enclosingScrollView.contentView.bounds.origin;
    if (self.tableView.selectedRow == self.rowBeforeKey && !NSEqualPoints(origin, self.scrollOriginBeforeKey)) {
        [self.preview close];
        return;
    }
    // Return begins the editing of the name: the sample closes. A row the key selected may be out of view, in the list
    // or in the pane around it: it is brought into view for the sample.
    BOOL moved = self.tableView.selectedRow != self.rowBeforeKey;
    [self previewFollowsSelectionBringingRowIntoView:moved];
}

- (void)listDidScroll:(NSNotification *)notification
{
    if (self.handlingKey || self.placingSample || self.preview.shownTitle == nil) return;
    NSPoint origin = self.tableView.enclosingScrollView.contentView.bounds.origin;
    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self.preview close];
}

/// The row moves away from the sample also when a view around the list scrolls (the pane of Settings): those clip
/// views are looked up again each time a sample is placed, wherever the list stands then.
- (void)observeOuterScrolling
{
    for (NSClipView *clip in self.outerClips)
        [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification object:clip];
    NSMutableArray<NSClipView *> *clips = [NSMutableArray array];
    NSClipView *_Nullable inner = self.tableView.enclosingScrollView.contentView;
    for (NSView *_Nullable view = self.view.superview; view != nil; view = view.superview) {
        NSClipView *_Nullable found = [view isKindOfClass:NSClipView.class] ? (NSClipView *)view : nil;
        if (found == nil || found == inner) continue;
        NSClipView *clip = found;
        clip.postsBoundsChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(outerDidScroll:) name:NSViewBoundsDidChangeNotification object:clip];
        [clips addObject:clip];
    }
    self.outerClips = clips;
}

- (NSArray<NSValue *> *)outerScrollOrigins
{
    NSMutableArray<NSValue *> *origins = [NSMutableArray array];
    for (NSClipView *clip in self.outerClips) [origins addObject:[NSValue valueWithPoint:clip.bounds.origin]];
    return origins;
}

- (void)outerDidScroll:(NSNotification *)notification
{
    // A key the table handles may scroll the pane to bring a row into view, and so may the list for the sample: the
    // sample is placed again after it.
    if (self.preview.shownTitle == nil || self.handlingKey || self.placingSample) return;
    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self.preview close];
}

- (IBAction)toggleQuickLook:(nullable id)sender
{
    NSString *_Nullable title = [self selectedTitle];
    if (title == nil || TSThemeListSameTitle(self.preview.shownTitle, title)) [self.preview close];
    else [self showPreviewOfTitle:title bringingRowIntoView:YES];
}

- (IBAction)quickLookRow:(NSButton *)sender
{
    NSTableView *table = self.tableView;
    NSInteger row = [table rowForView:sender];
    if (row < 0 || (NSUInteger)row >= self.titles.count) return;
    NSString *title = self.titles[(NSUInteger)row];
    // The press on the eye of the theme shown has closed the sample already, being a press outside the popover: the
    // click leaves it closed.
    BOOL shown = TSThemeListSameTitle(self.preview.shownTitle, title) || [self.preview closedTitle:title atPressOfEvent:NSApp.currentEvent];
    // A name being edited is taken first. The list is read again when it has changed: the theme is then looked up by
    // its name, the new one when it is the theme that was being renamed, and the click does no more when that name
    // is gone.
    if ([self isEditingName]) {
        self.renamedFrom = nil;
        self.renamedTo = nil;
        if (![table.window makeFirstResponder:table]) return;
        NSString *_Nullable newName = self.renamedTo;
        if (newName != nil && TSThemeListSameTitle(self.renamedFrom, title)) title = newName;
        NSUInteger found = [self.titles indexOfObject:title];
        if (found == NSNotFound) return;
        row = (NSInteger)found;
    }
    if (table.selectedRow != row) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    // Choosing a theme that is gone or cannot be read as one selects another.
    if (!TSThemeListSameTitle([self selectedTitle], title)) return;
    if (shown) [self.preview close];
    else [self showPreviewOfTitle:title bringingRowIntoView:YES];
}

- (NSButton *)quickLookButtonForTitle:(NSString *)title
{
    NSString *label = self.text(@"theme.list.quickLook");
    NSImage *_Nullable image = [NSImage imageWithSystemSymbolName:@"eye" accessibilityDescription:label];
    image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular]] ?: image;
    NSButton *button = [NSButton buttonWithImage:image ?: [NSImage new] target:self action:@selector(quickLookRow:)];
    button.title = @"";
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.contentTintColor = NSColor.secondaryLabelColor;
    // The table keeps the keyboard: the arrow keys go on choosing themes, and the Space bar is the eye of the selected one.
    button.refusesFirstResponder = YES;
    button.toolTip = label;
    button.accessibilityLabel = label;
    button.identifier = [@"settings.theme-list.quicklook." stringByAppendingString:title];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [button setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return button;
}

#pragma mark Menus

/// The actions menu names the selected theme; the contextual menu names none, as in Finder and CotEditor.
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    BOOL context = menu == self.contextMenu;
    NSString *title = context ? [self targetTitle] : [self selectedTitle];
    NSMenuItem *icon = context ? nil : menu.itemArray.firstObject;
    [menu removeAllItems];
    if (icon != nil) [menu addItem:icon];
    if (context && self.tableView.clickedRow < 0) return;
    NSString *(^named)(NSString *) = ^NSString *(NSString *key) {
        return context ? self.text(key) : [NSString stringWithFormat:self.text([key stringByAppendingString:@".named"]), title ?: @""];
    };
    if (title != nil) {
        [self addItem:named(@"theme.list.duplicate") action:@selector(duplicateTheme:) to:menu];
        [self addItem:named(@"theme.list.rename") action:@selector(renameTheme:) to:menu];
        [self addItem:named(@"theme.list.restore") action:@selector(restoreTheme:) to:menu];
        if (context) [self addItem:self.text(@"theme.list.delete") action:@selector(deleteTheme:) to:menu];
        [self addItem:named(@"theme.list.export") action:@selector(exportTheme:) to:menu];
        NSMenuItem *finder = [self addItem:named(@"theme.list.showInFinder") action:@selector(showThemeInFinder:) to:menu];
        finder.alternate = YES;
        finder.keyEquivalentModifierMask = NSEventModifierFlagOption;
    }
    if (!context) {
        if (title != nil) [menu addItem:NSMenuItem.separatorItem];
        [self addItem:self.text(@"theme.list.import") action:@selector(importThemes:) to:menu];
    }
}

- (NSMenuItem *)addItem:(NSString *)title action:(SEL)action to:(NSMenu *)menu
{
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    return item;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    NSString *title = item.menu == self.contextMenu ? [self targetTitle] : [self selectedTitle];
    SEL action = item.action;
    if (action == @selector(importThemes:)) return YES;
    if (title == nil) return NO;
    if (action == @selector(renameTheme:) || action == @selector(deleteTheme:)) return ![self isBundledTitle:title];
    if (action == @selector(restoreTheme:)) return [self isChangedTitle:title];
    return YES;
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)self.titles.count;
}

- (NSImageView *)markWithSymbol:(NSString *)symbol description:(NSString *)description pointSize:(CGFloat)size
{
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:description];
    image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightRegular]] ?: image;
    NSImageView *view = [NSImageView imageViewWithImage:image ?: [NSImage new]];
    view.contentTintColor = NSColor.secondaryLabelColor;
    view.toolTip = description;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)column row:(NSInteger)row
{
    NSString *title = self.titles[(NSUInteger)row];
    BOOL bundled = [self isBundledTitle:title];
    NSTableCellView *cell = [NSTableCellView new];
    NSTextField *field = [NSTextField textFieldWithString:title];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.editable = !bundled;
    field.delegate = self;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.allowsExpansionToolTips = YES;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    // A theme's name is the user's own: Settings search does not index it.
    field.accessibilityIdentifier = @"settings.user-data";
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    cell.textField = field;
    [cell addSubview:field];

    NSMutableArray<NSView *> *marks = [NSMutableArray array];
    if (bundled && [self isChangedTitle:title])
        [marks addObject:[self markWithSymbol:@"circle.fill" description:self.text(@"theme.list.changed") pointSize:6]];
    if ([self.owner.lightThemeTitle isEqualToString:title])
        [marks addObject:[self markWithSymbol:@"sun.max" description:self.text(@"catalog.appearance.0.0.title") pointSize:12]];
    if ([self.owner.darkThemeTitle isEqualToString:title])
        [marks addObject:[self markWithSymbol:@"moon" description:self.text(@"catalog.appearance.0.1.title") pointSize:12]];
    NSStackView *stack = [NSStackView stackViewWithViews:marks];
    stack.spacing = 6;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [stack setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [cell addSubview:stack];
    // The eye stands after the marks, at the end of the row.
    NSLayoutXAxisAnchor *end = cell.trailingAnchor;
    CGFloat gap = -2;
    if ([self offersQuickLook]) {
        NSButton *eye = [self quickLookButtonForTitle:title];
        [cell addSubview:eye];
        [NSLayoutConstraint activateConstraints:@[
            [eye.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [eye.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
        end = eye.leadingAnchor;
        gap = -6;
    }
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
        [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:field.trailingAnchor constant:6],
        [stack.trailingAnchor constraintEqualToAnchor:end constant:gap],
        [stack.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    cell.identifier = [@"settings.theme-list.row." stringByAppendingString:title];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    [self updateButtons];
    if (self.reloading) return;
    NSString *title = [self selectedTitle];
    if (title != nil && ![title isEqualToString:self.owner.editingThemeTitle ?: @""]) [self.owner themeListDidChooseTitle:title];
    if (!self.handlingKey) [self previewFollowsSelectionBringingRowIntoView:NO];
}

/// Renaming in the list renames the theme's file.
- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    NSTextField *field = notification.object;
    NSInteger row = [self.tableView rowForView:field];
    if (row < 0 || (NSUInteger)row >= self.titles.count) return;
    NSString *old = self.titles[(NSUInteger)row];
    // Composed, as the names of the list (TSThemeFileStore titles).
    NSString *new = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].precomposedStringWithCanonicalMapping;
    if (new.length == 0 || [new isEqualToString:old]) {
        field.stringValue = old;
        return;
    }
    NSError *error = nil;
    if (![self.store renameTitle:old to:new error:&error]) {
        field.stringValue = old;
        [self showError:error title:new];
        return;
    }
    self.renamedFrom = old;
    self.renamedTo = new;
    [self changedTitle:old to:new select:new];
}

#pragma mark Dragging

/// Theme files dropped on the list are added; a row dragged out is a copy of its file.
- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation
{
    if (info.draggingSource == tableView) return NSDragOperationNone;
    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    for (NSURL *url in urls)
        if ([url.pathExtension.lowercaseString isEqualToString:@"plist"]) {
            [tableView setDropRow:-1 dropOperation:NSTableViewDropOn];
            return NSDragOperationCopy;
        }
    return NSDragOperationNone;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    NSMutableArray<NSURL *> *themes = [NSMutableArray array];
    for (NSURL *url in urls)
        if ([url.pathExtension.lowercaseString isEqualToString:@"plist"]) [themes addObject:url];
    return [self importURLs:themes].count > 0;
}

- (nullable id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.titles.count) return nil;
    return [self.store URLForTitle:self.titles[(NSUInteger)row]];
}

@end
