// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSDocumentWindowGlass.h
 *
 * On macOS 26 and later, document windows, including Preview, let their content
 * run under the title bar and the toolbar. When a page has scrolled under the
 * toolbar, the glass takes on the page color and ends in a hard edge, with no
 * separator line, as Preview.app does. At the top of the document the band under
 * the toolbar stays the window color, so a light page does not light the bar.
 * Earlier systems leave the content below the toolbar and leave the separator the
 * nib built, the line and short shadow Preview.app uses there. Clip views clip to
 * their bounds, so a scrolled page cannot paint into that toolbar.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// YES when document windows are built with a full-size content view.
BOOL TSDocumentWindowsUseFullSizeContent(void);

// Gets a document window ready after its toolbar is set. On macOS 26 and later its
// content runs under the title bar and the toolbar, and a drawer at its side starts where
// the rounding of the window's top corner ends, beside the title bar (#67). On earlier
// systems the drawer starts right below the title bar. On every system the drawer's frame
// takes the window's colors.
void TSDocumentWindowPrepare(NSWindow * _Nullable window);

// The source window, the Preview window and the window that shows both. Each goes
// through TSDocumentWindowPrepare. A missing window is skipped.
void TSDocumentWindowPrepareTrio(NSWindow * _Nullable textWindow, NSWindow * _Nullable previewWindow, NSWindow * _Nullable combinedWindow);

// Places the open drawers of a document window again after the band under its toolbar
// changed height, as when the annotation toolbar is shown or hidden; the window does this
// itself when it goes into or out of full screen. A drawer never starts above that band
// where the band is lower than the rounding of the window's corner, as in full screen. In full
// screen an open drawer lies over the edge of the window, as there is no room beside it (#122), and
// is resized at its edge beside the pages.
void TSDocumentWindowPlaceDrawers(NSWindow * _Nullable window);

// For windowDidFailToExitFullScreen: of the window's delegate, as AppKit posts no notification then:
// the window stays in full screen, and an open drawer lies over its edge again.
void TSDocumentWindowDidFailToExitFullScreen(NSWindow * _Nullable window);
// Posted by that function, with the window as its object.
extern NSNotificationName const TSWindowDidFailToExitFullScreenNotification;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
// Slides an open or opening drawer over the edge of its window in full screen in from the edge of the screen, or
// out past it and then closes it, from wherever it is on its way. Without motion where the user reduced it.
void TSDrawerSlide(NSDrawer *drawer, BOOL shown);
// YES from when it starts to slide out until it has closed or slides in again.
BOOL TSDrawerIsSentAway(NSDrawer *drawer);
#pragma clang diagnostic pop

// The height of the band at the top of a view that lies under the title bar and the
// toolbar, or 0 in a window whose content does not run under them.
CGFloat TSDocumentWindowHiddenTop(NSView *view);

// YES when a point of a window, in the window's coordinates, lies in the band of its
// content under the title bar and the toolbar. A click or a pointer there belongs to
// them, not to the view under them. NO in a window whose content does not run under them.
BOOL TSDocumentWindowPointIsUnderToolbar(NSWindow * _Nullable window, NSPoint point);

// The radius of the rounded bottom corners of a window on macOS 26 and later, which cut off what its
// views draw there along continuous curves, as a layer with continuous corners: what the window tells on
// macOS 27 and later, 16 points on macOS 26 (measured). 0 in full screen, for no window, and on
// earlier systems, where the corners are rounded too but AppKit does not tell how.
CGFloat TSDocumentWindowCornerRadius(NSWindow * _Nullable window);

// The part of a rectangle of a view, in the view's coordinates, that does not lie under
// the title bar and the toolbar. The rectangle itself in a window whose content does
// not run under them, and for a view that is in no window.
NSRect TSDocumentWindowRectBelowToolbar(NSView * _Nullable view, NSRect rect);

// A band at the top of one pane of a window, right below the toolbar, that the toolbar
// does not span: the annotation toolbar over the Preview side of the window that shows
// the source and the Preview (#82). The pane's safe area grows by the band. On every system
// the points in the band are under the toolbar (TSDocumentWindowPointIsUnderToolbar) and the
// rectangle below the toolbar ends at the band (TSDocumentWindowRectBelowToolbar). In a window
// whose content runs under the toolbar, a view of the pane that reaches under the band also
// counts it in TSDocumentWindowHiddenTop; elsewhere that stays 0, and the Preview is placed
// below the band instead. 0 takes the band away.
void TSDocumentWindowSetPaneBand(NSView *pane, CGFloat height);

// Posted with the window when the band of one of its panes is set. The pane's safe area
// can follow only once the window is laid out.
extern NSNotificationName const TSDocumentWindowBandDidChangeNotification;

// The height of the bands of the view and the panes that hold it, or 0.
CGFloat TSDocumentWindowPaneBand(NSView * _Nullable view);

// Puts the divider of a split view with two parts so that the parts share the area
// that can be seen in the ratio first : second. The band under the toolbar is not
// counted.
void TSDocumentWindowSplitInShares(NSSplitView *splitView, CGFloat first, CGFloat second);

// The same, with two parts of equal size.
void TSDocumentWindowSplitEvenly(NSSplitView *splitView);

NS_ASSUME_NONNULL_END
