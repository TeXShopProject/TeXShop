#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The Experiment panels cannot be the main window, so a command that no part of a panel takes
// goes on to the main window, the document window behind. The panels put a responder of their
// own after themselves to keep the commands of Preview › Magnification in the Experiment: the
// source panel turns them off, as the source window of a document does, and the output panel
// zooms its output.

// The commands of Preview › Magnification.
static inline BOOL TSIsPreviewMagnificationAction(SEL _Nullable action)
{
    return action == @selector(changePDFViewSize:) || action == @selector(zoomIn:) ||
        action == @selector(zoomOut:) || action == @selector(zoomToContent:) ||
        action == @selector(zoomToContentWidth:);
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
