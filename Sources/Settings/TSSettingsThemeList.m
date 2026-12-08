// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSettingsThemeList.h"
#import "TSThemeFileStore.h"
#import "TSSettingsThemePreview.h"
#import "TSListBottomBar.h"
#import <sys/stat.h>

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
/// Where the list was scrolled to when the sample was placed or last moved with its row.
@property NSPoint previewScrollOrigin;
/// The clip views around the list (Settings scrolls its pane), and where they were scrolled to when the sample was
/// placed or last moved with its row.
@property (copy) NSArray<NSClipView *> *outerClips;
@property (copy) NSArray<NSValue *> *outerOriginsAtPreview;
/// The theme that the name just taken from the list renamed, and its new name.
@property (copy, nullable) NSString *renamedFrom, *renamedTo;
/// The name just taken from the list could not be given to its theme (TeXShop told why).
@property BOOL renameFailed;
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

// The list scrolls at once, as Finder's list view does, and as the menu shortcut list in Settings › Keyboard does.
// With the system's scroll animation, a held arrow key moved the selection faster than the animated scroll followed
// it: the selected row went out of sight, and the list stopped with it in the middle or out of sight.
- (void)scrollRowToVisible:(NSInteger)row
{
    NSClipView *_Nullable clip = self.enclosingScrollView.contentView;
    if (clip == nil || row < 0 || row >= self.numberOfRows) {
        [super scrollRowToVisible:row];
        return;
    }
    NSRect rowRect = [self rectOfRow:row];
    NSRect bounds = clip.bounds;
    NSEdgeInsets insets = clip.contentInsets;
    CGFloat top = NSMinY(bounds) + insets.top, bottom = NSMaxY(bounds) - insets.bottom;
    NSPoint origin = bounds.origin;
    if (NSMinY(rowRect) < top) origin.y = NSMinY(rowRect) - insets.top;
    else if (NSMaxY(rowRect) > bottom) origin.y = NSMaxY(rowRect) - NSHeight(bounds) + insets.bottom;
    bounds.origin = origin;
    [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
    [self.enclosingScrollView reflectScrolledClipView:clip];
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
    // A theme that became TeXShop's after its name was edited or its deletion asked (once the record could be read
    // again) is kept: the store asks again when it renames or trashes it.
    __weak TSSettingsThemeList *weakSelf = self;
    store.keepsTitle = ^BOOL(NSString *title) {
        TSSettingsThemeList *list = weakSelf;
        return list != nil && [list isBundledTitle:title];
    };
    [self buildView];
    // The sample shows what the theme's file held when it was opened. It closes when TeXShop or the window is left: a
    // theme may be changed elsewhere then, and opened again it is read again. It closes too when the scrollers change
    // between legacy and overlay ones (a mouse plugged in or out): its size was made for the room of the scrollers it had.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(applicationDidResignActive:) name:NSApplicationDidResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(preferredScrollerStyleDidChange:) name:NSPreferredScrollerStyleDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(windowWillGoAway:) name:NSWindowWillCloseNotification object:nil];
    [center addObserver:self selector:@selector(windowWillGoAway:) name:NSWindowWillMiniaturizeNotification object:nil];
    return self;
}

- (void)applicationDidResignActive:(NSNotification *)notification
{
    [self.preview close];
}

- (void)preferredScrollerStyleDidChange:(NSNotification *)notification
{
    [self.preview close];
}

- (void)windowWillGoAway:(NSNotification *)notification
{
    NSWindow *_Nullable window = self.tableView.window;
    if (window != nil && notification.object == window) [self.preview close];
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
    // The sample of a theme stands beside its row: it moves with the row when the list scrolls.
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
}

#pragma mark State

// As TSBundledThemeNameIsUsersOwnInDirectory (TSLibraryRepair) reads it from the folder's record: names in any case and
// Unicode form.
static BOOL TSSettingsThemeErrorIsMissingFile(NSError *_Nullable error)
{
    // Whether the error of reading a file says that it is not there (and not that it cannot be reached).
    // A folder on the way that is not one (ENOTDIR) is not a missing file: the folder is not what it should be.
    BOOL missing = NO;
    NSError *_Nullable current = error;
    while (current != nil) {
        NSError *checked = current;
        if ([checked.domain isEqualToString:NSPOSIXErrorDomain] && checked.code == ENOTDIR)
            return NO;
        if ([checked.domain isEqualToString:NSCocoaErrorDomain] && (checked.code == NSFileReadNoSuchFileError || checked.code == NSFileNoSuchFileError))
            missing = YES;
        if ([checked.domain isEqualToString:NSPOSIXErrorDomain] && checked.code == ENOENT)
            missing = YES;
        id next = checked.userInfo[NSUnderlyingErrorKey];
        current = [next isKindOfClass:NSError.class] ? next : nil;
    }
    return missing;
}
// Whether a file looked up in the folder and not found is not there, as TSLibraryPathIsMissing tells it: not when the
// folder is a link whose target is away, or is reached through one.
static BOOL TSSettingsThemeFolderIsReached(NSString *folder)
{
    NSString *current = folder;
    while (current.length > 0) {
        struct stat info;
        if (stat(current.fileSystemRepresentation, &info) == 0) return S_ISDIR(info.st_mode);
        if (errno == EACCES) return YES;
        if (errno != ENOENT) return NO;
        if (lstat(current.fileSystemRepresentation, &info) == 0 || errno != ENOENT) return NO;
        NSString *up = current.stringByDeletingLastPathComponent;
        if ([up isEqualToString:current]) return NO;
        current = up;
    }
    return NO;
}

static BOOL TSSettingsThemeTitleIsUsersOwn(NSURL *directory, NSString *title)
{
    // The Lite and Dark themes are TeXShop's, whatever the record says.
    // Names are compared as TSLibraryThemeNameKey compares them (as APFS does).
    NSString *(^nameKey)(NSString *) = ^NSString *(NSString *name) { return [name.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping; };
    NSString *key = nameKey(title);
    if ([key isEqualToString:@"litetheme"] || [key isEqualToString:@"darktheme"]) return NO;
    NSURL *recordURL = [directory URLByAppendingPathComponent:@".BundledThemes.plist"];
    if (recordURL == nil) return NO;
    // A record that is a link is taken as one that cannot be read (TSBundledThemesRecordIsUnreadable).
    NSDictionary<NSFileAttributeKey, id> *_Nullable attributes = [NSFileManager.defaultManager attributesOfItemAtPath:recordURL.path ?: @"" error:NULL];
    if (attributes != nil) {
        NSDictionary<NSFileAttributeKey, id> *found = attributes;
        if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]]) return YES;
    }
    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:recordURL options:0 error:&readError];
    // A record that is there but cannot be read (nor even looked at, or a link to one that is not there now) may have
    // the name as the user's: it is not taken as TeXShop's meanwhile.
    if (data == nil) {
        NSError *lookError = nil;
        BOOL nothing = [NSFileManager.defaultManager attributesOfItemAtPath:recordURL.path ?: @"" error:&lookError] == nil && TSSettingsThemeErrorIsMissingFile(lookError) &&
            TSSettingsThemeFolderIsReached(directory.path ?: @"");
        return !(TSSettingsThemeErrorIsMissingFile(readError) && nothing);
    }
    id record = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
    // One that cannot be understood is held as one that cannot be read.
    if (record == nil || ![record isKindOfClass:NSDictionary.class]) return YES;
    NSDictionary *lists = record;
    // So is one not written as TeXShop writes it: in XML, with each key once (one given twice is read once; in a name,
    // '<' is written as an entity).
    NSData *bytes = data;
    NSUInteger keys = 0;
    NSData *mark = [NSData dataWithBytes:"<key" length:4];
    NSRange range = NSMakeRange(0, bytes.length);
    for (NSRange found = [bytes rangeOfData:mark options:0 range:range]; found.location != NSNotFound;
         found = [bytes rangeOfData:mark options:0 range:range]) {
        // The start tag may end after white space; <keys> or the like is not a key.
        NSUInteger next = NSMaxRange(found);
        unsigned char after = 0;
        if (next < bytes.length)
            [bytes getBytes:&after range:NSMakeRange(next, 1)];
        if (after == '>' || after == '/' || after == ' ' || after == '\t' || after == '\r' || after == '\n')
            keys++;
        range = NSMakeRange(next, bytes.length - next);
    }
    if (keys != lists.count) return YES;
    // The whole file is one XML document (Foundation reads a property list that is followed by more, and one in another
    // format).
    if (![[[NSXMLParser alloc] initWithData:bytes] parse]) return YES;
    // So is one that is not as TeXShop writes it (TSBundledThemesRecordIsUnreadable): no other key than the two lists,
    // which are lists of names of themes' files.
    for (id other in lists)
        if (![other isEqual:@"Delivered"] && ![other isEqual:@"UsersOwn"]) return YES;
    BOOL (^namesAreList)(id _Nullable) = ^BOOL(id _Nullable value) {
        if (value == nil || ![value isKindOfClass:NSArray.class]) return NO;
        NSArray *items = value;
        NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@"/\\:"];
        // The noncharacters of Unicode, which APFS does not take in a name (TSLibraryThemeNameIsFileName).
        NSMutableCharacterSet *noncharacters = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0xFDD0, 32)];
        for (NSUInteger plane = 0; plane <= 0x10; plane++)
            [noncharacters addCharactersInRange:NSMakeRange(plane * 0x10000 + 0xFFFE, 2)];
        for (id item in items) {
            if (![item isKindOfClass:NSString.class]) return NO;
            NSString *name = item;
            if (name.length == 0 || [name hasPrefix:@"."] || [name rangeOfCharacterFromSet:separators].location != NSNotFound ||
                [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
                [name rangeOfCharacterFromSet:noncharacters].location != NSNotFound) return NO;
            NSString *_Nullable filename = [name stringByAppendingPathExtension:@"plist"];
            if (filename == nil || filename.precomposedStringWithCanonicalMapping.length > NAME_MAX) return NO;
        }
        return YES;
    };
    id _Nullable delivered = lists[@"Delivered"];
    if (!namesAreList(lists[@"UsersOwn"]) || (delivered != nil && !namesAreList(delivered))) return YES;
    BOOL (^contains)(id _Nullable) = ^BOOL(id _Nullable list) {
        if (list == nil || ![list isKindOfClass:NSArray.class]) return NO;
        NSArray *names = list;
        for (id name in names)
            if ([name isKindOfClass:NSString.class] && [nameKey(name) isEqualToString:key]) return YES;
        return NO;
    };
    if (contains(lists[@"UsersOwn"])) return YES;
    // A name that a launch has not sorted yet (in neither list) may be the user's.
    return delivered != nil && !contains(delivered);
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

/// The colors to show the sample of a theme with: those its file has now, read when the sample is opened. Nil when the
/// file has not that very name now (renamed elsewhere, in case only too: the list shows the new name when it is read
/// again) or cannot be read as a theme.
- (nullable NSDictionary<NSString *, id> *)sampleColorsOfTitle:(NSString *)title
{
    if (!TSThemeListSameTitle([self.store existingTitleForTitle:title], title)) return nil;
    return [self.store readTitle:title];
}

/// Shows the sample of a theme beside the part of its row that is in view, in the colors its file has now. A theme
/// that cannot be shown (see -sampleColorsOfTitle:), or a row out of view, shows none.
- (void)showPreviewOfTitle:(NSString *)title bringingRowIntoView:(BOOL)scrolls
{
    NSDictionary<NSString *, id> *_Nullable read = [self.titles containsObject:title] && [self offersQuickLook] ? [self sampleColorsOfTitle:title] : nil;
    if (read == nil) {
        [self.preview close];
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
        [self.preview close];
        return;
    }
    if (scrolls) [self bringRowIntoView:(NSInteger)row];
    NSRect rect = NSIntersectionRect(NSInsetRect([table rectOfRow:(NSInteger)row], TSThemeListInset(table), 0), table.visibleRect);
    if (NSIsEmptyRect(rect)) {
        [self.preview close];
        return;
    }
    BOOL currentLine = [owner respondsToSelector:@selector(themeListHighlightsCurrentLine)] && owner.themeListHighlightsCurrentLine;
    BOOL braces = [owner respondsToSelector:@selector(themeListHighlightsMatchedBraces)] && owner.themeListHighlightsMatchedBraces;
    BOOL content = [owner respondsToSelector:@selector(themeListHighlightsEnclosedContent)] && owner.themeListHighlightsEnclosedContent;
    self.previewScrollOrigin = table.enclosingScrollView.contentView.bounds.origin;
    [self observeOuterScrolling];
    self.outerOriginsAtPreview = [self outerScrollOrigins];
    [self.preview showTitle:title colors:colors style:[owner themeListStyleForColors:colors] highlightsCurrentLine:currentLine
              matchedBraces:braces enclosedContent:content relativeToRect:rect ofView:table];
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
    if (self.preview.shownTitle == nil) {
        // A key that selected another row brings it into view in the pane around the list too (Settings scrolls its
        // pane), as the list itself does: a held arrow key would otherwise go on selecting rows the pane hides.
        NSInteger selected = self.tableView.selectedRow;
        if (selected >= 0 && selected != self.rowBeforeKey && ![self isEditingName]) [self bringRowIntoView:selected];
        return;
    }
    // The key scrolled the list and left the selection where it was (Page Down, End): the sample moves with its row,
    // as it is, and closes when the row has left the view. A key that moved the selection may have scrolled the list
    // for it: the sample follows the selection.
    NSPoint origin = self.tableView.enclosingScrollView.contentView.bounds.origin;
    if (self.tableView.selectedRow == self.rowBeforeKey && !NSEqualPoints(origin, self.scrollOriginBeforeKey)) {
        [self previewMovesWithRow];
        return;
    }
    // The key left the same row selected at the same place (the down arrow on the last row): the sample stays as it is.
    BOOL moved = self.tableView.selectedRow != self.rowBeforeKey;
    if (!moved && ![self isEditingName] && TSThemeListSameTitle(self.preview.shownTitle, [self selectedTitle])) return;
    // Return begins the editing of the name: the sample closes. A row the key selected may be out of view, in the list
    // or in the pane around it: it is brought into view for the sample.
    [self previewFollowsSelectionBringingRowIntoView:moved];
}

/// The list scrolls by itself after a key too (Page Down scrolls with an animation that goes on after the key). The sample moves with its row, as it is, wherever the list scrolls
/// to, and closes only when its row has left the view.
- (void)listDidScroll:(NSNotification *)notification
{
    if (self.handlingKey || self.placingSample || self.preview.shownTitle == nil) return;
    NSPoint origin = self.tableView.enclosingScrollView.contentView.bounds.origin;
    if (!NSEqualPoints(origin, self.previewScrollOrigin)) [self previewMovesWithRow];
}

/// Moves the sample shown, as it is, beside the part of its row that is in view; closes it when none is.
- (void)previewMovesWithRow
{
    NSString *_Nullable shown = self.preview.shownTitle;
    if (shown == nil) return;
    NSString *title = shown;
    NSTableView *table = self.tableView;
    NSUInteger row = [self.titles indexOfObject:title];
    NSRect rect = row == NSNotFound ? NSZeroRect
        : NSIntersectionRect(NSInsetRect([table rectOfRow:(NSInteger)row], TSThemeListInset(table), 0), table.visibleRect);
    if (NSIsEmptyRect(rect) || table.window == nil) {
        [self.preview close];
        return;
    }
    self.previewScrollOrigin = table.enclosingScrollView.contentView.bounds.origin;
    self.outerOriginsAtPreview = [self outerScrollOrigins];
    [self.preview moveRelativeToRect:rect ofView:table];
}

/// The row moves also when a view around the list scrolls (the pane of Settings): those clip views are looked up
/// again each time a sample is placed, wherever the list stands then.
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
    // sample is placed again after it. Any other scroll of the pane moves the sample with its row.
    if (self.preview.shownTitle == nil || self.handlingKey || self.placingSample) return;
    if (![[self outerScrollOrigins] isEqualToArray:self.outerOriginsAtPreview]) [self previewMovesWithRow];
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
    // is gone. A name that cannot be taken is told, and the click shows no sample over that message.
    if ([self isEditingName]) {
        self.renamedFrom = nil;
        self.renamedTo = nil;
        self.renameFailed = NO;
        if (![table.window makeFirstResponder:table]) return;
        if (self.renameFailed) {
            [self.preview close];
            return;
        }
        NSString *_Nullable newName = self.renamedTo;
        if (newName != nil && TSThemeListSameTitle(self.renamedFrom, title)) title = newName;
        NSUInteger found = [self.titles indexOfObject:title];
        if (found == NSNotFound) return;
        row = (NSInteger)found;
    }
    if (shown) {
        [self.preview close];
        return;
    }
    // The row is selected only for a sample that can be shown: a click on the eye of a theme whose file has another
    // name now, or cannot be read, changes nothing.
    NSDictionary<NSString *, id> *_Nullable read = [self offersQuickLook] ? [self sampleColorsOfTitle:title] : nil;
    if (read == nil) return;
    NSDictionary<NSString *, id> *colors = read;
    [self.preview close];
    if (table.selectedRow != row) [table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    // Choosing a theme that is gone or cannot be read as one selects another.
    if (!TSThemeListSameTitle([self selectedTitle], title)) return;
    [self placePreviewOfTitle:title colors:colors bringingRowIntoView:YES];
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
    // Settings hears of the theme selected whether a sample is shown or not, and a theme gone or that cannot be read is
    // its business; the sample follows only to a theme it can show.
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
        self.renameFailed = YES;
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
