// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSSavedFrame.h
 *
 * A frame saved from a window whose content runs under its toolbar has the height of the toolbar in it;
 * one saved from a window whose content starts below the toolbar, as before macOS 26, does not (#71).
 * TeXShop notes which of the saved frames (keys of the user defaults: "NSWindow Frame <name>" or a fixed
 * position of Settings) were saved the first way, as it saves them. Header only: the settings, the
 * document and its toolbar share it without linking one another.
 */

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

static NSString *const TSSavedFramesWithToolbarKey = @"TSSavedFramesWithToolbar";

// Notes how the frame under the key was saved from the window: with the toolbar in it or not.
static inline void TSNoteSavedFrame(NSString *key, NSWindow * _Nullable window)
{
    if (key.length == 0 || window == nil)
        return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray *keys = [[defaults arrayForKey:TSSavedFramesWithToolbarKey] ?: @[] mutableCopy];
    BOOL withToolbar = (window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0;
    if (withToolbar == [keys containsObject:key])
        return;
    if (withToolbar)
        [keys addObject:key];
    else
        [keys removeObject:key];
    [defaults setObject:keys forKey:TSSavedFramesWithToolbarKey];
}

// Whether the frame saved under the key was saved from a window whose content runs under its toolbar.
static inline BOOL TSSavedFrameHasToolbar(NSString * _Nullable key)
{
    return key.length > 0 && [[NSUserDefaults.standardUserDefaults arrayForKey:TSSavedFramesWithToolbarKey] containsObject:key];
}

// The same key for the association in every file that includes this header.
static inline const void *TSSavedFrameAssociationKey(void)
{
    SEL key = sel_registerName("TSSavedFrameKey");
    return (const void *)key;
}

// Gives the window the frame saved under the key (a fixed position of Settings), and remembers the key.
static inline void TSWindowTakeSavedFrame(NSWindow * _Nullable window, NSString *key)
{
    if (window == nil)
        return;
    [window setFrameFromString:[NSUserDefaults.standardUserDefaults stringForKey:key]];
    objc_setAssociatedObject(window, TSSavedFrameAssociationKey(), key, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

// The key of the frame the window took: a fixed position given by TSWindowTakeSavedFrame, otherwise the
// frame saved under its autosave name; nil when it has neither.
static inline NSString * _Nullable TSWindowSavedFrameKey(NSWindow * _Nullable window)
{
    NSString *key = objc_getAssociatedObject(window, TSSavedFrameAssociationKey());
    if (key != nil)
        return key;
    return window.frameAutosaveName.length > 0 ? [@"NSWindow Frame " stringByAppendingString:window.frameAutosaveName] : nil;
}

// The frames a source window and its preview take while no frame of theirs is saved, as on the first launch,
// in the visible frame of a screen: side by side at its top, the pair centered when there is room. The source
// is wide enough for every item of its default toolbar in every language of TeXShop (767 points in German
// and Spanish in 6.01, #115); the preview takes what is left, between a width it needs and one it is given
// at most, and covers the right of the source on a screen too narrow for both.
static const CGFloat TSFirstSourceWidth = 780, TSFirstPreviewMinWidth = 600, TSFirstPreviewMaxWidth = 800;
static const CGFloat TSFirstFrameMaxHeight = 1000, TSFirstFrameMargin = 20;

static inline CGFloat TSFirstPreviewWidth(CGFloat room, CGFloat sourceWidth)
{
    return MIN(MIN(TSFirstPreviewMaxWidth, MAX(TSFirstPreviewMinWidth, room - sourceWidth)), room);
}

static inline NSRect TSFirstSourceFrame(NSRect visibleFrame)
{
    CGFloat room = MAX(NSWidth(visibleFrame) - 2 * TSFirstFrameMargin, 0);
    CGFloat sourceWidth = MIN(TSFirstSourceWidth, room);
    CGFloat previewWidth = TSFirstPreviewWidth(room, sourceWidth);
    CGFloat height = MIN(TSFirstFrameMaxHeight, MAX(NSHeight(visibleFrame) - 2 * TSFirstFrameMargin, 0));
    CGFloat x = NSMinX(visibleFrame) + TSFirstFrameMargin + MAX((room - sourceWidth - previewWidth) / 2, 0);
    return NSMakeRect(round(x), round(NSMaxY(visibleFrame) - TSFirstFrameMargin - height), sourceWidth, height);
}

static inline NSRect TSFirstPreviewFrame(NSRect visibleFrame)
{
    NSRect source = TSFirstSourceFrame(visibleFrame);
    CGFloat room = MAX(NSWidth(visibleFrame) - 2 * TSFirstFrameMargin, 0);
    CGFloat width = TSFirstPreviewWidth(room, NSWidth(source));
    CGFloat x = MIN(NSMaxX(source), NSMaxX(visibleFrame) - TSFirstFrameMargin - width);
    return NSMakeRect(round(x), NSMinY(source), width, NSHeight(source));
}

// Whether a frame is saved under the autosave name.
static inline BOOL TSHasSavedFrame(NSString *autosaveName)
{
    return [NSUserDefaults.standardUserDefaults objectForKey:[@"NSWindow Frame " stringByAppendingString:autosaveName]] != nil;
}

static inline const void *TSFirstFrameAssociationKey(void)
{
    SEL key = sel_registerName("TSFirstFrameKey");
    return (const void *)key;
}

// Gives a window that has no saved frame the frame it takes once it has its toolbar: the toolbar would
// make a frame given before it taller (#71).
static inline void TSWindowGiveFirstFrame(NSWindow * _Nullable window, NSRect frame)
{
    if (window != nil)
        objc_setAssociatedObject(window, TSFirstFrameAssociationKey(), [NSValue valueWithRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static inline void TSWindowTakeFirstFrame(NSWindow * _Nullable window)
{
    NSValue *frame = window == nil ? nil : objc_getAssociatedObject(window, TSFirstFrameAssociationKey());
    if (frame == nil)
        return;
    objc_setAssociatedObject(window, TSFirstFrameAssociationKey(), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [window setFrame:frame.rectValue display:NO];
}

NS_ASSUME_NONNULL_END
