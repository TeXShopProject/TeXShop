// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSTeXRootSearchKeyKeeper.h"

NS_ASSUME_NONNULL_BEGIN

@implementation TSTeXRootSearchOpenedDocument

- (instancetype)initWithWindows:(NSArray<NSWindow *> *)windows fileURL:(nullable NSURL *)fileURL rootURL:(nullable NSURL *)rootURL
{
    if (!(self = [super init]))
        return nil;
    _windows = [windows copy];
    _fileURL = [fileURL copy];
    _rootURL = [rootURL copy];
    return self;
}

@end

/// The windows of a file opened for a choice, kept from the key until `deadline`.
@interface TSTeXRootSearchKeptWindows : NSObject
@property (nonatomic, copy) BOOL (^opened)(NSWindow *window);
@property (nonatomic, copy) NSDate *deadline;
@end

@implementation TSTeXRootSearchKeptWindows
@end

@interface TSTeXRootSearchKeyKeeper ()
@property (nonatomic, weak, nullable) NSWindow *listWindow;
/// The number of the last choice, and the last one whose keeping ended (with every choice before it).
@property (nonatomic) NSUInteger lastChoice;
@property (nonatomic) NSUInteger endedChoice;
@property (nonatomic, strong) NSMutableArray<TSTeXRootSearchKeptWindows *> *kept;
/// The event monitors, removed with the keeper.
@property (nonatomic, strong) NSMutableArray<id> *monitors;
/// Puts the windows kept behind the list while they are kept.
@property (nonatomic, strong, nullable) NSTimer *orderTimer;
@end

@implementation TSTeXRootSearchKeyKeeper

- (instancetype)initWithListWindow:(NSWindow *)listWindow
{
    if (!(self = [super init]))
        return nil;
    _listWindow = listWindow;
    _interval = 2.0;
    _orderInterval = 0.1;
    _kept = [NSMutableArray array];
    _clock = ^NSDate *{ return [NSDate date]; };
    _listWindowIsShown = ^BOOL(NSWindow *window) { return window.isVisible && !window.isMiniaturized; };
    _currentKeyWindow = ^NSWindow *_Nullable { return NSApp.keyWindow; };
    _giveKeyBack = ^(NSWindow *window) { [window makeKeyWindow]; };
    _windowsFrontToBack = ^NSArray<NSWindow *> * {
        return [NSApp.orderedWindows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSWindow *window, NSDictionary *bindings) {
            return window.isVisible;
        }]];
    };
    _orderBehindList = ^(NSWindow *window, NSWindow *list) { [window orderWindow:NSWindowBelow relativeTo:list.windowNumber]; };
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(someWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:nil];
    [center addObserver:self selector:@selector(listWindowWillClose:) name:NSWindowWillCloseNotification object:listWindow];
    [center addObserver:self selector:@selector(menuDidSendAction:) name:NSMenuDidSendActionNotification object:nil];
    [center addObserver:self selector:@selector(applicationDidResignActive:) name:NSApplicationDidResignActiveNotification object:nil];
    __weak typeof(self) weakSelf = self;
    _monitors = [NSMutableArray array];
    id mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                                          handler:^NSEvent *_Nullable (NSEvent *event) {
        [weakSelf mouseDownInWindow:event.window];
        return event;
    }];
    if (mouseMonitor)
        [_monitors addObject:mouseMonitor];
    id keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *_Nullable (NSEvent *event) {
        [weakSelf keyDownWithKeyCode:event.keyCode modifierFlags:event.modifierFlags];
        return event;
    }];
    if (keyMonitor)
        [_monitors addObject:keyMonitor];
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    for (id monitor in _monitors)
        [NSEvent removeMonitor:monitor];
    [_orderTimer invalidate];
}

+ (BOOL)window:(NSWindow *)window isAmong:(NSArray<NSWindow *> *)windows tabs:(NSArray<NSWindow *> *_Nullable (^)(NSWindow *window))tabs
{
    for (NSWindow *own in windows)
        if (own == window || [tabs(own) containsObject:window])
            return YES;
    return NO;
}

+ (BOOL)window:(NSWindow *)window ofOpened:(NSArray<TSTeXRootSearchOpenedDocument *> *)opened
         later:(NSArray<TSTeXRootSearchOpenedDocument *> *)later tabs:(NSArray<NSWindow *> *_Nullable (^)(NSWindow *window))tabs
{
    NSMutableArray<NSWindow *> *openedWindows = [NSMutableArray array];
    for (TSTeXRootSearchOpenedDocument *document in opened)
        [openedWindows addObjectsFromArray:document.windows];
    NSMutableArray<NSWindow *> *owned = [openedWindows mutableCopy];
    NSMutableArray<TSTeXRootSearchOpenedDocument *> *counted = [opened mutableCopy];
    NSMutableArray<TSTeXRootSearchOpenedDocument *> *rest = [later mutableCopy];
    // A document added to the tabs of the documents opened counts, and so does the root it opened (and so on).
    BOOL added = YES;
    while (added) {
        added = NO;
        for (TSTeXRootSearchOpenedDocument *document in [rest copy]) {
            BOOL tabbed = NO;
            for (NSWindow *own in document.windows)
                if ([self window:own isAmong:openedWindows tabs:tabs])
                    tabbed = YES;
            BOOL root = NO;
            for (TSTeXRootSearchOpenedDocument *other in counted)
                if (document.fileURL && other.rootURL && [document.fileURL.path isEqual:other.rootURL.path] && other != document)
                    root = YES;
            if (tabbed || root) {
                [owned addObjectsFromArray:document.windows];
                [counted addObject:document];
                [rest removeObject:document];
                added = YES;
            }
        }
    }
    return [self window:window isAmong:owned tabs:tabs];
}

- (NSUInteger)beginChoiceInFront:(BOOL)front
{
    self.lastChoice++;
    if (front)
        [self stopKeeping];
    return self.lastChoice;
}

- (void)stopKeeping
{
    self.endedChoice = self.lastChoice;
    [self.kept removeAllObjects];
    [self.orderTimer invalidate];
    self.orderTimer = nil;
}

- (void)removeExpired
{
    NSDate *now = self.clock();
    NSIndexSet *expired = [self.kept indexesOfObjectsPassingTest:^BOOL(TSTeXRootSearchKeptWindows *kept, NSUInteger index, BOOL *stop) {
        return [kept.deadline compare:now] != NSOrderedDescending;
    }];
    [self.kept removeObjectsAtIndexes:expired];
}

- (BOOL)keeping
{
    [self removeExpired];
    return self.kept.count > 0;
}

- (void)keepKeyFromWindowsOfChoice:(NSUInteger)choice opened:(BOOL (^)(NSWindow *window))opened
{
    if (choice <= self.endedChoice)
        return;
    TSTeXRootSearchKeptWindows *kept = [TSTeXRootSearchKeptWindows new];
    kept.opened = opened;
    kept.deadline = [self.clock() dateByAddingTimeInterval:self.interval];
    [self.kept addObject:kept];
    NSWindow *key = self.currentKeyWindow();
    if (key)
        [self windowDidBecomeKey:key];
    [self keepWindowsBehindList];
    [self startOrderTimer];
}

/// A window ordered front without the key (a Preview, a window added to the tabs) is told by no notification, nor by
/// the list's occlusion when it covers only part of it.
- (void)startOrderTimer
{
    if (self.orderTimer)
        return;
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:self.orderInterval repeats:YES block:^(NSTimer *fired) {
        typeof(self) keeper = weakSelf;
        if (!keeper || !keeper.keeping) {
            [fired invalidate];
            if (keeper.orderTimer == fired)
                keeper.orderTimer = nil;
            return;
        }
        [keeper keepWindowsBehindList];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    self.orderTimer = timer;
}

- (void)keepWindowsBehindList
{
    NSWindow *list = self.listWindow;
    if (!list || !self.keeping || !self.listWindowIsShown(list))
        return;
    NSMutableArray<NSWindow *> *inFront = [NSMutableArray array];
    BOOL listFound = NO;
    for (NSWindow *window in self.windowsFrontToBack()) {
        if (window == list) {
            listFound = YES;
            break;
        }
        if ([self keepsWindow:window])
            [inFront addObject:window];
    }
    if (!listFound)
        return;
    // The one nearest to the list first, so that they keep their order behind it.
    for (NSWindow *window in inFront.reverseObjectEnumerator)
        self.orderBehindList(window, list);
}


/// Whether the window is one of a file opened for a choice still kept.
- (BOOL)keepsWindow:(NSWindow *)window
{
    NSWindow *list = self.listWindow;
    if (!list || window == list || !self.keeping)
        return NO;
    for (TSTeXRootSearchKeptWindows *kept in self.kept)
        if (kept.opened(window))
            return YES;
    return NO;
}

- (void)windowDidBecomeKey:(NSWindow *)window
{
    if (!self.keeping)
        return;
    // Decided after AppKit has finished what made the window key (a window added to the tabs of the file opened is
    // one of its windows only then); only if it still is key and is kept.
    __weak typeof(self) weakSelf = self;
    __weak NSWindow *weakWindow = window;
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) keeper = weakSelf;
        NSWindow *taken = weakWindow;
        NSWindow *list = keeper.listWindow;
        if (!keeper || !taken || !list || keeper.currentKeyWindow() != taken || ![keeper keepsWindow:taken])
            return;
        if (!keeper.listWindowIsShown(list)) {
            [keeper stopKeeping];
            return;
        }
        keeper.giveKeyBack(list);
        [keeper keepWindowsBehindList];
    });
}

- (void)mouseDownInWindow:(nullable NSWindow *)window
{
    // A click in the list's window is a choice of its own; one in another window takes the key there.
    if (window && window == self.listWindow)
        return;
    [self stopKeeping];
}

- (void)menuDidSendAction
{
    // A command chosen in a menu (also with its key, like a window chosen in the Window menu or a new document) that
    // took the key from the list: it stays where the command put it.
    NSWindow *key = self.currentKeyWindow();
    if (key && key != self.listWindow)
        [self stopKeeping];
}

- (void)keyDownWithKeyCode:(unsigned short)keyCode modifierFlags:(NSEventModifierFlags)flags
{
    // Command-` (and Command-Shift-`) moves the key to another window of TeXShop.
    if (keyCode == 50 && (flags & NSEventModifierFlagCommand))
        [self stopKeeping];
}

- (void)menuDidSendAction:(NSNotification *)notification
{
    [self menuDidSendAction];
}

- (void)applicationDidResignActive:(NSNotification *)notification
{
    [self stopKeeping];
}

- (void)someWindowDidBecomeKey:(NSNotification *)notification
{
    NSWindow *window = notification.object;
    if ([window isKindOfClass:[NSWindow class]])
        [self windowDidBecomeKey:window];
}

- (void)listWindowWillClose:(NSNotification *)notification
{
    [self stopKeeping];
}

@end

NS_ASSUME_NONNULL_END
