#pragma once
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

// The Experiment panels cannot be the main window, so a command that no part of a panel takes
// goes on to the main window, the document window behind. The panels put a responder of their
// own after themselves to keep the commands of the Preview menu in the Experiment: the source
// panel turns them off, as the source window of a document does, and the output panel zooms its
// output with the zooms of Preview › Magnification and turns the other commands off.

// The commands of Preview › Magnification.
static inline BOOL TSIsPreviewMagnificationAction(SEL _Nullable action)
{
    return action == @selector(changePDFViewSize:) || action == @selector(zoomIn:) ||
        action == @selector(zoomOut:) || action == @selector(zoomToContent:) ||
        action == @selector(zoomToContentWidth:);
}

// The commands of the Preview menu that act on the Preview of a document: all but the copy format,
// which is a setting of TeXShop. The names fill the array exactly.
static inline BOOL TSIsPreviewMenuAction(SEL _Nullable action)
{
    static SEL actions[22];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *names[] = { "toggleDrawer:", "previousPage:", "nextPage:", "goBack:", "goForward:",
            "rotatePageClockwise:", "rotatePageCounterclockwise:", "rotateClockwise:", "rotateCounterclockwise:",
            "toggleLinkPopups:", "displayChoicesPanel:", "changePageStyle:", "saveSelectionToFile:",
            "showHTMLWindow:", "saveHTMLPosition:", "savePreviewPosition:", "savePortablePreviewPosition:",
            "changePreviewDisplayBox:", "togglePreviewBoxOutline:", "showAllPreviewBoxOutlines:",
            "hideAllPreviewBoxOutlines:", "togglePreviewDefinedBoxes:" };
        for (size_t i = 0; i < sizeof names / sizeof names[0]; i++)
            actions[i] = sel_registerName(names[i]);
    });
    if (TSIsPreviewMagnificationAction(action))
        return YES;
    for (size_t i = 0; i < sizeof actions / sizeof actions[0]; i++)
        if (action == actions[i])
            return YES;
    return NO;
}

static void TSIgnorePreviewMenuAction(id self, SEL _cmd, id sender) { }

// For +resolveInstanceMethod: of a panel's responder: it takes every command of the Preview menu
// it has no method of its own for, and does nothing with it.
static inline BOOL TSResolvePreviewMenuAction(Class cls, SEL action)
{
    return TSIsPreviewMenuAction(action) &&
        class_addMethod(cls, action, (IMP)TSIgnorePreviewMenuAction, "v@:@");
}

// Puts the responder right after the window, before what came after the window. The window does
// not keep its next responder, so the caller keeps the responder.
static inline void TSFollowWindowWithResponder(NSWindow * _Nullable window, NSResponder * _Nullable responder)
{
    if (window == nil || responder == nil || window.nextResponder == responder)
        return;
    responder.nextResponder = window.nextResponder;
    window.nextResponder = responder;
}

// Takes the responder away from after the window, if it is there.
static inline void TSLeaveWindowResponder(NSWindow * _Nullable window, NSResponder * _Nullable responder)
{
    if (window == nil || responder == nil || window.nextResponder != responder)
        return;
    window.nextResponder = responder.nextResponder;
    responder.nextResponder = nil;
}

NS_ASSUME_NONNULL_END
