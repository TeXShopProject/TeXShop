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
@property (nonatomic, strong, nullable) id mouseMonitor;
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
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(someWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:nil];
    [center addObserver:self selector:@selector(listWindowWillClose:) name:NSWindowWillCloseNotification object:listWindow];
    __weak typeof(self) weakSelf = self;
    _mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                                          handler:^NSEvent *_Nullable (NSEvent *event) {
        [weakSelf mouseDownInWindow:event.window];
        return event;
    }];
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_mouseMonitor)
        [NSEvent removeMonitor:_mouseMonitor];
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
    if (![self keepsWindow:window])
        return;
    // After AppKit has finished making the window key; only if it still is and is still kept.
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
    });
}

- (void)mouseDownInWindow:(nullable NSWindow *)window
{
    // A click in the list's window is a choice of its own; one in another window takes the key there.
    if (window && window == self.listWindow)
        return;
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
