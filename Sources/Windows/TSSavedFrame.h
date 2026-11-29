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

NS_ASSUME_NONNULL_END
