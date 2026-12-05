// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Keeps the key on the window of the list of the TeX sources of a root while a file chosen there with a click or
/// Return opens to show its item (Issue #45), as it stays there when the file is open already. TeXShop makes a
/// document's windows key when it opens and again up to a second later, so for `interval` after the file opened, the
/// key goes back to the list each time one of its windows takes it, and its windows that came in front of the list
/// (also without the key) go just behind it, so that the list stays in front and can still be used.
/// A choice brought to the front (a double click), a click in another window, a command of a menu or Command-` that
/// leaves the key elsewhere, another application made active and the closing of the list's window end the keeping of
/// every choice made before.
NS_SWIFT_NAME(TeXRootSearchKeyKeeper)
@interface TSTeXRootSearchKeyKeeper : NSObject

- (instancetype)initWithListWindow:(NSWindow *)listWindow NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@property (nonatomic, weak, readonly, nullable) NSWindow *listWindow;
/// How long after a file opened its windows give the key back (2 seconds).
@property (nonatomic) NSTimeInterval interval;

/// A choice of an item to show begins; its number is given to -keepKeyFromWindowsOfChoice:opened:. A choice in
/// front ends the keeping of every earlier one.
- (NSUInteger)beginChoiceInFront:(BOOL)front;
/// The file of the choice was opened to show its item, not in front: from now for `interval`, a window of it (for
/// which `opened` says YES) gives the key back to the list's window when it is or becomes key, unless the choice was
/// overtaken meanwhile.
- (void)keepKeyFromWindowsOfChoice:(NSUInteger)choice opened:(BOOL (^)(NSWindow *window))opened;
/// Ends the keeping of every choice made so far.
- (void)stopKeeping;
/// Puts the windows of the files kept that are in front of the list's window just behind it, in their order.
- (void)keepWindowsBehindList;
/// Whether a window is being kept from the key now.
@property (nonatomic, readonly) BOOL keeping;

/// What the keeper follows; called by its own observers, and by the tests.
- (void)windowDidBecomeKey:(NSWindow *)window;
- (void)mouseDownInWindow:(nullable NSWindow *)window;
- (void)menuDidSendAction;
- (void)keyDownWithKeyCode:(unsigned short)keyCode modifierFlags:(NSEventModifierFlags)flags;

/// For the tests: the time, whether the list's window is on screen, the key window, how the key is given back, the
/// order of the windows and how it is changed.
@property (nonatomic, copy) NSDate *(^clock)(void);
@property (nonatomic, copy) BOOL (^listWindowIsShown)(NSWindow *window);
@property (nonatomic, copy) NSWindow *_Nullable (^currentKeyWindow)(void);
@property (nonatomic, copy) void (^giveKeyBack)(NSWindow *listWindow);
/// The windows on screen, the frontmost first, and how a window is put just behind the list's window.
@property (nonatomic, copy) NSArray<NSWindow *> *(^windowsFrontToBack)(void);
@property (nonatomic, copy) void (^orderBehindList)(NSWindow *window, NSWindow *listWindow);

@end

NS_ASSUME_NONNULL_END
