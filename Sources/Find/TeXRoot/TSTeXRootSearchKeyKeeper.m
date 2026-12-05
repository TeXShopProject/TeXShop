// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSTeXRootSearchKeyKeeper.h"

NS_ASSUME_NONNULL_BEGIN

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
@end

@implementation TSTeXRootSearchKeyKeeper

- (instancetype)initWithListWindow:(NSWindow *)listWindow
{
    if (!(self = [super init]))
        return nil;
    _listWindow = listWindow;
    _interval = 2.0;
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
    // A window of the file opened brought in front of the list without taking the key (the Preview, a tab added).
    [center addObserver:self selector:@selector(someWindowDidBecomeMain:) name:NSWindowDidBecomeMainNotification object:nil];
    [center addObserver:self selector:@selector(listWindowDidChangeOcclusion:) name:NSWindowDidChangeOcclusionStateNotification object:listWindow];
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

/// After AppKit has finished bringing a window forward.
- (void)keepWindowsBehindListSoon
{
    if (!self.keeping)
        return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf keepWindowsBehindList];
    });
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

- (void)someWindowDidBecomeMain:(NSNotification *)notification
{
    [self keepWindowsBehindListSoon];
}

- (void)listWindowDidChangeOcclusion:(NSNotification *)notification
{
    [self keepWindowsBehindListSoon];
}

- (void)listWindowWillClose:(NSNotification *)notification
{
    [self stopKeeping];
}

@end

NS_ASSUME_NONNULL_END
