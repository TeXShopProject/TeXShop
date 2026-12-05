// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A document opened, or open, while a file chosen in the list opens: its windows, its file and the root its file
/// names (nil if none), both with their symbolic links resolved.
NS_SWIFT_NAME(TeXRootSearchOpenedDocument)
@interface TSTeXRootSearchOpenedDocument : NSObject
- (instancetype)initWithWindows:(NSArray<NSWindow *> *)windows fileURL:(nullable NSURL *)fileURL rootURL:(nullable NSURL *)rootURL NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSArray<NSWindow *> *windows;
@property (nonatomic, copy, readonly, nullable) NSURL *fileURL;
@property (nonatomic, copy, readonly, nullable) NSURL *rootURL;
@end

/// Keeps the key on the window of the list of the TeX sources of a root while a file chosen there with a click or
/// Return opens to show its item (Issue #45), as it stays there when the file is open already. TeXShop makes a
/// document's windows key when it opens and again up to a second later, so for `interval` after the file opened, the
/// key goes back to the list each time one of its windows takes it, and its windows that came in front of the list
/// (also without the key) go just behind it, so that the list stays in front and can still be used: at once, when
/// one takes the key, and every `orderInterval` while they are kept (a window ordered front without the key tells
/// nothing).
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
/// How often the windows kept are put behind the list while they are kept (a tenth of a second).
@property (nonatomic) NSTimeInterval orderInterval;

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

/// Whether the window is one of the documents opened for a choice (`opened`) or one of their tabs, or one of a
/// document opened after them (`later`) that TeXShop added to their tabs a second after they opened
/// (`% !TEX useTabs`), or that is the root of such a document (opened with it), with all its windows (its Preview in
/// a window of its own). `tabs` gives the tabs of a window.
+ (BOOL)window:(NSWindow *)window ofOpened:(NSArray<TSTeXRootSearchOpenedDocument *> *)opened
         later:(NSArray<TSTeXRootSearchOpenedDocument *> *)later tabs:(NSArray<NSWindow *> *_Nullable (^)(NSWindow *window))tabs;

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
