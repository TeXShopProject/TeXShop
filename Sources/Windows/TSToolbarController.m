/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSToolbarController.m 254 2007-06-03 21:09:25Z fingolfin $
 *
 * Created by Anton Leuski on Sun Feb 03 2002.
 * Parts of this code are taken from Apple's example SimpleToolbar.
 *
 */

/*
 * Revised on August 1, 2018 by Richard Koch
 */

/*
 * WARNING: This code began to fail on Mohave; discovered in January, 2025.
   It continued to work on Catalina and above, and on High Sierra.
 * TeXShop 4.79 worked, but TS 5.00 and above failed.
 * Tests showed the failure was due to the new preference item "Use New Toolbar Icons".
 * When this item was turned off, the program worked again.
 * To get a permanant fix, all
 *     if  ([SUD boolForKey:NewToolbarIconsKey])
 * were changed to
 *      if  ([SUD boolForKey:NewToolbarIconsKey] && atLeastMonterey)
 * note that atLeastMonterey is actually code for atLeastBigSur
 * The preference item was later removed; the new icons are always used
 * when atLeastMonterey is set, and NewToolbarIconsKey is ignored.
*/

#import "TSWindowTheme.h"
#import "TSDocumentWindowGlass.h"
#import "TSDrawerSide.h"
#import "TSSavedFrame.h"
#import "UseMitsu.h"
#import "globals.h"

#import "TSToolbarController.h"

#import "MyPDFView.h"
#import "MyPDFKitView.h"
#import "TSContentZoom.h"
#import "TSToolbar.h"
#import "TSPreviewScrollerKeeper.h"

// added by mitsu --(H) Macro menu; macroButton
#import "TSMacroMenuController.h"
// end addition
#import "TSPreviewLayout.h"
#import "TSPreviewPageBox.h"
#import "TSSpreadCombineUI.h"
#import "TSPreviewAppearance.h"  // added by Terada
#import "TSSplitToggleCue.h"
#import "TSOlderPanelLayout.h"
#import "TSImagePageNavigation.h"
#import <objc/runtime.h>


static NSString* 	kSourceToolbarIdentifier 	= @"Source Toolbar Identifier";
static NSString* 	kPDFToolbarIdentifier 		= @"PDF Toolbar Identifier";
static NSString*	kPDFKitToolbarIdentifier	= @"PDFKit Toolbar Identifier";
static NSString*    kFullWindowToolbarIdentifier = @"Full Window Toolbar Identifier";
static NSString*    kHtmlWindowToolbarIdentifier = @"HTML Window Toolbar Identifier";

// Source window toolbar items
static NSString*	kTypesetTID			= @"Typeset";
static NSString*	kProgramTID			= @"Program";
static NSString*	kTeXTID 			= @"TeX";
static NSString*	kLaTeXTID 			= @"LaTeX";
static NSString*	kBibTeXTID 			= @"BibTeX";
static NSString*	kMakeIndexTID 		= @"MakeIndex";
static NSString*	kMetaPostTID 		= @"MetaPost";
//static NSString*	kConTeXTID 			= @"ConTeX";
static NSString*	kMetaFontID			= @"MetaFont";
static NSString*    kTagsTID             = @"Tags";
static NSString*    kLabelsTID           = @"Labels";        //NDS added dropdown for going to a label
static NSString*	kTemplatesID 		= @"Templates";
static NSString*	kAutoCompleteID		= @"AutoComplete";  //warning: used in TSDocument's fixAutoMenu
static NSString*	kShowFullPathID		= @"ShowFullPath";  // added by Terada
static NSString* kSharingTID          = @"Sharing";
// forsplit
static NSString*	kSplitID			= @"Split";
// end forsplit
// added by mitsu --(H) Macro menu; macroButton
static NSString*	kMacrosTID			= @"Macros";
// Show or hide the LaTeX Panel and the Matrix Panel. The source window and the single window both offer
// them; no default set has them.
static NSString*	kLaTeXPanelTID		= @"LaTeXPanel";
static NSString*	kMatrixPanelTID		= @"MatrixPanel";
// File › Show in Finder: the source window, the Preview and the single window offer it; no default
// set has it.
static NSString*	kShowInFinderTID	= @"ShowInFinder";
// end addition


// PDF Window toolbar items
static NSString*	kTypesetEETID			= @"TypesetEE";
static NSString*	kProgramEETID			= @"ProgramEE";
static NSString*	kPreviousPageButtonTID 	= @"PreviousPageButton";
static NSString*	kPreviousPageTID 		= @"PreviousPage";
static NSString*	kNextPageButtonTID		= @"NextPageButton";
static NSString*	kNextPageTID 			= @"NextPage";
static NSString*	kGotoPageTID 			= @"GotoPage";
static NSString*	kMagnificationTID 		= @"Magnification";
#ifdef MITSU_PDF
static NSString*	kMouseModeTID 			= @"MouseMode";
static NSString*	kMacrosEETID			= @"MacrosEE";
static NSString*    kSyncMarksTID			= @"SyncMarks";
#endif

// PDFKit Window toolbar items
static NSString*	kPreviousPageButtonKKTID 	= @"PreviousPageButtonKIT";
static NSString*	kPreviousPageKKTID 		= @"PreviousPageKIT";
static NSString*	kNextPageButtonKKTID	= @"NextPageButtonKIT";
static NSString*	kNextPageKKTID 			= @"NextPageKIT";
static NSString*	kGotoPageKKTID 			= @"GotoPageKIT";
static NSString*	kMagnificationKKTID 	= @"MagnificationKIT";
static NSString*    kContentZoomKKTID       = @"ContentZoomKIT";
#ifdef MITSU_PDF
static NSString*	kMouseModeKKTID 		= @"MouseModeKIT";
static NSString*	kBackForthKKTID			= @"BackForthKIT";
static NSString*	kDrawerKKTID			= @"DrawerKIT";
static NSString*    kSearchKKTID             = @"SearchKIT";
static NSString*    kSharingKKTID          = @"SharingKIT";
static NSString*	kSplitKKTID				= @"SplitKIT";
// static NSString*    kSplitVerticalKKTID     = @"SplitVerticalKIT";

static NSString*    kHandKKTID              = @"HandKIT";
static NSString*    kTextKKTID              = @"TextKIT";
static NSString*    kGlassKKTID             = @"GlassKit";
static NSString*    kDashKKTID              = @"DashKit";
static NSString*    kToolsKKTID             = @"ToolsKit";
#endif

// FullSplitWindow special toolbar items
static NSString*    skTypesetTID        = @"TypesetSplit";
static NSString*	skProgramTID		= @"ProgramSplit";
static NSString*	skMacrosTID			= @"MacrosSplit";
static NSString*    skTemplatesID       = @"TemplatesSplit";
static NSString*	skTagsTID 			= @"TagsSplit";
static NSString*    skLabelsTID           = @"LabelsSplit";        //NDS added dropdown for going to a label
static NSString*	skGotoPageKKTID 	= @"GotoPageSplit";
static NSString*    skMagnificationKKTID = @"MagnificationSplit";
static NSString*	skAutoCompleteID	 = @"AutoCompleteSplit";
static NSString*	skShowFullPathID	 = @"ShowFullPathSplit";
static NSString *   skSharingTID       = @"SharingSplit";
static NSString*    skSearchTID          = @"SearchKITSplit";
static NSString*    skMouseModeTID         = @"MouseModeKITSplit";
static NSString*    skBackForthKKTID       = @"BackForthKITSplit";
static NSString*    skSidesTID             = @"SidesSplit";

// HtmlWindow special toolbar items
static NSString*    kHtmlPreviousPageButtonTID  = @"HtmlPreviousPageButton";
static NSString*    kHtmlNextPageButtonTID      = @"HtmlNextPageButton";
static NSString*    kHtmlURLFieldTID            = @"HtmlURLField";
static NSString*    kHtmlSearchTID              = @"HtmlSearch";

// Like the Back and Forward buttons of Apple's Preview, Back or Forward is dimmed
// when the preview that the item sends it to has no page to go back or forward to.
// The toolbar validates the item after each event; a page change or a new history
// in any preview, a new document and a change of the active preview do so at once.
@interface TSBackForwardToolbarItem : NSToolbarItem
@property (weak) TSDocument *document;
@end

// The Share item of the Preview: its button is enabled while there is something to share
// (TSDocument canSharePreview). The document is the target of the button.
@interface TSSharePreviewToolbarItem : NSToolbarItem
@end

@implementation TSSharePreviewToolbarItem
- (void)validate
{
    NSControl *control = (NSControl *)self.view;
    if (! [control isKindOfClass: [NSControl class]])
        return;
    TSDocument *document = [control.target isKindOfClass: [TSDocument class]] ? control.target : nil;
    control.enabled = document == nil || [document canSharePreview];
}

// The item made as the others are, in this class.
+ (instancetype)itemLike:(NSToolbarItem *)made
{
    TSSharePreviewToolbarItem *item = [[self alloc] initWithItemIdentifier: made.itemIdentifier];
    item.label = made.label;
    item.paletteLabel = made.paletteLabel;
    item.toolTip = made.toolTip;
    item.bordered = made.isBordered;
    item.view = made.view;
    return item;
}
@end

@implementation TSBackForwardToolbarItem
- (instancetype)initWithItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
{
    self = [super initWithItemIdentifier: itemIdentifier];
    if (self)
        for (NSNotificationName name in @[PDFViewChangedHistoryNotification, PDFViewPageChangedNotification])
            [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(previewHistoryChanged:) name: name object: nil];
    return self;
}

- (void)previewHistoryChanged:(NSNotification *)notification
{
    [self validate];
}

- (void)validate
{
    NSSegmentedControl *control = (NSSegmentedControl *)self.view;
    if (![control isKindOfClass: [NSSegmentedControl class]])
        return;
    PDFView *view = self.document.pdfKitWindow.activeView;
    [control setEnabled: view.canGoBack forSegment: 0];
    [control setEnabled: view.canGoForward forSegment: 1];
}
@end

static char TSSplitToggleSideBySideKey, TSSplitToggleImageKey;
// The key window whose buttons were updated last, and whether Option was held then,
// whichever way the update came (TSSplitToggleCatchUp).
static __weak NSWindow *TSSplitToggleShownWindow;
static BOOL TSSplitToggleShownHeld;

// The split buttons of a window show the side-by-side split while Option is held
// in the key window when it is not split, and in a window split side by side
// (TSSplitToggleCue.h).
static void TSSplitToggleItemsFollow(NSWindow *window, NSEventModifierFlags flags)
{
    NSEventModifierFlags held = window.isKeyWindow ? flags : 0;
    if (window.isKeyWindow) {
        TSSplitToggleShownWindow = window;
        TSSplitToggleShownHeld = TSSplitToggleOptionHeld(flags);
    }
    for (NSToolbarItem *item in window.toolbar.items) {
        BOOL preview = [item.itemIdentifier isEqual: kSplitKKTID];
        if ((!preview && ![item.itemIdentifier isEqual: kSplitID]) || ![item.target isKindOfClass: [TSDocument class]])
            continue;
        TSDocument *document = item.target;
        BOOL split = preview ? document.pdfKitWindow.windowIsSplit : document.isSplit;
        BOOL splitSideBySide = preview ? document.pdfKitWindow.pdfKitSplitView.isVertical : document.isSplitSideBySide;
        BOOL sideBySide = TSSplitToggleShowsSideBySide(held, split, splitSideBySide);
        // In a split window a click unsplits, so the tool tip and the spoken name say so.
        PDFDisplayMode mode = preview ? document.pdfKitWindow.myPDFKitView.displayMode : kPDFDisplaySinglePage;
        BOOL continuousPages = mode == kPDFDisplaySinglePageContinuous || mode == kPDFDisplayTwoUpContinuous;
        NSString *tip = TSSplitToggleToolTip(preview, split, continuousPages);
        if (![item.toolTip isEqualToString: tip])
            item.toolTip = tip;
        if (sideBySide == [objc_getAssociatedObject(item, &TSSplitToggleSideBySideKey) boolValue]) {
            item.image.accessibilityDescription = tip;
            continue;
        }
        if (sideBySide) {
            NSImage *image = item.image ? TSSplitToggleSideBySideImage(item.image) : nil;
            if (!image)
                continue;
            objc_setAssociatedObject(item, &TSSplitToggleImageKey, item.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            item.image = image;
        } else {
            item.image = objc_getAssociatedObject(item, &TSSplitToggleImageKey) ?: item.image;
            objc_setAssociatedObject(item, &TSSplitToggleImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        item.image.accessibilityDescription = tip;
        objc_setAssociatedObject(item, &TSSplitToggleSideBySideKey, @(sideBySide), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

void TSSplitToggleItemsFollowSplit(void)
{
    for (NSWindow *window in NSApp.windows)
        if (window.toolbar)
            TSSplitToggleItemsFollow(window, NSEvent.modifierFlags);
}

// Event tracking loops, such as the magnifying glass and menus, take the flagsChanged
// events from the queue themselves, so the monitor below never sees them. Each time
// the run loop is about to wait, in any common mode (tracking loops included), the
// buttons of the key window catch up with the keys held then, so the image always
// tells what a click does.
static void TSSplitToggleCatchUp(void)
{
    NSWindow *window = NSApp.keyWindow;
    NSEventModifierFlags flags = NSEvent.modifierFlags;
    BOOL held = TSSplitToggleOptionHeld(flags);
    NSWindow *previous = TSSplitToggleShownWindow;
    if (window == previous && held == TSSplitToggleShownHeld)
        return;
    TSSplitToggleShownWindow = window;
    TSSplitToggleShownHeld = held;
    if (previous && previous != window && previous.toolbar)
        TSSplitToggleItemsFollow(previous, flags);
    if (window.toolbar)
        TSSplitToggleItemsFollow(window, flags);
}

static void TSInstallSplitToggleOptionMonitor(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 0,
            ^(CFRunLoopObserverRef runLoopObserver, CFRunLoopActivity activity) { TSSplitToggleCatchUp(); });
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
        CFRelease(observer);
        [NSEvent addLocalMonitorForEventsMatchingMask: NSEventMaskFlagsChanged handler: ^NSEvent *(NSEvent *event) {
            NSWindow *window = event.window ?: NSApp.keyWindow;
            if (window.toolbar)
                TSSplitToggleItemsFollow(window, event.modifierFlags);
            return event;
        }];
        // A window that becomes key with Option held shows the side-by-side split, and one
        // that stops being key shows its own image again.
        for (NSNotificationName name in @[NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification])
            [[NSNotificationCenter defaultCenter] addObserverForName: name object: nil queue: nil usingBlock: ^(NSNotification *notification) {
                NSWindow *window = notification.object;
                if (window.toolbar)
                    TSSplitToggleItemsFollow(window, NSEvent.modifierFlags);
            }];
    });
}

// On macOS 26 and later the source and the Preview of the single window run under the title bar
// and the toolbar, and each is blurred there on its own, as the columns of Mail are. AppKit blurs
// one scroll view in each part of the band, and it parts the band only at a divider that the
// toolbar follows (NSTrackingSeparatorToolbarItem). So the toolbar of the single window follows
// the divider between the source and the Preview, right after the source's items: the source's
// items stay above the source and the Preview's above the Preview, while they fit there.
static BOOL TSFullSplitToolbarFollowsSides(void)
{
    return TSDocumentWindowsUseFullSizeContent();
}

// The items of the single window's toolbar that belong to the source.
static NSSet<NSString *> *TSFullSplitSourceItems(void)
{
    return [NSSet setWithObjects: skTypesetTID, skProgramTID, skMacrosTID, skTagsTID, skLabelsTID,
            skTemplatesID, skSharingTID, kSplitID, skAutoCompleteID, skShowFullPathID, TSWindowThemeToolbarID, kLaTeXPanelTID, kMatrixPanelTID, kShowInFinderTID, nil];
}

// Where the item that follows the divider goes: after the last item of the source and the spaces
// after it, or, with the Preview on the left, before the first item of the source.
static NSUInteger TSFullSplitSidesIndex(NSArray<NSString *> *identifiers, BOOL previewOnLeft)
{
    NSSet *source = TSFullSplitSourceItems();
    if (previewOnLeft) {
        for (NSUInteger i = 0; i < identifiers.count; i++)
            if ([source containsObject: identifiers[i]])
                return i;
        return identifiers.count;
    }
    NSUInteger index = 0;
    for (NSUInteger i = 0; i < identifiers.count; i++)
        if ([source containsObject: identifiers[i]])
            index = i + 1;
    while (index > 0 && index < identifiers.count && [identifiers[index] isEqual: NSToolbarSpaceItemIdentifier])
        index++;
    return index;
}

// The items of the single window's toolbar, each on its own side of the divider: the source's items
// above the source and the Preview's above the Preview, each group in the order it had. A space or a
// flexible space goes with the item before it, or, at the start or right after the divider, with the
// item after it, so that arranging the items again leaves them as they are. With the Preview on the
// left the Preview's group comes first.
static NSArray<NSString *> *TSFullSplitArrangedItems(NSArray<NSString *> *identifiers, BOOL previewOnLeft)
{
    NSSet *source = TSFullSplitSourceItems();
    NSSet *spaces = [NSSet setWithObjects: NSToolbarSpaceItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier, nil];
    NSMutableArray<NSString *> *sourceGroup = [NSMutableArray array], *previewGroup = [NSMutableArray array];
    NSMutableArray<NSString *> *pending = [NSMutableArray array];
    NSMutableArray<NSString *> *group = nil;
    for (NSString *identifier in identifiers) {
        if ([identifier isEqual: skSidesTID]) {
            group = nil;
            continue;
        }
        if ([spaces containsObject: identifier]) {
            [group ?: pending addObject: identifier];
            continue;
        }
        group = [source containsObject: identifier] ? sourceGroup : previewGroup;
        [group addObjectsFromArray: pending];
        [pending removeAllObjects];
        [group addObject: identifier];
    }
    // Spaces with no item after them stay at the end.
    NSMutableArray<NSString *> *arranged = [NSMutableArray array];
    [arranged addObjectsFromArray: previewOnLeft ? previewGroup : sourceGroup];
    [arranged addObject: skSidesTID];
    [arranged addObjectsFromArray: previewOnLeft ? sourceGroup : previewGroup];
    [arranged addObjectsFromArray: pending];
    return arranged;
}

// The files the Show in Finder item of a toolbar selects: those of its window.
static TSFinderFiles TSFinderFilesForToolbar(NSString *toolbarID)
{
	if ([toolbarID isEqual: kFullWindowToolbarIdentifier])
		return TSFinderFilesBoth;
	if ([toolbarID isEqual: kPDFKitToolbarIdentifier])
		return TSFinderFilesPreview;
	return TSFinderFilesSource;
}

@implementation TSDocument (ToolbarSupport)

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (BOOL)sharingExists {
if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_7)
    return YES;
else
    return NO;
}

- (NSToolbar*)makeToolbar:(NSString*)inID
{
	// Create a new toolbar instance, and attach it to our document window
	TSToolbar *toolbar = [[TSToolbar alloc] initWithIdentifier: inID];
	[toolbar turnVisibleOff:NO];

	// Set up toolbar properties: Allow customization, give a default display mode, and remember state 		in user defaults
	[toolbar setAllowsUserCustomization: YES];
	[toolbar setAutosavesConfiguration: YES];
	[toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];

	// We are the delegate
	[toolbar setDelegate: self];

	return toolbar;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSToolbarItem*) makeToolbarItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey
{
	NSToolbarItem*	toolbarItem = [[NSToolbarItem alloc] initWithItemIdentifier: itemIdent] ;
	NSString*	labelKey = [NSString stringWithFormat:@"tiLabel%@", itemKey];
	NSString*	paletteLabelKey	= [NSString stringWithFormat:@"tiPaletteLabel%@", itemKey];
	NSString*	toolTipKey = [NSString stringWithFormat:@"tiToolTip%@", itemKey];

	[toolbarItem setLabel: NSLocalizedStringFromTable(labelKey, @"ToolbarItems", itemKey)];
	[toolbarItem setPaletteLabel: NSLocalizedStringFromTable(paletteLabelKey, @"ToolbarItems", 		[toolbarItem label])];
	[toolbarItem setToolTip: NSLocalizedStringFromTable(toolTipKey, @"ToolbarItems", [toolbarItem 	label])];

	return toolbarItem;
}

- (NSToolbarItem*) makeToolbarSearchItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey
{
    NSSearchToolbarItem*    toolbarItem = [[NSSearchToolbarItem alloc] initWithItemIdentifier: itemIdent] ;

    NSString*    labelKey = [NSString stringWithFormat:@"tiLabel%@", itemKey];
    NSString*    paletteLabelKey    = [NSString stringWithFormat:@"tiPaletteLabel%@", itemKey];
    NSString*    toolTipKey = [NSString stringWithFormat:@"tiToolTip%@", itemKey];

    [toolbarItem setLabel: NSLocalizedStringFromTable(labelKey, @"ToolbarItems", itemKey)];
    [toolbarItem setPaletteLabel: NSLocalizedStringFromTable(paletteLabelKey, @"ToolbarItems",         [toolbarItem label])];
    [toolbarItem setToolTip: NSLocalizedStringFromTable(toolTipKey, @"ToolbarItems", [toolbarItem     label])];
    
    toolbarItem.searchField.sendsWholeSearchString = YES;
    
   
    return toolbarItem;
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSToolbarItem*) makeToolbarItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey imageName:(NSString*)imageName target:(id)target action:(SEL)action
{
	NSToolbarItem*	toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey];
	[toolbarItem setImage: [NSImage imageNamed:imageName]];

	// Tell the item what message to send when it is clicked
	[toolbarItem setTarget: target];
	[toolbarItem setAction: action];
	return toolbarItem;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSToolbarItem*) makeToolbarItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey image:(NSImage *)theImage target:(id)target action:(SEL)action
{
    NSToolbarItem*    toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey];
    [toolbarItem setImage:theImage];

    // Tell the item what message to send when it is clicked
    [toolbarItem setTarget: target];
    [toolbarItem setAction: action];
    return toolbarItem;
}

- (NSToolbarItem*) makeToolbarSymbolsItemWithItemIdentifier:(NSString *)itemIdent key:(NSString *)itemKey symbolName: (NSString *)symbolName accessibility: (NSString *)accessibility imageName:(NSString *)imageName newImageName:(NSString *)newImageName target:(id)target action:(SEL)action
{
    if (atLeastMonterey)
        {
             if (@available(macOS 11.0, *)) {
                NSImage *symbolImage = [NSImage imageWithSystemSymbolName: symbolName
                                                accessibilityDescription: accessibility];
                return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey
                                                     image:symbolImage target:target action:action];
                }
            else
             
                return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey
                                            imageName:imageName target:target action:action];
        }
    else
         return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey
                                            imageName:imageName target:target action:action];
}
    

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

// A view of the nib serves the item in the toolbar and in the Customize Toolbar sheet. The sheet can
// leave the view with no size while it still holds it, and the toolbar sizes the item by the size the
// view has then: an item put into the toolbar from the sheet showed only its empty glass (the Scale
// item of the single window, which no default set has). A view that has no size of its own (a box)
// keeps the size it first had through constraints of its own, and every view gets that size back.
static const void *TSToolbarViewSizeKey = &TSToolbarViewSizeKey;
static void TSKeepToolbarViewSize(NSView *view)
{
    if (![view isKindOfClass: [NSView class]])
        return;
    NSValue *kept = objc_getAssociatedObject(view, TSToolbarViewSizeKey);
    NSSize size = view.frame.size;
    if (! kept) {
        if (size.width <= 0 || size.height <= 0)
            return;
        objc_setAssociatedObject(view, TSToolbarViewSizeKey, [NSValue valueWithSize: size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSSize own = view.intrinsicContentSize;
        if (own.width == NSViewNoIntrinsicMetric && own.height == NSViewNoIntrinsicMetric)
            [NSLayoutConstraint activateConstraints: @[[view.widthAnchor constraintEqualToConstant: size.width],
                                                       [view.heightAnchor constraintEqualToConstant: size.height]]];
        return;
    }
    if (size.width <= 0 || size.height <= 0)
        [view setFrameSize: kept.sizeValue];
}

- (NSToolbarItem*) makeToolbarItemWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey customView:(id)customView
{
	NSToolbarItem*	toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey];
	TSKeepToolbarViewSize(customView);
	[toolbarItem setView: customView];
    if (atLeastMonterey) {
        NSButton *myButton = customView;
        if ([[customView class] isSubclassOfClass: [NSButton class]])
            myButton.bezelStyle = NSBezelStyleTexturedRounded;
    }
    else {
        /*
	    [toolbarItem setMinSize:NSMakeSize(NSWidth([customView frame]), NSHeight([customView frame]))];
	    [toolbarItem setMaxSize:NSMakeSize(NSWidth([customView frame]), NSHeight([customView frame]))];
         */
// removed by Terada: deprecated fixed NSToolbarItem size limits.
    }
    // Liquid Glass (macOS 26 and later): the toolbar provides the glass backing,
    // so custom buttons use the automatic bezel instead of a glass button of their own.
    if (@available(macOS 26.0, *)) {
        if ([customView isKindOfClass:[NSButton class]] &&
            ![customView isKindOfClass:[NSPopUpButton class]]) {
            [(NSButton *)customView setBezelStyle:NSBezelStyleAutomatic];
            toolbarItem.bordered = YES;
            if ([itemIdent isEqualToString:kTypesetTID] ||
                [itemIdent isEqualToString:skTypesetTID]) {
                toolbarItem.style = NSToolbarItemStyleProminent;
            }
        }
    }
  
	return toolbarItem;
}

- (NSToolbarItem*) makeToolbarItemFixedWithItemIdentifier:(NSString*)itemIdent key:(NSString*)itemKey customView:(id)customView
{
    NSToolbarItem*    toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey];
    TSKeepToolbarViewSize(customView);
    [toolbarItem setView: customView];
    /*
    [toolbarItem setMinSize:NSMakeSize(NSWidth([customView frame]), NSHeight([customView frame]))];
    [toolbarItem setMaxSize:NSMakeSize(NSWidth([customView frame]), NSHeight([customView frame]))];
    */
// removed by Terada: deprecated fixed NSToolbarItem size limits.
    
    return toolbarItem;
}

// The tool of the mouse as the toolbars of the document show it.
- (void) showMouseToolInToolbars: (NSInteger)tool
{
    // The single window (fullSplitWindow) has the tool in its own toolbar.
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    NSWindow *previewWindow = self.pdfKitWindow, *sourceWindow = [self textWindow], *combinedWindow = self.fullSplitWindow;
    if (previewWindow) [windows addObject:previewWindow];
    if (sourceWindow) [windows addObject:sourceWindow];
    if (combinedWindow) [windows addObject:combinedWindow];
    for (NSWindow *window in windows) {
        for (NSToolbarItem *item in window.toolbar.items) {
            if ([item.view isKindOfClass: [NSSegmentedControl class]] &&
                ([item.itemIdentifier isEqual: kMouseModeKKTID] || [item.itemIdentifier isEqual: skMouseModeTID]))
                [(NSSegmentedControl *)item.view selectSegmentWithTag: tool];
        }
    }
}

- (NSToolbarItem*) makeMouseModeItemWithItemIdentifier: (NSString *)itemIdent key:(NSString *)itemKey customView: (NSView *)theView
{
    NSToolbarItem *theToolbarItem;
    
    if (atLeastMonterey)
    {
        if (@available(macOS 11.0, *)) {
            NSImage *firstImage = [NSImage imageWithSystemSymbolName: @"hand.point.up.left"
                                            accessibilityDescription: @"Move Tool"];
            NSImage *secondImage = [NSImage imageWithSystemSymbolName: @"a"
                                             accessibilityDescription: @"Text Tool"];
            NSImage *thirdImage = [NSImage imageWithSystemSymbolName: @"text.magnifyingglass"
                                             accessibilityDescription: @"Smaller Magnifying Glass"];
            NSImage *fourthImage = [NSImage imageWithSystemSymbolName: @"magnifyingglass"
                                            accessibilityDescription: @"Magnifying Glass"];
            NSImage *fifthImage = [NSImage imageWithSystemSymbolName: @"rectangle.dashed"
                                             accessibilityDescription: @"Choose Tool"];
            NSArray *myArray = @[firstImage, secondImage, thirdImage, fourthImage, fifthImage ];
            NSSegmentedControl *mySegmentedControl = [NSSegmentedControl segmentedControlWithImages: myArray trackingMode:NSSegmentSwitchTrackingSelectOne target: self action:@selector(changeMouseMode:)];
            [mySegmentedControl setTag: 1 forSegment: 0];
            [mySegmentedControl setTag: 2 forSegment: 1];
            [mySegmentedControl setTag: 3 forSegment: 2];
            [mySegmentedControl setTag: 4 forSegment: 3];
            [mySegmentedControl setTag: 5 forSegment: 4];
            NSArray *toolTipKeys = @[@"tiToolTipMouseModeScroll", @"tiToolTipMouseModeSelectText",
                                     @"tiToolTipMouseModeMagnify", @"tiToolTipMouseModeMagnifyLarge",
                                     @"tiToolTipMouseModeSelectPDF"];
            for (NSInteger segment = 0; segment < 5; segment++)
                [mySegmentedControl setToolTip: NSLocalizedStringFromTable(toolTipKeys[segment], @"ToolbarItems", nil)
                                    forSegment: segment];
            // The tool in use is marked also in an item that is made later (a toolbar customized).
            NSInteger tool = [(MyPDFKitView *)self.pdfKitWindow.myPDFKitView mouseTool];
            [mySegmentedControl selectSegmentWithTag: tool ?: [SUD integerForKey: PdfKitMouseModeKey]];
            theToolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:mySegmentedControl];
            // Each tool has its own tool tip, so the item has none of its own.
            theToolbarItem.toolTip = nil;
            }
                
        else
            theToolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:theView];

    }
else
    theToolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:theView];
    
    return theToolbarItem;
}

// The Mouse Mode item of the image window (JPEG, TIFF and PNG files) looks like the one of the
// Preview window: the same symbols and tool tips, for the four tools of the image view. Its
// segments carry the tools of the image view (MOUSE_MODE_*) and go to that view. (The document's
// own mouseModeMatrix of a localized nib is the five-tool matrix of the Preview window.)
- (NSToolbarItem *)makeImageMouseModeItemWithItemIdentifier:(NSString *)itemIdent
{
    MyPDFView *imageView = pdfView;
    if (! atLeastMonterey || ! imageView)
        return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:mouseModeMatrix];
    NSArray *symbols = @[@"hand.point.up.left", @"text.magnifyingglass", @"magnifyingglass", @"rectangle.dashed"];
    NSArray *descriptions = @[@"Move Tool", @"Smaller Magnifying Glass", @"Magnifying Glass", @"Choose Tool"];
    NSArray *toolTipKeys = @[@"tiToolTipMouseModeScroll", @"tiToolTipMouseModeMagnify",
                             @"tiToolTipMouseModeMagnifyLarge", @"tiToolTipMouseModeSelectPDF"];
    NSArray *segmentTags = @[@(MOUSE_MODE_SCROLL), @(MOUSE_MODE_MAG_GLASS), @(MOUSE_MODE_MAG_GLASS_L), @(MOUSE_MODE_SELECT)];
    NSMutableArray *images = [NSMutableArray array];
    for (NSUInteger segment = 0; segment < symbols.count; segment++)
        [images addObject: [NSImage imageWithSystemSymbolName: symbols[segment] accessibilityDescription: descriptions[segment]] ?: [NSImage new]];
    NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithImages: images trackingMode: NSSegmentSwitchTrackingSelectOne
                                                                          target: imageView action: @selector(changeMouseMode:)];
    for (NSUInteger segment = 0; segment < symbols.count; segment++) {
        [control setTag: [segmentTags[segment] integerValue] forSegment: segment];
        [control setToolTip: NSLocalizedStringFromTable(toolTipKeys[segment], @"ToolbarItems", nil) forSegment: segment];
    }
    [control selectSegmentWithTag: [imageView mouseMode]];
    NSToolbarItem *item = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:control];
    // Each tool has its own tool tip, so the item has none of its own.
    item.toolTip = nil;
    return item;
}

// Back and Forward show the chevrons of the Back and Forward buttons of Apple's Preview.
// Like those, they highlight only while clicked. The item stays where the user put it
// in the toolbar: it is not a navigational item, which macOS draws at the leading edge.
- (NSToolbarItem*) makeBackForthItemWithItemIdentifier: (NSString *)itemIdent key:(NSString *)itemKey
{
    NSString *back = NSLocalizedStringFromTable(@"tiBack", @"ToolbarItems", nil);
    NSString *forward = NSLocalizedStringFromTable(@"tiForward", @"ToolbarItems", nil);
    NSImage *backImage = [NSImage imageWithSystemSymbolName: @"chevron.backward"
                                   accessibilityDescription: back] ?: [NSImage imageNamed: NSImageNameGoBackTemplate];
    NSImage *forwardImage = [NSImage imageWithSystemSymbolName: @"chevron.forward"
                                      accessibilityDescription: forward] ?: [NSImage imageNamed: NSImageNameGoForwardTemplate];
    NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithImages: @[backImage, forwardImage]
                                                                    trackingMode: NSSegmentSwitchTrackingMomentary
                                                                          target: self action: @selector(doBackForward:)];
    [control setToolTip: NSLocalizedStringFromTable(@"tiToolTipGoBack", @"ToolbarItems", nil) forSegment: 0];
    [control setToolTip: NSLocalizedStringFromTable(@"tiToolTipGoForward", @"ToolbarItems", nil) forSegment: 1];
    NSToolbarItem *textItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemKey];
    TSBackForwardToolbarItem *toolbarItem = [[TSBackForwardToolbarItem alloc] initWithItemIdentifier: itemIdent];
    toolbarItem.label = textItem.label;
    toolbarItem.paletteLabel = textItem.paletteLabel;
    // Back and Forward have their own tool tips, so the item has none of its own.
    toolbarItem.view = control;
    toolbarItem.document = self;
    // A text-only toolbar, and the menu of items that do not fit, show Back and Forward
    // as a submenu of the item.
    NSMenu *submenu = [[NSMenu alloc] init];
    [submenu addItemWithTitle: back action: @selector(doBack:) keyEquivalent: @""].target = self;
    [submenu addItemWithTitle: forward action: @selector(doForward:) keyEquivalent: @""].target = self;
    NSMenuItem *menuFormRep = [[NSMenuItem alloc] init];
    menuFormRep.title = toolbarItem.label;
    menuFormRep.submenu = submenu;
    toolbarItem.menuFormRepresentation = menuFormRep;
    return toolbarItem;
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

// added by Terada (from this line)
- (void)changePreviewAppearance:(NSMenuItem *)sender
{
    [self choosePreviewAppearance:sender.tag];
}
// added by Terada (until this line)

- (BOOL)previewDisplaysAsBook
{
    return self.previewBookOverride ? self.previewBookOverride.boolValue : self.bookDisplay;
}

- (BOOL)previewDisplaysRTL
{
    if (self.previewDirectionOverride) return self.previewDirectionOverride.boolValue;
    if (self.previewHasDirectionComment) return self.RTLDisplay;
    NSNumber *direction = TSPreviewPDFDirection(self.myPDFKitView.document);
    return direction ? direction.boolValue : self.RTLDisplay;
}

- (void)changePreviewLayout:(id)sender
{
    MyPDFKitView *view = [self pdfKitView];
    if (!view.document || [sender tag] < 1 || [sender tag] > 4) return;
    [view changePageStyleTo:[sender tag]];
    [self updatePreviewLayoutControls];
}

- (void)changePreviewArrangement:(id)sender
{
    if (![[self pdfKitView] document]) return;
    switch ([sender tag]) {
        case 1: self.previewDirectionOverride = @NO; break;
        case 2: self.previewDirectionOverride = @YES; break;
        case 3: self.previewBookOverride = @(!self.previewDisplaysAsBook); break;
        case 4:
            self.previewBookOverride = nil;
            self.previewDirectionOverride = nil;
            break;
        default: return;
    }
    [self.myPDFKitView applyPreviewArrangement];
    [self.myPDFKitView2 applyPreviewArrangement];
    [self updatePreviewLayoutControls];
}

- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item
{
    MyPDFKitView *view = [self pdfKitView];
    BOOL selected = NO;
    if (item.action == @selector(changePreviewLayout:) || item.action == @selector(changePageStyle:))
        selected = item.tag == view.pageStyle;
    else if (item.tag == 1) selected = !self.previewDisplaysRTL;
    else if (item.tag == 2) selected = self.previewDisplaysRTL;
    else if (item.tag == 3) selected = self.previewDisplaysAsBook;
    item.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
    // The icons of the arrangement choices follow the other choice (TSPreviewArrangementImage).
    if (item.action == @selector(changePreviewArrangement:)) {
        NSImage *image = TSPreviewArrangementImage(item.tag, self.previewDisplaysRTL, self.previewDisplaysAsBook);
        if (item.image != image) item.image = image;
    }
    if (item.action == @selector(changePreviewArrangement:) && item.tag == 4)
        return view.document != nil && (self.previewBookOverride != nil || self.previewDirectionOverride != nil);
    return view.document != nil;
}

- (void)updatePreviewLayoutControls
{
    // Each toolbar belongs to this document; no application-global target lookup.
    MyPDFKitView *view = [self pdfKitView];
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    NSWindow *previewWindow = self.pdfKitWindow, *combinedWindow = self.fullSplitWindow;
    if (previewWindow) [windows addObject:previewWindow];
    if (combinedWindow) [windows addObject:combinedWindow];
    for (NSWindow *window in windows) {
        for (NSToolbarItem *item in window.toolbar.items) {
            if ([item isKindOfClass:[TSBackForwardToolbarItem class]]) {
                [item validate];
                continue;
            }
            BOOL layout = [item.itemIdentifier isEqual:TSPreviewLayoutToolbarID];
            if (!layout && ![item.itemIdentifier isEqual:TSPreviewArrangementToolbarID]) continue;
            item.enabled = view.document != nil;
            if (layout) {
                item.image = TSPreviewLayoutImage(view.pageStyle);
                item.toolTip = [NSString stringWithFormat:@"%@: %@", item.label, TSPreviewPageTitle(view.pageStyle)];
            }
            for (NSMenuItem *choice in [(NSMenuToolbarItem *)item menu].itemArray)
                if (choice.action) choice.enabled = [self validatePreviewLayoutItem:choice];
        }
    }
    [self updatePreviewPageBoxControls];
    // The tool tip of the Split Preview button depends on the display format.
    TSSplitToggleItemsFollowSplit();
}

// Zoom to Content and Zoom to Content Width (TSContentZoom.h), for the active part of the preview.
- (NSToolbarItem *)contentZoomToolbarItem
{
    NSArray *names = TSContentZoomLabels(), *symbols = TSContentZoomSymbols();
    NSMutableArray *images = [NSMutableArray array];
    for (NSUInteger i = 0; i < symbols.count; i++)
        [images addObject:[NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:names[i]] ?: [NSImage new]];
    NSToolbarItemGroup *group = [NSToolbarItemGroup groupWithItemIdentifier:kContentZoomKKTID images:images
        selectionMode:NSToolbarItemGroupSelectionModeMomentary labels:names target:self action:@selector(zoomPreviewToContent:)];
    // Kept as separate buttons: AppKit would size them by their labels and fold them into a menu.
    group.controlRepresentation = NSToolbarItemGroupControlRepresentationExpanded;
    group.label = group.paletteLabel = names[0];
    for (NSUInteger i = 0; i < group.subitems.count; i++) group.subitems[i].toolTip = names[i];
    return group;
}

- (void)zoomPreviewToContent:(id)sender
{
    NSInteger index = NSNotFound;
    if ([sender isKindOfClass:[NSToolbarItemGroup class]])
        index = [(NSToolbarItemGroup *)sender selectedIndex];
    else if ([sender isKindOfClass:[NSToolbarItem class]])
        for (NSToolbarItem *item in [(NSToolbarItem *)sender toolbar].items)
            if ([item isKindOfClass:[NSToolbarItemGroup class]] && [[(NSToolbarItemGroup *)item subitems] containsObject:sender])
                index = [[(NSToolbarItemGroup *)item subitems] indexOfObject:sender];
    MyPDFKitView *view = [self pdfKitView];
    if ((index == 0 || index == 1) && view.document)
        [view zoomToContentWidthOnly:index == 1];
}

// On macOS 26 and later the source window, the Preview and the single window show their content under
// the toolbar, and a frame saved from them has the height of the toolbar in it: it is the frame the window
// was shown with. A window takes its saved frame (or the fixed position of Settings) before it has its
// toolbar; adding the toolbar would make it taller by the height of the toolbar, and the taller frame would
// be saved again, so each document opened made the Preview taller and the hidden windows grew on each
// launch (#71). A window that took such a frame keeps it, whichever way its own content runs (the old
// Preview takes the fixed position of the Preview too). A frame saved from a window whose content starts
// below the toolbar, as before macOS 26, and the size of the nib (no saved frame) grow with the toolbar, as
// before.
static BOOL TSWindowTookFrameWithToolbar(NSWindow *window)
{
    NSString *key = TSWindowSavedFrameKey(window);
    return key != nil && [SUD objectForKey: key] != nil && TSSavedFrameHasToolbar(key);
}

static void TSSetToolbarKeepingFrame(NSWindow *window, NSToolbar *toolbar, BOOL keepFrame)
{
    if (window == nil)
        return;
    NSRect frame = window.frame;
    [window setToolbar: toolbar];
    if (keepFrame && ! NSEqualRects(window.frame, frame))
        [window setFrame: frame display: NO];
}

// The toolbar of the window of an image file (kPDFToolbarIdentifier). An image has no source to
// typeset, so the typesetting items, the macros and the sync marks are not offered there; its one
// pair of page buttons is that of the Preview window, and it has the Appearance of the Preview window.
// Its page buttons are saved as PreviousPage and NextPage: earlier versions read the same saved
// toolbar, and they cannot make PreviousPageButton or NextPageButton there (no window opened).
static NSArray *TSImageToolbarAllowedItems(void)
{
    return @[kPreviousPageTID, kNextPageTID, kGotoPageTID, kMagnificationTID, kMouseModeTID,
             TSPreviewAppearanceToolbarID, NSToolbarPrintItemIdentifier, NSToolbarCustomizeToolbarItemIdentifier,
             NSToolbarFlexibleSpaceItemIdentifier, NSToolbarSpaceItemIdentifier, NSToolbarSeparatorItemIdentifier];
}

static NSArray *TSImageToolbarDefaultItems(void)
{
    return @[kMagnificationTID, kMouseModeTID, TSPreviewAppearanceToolbarID,
             NSToolbarFlexibleSpaceItemIdentifier, NSToolbarPrintItemIdentifier];
}

- (void) setupToolbar
{
    NSWindow *tempWindow;

    TSInstallSplitToggleOptionMonitor();
    
	// end addition
    
    if (@available(macOS 11.0, *))
        {
            tempWindow = (NSWindow *)[self textWindow];
            tempWindow.toolbarStyle = NSWindowToolbarStyleExpanded;
        }
	TSSetToolbarKeepingFrame((NSWindow *)[self textWindow], [self makeToolbar: kSourceToolbarIdentifier],
        TSWindowTookFrameWithToolbar((NSWindow *)[self textWindow]));

#ifdef MITSU_PDF
	// WARNING: this must be called now, because calling it when the matrix is active but offscreen causes defective toolbar display
	NSInteger mouseMode = [SUD integerForKey: PdfKitMouseModeKey];
	[mouseModeMatrixKK selectCellWithTag: mouseMode];
    [mouseModeMatrixFull selectCellWithTag: mouseMode];
	
	

#endif



if (@available(macOS 11.0, *))
    {
        tempWindow = (NSWindow *)[self pdfWindow];
        tempWindow.toolbarStyle = NSWindowToolbarStyleExpanded;
        self.pdfKitWindow.toolbarStyle = NSWindowToolbarStyleExpanded;
        tempWindow = (NSWindow *)[self fullSplitWindow];
        tempWindow.toolbarStyle = NSWindowToolbarStyleExpanded;
    }
    
	TSSetToolbarKeepingFrame((NSWindow *)[self pdfWindow], [self makeToolbar: kPDFToolbarIdentifier],
        TSWindowTookFrameWithToolbar((NSWindow *)[self pdfWindow]));
	TSSetToolbarKeepingFrame(self.pdfKitWindow, [self makeToolbar: kPDFKitToolbarIdentifier],
        TSWindowTookFrameWithToolbar(self.pdfKitWindow));
    TSSetToolbarKeepingFrame((NSWindow *)[self fullSplitWindow], [self makeToolbar: kFullWindowToolbarIdentifier],
        TSWindowTookFrameWithToolbar((NSWindow *)[self fullSplitWindow]));
    [self keepOnePreviewPagePairInToolbar: self.pdfKitWindow.toolbar];
    [self keepOnePreviewPagePairInToolbar: [[self fullSplitWindow] toolbar]];
    // The image window the same way (#27), after the items it no longer offers have left it.
    [self keepImageToolbarItems: [[self pdfWindow] toolbar]];
    [self keepOnePreviewPagePairInToolbar: [[self pdfWindow] toolbar]];
    [self keepSidesInFullSplitToolbar];
// added by Terada (from this line)
    // The image window got the Appearance item in 6.00: a toolbar saved before shows it once too.
    for (NSString *identifier in @[kPDFKitToolbarIdentifier, kFullWindowToolbarIdentifier, kPDFToolbarIdentifier]) {
        NSToolbar *previewToolbar = [identifier isEqual:kPDFKitToolbarIdentifier] ? self.pdfKitWindow.toolbar
            : [identifier isEqual:kPDFToolbarIdentifier] ? [[self pdfWindow] toolbar] : [self.fullSplitWindow toolbar];
        if (!previewToolbar) continue;
        NSString *key = [@"TSPreviewAppearanceToolbarInstalled-" stringByAppendingString:identifier];
        if (![SUD boolForKey:key]) {
            if (![[previewToolbar.items valueForKey:@"itemIdentifier"] containsObject:TSPreviewAppearanceToolbarID])
                [previewToolbar insertItemWithItemIdentifier:TSPreviewAppearanceToolbarID
                    atIndex:MIN(3, previewToolbar.items.count)];
            [SUD setBool:YES forKey:key];
        }
    }
// added by Terada (until this line)
    // The Theme item came to the source's toolbars in 6.00: a toolbar saved before shows it once too.
    [self installWindowThemeToolbarItemOnce: [[self textWindow] toolbar]];
    [self installWindowThemeToolbarItemOnce: [[self fullSplitWindow] toolbar]];
    NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
    NSWindow *previewWindow = self.pdfKitWindow, *combinedWindow = self.fullSplitWindow;
    if (previewWindow) [windows addObject:previewWindow];
    if (combinedWindow) [windows addObject:combinedWindow];
    for (NSWindow *window in windows) {
        if (!window.toolbar) continue;
        NSToolbar *toolbar = window.toolbar;
        NSString *key = [@"TSPreviewLayoutControlsInstalled-" stringByAppendingString:toolbar.identifier];
        if (![SUD boolForKey:key]) {
            NSUInteger index = MIN(4, toolbar.items.count);
            for (NSString *identifier in @[TSPreviewLayoutToolbarID, TSPreviewArrangementToolbarID]) {
                if (![[toolbar.items valueForKey:@"itemIdentifier"] containsObject:identifier])
                    [toolbar insertItemWithItemIdentifier:identifier atIndex:MIN(index++, toolbar.items.count)];
            }
            [SUD setBool:YES forKey:key];
        }
    }
    [self updatePreviewLayoutControls];
   [[self htmlWindow] setToolbar: [self makeToolbar: kHtmlWindowToolbarIdentifier]];
    // The Preview window has its own entry. Today that entry prepares it like the others.
    TSDocumentWindowPrepareTrio((NSWindow *)[self textWindow], (NSWindow *)self.pdfKitWindow, (NSWindow *)[self fullSplitWindow]);
    // From now on AppKit saves these windows as they are made: with their content under the toolbar on
    // macOS 26 and later (#71).
    NSMutableArray<NSWindow *> *windowsToSave = [NSMutableArray array];
    NSWindow *savedSource = [self textWindow], *savedPreview = self.pdfKitWindow, *savedCombined = [self fullSplitWindow];
    if (savedSource) [windowsToSave addObject:savedSource];
    if (savedPreview) [windowsToSave addObject:savedPreview];
    if (savedCombined) [windowsToSave addObject:savedCombined];
    for (NSWindow *window in windowsToSave) {
        if (window.frameAutosaveName.length == 0)
            continue;
        TSWindowTakeFirstFrame(window);
        [window saveFrameUsingName: window.frameAutosaveName];
        TSNoteSavedFrame([@"NSWindow Frame " stringByAppendingString: window.frameAutosaveName], window);
    }
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)doPreviousPage:(id)sender
{
	[[self pdfView] previousPage: sender];
}

- (void)doHtmlPreviousPage:(id)sender
{
   [[self htmlView] goBack] ;
}

- (void)doPreviousPageKK:(id)sender
{
	[[self pdfKitView] previousPage: sender];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void)doNextPage:(id)sender
{
	[[self pdfView] nextPage: sender];
}

- (void)doHtmlNextPage:(id)sender
{
    
    [[self htmlView] goForward] ;
}

- (void)doNextPageKK:(id)sender
{
	[[self pdfKitView] nextPage: sender];
}

- (void)toggleTheDrawer:(id)sender
{
	[[self pdfKitView] toggleDrawer: sender];
    [[self pdfKitWindow] makeFirstResponder: [self pdfKitView]];
}

- (void)doNothing:(id)sender
{
    ;
}


// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

// The Scale items of the preview toolbars. Their arrows end at the edge of the item, next to
// the label of the following item, so the item keeps the room after them that most languages
// already had. Their label opens the Preview › Magnification menu.
static const CGFloat TSScaleItemSpaceAfterArrows = 10.0;

// The menu whose commands set the magnification of the preview (Preview › Magnification).
static NSMenu *TSPreviewMagnificationMenu(NSMenu *menu)
{
    for (NSMenuItem *item in menu.itemArray)
        if (item.action == @selector(changePDFViewSize:))
            return menu;
    for (NSMenuItem *item in menu.itemArray) {
        NSMenu *found = item.hasSubmenu ? TSPreviewMagnificationMenu(item.submenu) : nil;
        if (found)
            return found;
    }
    return nil;
}

- (void)prepareScaleToolbarView:(NSView *)scaleView
{
    NSView *content = [scaleView isKindOfClass:[NSBox class]] ? [(NSBox *)scaleView contentView] : scaleView;
    NSStepper *arrows = nil;
    NSTextField *label = nil;
    for (NSView *view in content.subviews) {
        if ([view isKindOfClass:[NSStepper class]])
            arrows = (NSStepper *)view;
        else if ([view isKindOfClass:[NSTextField class]] && ![(NSTextField *)view isEditable])
            label = (NSTextField *)view;
    }
    if (arrows) {
        CGFloat width = NSMaxX([content convertRect:arrows.frame toView:scaleView]) + TSScaleItemSpaceAfterArrows;
        if (NSWidth(scaleView.frame) < width)
            [scaleView setFrameSize:NSMakeSize(width, NSHeight(scaleView.frame))];
    }
    if (label) {
        for (NSGestureRecognizer *recognizer in label.gestureRecognizers)
            if (recognizer.target == self && recognizer.action == @selector(showMagnificationMenuFromScaleLabel:))
                return;
        [label addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self
            action:@selector(showMagnificationMenuFromScaleLabel:)]];
    }
}

// The commands of the copy go to the window of the label, as those of the menu bar do.
- (NSMenu *)magnificationMenuForScaleLabel
{
    return [TSPreviewMagnificationMenu([NSApp mainMenu]) copy];
}

- (void)showMagnificationMenuFromScaleLabel:(NSClickGestureRecognizer *)recognizer
{
    NSView *label = recognizer.view;
    NSMenu *menu = [self magnificationMenuForScaleLabel];
    if (!menu || !label.window)
        return;
    // Below the whole item, as the menu of a pull-down button.
    NSRect item = [label convertRect:label.superview.bounds fromView:label.superview];
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(NSMinX(label.bounds), label.isFlipped ? NSMaxY(item) : NSMinY(item))
                            inView:label];
}

// The arrow-only page items (PreviousPageKIT, NextPageKIT) duplicated the document
// arrow items. Toolbars saved with them show the document arrow items instead (#27).
// The window of an image file had the same second pair (PreviousPage, NextPage).
static NSString *TSPreviewPageItemKey(NSString *itemIdent)
{
    if ([itemIdent isEqual: kPreviousPageKKTID])
        return kPreviousPageButtonKKTID;
    if ([itemIdent isEqual: kNextPageKKTID])
        return kNextPageButtonKKTID;
    if ([itemIdent isEqual: kPreviousPageTID])
        return kPreviousPageButtonTID;
    if ([itemIdent isEqual: kNextPageTID])
        return kNextPageButtonTID;
    return itemIdent;
}

// The identifier under which the image window's toolbar keeps a page button (see TSImageToolbarAllowedItems).
static NSString *TSImagePageItemIdent(NSString *itemIdent)
{
    if ([itemIdent isEqual: kPreviousPageButtonTID])
        return kPreviousPageTID;
    if ([itemIdent isEqual: kNextPageButtonTID])
        return kNextPageTID;
    return itemIdent;
}

static BOOL TSIsPreviewPageButtonKey(NSString *itemKey)
{
    return [itemKey isEqual: kPreviousPageButtonKKTID] || [itemKey isEqual: kNextPageButtonKKTID]
        || [itemKey isEqual: kPreviousPageButtonTID] || [itemKey isEqual: kNextPageButtonTID];
}

- (NSToolbarItem *)makePreviewPageItemWithItemIdentifier:(NSString *)itemIdent
{
    NSString *itemKey = TSPreviewPageItemKey(itemIdent);

    if ([itemKey isEqual: kPreviousPageButtonKKTID])
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemKey symbolName: @"arrow.up.doc" accessibility: @"Previous Page" imageName:@"PreviousPageAlternateAction" newImageName:@"PreviousPageAlternateAction" target:self action:@selector(doPreviousPageKK:)];

    if ([itemKey isEqual: kNextPageButtonKKTID])
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemKey symbolName: @"arrow.down.doc" accessibility: @"Next Page" imageName:@"NextPageAlternateAction" newImageName:@"NextPageAlternateAction" target:self action:@selector(doNextPageKK:)];

    // The page buttons of the image window, with the look of those of the Preview window. They turn
    // the pages of the image view. (They were made and dropped once, and the nil item then lost its
    // title in its menu form: Customize Toolbar of an image window raised.)
    if ([itemKey isEqual: kPreviousPageButtonTID])
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemKey symbolName: @"arrow.up.doc" accessibility: @"Previous Page" imageName:@"PreviousPageAlternateAction" newImageName:@"PreviousPageAlternateAction" target:self action:@selector(doPreviousPage:)];

    if ([itemKey isEqual: kNextPageButtonTID])
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemKey symbolName: @"arrow.down.doc" accessibility: @"Next Page" imageName:@"NextPageAlternateAction" newImageName:@"NextPageAlternateAction" target:self action:@selector(doNextPage:)];

    return nil;
}

// A toolbar saved with both pairs shows the document arrow items twice, and a saved
// arrow-only item lets Customize Toolbar add the document arrow item a second time.
// Keep the first previous and the first next page item in place, under the
// document arrow identifier (in the image window, under the identifier earlier versions read), and remove the others.
- (void)keepOnePreviewPagePairInToolbar:(NSToolbar *)toolbar
{
    BOOL imageToolbar = [toolbar.identifier isEqual: kPDFToolbarIdentifier];
    NSMutableSet *kept = [NSMutableSet set];
    NSMutableIndexSet *extra = [NSMutableIndexSet indexSet];
    NSArray *items = toolbar.items;
    for (NSUInteger index = 0; index < items.count; index++) {
        NSString *itemKey = TSPreviewPageItemKey([items[index] itemIdentifier]);
        if (!TSIsPreviewPageButtonKey(itemKey))
            continue;
        if ([kept containsObject: itemKey])
            [extra addIndex: index];
        else
            [kept addObject: itemKey];
    }
    [extra enumerateIndexesWithOptions: NSEnumerationReverse usingBlock: ^(NSUInteger index, BOOL *stop) {
        [toolbar removeItemAtIndex: index];
    }];
    for (NSUInteger index = 0; index < toolbar.items.count; index++) {
        NSString *itemIdent = [toolbar.items[index] itemIdentifier];
        NSString *keptIdent = imageToolbar ? TSImagePageItemIdent(itemIdent) : TSPreviewPageItemKey(itemIdent);
        if (![keptIdent isEqual: itemIdent]) {
            [toolbar removeItemAtIndex: index];
            [toolbar insertItemWithItemIdentifier: keptIdent atIndex: index];
        }
    }
}

// A toolbar of the image window saved by an earlier version keeps only the items offered now: the
// items of typesetting, macros and sync marks leave it. (Its second pair of page buttons becomes the
// first pair in keepOnePreviewPagePairInToolbar:.)
- (void)keepImageToolbarItems:(NSToolbar *)toolbar
{
    if (! [toolbar.identifier isEqual: kPDFToolbarIdentifier])
        return;
    NSArray *allowed = TSImageToolbarAllowedItems();
    for (NSInteger index = (NSInteger)toolbar.items.count - 1; index >= 0; index--)
        if (! [allowed containsObject: TSImagePageItemIdent([toolbar.items[index] itemIdentifier])])
            [toolbar removeItemAtIndex: index];
}

// The single window has a button to split the source and one to split the Preview: there
// their names say which side they split. Elsewhere each window has only its own.
static NSToolbarItem *TSSplitItemNamedForWindow(NSToolbarItem *item, NSToolbar *toolbar)
{
    if (item == nil || ! [toolbar.identifier isEqual: kFullWindowToolbarIdentifier])
        return item;
    NSString *key = [item.itemIdentifier stringByAppendingString: @"OneWindow"];
    item.label = NSLocalizedStringFromTable([@"tiLabel" stringByAppendingString: key], @"ToolbarItems", item.label);
    item.paletteLabel = NSLocalizedStringFromTable([@"tiPaletteLabel" stringByAppendingString: key], @"ToolbarItems", item.label);
    return item;
}

- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar itemForItemIdentifier: (NSString *) itemIdent willBeInsertedIntoToolbar:(BOOL) willBeInserted {
	// Required delegate method   Given an item identifier, self method returns an item
	// The toolbar will use self method to obtain toolbar items that can be displayed in the customization sheet, or in the toolbar itself

	NSToolbarItem *toolbarItem = 0;
	NSMenuItem *menuFormRep;
	NSMenu *submenu;
	id submenuItem;
    NSSearchToolbarItem  *mySearchToolbarItem;

    
    if ([itemIdent isEqual: skSidesTID]) {
        NSSplitView *sides = (NSSplitView *)[leftView superview];
        if (! TSFullSplitToolbarFollowsSides() || ! [sides isKindOfClass: [NSSplitView class]])
            return nil;
        return [NSTrackingSeparatorToolbarItem trackingSeparatorToolbarItemWithIdentifier: itemIdent splitView: sides dividerIndex: 0];
    }
    if ([itemIdent isEqual:TSPreviewLayoutToolbarID] || [itemIdent isEqual:TSPreviewArrangementToolbarID])
        return TSPreviewLayoutItem(self, itemIdent);
    if ([itemIdent isEqual:TSPreviewPageBoxToolbarID])
        return TSPreviewPageBoxItem(self);
    if ([itemIdent isEqual:TSSpreadCombineToolbarID])
        return TSSpreadCombineToolbarItem(self);
    if ([itemIdent isEqual:kContentZoomKKTID])
        return [self contentZoomToolbarItem];
// added by Terada (from this line)
    if ([itemIdent isEqual:TSPreviewAppearanceToolbarID])
        return TSPreviewAppearanceItem(self);
// added by Terada (until this line)
    if ([itemIdent isEqual:TSWindowThemeToolbarID])
        return TSWindowThemeToolbarItem();
    if ([itemIdent isEqual: kSharingTID]) {
        [[shareButton cell] setImageScaling: NSImageScaleProportionallyDown];
        [shareButton setImage: [NSImage imageNamed: NSImageNameShareTemplate]];
        [shareButton sendActionOn: NSEventMaskLeftMouseDown];
        [shareButton setTarget: self];
        [shareButton setAction:@selector(doShareSource:)];
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView: shareButton];
        menuFormRep = [[NSMenuItem alloc] init];
        [menuFormRep setTitle: [toolbarItem label]];
        [menuFormRep setTarget: self];
        [menuFormRep setAction:@selector(doShareSource:)];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        return toolbarItem;
    }

    
    if ([itemIdent isEqual: skSharingTID]) {
        [[shareButtonFull cell] setImageScaling: NSImageScaleProportionallyDown];
        [shareButtonFull setImage: [NSImage imageNamed: NSImageNameShareTemplate]];
        [shareButtonFull sendActionOn: NSEventMaskLeftMouseDown];
        [shareButtonFull setTarget: self];
        [shareButtonFull setAction:@selector(doShareSource:)];
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView: shareButtonFull];
        menuFormRep = [[NSMenuItem alloc] init];
        [menuFormRep setTitle: [toolbarItem label]];
        [menuFormRep setTarget: self];
        [menuFormRep setAction:@selector(doShareSource:)];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        return toolbarItem;
    }
     
    
    if ([itemIdent isEqual: kSharingKKTID]) {
        [[shareButtonEE cell] setImageScaling: NSImageScaleProportionallyDown];
        [shareButtonEE setImage: [NSImage imageNamed: NSImageNameShareTemplate]];
        [shareButtonEE sendActionOn:NSEventMaskLeftMouseDown];
        [shareButtonEE setTarget: self];
        [shareButtonEE setAction:@selector(doSharePreview:)];
        toolbarItem = [TSSharePreviewToolbarItem itemLike: [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:shareButtonEE]];
        menuFormRep = [[NSMenuItem alloc] init];
        [menuFormRep setTitle: [toolbarItem label]];
        [menuFormRep setTarget: self];
        [menuFormRep setAction:@selector(doSharePreview:)];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        return toolbarItem;
    }

    
	if ([itemIdent isEqual: kTypesetTID]) {
         toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                                   customView: typesetButton];
        menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Typeset", @"Typeset") action: @selector(doTypeset:) keyEquivalent:@""];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skTypesetTID]) {
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                                   customView: stypesetButton];
        menuFormRep = [[NSMenuItem alloc] init];
        submenu = [[NSMenu alloc] init];
        submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Typeset", @"Typeset") action: @selector(doTypeset:) keyEquivalent:@""];
        [submenu addItem: submenuItem];
        [menuFormRep setSubmenu: submenu];
        [menuFormRep setTitle: [toolbarItem label]];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        return toolbarItem;
    }


	if ([itemIdent isEqual: kProgramTID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:programButton];
        
		menuFormRep = [[NSMenuItem alloc] init];

		[menuFormRep setSubmenu: [programButton menu]];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];

		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skProgramTID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:sprogramButton];
		menuFormRep = [[NSMenuItem alloc] init];
        
		[menuFormRep setSubmenu: [sprogramButton menu]];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
        
		return toolbarItem;
	}


	if ([itemIdent isEqual: kTeXTID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"TeXAction" target:self action:@selector(doTexTemp:)];
	}

	if ([itemIdent isEqual: kLaTeXTID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"LaTeXAction" target:self action:@selector(doLatexTemp:)];
	}

	if ([itemIdent isEqual: kBibTeXTID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"BibTeXAction" target:self action:@selector(doBibtexTemp:)];
	}

	if ([itemIdent isEqual: kMakeIndexTID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"MakeIndexAction" target:self action:@selector(doIndexTemp:)];
	}

	if ([itemIdent isEqual: kMetaPostTID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"MetaPostAction" target:self action:@selector(doMetapostTemp:)];
	}


	if ([itemIdent isEqual: kSplitID]) {
        
        return TSSplitItemNamedForWindow([self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"rectangle.split.1x2" accessibility: @"Split Window" imageName:@"split1" newImageName:@"fakesplit" target:self action:@selector(splitWindow:)], toolbar);
    }
    
if ([itemIdent isEqual: kSplitKKTID]) {
    
    return TSSplitItemNamedForWindow([self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"rectangle.split.1x2" accessibility: @"Split Preview Window" imageName:@"split1" newImageName:@"fakesplit" target:self action:@selector(splitPreviewWindow:)], toolbar);
}
   
    /*
    if ([itemIdent isEqual: kSplitVerticalKKTID]) {
        
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"rectangle.grid.2x1" accessibility: @"Split Preview Window" imageName:@"splitvertical1" newImageName:@"fakeverticalsplit" target:self action:@selector(splitPreviewWindow:)];
    }
    */
  

	if ([itemIdent isEqual: kDrawerKKTID])
    {
        NSToolbarItem *item = [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: TSDrawerSideSymbolName(NSMinXEdge) accessibility: @"ToggleDrawer" imageName:@"DrawerToggleToolbarImage" newImageName:@"fakedrawer" target:self action:@selector(toggleTheDrawer:)];
        // The button shows the side the drawer is on, or would open on now (#102).
        __weak TSDocument *document = self;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        TSDrawerSideTrackToolbarItem(item, ^NSDrawer *_Nullable {
            id view = [document pdfKitView];
            return [view isKindOfClass: [MyPDFKitView class]] ? [(MyPDFKitView *)view drawer] : nil;
        });
#pragma clang diagnostic pop
        return item;
    }
    


	if ([itemIdent isEqual: kMetaFontID]) {
		return [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
											 imageName:@"MetaFontAction" target:self action:@selector(doMetaFontTemp:)];
	}

	if ([itemIdent isEqual: kTagsTID]) {
		// The title the document gives the pull-down, and the width it needs in this language.
		TSFitToolbarPullDown(tags, NSLocalizedString(@"Tags", @"Tags"));
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:tags];
		menuFormRep = [[NSMenuItem alloc] init];

		[menuFormRep setSubmenu: [tags menu]];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skTagsTID]) {
		TSFitToolbarPullDown(stags, NSLocalizedString(@"Tags", @"Tags"));
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:stags];
		menuFormRep = [[NSMenuItem alloc] init];
        
		[menuFormRep setSubmenu: [stags menu]];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
        
  		return toolbarItem;
	}
    
    //NDS added dropdown for going to a label
    if ([itemIdent isEqual: kLabelsTID]) {
        TSFitToolbarPullDown(labels, NSLocalizedString(@"Labels", @"Labels"));
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:labels];
         menuFormRep = [[NSMenuItem alloc] init] ;
        
        [menuFormRep setSubmenu: [labels menu]];
        [menuFormRep setTitle: [toolbarItem label]];
        
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        theLabels = toolbarItem;
        
        return toolbarItem;
    }
    //NDS added dropdown for going to a label
    if ([itemIdent isEqual: skLabelsTID]) {
        TSFitToolbarPullDown(slabels, NSLocalizedString(@"Labels", @"Labels"));
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:slabels];
         menuFormRep = [[NSMenuItem alloc] init] ;
        
        [menuFormRep setSubmenu: [slabels menu]];
        [menuFormRep setTitle: [toolbarItem label]];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        theSLabels = toolbarItem;
        return toolbarItem;
    }
    
	if ([itemIdent isEqual: kTemplatesID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:popupButton];
		menuFormRep = [[NSMenuItem alloc] init];

		[menuFormRep setSubmenu: [popupButton menu]];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];

		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skTemplatesID]) {
        toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:spopupButton];
        menuFormRep = [[NSMenuItem alloc] init];
        
        [menuFormRep setSubmenu: [spopupButton menu]];
        [menuFormRep setTitle: [toolbarItem label]];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        
        return toolbarItem;
    }

	if ([itemIdent isEqual: kAutoCompleteID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
												   customView:autoCompleteButton];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"AutoComplete", @"AutoComplete")
												  action: @selector(changeAutoComplete:) keyEquivalent:@""];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skAutoCompleteID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
												   customView:autoCompleteSplitButton];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"AutoComplete", @"AutoComplete")
                                                 action: @selector(changeAutoComplete:) keyEquivalent:@""];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}


	// added by Terada (from this line) ////////////////
	if ([itemIdent isEqual: kShowFullPathID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
												   customView:showFullPathButton];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"ShowFullPath", @"ShowFullPath")
												  action: @selector(changeShowFullPath:) keyEquivalent:@""];
		[submenuItem setState: [self showsFullPath] ? NSControlStateValueOn : NSControlStateValueOff];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
	///////////// added by Terada (until this line) ////////////////

	// The single window has a button of its own, since a view is in one toolbar at a time.
	// It has the labels of the source window's item.
	if ([itemIdent isEqual: skShowFullPathID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:kShowFullPathID
												   customView:[self showFullPathSplitButton]];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"ShowFullPath", @"ShowFullPath")
												  action: @selector(changeShowFullPath:) keyEquivalent:@""];
		[submenuItem setState: [self showsFullPath] ? NSControlStateValueOn : NSControlStateValueOff];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
	
	// The panels' own commands, sent along the responder chain to the application's delegate.
	if ([itemIdent isEqual: kLaTeXPanelTID]) {
		toolbarItem = [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"square.grid.3x3"
			accessibility: @"LaTeX Panel" imageName: NSImageNameIconViewTemplate newImageName: NSImageNameIconViewTemplate
			target: nil action: @selector(toggleLatexPanel:)];
		// The tool tip is the name, the same as in the Window menu.
		[toolbarItem setToolTip: [toolbarItem label]];
		return toolbarItem;
	}
	if ([itemIdent isEqual: kMatrixPanelTID]) {
		toolbarItem = [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"rectangle.split.3x3"
			accessibility: @"Matrix Panel" imageName: NSImageNameColumnViewTemplate newImageName: NSImageNameColumnViewTemplate
			target: nil action: @selector(toggleMatrixPanel:)];
		// The tool tip is the name, the same as in the Window menu.
		[toolbarItem setToolTip: [toolbarItem label]];
		return toolbarItem;
	}

	// The Finder's own symbol from macOS 26, a folder before.
	if ([itemIdent isEqual: kShowInFinderTID]) {
		NSImage *image = [NSImage imageWithSystemSymbolName: @"finder" accessibilityDescription: nil];
		if (image == nil)
			image = [NSImage imageWithSystemSymbolName: @"folder" accessibilityDescription: nil];
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent image:image
			target:self action:@selector(showInFinderFromToolbar:)];
		// The tool tip is the name, the same as in the File menu.
		[toolbarItem setToolTip: [toolbarItem label]];
		return toolbarItem;
	}

	// added by mitsu --(H) Macro menu; macroButton
	if ([itemIdent isEqual: kMacrosTID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:macroButton];
		menuFormRep = [[NSMenuItem alloc] init];

		[menuFormRep setSubmenu: [macroButton menu]];
		[[TSMacroMenuController sharedInstance] addItemsToPopupButton: macroButton];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];

		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skMacrosTID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:smacroButton];
		menuFormRep = [[NSMenuItem alloc] init];
        
		[menuFormRep setSubmenu: [smacroButton menu]];
		[[TSMacroMenuController sharedInstance] addItemsToPopupButton: smacroButton];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
        
		return toolbarItem;
	}

	// end addition


	// PDF toolbar
    
    /* TeXShop used to provide "Typeset Buttons" for the Source, Preview, and Single Window modes.
     At first all three tools used the same interface builder button. Eventually systems broke that
     design and three buttons were provided for the tools. In the 4.50 release, one of the buttons
     was incorrectly created in Interface Builder. In addition, the button broke in "Big Sur Tools"
     mode. Rather than fixing this problem, I decided to remove the button as a Preview Window tool.
     It was originally provided for users with an external editor, but they can use command-T or
     the Typesetting menu item instead.
     */
    
    /*
	if (([itemIdent isEqual: kTypesetEETID]) && ! ([SUD boolForKey: NewToolbarIconsKey])) {
		toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
													customView:typesetButtonEE];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Typeset", @"Typeset") action: @selector(doTypeset:) 				keyEquivalent:@""];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
    */
 


	if ([itemIdent isEqual: kProgramEETID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:programButtonEE];
        
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: [toolbarItem label]];

		submenu = [[NSMenu alloc] init];


		[menuFormRep setSubmenu: submenu];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}


	if ([itemIdent isEqual: kMacrosEETID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent customView:macroButtonEE];
  		menuFormRep = [[NSMenuItem alloc] init];

		[menuFormRep setSubmenu: [macroButtonEE menu]];
		[[TSMacroMenuController sharedInstance] addItemsToPopupButton: macroButtonEE];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];

		return toolbarItem;
	}


    if ([itemIdent isEqual: kHtmlPreviousPageButtonTID])
    {
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"chevron.left" accessibility: @"Previous Page" imageName:@"PreviousPageAction" newImageName:@"chevron.left" target:self action:@selector(doHtmlPreviousPage:)];
     }
    if ([itemIdent isEqual: kHtmlNextPageButtonTID])
    {
        return [self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent symbolName: @"chevron.right" accessibility: @"Next Page" imageName:@"NextPageAction" newImageName:@"chevron.right" target:self action:@selector(doHtmlNextPage:)];
     }

	if ([itemIdent isEqual: kBackForthKKTID] || [itemIdent isEqual: skBackForthKKTID])
		return [self makeBackForthItemWithItemIdentifier: itemIdent key:itemIdent];


    toolbarItem = [self makePreviewPageItemWithItemIdentifier:itemIdent];
    if (toolbarItem)
        return toolbarItem;

	if ([itemIdent isEqual: kGotoPageTID]) {
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:gotopageOutlet];
		menuFormRep = [[NSMenuItem alloc] init];
		/*
		 submenu = [[[NSMenu alloc] init] autorelease];
		 submenuItem = [[[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Page Number Panel", @"Page Number Panel") action: 				@selector(doTextPage:) 	keyEquivalent:@""] autorelease];
		 [submenu addItem: submenuItem];
		 [menuFormRep setSubmenu: submenu];*/
		[menuFormRep setTitle: NSLocalizedString(@"Page Number", @"Page Number")];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextPage:)];
		[menuFormRep setTarget: pdfWindow];
		return toolbarItem;
	}

	if ([itemIdent isEqual: kGotoPageKKTID]) {
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:gotopageOutletKK];
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: NSLocalizedString(@"Page Number", @"Page Number")];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextPage:)];
		[menuFormRep setTarget:self.pdfKitWindow];
		return toolbarItem;
	}

     if ([itemIdent isEqual: kSearchKKTID]) {
        
        if (atLeastMonterey)
            
        {
              if (@available(macOS 11.0, *)) {
                
              //  toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
                
            
                   toolbarItem =
                    [self  makeToolbarSearchItemWithItemIdentifier:itemIdent key:itemIdent];
                  
                  mySearchToolbarItem = (NSSearchToolbarItem *)toolbarItem;
                  // The copy in the customization sheet is not the document's field.
                  if (willBeInserted)
                      mySearchField = mySearchToolbarItem.searchField;
                  
                  [toolbarItem setTarget: self];
                  [toolbarItem setAction: @selector(doPDFSearch:)];
            
                }
            else
                toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
            }
        else
             
            toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
        
        return toolbarItem;
    }
    
    if ([itemIdent isEqual: skSearchTID]) {
        if (atLeastMonterey)
            
        {
            
             if (@available(macOS 11.0, *)) {
                
                toolbarItem =  [self  makeToolbarSearchItemWithItemIdentifier:itemIdent key:itemIdent];
                
                mySearchToolbarItem = (NSSearchToolbarItem *)toolbarItem;
                if (willBeInserted)
                    myFullSearchField = mySearchToolbarItem.searchField;
                
              [toolbarItem setTarget: self];
              [toolbarItem setAction: @selector(doPDFSearchFullWindow:)];
                    
                }
            else
            
        
                toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: myFullSearchField];
            }
        else
             
            toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: myFullSearchField];
        
        return toolbarItem;
    }
        
    
    if ([itemIdent isEqual: skGotoPageKKTID]) {
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:sgotopageOutletKK];
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: NSLocalizedString(@"Page Number", @"Page Number")];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextPage:)];
		[menuFormRep setTarget: fullSplitWindow];
		return toolbarItem;
	}
    
    if ([itemIdent isEqual: skMagnificationKKTID]) {
		[self prepareScaleToolbarView:smagnificationOutletKK];
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:smagnificationOutletKK];
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextMagnify:)];
		[menuFormRep setTarget: fullSplitWindow];
		return toolbarItem;
	}




	if ([itemIdent isEqual: kMagnificationTID]) {
		[self prepareScaleToolbarView:magnificationOutlet];
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:magnificationOutlet];
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextMagnify:)];
		[menuFormRep setTarget: pdfWindow];
		return toolbarItem;
	}


	if ([itemIdent isEqual: kMagnificationKKTID]) {
		[self prepareScaleToolbarView:magnificationOutletKK];
		toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
													customView:magnificationOutletKK];
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		[menuFormRep setAction: @selector(doTextMagnify:)];
		[menuFormRep setTarget: self.pdfKitWindow];
		return toolbarItem;
	}

#ifdef MITSU_PDF
	// mitsu 1.29 (O)
	if ([itemIdent isEqual: kMouseModeTID]) {
       
		toolbarItem = [self makeImageMouseModeItemWithItemIdentifier:itemIdent];
      
         
		menuFormRep = [[NSMenuItem alloc] init];
		[menuFormRep setSubmenu: mouseModeMenu];


		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];

		return toolbarItem;
	}


	// mitsu 1.29 (O)
	if ([itemIdent isEqual: kMouseModeKKTID]) {
           
            NSToolbarItem *myToolbarItem;
            
            myToolbarItem = [self makeMouseModeItemWithItemIdentifier: kMouseModeKKTID key:kMouseModeKKTID
                                                           customView: mouseModeMatrixKK];
            
            
            menuFormRep = [[NSMenuItem alloc] init];
            [menuFormRep setSubmenu: mouseModeMenuKit];


            [menuFormRep setTitle: [myToolbarItem label]];
            [myToolbarItem setMenuFormRepresentation: menuFormRep];

            return myToolbarItem;
        }
        
    
    if ([itemIdent isEqual: skMouseModeTID])
   
    {
           
            NSToolbarItem *myToolbarItem;
            
            myToolbarItem = [self makeMouseModeItemWithItemIdentifier: skMouseModeTID key:skMouseModeTID
                                                           customView: mouseModeMatrixFull];
            
            
            menuFormRep = [[NSMenuItem alloc] init];
            [menuFormRep setSubmenu: mouseModeMenuKit];


            [menuFormRep setTitle: [myToolbarItem label]];
            [myToolbarItem setMenuFormRepresentation: menuFormRep];

            return myToolbarItem;
        }
    

	// end mitsu 1.29
#endif

	if ([itemIdent isEqual: kSyncMarksTID]) {
		toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
												   customView:self.syncBox];
		menuFormRep = [[NSMenuItem alloc] init];
		submenu = [[NSMenu alloc] init];
		submenuItem = [[NSMenuItem alloc] initWithTitle: NSLocalizedString(@"Sync Marks", @"Sync Marks")
							   //                 action: @selector(changeShowSync:) keyEquivalent:@""] autorelease];
												  action: @selector(flipShowSync:) keyEquivalent:@""];
		[submenu addItem: submenuItem];
		[menuFormRep setSubmenu: submenu];
		[menuFormRep setTitle: [toolbarItem label]];
		[toolbarItem setMenuFormRepresentation: menuFormRep];
		return toolbarItem;
	}
	
    
    
    
     if ([itemIdent isEqual: kHtmlPreviousPageButtonTID]) {
         
         if (atLeastMonterey)
         {
             if (@available(macOS 11.0, *)) {
                 NSString *theName = @"chevron.left";
                 NSImage *previousImage = [NSImage imageWithSystemSymbolName: theName
                                                 accessibilityDescription: @"Previous Page"];
                 [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                                     customView:previousImage];
                 }
             else
                  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                              customView:previousButton];
         }
     else

          [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                              customView:previousButton];

         /*
         menuFormRep = [[NSMenuItem alloc] init];
         [menuFormRep setTitle: [toolbarItem label]];
         [menuFormRep setAction: @selector(previousPage:)];
         [toolbarItem setMenuFormRepresentation: menuFormRep];
          */
        return toolbarItem;
    }
    
    if ([itemIdent isEqual: kHtmlNextPageButtonTID]) {
        
        if (atLeastMonterey)
        {
            if (@available(macOS 11.0, *)) {
                NSString *theName = @"chevron.right";
                NSImage *previousImage = [NSImage imageWithSystemSymbolName: theName
                                                accessibilityDescription: @"Next Page"];
                [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                                    customView:previousImage];
                }
            else
                [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                         customView:nextButton];
        }
    else

         [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
                                             customView:nextButton];
        /*
        menuFormRep = [[NSMenuItem alloc] init];
        [menuFormRep setTitle: [toolbarItem label]];
        [menuFormRep setAction: @selector(nextPage:)];
        [toolbarItem setMenuFormRepresentation: menuFormRep];
        */
        return toolbarItem;
    }
    
    if ([itemIdent isEqual: kHtmlURLFieldTID]) {
        
        // TEMPORARY //
        
        toolbarItem =  [self makeToolbarItemFixedWithItemIdentifier:itemIdent key:itemIdent
                                                    customView:myURLField];
       // toolbarItem = [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent];
       // [toolbarItem setView: myURLField];
        // [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent
        //                                    customView:myURLField];
        return toolbarItem;
    }

// Note: the code below is temporary, because the html Search Field is not yet active.
// The commented out line "mySearchField = mySearchToolbarItem.searchField" is left as a hint about what should be done
// But the line itself is very dangerous, because "mySearchField" is a variable describing the Preview Search Field
// When the line is not commented out, the consequence is that command-F no longer activates the Preview Search Field
    
    if ([itemIdent isEqual: kHtmlSearchTID]) {
        
        if (atLeastMonterey)
            
        {
              if (@available(macOS 11.0, *)) {
                
              //  toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
                
            
                   toolbarItem =
                    [self  makeToolbarSearchItemWithItemIdentifier:itemIdent key:itemIdent];
                  
                  mySearchToolbarItem = (NSSearchToolbarItem *)toolbarItem;
                  //mySearchField = mySearchToolbarItem.searchField;
                  
                  [toolbarItem setTarget: self];
                  [toolbarItem setAction: @selector(doHtmlSearch:)];
            
                }
            else
                toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
            }
        else
             
            toolbarItem =  [self makeToolbarItemWithItemIdentifier:itemIdent key:itemIdent        customView: mySearchField];
        
        return toolbarItem;
    }
    
    
    


	// itemIdent refered to a toolbar item that is not provide or supported by us or cocoa
	// Returning nil will inform the toolbar self kind of item is not supported
	return nil;
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSArray *) toolbarDefaultItemIdentifiers: (NSToolbar *) toolbar {
    NSArray *identifiers = [self defaultItemIdentifiersOfToolbar: toolbar];
    if (! [[toolbar identifier] isEqual: kFullWindowToolbarIdentifier] || ! TSFullSplitToolbarFollowsSides())
        return identifiers;
    NSMutableArray *withSides = [identifiers mutableCopy];
    [withSides insertObject: skSidesTID atIndex: TSFullSplitSidesIndex(identifiers, [SUD boolForKey: SwitchSidesKey])];
    return withSides;
}

// The documents whose single windows show a toolbar with the identifier of this one, the document itself first.
static NSArray<TSDocument *> *TSFullSplitDocumentsSharing(TSDocument *document, NSToolbar *toolbar)
{
    NSMutableArray<TSDocument *> *documents = [NSMutableArray arrayWithObject: document];
    for (NSWindow *window in [NSApp windows]) {
        id delegate = window.toolbar.delegate;
        if ([window.toolbar.identifier isEqual: toolbar.identifier] && [delegate isKindOfClass: [TSDocument class]]
                && [(TSDocument *)delegate fullSplitWindow] == window && ! [documents containsObject: delegate])
            [documents addObject: delegate];
    }
    return documents;
}

// The search field shown in a toolbar, if it has the search item.
static NSSearchField *TSInstalledSearchField(NSToolbar *toolbar)
{
    for (NSToolbarItem *item in toolbar.items) {
        if (! [item.itemIdentifier isEqual: skSearchTID])
            continue;
        id view = [item isKindOfClass: [NSSearchToolbarItem class]] ? ((NSSearchToolbarItem *)item).searchField : item.view;
        return [view isKindOfClass: [NSSearchField class]] ? view : nil;
    }
    return nil;
}

// The single windows closed while their toolbars were being customized, for instance by a script.
static NSHashTable<NSWindow *> *TSFullSplitWindowsClosing(void)
{
    static NSHashTable<NSWindow *> *windows;
    if (windows == nil)
        windows = [NSHashTable weakObjectsHashTable];
    return windows;
}

// When the customization sheet of the single window's toolbar closes, the items go back to their sides;
// also when the window closes with the sheet still open, in the other single windows.
static void TSInstallFullSplitCustomizationEnd(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName: NSWindowDidEndSheetNotification object: nil queue: nil
            usingBlock: ^(NSNotification *notification) {
                NSWindow *window = notification.object;
                id delegate = window.toolbar.delegate;
                // Other sheets of the window, such as the alert that asks whether to save, are left alone.
                if (! [delegate isKindOfClass: [TSDocument class]] || [(TSDocument *)delegate fullSplitWindow] != window
                        || ! window.toolbar.customizationPaletteIsRunning)
                    return;
                // The sheet has ended; the toolbar leaves its customization mode right after.
                dispatch_async(dispatch_get_main_queue(), ^{
                    [(TSDocument *)delegate keepSidesInFullSplitToolbar];
                });
            }];
        [[NSNotificationCenter defaultCenter] addObserverForName: NSWindowWillCloseNotification object: nil queue: nil
            usingBlock: ^(NSNotification *notification) {
                NSWindow *window = notification.object;
                id delegate = window.toolbar.delegate;
                if (! [delegate isKindOfClass: [TSDocument class]] || [(TSDocument *)delegate fullSplitWindow] != window
                        || ! window.toolbar.customizationPaletteIsRunning)
                    return;
                [TSFullSplitWindowsClosing() addObject: window];
                NSString *identifier = window.toolbar.identifier;
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (NSWindow *other in [NSApp windows]) {
                        id document = other.toolbar.delegate;
                        if (! [TSFullSplitWindowsClosing() containsObject: other] && [other.toolbar.identifier isEqual: identifier] && [document isKindOfClass: [TSDocument class]]
                                && [(TSDocument *)document fullSplitWindow] == other) {
                            [(TSDocument *)document keepSidesInFullSplitToolbar];
                            break;
                        }
                    }
                });
            }];
    });
}

// The toolbar of the single window keeps the item that follows the divider, and each item on its own
// side of it: a toolbar saved before the item, or with the item taken out in the customization sheet,
// gets it at its place, and an item put on the other side, or a divider moved to an end, is put back
// when the window is put together and when the customization sheet closes. When the source and the
// Preview have changed sides (Switch Sides), the two groups change places, each in its own order, so
// that the source's items stay above the source.
- (void) keepSidesInFullSplitToolbar
{
    TSInstallFullSplitCustomizationEnd();
    NSToolbar *toolbar = [[self fullSplitWindow] toolbar];
    if (! TSFullSplitToolbarFollowsSides() || toolbar == nil)
        return;
    // AppKit keeps the toolbars of all single windows alike: nothing moves while any of them is being customized.
    NSArray<TSDocument *> *sharing = TSFullSplitDocumentsSharing(self, toolbar);
    for (TSDocument *document in sharing)
        if (! [TSFullSplitWindowsClosing() containsObject: [document fullSplitWindow]] && [[document fullSplitWindow] toolbar].customizationPaletteIsRunning)
            return;
    BOOL previewOnLeft = [SUD boolForKey: SwitchSidesKey];
    NSArray<NSString *> *identifiers = [[toolbar items] valueForKey: @"itemIdentifier"];
    NSArray<NSString *> *arranged = TSFullSplitArrangedItems(identifiers, previewOnLeft);
    if ([arranged isEqualToArray: identifiers])
        return;
    NSUInteger divider = [arranged indexOfObject: skSidesTID];
    NSMutableArray<NSString *> *withoutSides = [arranged mutableCopy];
    [withoutSides removeObjectAtIndex: divider];
    if (! [identifiers containsObject: skSidesTID] && [withoutSides isEqualToArray: identifiers]) {
        [toolbar insertItemWithItemIdentifier: skSidesTID atIndex: divider];
        for (TSDocument *document in sharing)
            TSAlignToolbarSeparatorsSoon([document fullSplitWindow]);
        return;
    }
    // The search item of every single window gets a new field; the other items keep their views.
    NSMutableArray<NSString *> *searches = [NSMutableArray array];
    for (TSDocument *document in sharing)
        [searches addObject: [TSInstalledSearchField([[document fullSplitWindow] toolbar]) stringValue] ?: @""];
    while (toolbar.items.count > 0)
        [toolbar removeItemAtIndex: toolbar.items.count - 1];
    for (NSString *identifier in arranged)
        [toolbar insertItemWithItemIdentifier: identifier atIndex: toolbar.items.count];
    [sharing enumerateObjectsUsingBlock: ^(TSDocument *document, NSUInteger index, BOOL *stop) {
        if (searches[index].length > 0)
            [TSInstalledSearchField([[document fullSplitWindow] toolbar]) setStringValue: searches[index]];
        [document updatePreviewLayoutControls];
        TSAlignToolbarSeparatorsSoon([document fullSplitWindow]);
    }];
}

// Where the Theme item goes in a toolbar saved without it: after the Split item of the source, otherwise after the
// source's last item; in the single window without items of the source, on the side of the source.
static NSUInteger TSWindowThemeToolbarIndex(NSArray<NSString *> *identifiers, BOOL fullWindow, BOOL previewOnLeft)
{
    NSUInteger split = [identifiers indexOfObject: kSplitID];
    if (split != NSNotFound)
        return split + 1;
    if (! fullWindow)
        return identifiers.count;
    NSSet *source = TSFullSplitSourceItems();
    NSUInteger index = NSNotFound;
    for (NSUInteger i = 0; i < identifiers.count; i++)
        if ([source containsObject: identifiers[i]])
            index = i + 1;
    if (index != NSNotFound)
        return index;
    return previewOnLeft ? identifiers.count : 0;
}

// A source toolbar saved before the Theme item was in its default set gets the item once; one the user takes it out of
// afterwards keeps without it.
- (void) installWindowThemeToolbarItemOnce: (NSToolbar *)toolbar
{
    if (toolbar == nil)
        return;
    NSString *key = [@"TSWindowThemeToolbarInstalled-" stringByAppendingString: toolbar.identifier];
    if ([SUD boolForKey: key])
        return;
    NSArray<NSString *> *identifiers = [toolbar.items valueForKey: @"itemIdentifier"];
    if (! [identifiers containsObject: TSWindowThemeToolbarID]) {
        NSUInteger index = TSWindowThemeToolbarIndex(identifiers, [toolbar.identifier isEqual: kFullWindowToolbarIdentifier], [SUD boolForKey: SwitchSidesKey]);
        [toolbar insertItemWithItemIdentifier: TSWindowThemeToolbarID atIndex: MIN(index, identifiers.count)];
    }
    [SUD setBool: YES forKey: key];
}

// The items of the single window's toolbar other than those of the source belong to the Preview,
// as the search field and the page number: a view in one of them is on the side of the Preview.
- (BOOL) fullSplitToolbarItemOfPreviewHoldsView: (NSView *)view
{
    NSToolbar *toolbar = [[self fullSplitWindow] toolbar];
    if (toolbar == nil || view == nil)
        return NO;
    NSSet *source = TSFullSplitSourceItems();
    for (NSToolbarItem *item in toolbar.items) {
        NSView *itemView = item.view;
        if ([item isKindOfClass: [NSSearchToolbarItem class]])
            itemView = [(NSSearchToolbarItem *)item searchField];
        if (itemView != nil && [view isDescendantOf: itemView])
            return ! [source containsObject: item.itemIdentifier];
    }
    return NO;
}

- (NSArray *) defaultItemIdentifiersOfToolbar: (NSToolbar *) toolbar {
	// Required delegate method   Returns the ordered list of items to be shown in the toolbar by default
	// If during the toolbar's initialization, no overriding values are found in the user defaults, or if the
	// user chooses to revert to the default items self set will be used

    BOOL swapWindows = [SUD boolForKey:SwitchSidesKey];
    
	NSString*	toolbarID = [toolbar identifier];

	if ([toolbarID isEqual:kSourceToolbarIdentifier]) {
        
        if ([self sharingExists]) {
            
        return  [NSArray arrayWithObjects:
                           kTypesetTID,
                           kProgramTID,
                           NSToolbarPrintItemIdentifier,
                            kMacrosTID,
                           kTagsTID,
                           kLabelsTID,
                           kTemplatesID,
                           NSToolbarFlexibleSpaceItemIdentifier,
                           kSharingTID,
                           kSplitID,
                           TSWindowThemeToolbarID,
                           nil];
        }
        else {

            

		return [NSArray arrayWithObjects:
					kTypesetTID,
					kProgramTID,
					NSToolbarPrintItemIdentifier,
						kMacrosTID,
					kTagsTID,
                    kLabelsTID,
					kTemplatesID,
					NSToolbarFlexibleSpaceItemIdentifier,
					kSplitID,
					TSWindowThemeToolbarID,
					nil];
        }
    }

	// The window of an image file (JPEG, TIFF and PNG) shows one picture: its default set has the
	// items that act on a picture, with the Appearance of the Preview window.
	if ([toolbarID isEqual:kPDFToolbarIdentifier])
		return TSImageToolbarDefaultItems();

	if ([toolbarID isEqual:kPDFKitToolbarIdentifier]) {
        
        if ([self sharingExists]) {

		return [NSArray arrayWithObjects:
					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					kBackForthKKTID,
					kDrawerKKTID,
					NSToolbarPrintItemIdentifier,
					kMagnificationKKTID,
					kGotoPageKKTID,
					kMouseModeKKTID, // mitsu 1.29 (O)
// added by Terada (from this line)
					TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
					kSharingKKTID,
					kSplitKKTID,
                    // kSplitVerticalKKTID,
                    NSToolbarFlexibleSpaceItemIdentifier,
                    kSearchKKTID,
                
				nil];
	}
        
        else {
     
        
		return [NSArray arrayWithObjects:
                kPreviousPageButtonKKTID,
                kNextPageButtonKKTID,
                kBackForthKKTID,
                kDrawerKKTID,
                NSToolbarPrintItemIdentifier,
                kMagnificationKKTID,
                kGotoPageKKTID,
                kMouseModeKKTID, // mitsu 1.29 (O)
// added by Terada (from this line)
                TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                 kSplitKKTID,                // NSToolbarSpaceItemIdentifier,
                NSToolbarFlexibleSpaceItemIdentifier,
                kSearchKKTID,
				nil];
	}
}
  

    if (([toolbarID isEqual:kFullWindowToolbarIdentifier]) && (! swapWindows)) {
        
        
        if ([self sharingExists]) {
            
            return  [NSArray arrayWithObjects:
                     skTypesetTID,
                     skProgramTID,
                     skMacrosTID,
                     skTagsTID,
                     skLabelsTID, //NDS Added
                     skTemplatesID,
                     skSharingTID,
                     kSplitID,
                     TSWindowThemeToolbarID,
                     NSToolbarSpaceItemIdentifier,
                     NSToolbarSpaceItemIdentifier,
                     kPreviousPageButtonKKTID,
                     kNextPageButtonKKTID,
                     kDrawerKKTID,
                     NSToolbarPrintItemIdentifier,
                     skGotoPageKKTID,
                     skMouseModeTID,
// added by Terada (from this line)
                     TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                     kSplitKKTID,
                     NSToolbarFlexibleSpaceItemIdentifier,
                     skSearchTID,
                      nil];
        }
        else {
            
            return [NSArray arrayWithObjects:
					skTypesetTID,
					skProgramTID,
                    skMacrosTID,
					skTagsTID,
                    skLabelsTID, //NDS Added
					skTemplatesID,
					kSplitID,
					TSWindowThemeToolbarID,
                    NSToolbarSpaceItemIdentifier,
                    NSToolbarSpaceItemIdentifier,
					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					kDrawerKKTID,
                    NSToolbarPrintItemIdentifier,
                    skGotoPageKKTID,
                    skMouseModeTID,
// added by Terada (from this line)
                    TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
             		kSplitKKTID,
                    NSToolbarFlexibleSpaceItemIdentifier,
                    skSearchTID,
                    nil];
        }
    }

 
    if (([toolbarID isEqual:kFullWindowToolbarIdentifier]) && (swapWindows)) {
        
        
        if ([self sharingExists]) {
            
            return  [NSArray arrayWithObjects:
                     kPreviousPageButtonKKTID,
                     kNextPageButtonKKTID,
                     kDrawerKKTID,
                     NSToolbarPrintItemIdentifier,
                     skGotoPageKKTID,
                     skMouseModeTID,
// added by Terada (from this line)
                     TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                     kSplitKKTID,
                     NSToolbarFlexibleSpaceItemIdentifier,
                     skSearchTID,
                     NSToolbarSpaceItemIdentifier,
                     NSToolbarSpaceItemIdentifier,
                     skTypesetTID,
                     skProgramTID,
                     skMacrosTID,
                     skTagsTID,
                     skLabelsTID, //NDS Added
                     skTemplatesID,
                     kSplitID,
                     TSWindowThemeToolbarID,
                     skSharingTID,
                     nil];
        }
        else {
            
            return [NSArray arrayWithObjects:
                    kPreviousPageButtonKKTID,
                    kNextPageButtonKKTID,
                    kDrawerKKTID,
                    NSToolbarPrintItemIdentifier,
                    skGotoPageKKTID,
                    skMouseModeTID,
// added by Terada (from this line)
                    TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                    kSplitKKTID,
                    NSToolbarFlexibleSpaceItemIdentifier,
                    skSearchTID,
                    NSToolbarSpaceItemIdentifier,
                    NSToolbarSpaceItemIdentifier,
                    skTypesetTID,
                    skProgramTID,
                    skMacrosTID,
                    skTagsTID,
                    skLabelsTID, //NDS Added
                    skTemplatesID,
                    kSplitID,
                    TSWindowThemeToolbarID,
                    nil];
        }
    }

    if ([toolbarID isEqual:kHtmlWindowToolbarIdentifier]) {
   
        /*
        return  [NSArray arrayWithObjects:
                            khtmlPreviousPageButtonTID,
                            khtmlNextPageButtonTID,
                            khtmlURLFieldTID,
                            NSToolbarFlexibleSpaceItemIdentifier,
                            khtmlSearchTID,
                            nil];
         */
        return  [NSArray arrayWithObjects:
                            NSToolbarSpaceItemIdentifier,
                            kHtmlPreviousPageButtonTID,
                            NSToolbarSpaceItemIdentifier,
                            kHtmlNextPageButtonTID,
                            NSToolbarSpaceItemIdentifier,
                            NSToolbarSpaceItemIdentifier,
                            kHtmlURLFieldTID,
                            NSToolbarSpaceItemIdentifier,
                            NSToolbarFlexibleSpaceItemIdentifier,
                            kHtmlSearchTID,
                             nil];
        }


	return [NSArray array];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (NSArray *) toolbarAllowedItemIdentifiers: (NSToolbar *) toolbar {
	// Required delegate method   Returns the list of all allowed items by identifier   By default, the toolbar
	// does not assume any items are allowed, even the separator   So, every allowed item must be explicitly listed
	// The set of allowed items is used to construct the customization palette

	NSString*	toolbarID = [toolbar identifier];

	if ([toolbarID isEqual:kSourceToolbarIdentifier]) {
        
        if ([self sharingExists]) {

		return [NSArray arrayWithObjects:
					kTypesetTID,
					kProgramTID,
					kTeXTID,
					kLaTeXTID,
					kBibTeXTID,
					kMakeIndexTID,
					kMetaPostTID,
					kMetaFontID,
					kTagsTID,
                    kLabelsTID, // NDS added
					kTemplatesID,
					kAutoCompleteID,
					kShowFullPathID, // added by Terada
                     kSharingTID,
					kSplitID,
					TSWindowThemeToolbarID,
					kMacrosTID,
					kLaTeXPanelTID,
					kMatrixPanelTID,
					kShowInFinderTID,
					NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
				nil];
	}
        
        else {
            
            return [NSArray arrayWithObjects:
                    kTypesetTID,
					kProgramTID,
					kTeXTID,
					kLaTeXTID,
					kBibTeXTID,
					kMakeIndexTID,
					kMetaPostTID,
					kMetaFontID,
					kTagsTID,
                    kLabelsTID, // NDS added
					kTemplatesID,
					kAutoCompleteID,
					kShowFullPathID, // added by Terada
					kSplitID,
					TSWindowThemeToolbarID,
					kMacrosTID,
					kLaTeXPanelTID,
					kMatrixPanelTID,
					kShowInFinderTID,
					NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
                    nil];
        }

        }

	if ([toolbarID isEqual:kPDFToolbarIdentifier])
		return TSImageToolbarAllowedItems();

	if ([toolbarID isEqual:kPDFKitToolbarIdentifier]) {
        
        if ([self sharingExists]) {

		return [NSArray arrayWithObjects:
					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					kBackForthKKTID,
					kDrawerKKTID,
					kTypesetEETID,
					kProgramEETID,
					kMacrosEETID,
					kTeXTID,
					kLaTeXTID,
					kBibTeXTID,
					kMakeIndexTID,
					kMetaPostTID,
					kMetaFontID,
					kGotoPageKKTID,
					kMagnificationKKTID,
					kContentZoomKKTID,
					kMouseModeKKTID,
// added by Terada (from this line)
					TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                    TSPreviewPageBoxToolbarID,
                    TSSpreadCombineToolbarID,
					kSyncMarksTID,
                    kSearchKKTID,
                    kSharingKKTID,
					kSplitKKTID,
                    kToolsKKTID,
                    kShowInFinderTID,
					NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
				nil];

	}
        
        else {
       
            return [NSArray arrayWithObjects:
 					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					kBackForthKKTID,
					kDrawerKKTID,
					kTypesetEETID,
					kProgramEETID,
					kMacrosEETID,
					kTeXTID,
					kLaTeXTID,
					kBibTeXTID,
					kMakeIndexTID,
					kMetaPostTID,
					kMetaFontID,
					kGotoPageKKTID,
					kMagnificationKKTID,
					kContentZoomKKTID,
					kMouseModeKKTID,
// added by Terada (from this line)
					TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                    TSPreviewPageBoxToolbarID,
                    TSSpreadCombineToolbarID,
					kSyncMarksTID,
                    kSplitKKTID,
                    kToolsKKTID,
                    kShowInFinderTID,
                    NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
                    nil];
            
        }
            
        }
 
    
  
    if ([toolbarID isEqual:kFullWindowToolbarIdentifier]) {
        
        if ([self sharingExists]) {
            
            return [NSArray arrayWithObjects:
 					skTypesetTID,
					skProgramTID,
                    skMacrosTID,
                    kLaTeXPanelTID,
                    kMatrixPanelTID,
                    kShowInFinderTID,
					skTagsTID,
                    skLabelsTID, //NDS Added
					skTemplatesID,
					skSharingTID,
					kSplitID,
					TSWindowThemeToolbarID,
					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					skBackForthKKTID,
					kDrawerKKTID,
	                skGotoPageKKTID,
                    skMagnificationKKTID,
                    kContentZoomKKTID,
					skMouseModeTID,
// added by Terada (from this line)
					TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                    TSPreviewPageBoxToolbarID,
                    TSSpreadCombineToolbarID,
                    skSearchTID,
					kSplitKKTID,
                    skAutoCompleteID,
                    skShowFullPathID,
					NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
                    nil];
        }
        
        else {
            
            return [NSArray arrayWithObjects:
 					skTypesetTID,
					skProgramTID,
                    skMacrosTID,
                    kLaTeXPanelTID,
                    kMatrixPanelTID,
                    kShowInFinderTID,
					skTagsTID,
                    skLabelsTID, //NDS Added
					skTemplatesID,
					kSplitID,
					TSWindowThemeToolbarID,
					kPreviousPageButtonKKTID,
					kNextPageButtonKKTID,
					skBackForthKKTID,
					kDrawerKKTID,
	                skGotoPageKKTID,
                    skMagnificationKKTID,
                    kContentZoomKKTID,
					skMouseModeTID,
// added by Terada (from this line)
					TSPreviewAppearanceToolbarID,
// added by Terada (until this line)
                    TSPreviewLayoutToolbarID,
                    TSPreviewArrangementToolbarID,
                    TSPreviewPageBoxToolbarID,
                    TSSpreadCombineToolbarID,
                    skSearchTID,
					kSplitKKTID,
 					skAutoCompleteID,
                    skShowFullPathID,
					NSToolbarPrintItemIdentifier,
					NSToolbarCustomizeToolbarItemIdentifier,
					NSToolbarFlexibleSpaceItemIdentifier,
					NSToolbarSpaceItemIdentifier,
					NSToolbarSeparatorItemIdentifier,
                    nil];
        }
        
    }

    if ([toolbarID isEqual:kHtmlWindowToolbarIdentifier]) {

        /*
        return [NSArray arrayWithObjects:
                   
                    kHtmlPreviousPageButtonTID,
                    kHtmlNextPageButtonTID,
                    kHtmlURLFieldTID,
                    kHtmlSearchTID,
                    NSToolbarCustomizeToolbarItemIdentifier,
                    NSToolbarFlexibleSpaceItemIdentifier,
                    NSToolbarSpaceItemIdentifier,
                    NSToolbarSeparatorItemIdentifier,
                nil];
         */
        return [NSArray arrayWithObjects:
                    kHtmlPreviousPageButtonTID,
                    kHtmlNextPageButtonTID,
                    kHtmlURLFieldTID,
                    kHtmlSearchTID,
                    NSToolbarCustomizeToolbarItemIdentifier,
                    NSToolbarFlexibleSpaceItemIdentifier,
                    NSToolbarSpaceItemIdentifier,
                    NSToolbarSeparatorItemIdentifier,
                nil];
    }

	return [NSArray array];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void) toolbarWillAddItem: (NSNotification *) notif {
	// Optional delegate method   Before an new item is added to the toolbar, self notification is posted
	// self is the best place to notice a new item is going into the toolbar   For instance, if you need to
	// cache a reference to the toolbar item or need to set up some initial state, self is the best place
	// to do it    The notification object is the toolbar to which the item is being added   The item being
	// added is found by referencing the @"item" key in the userInfo
	NSToolbarItem *addedItem = [[notif userInfo] objectForKey: @"item"];

    // A split button added to a split window shows how the window is split once it is in the toolbar.
    if ([[addedItem itemIdentifier] isEqual: kSplitID] || [[addedItem itemIdentifier] isEqual: kSplitKKTID])
        dispatch_async(dispatch_get_main_queue(), ^{ TSSplitToggleItemsFollowSplit(); });
    // Page Box shows the box and the outlines of the document in its tool tip once it is in the toolbar.
    if ([[addedItem itemIdentifier] isEqual: TSPreviewPageBoxToolbarID]) {
        __weak TSDocument *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf updatePreviewPageBoxControls]; });
    }

    if ([[addedItem itemIdentifier] isEqual: NSToolbarPrintItemIdentifier]) {

		NSString*	toolbarID = [[addedItem toolbar] identifier];

		if ([toolbarID isEqual:kSourceToolbarIdentifier]) {

			[addedItem setToolTip: NSLocalizedStringFromTable(@"tiToolTipPrintSource",
									@"ToolbarItems",  @"Print the source")];
			[addedItem setTarget: self];
			[addedItem setAction: @selector(printSource:)];

		} else if ([toolbarID isEqual:kPDFToolbarIdentifier]) {

			[addedItem setToolTip: NSLocalizedStringFromTable(@"tiToolTipPrint",
									@"ToolbarItems",  @"Print the document")];
			[addedItem setTarget: self];
		}

		 else if ([toolbarID isEqual:kPDFKitToolbarIdentifier]) {

			[addedItem setToolTip: NSLocalizedStringFromTable(@"tiToolTipPrint",
									@"ToolbarItems",  @"Print the document")];
			[addedItem setTarget: self];
		}
        
         else if ([toolbarID isEqual:kFullWindowToolbarIdentifier]) {
             
             [addedItem setToolTip: NSLocalizedStringFromTable(@"tiToolTipPrint",
                                                               @"ToolbarItems",  @"Print the document")];
             [addedItem setTarget: self];
         }

	}
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------

- (void) toolbarDidRemoveItem: (NSNotification *) notif {
	// Optional delegate method   After an item is removed from a toolbar the notification is sent   self allows
	// the chance to tear down information related to the item that may have been cached   The notification object
	// is the toolbar to which the item is being added   The item being added is found by referencing the @"item"
	// key in the userInfo
//    NSToolbarItem *removedItem = [[notif userInfo] objectForKey: @"item"];
}

// -----------------------------------------------------------------------------
//
// -----------------------------------------------------------------------------
// this is based on validateMenuItem

- (void) showInFinderFromToolbar: (NSToolbarItem *)sender
{
	[self showFilesInFinder: TSFinderFilesForToolbar([[sender toolbar] identifier])];
}

- (BOOL) validateToolbarItem: (NSToolbarItem *) toolbarItem {
    // Actionless NSMenuToolbarItems are updated explicitly on document, layout
    // and active-pane changes; NSToolbar does not validate them here.
	// Optional method   self message is sent to us since we are the target of some toolbar item actions
	// (for example:  of the save items action)
    
	BOOL 		enable 		= NO;
	NSString	*toolbarID	= [[toolbarItem toolbar] identifier];
	NSString	*itemID		= [toolbarItem itemIdentifier];
	
	// FIXME: The following line of code is broken in two ways. First off, it shouldn't
	// invoke validateMenuItem on 'super' but rather it should use 'self'.
	// Secondly, even if one fixes that, this doesn't help (even if you fix the
	// resulting crash), because other methods are use -- e.g. doLatexTemp: instead
	// of doLatex:.
	// It might be possible to reunify the two methods again, but for the time being,
	// I disable it.  (Max Horn, Aug 07 2005)
	//enable =  [super validateMenuItem: toolbarItem];
    
	enable = YES;

	if ([itemID isEqual: kShowInFinderTID])
		return [self canShowFilesInFinder: TSFinderFilesForToolbar(toolbarID)];

	if (fileIsTex) {

        if ([itemID isEqual: NSToolbarPrintItemIdentifier]) {
			enable = YES;
		}
	}
    else if ([itemID isEqual: NSToolbarPrintItemIdentifier]) {

		if ([toolbarID isEqual:kSourceToolbarIdentifier]) {
			enable = (self.documentType == isOther);
		} else if ([toolbarID isEqual:kPDFToolbarIdentifier]) {
			enable = ((self.documentType == isPDF) || (self.documentType == isJPG) || (self.documentType == isTIFF));
		} else if ([toolbarID isEqual:kPDFKitToolbarIdentifier]) {
			enable = ((self.documentType == isPDF) || (self.documentType == isJPG) || (self.documentType == isTIFF));
		}

	}
	else if (([itemID isEqual: kPreviousPageButtonTID]) ||
			([itemID isEqual: kPreviousPageTID]) ||
			([itemID isEqual: kPreviousPageButtonKKTID]) ||
			([itemID isEqual: kPreviousPageKKTID])) {
						// A TIFF of several pages turns its pages as a PDF does.
						enable = TSImagePagesTurnable(self.documentType, self.texRep);
	}
	else if	(([itemID isEqual: kNextPageButtonTID]) ||
			([itemID isEqual: kNextPageTID]) ||
			([itemID isEqual: kNextPageButtonKKTID]) ||
			([itemID isEqual: kNextPageKKTID])) {
						enable = TSImagePagesTurnable(self.documentType, self.texRep);
	}
 

	return enable;
}


@end
