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
 * $Id: TSTextEditorWindow.m 260 2007-08-08 22:51:09Z richard_koch $
 *
 * Originally part of TSDocument. Broken out by dirk on Tue Jan 09 2001.
 *
 */

#import <AppKit/AppKit.h>
#import "TSFullSplitWindow.h"
#import "TSDocument.h" // for the definition of isTeX (move this to a separate file!!)
#import "globals.h"
#import "TSDocumentController.h"
#import "MyPDFKitView.h"
#import "TSDrawerSide.h"
#import "TSDrawerPlace.h"
#import "TSFullSplitDivider.h"
#import "TSAdvancedFindResultsView.h"
#import "TSDocumentWindowGlass.h"
#import "TSPreviewTitlePathMenu.h"
#import "TSDocument-SpreadCombine.h"



// The list of Advanced Find opens the source when it is folded away.
@interface TSFullSplitWindow () <TSRevealsSideOfView, TSDrawerWindow>
@end

@implementation TSFullSplitWindow : NSWindow

// The drawer lies on the side of the Preview.
- (NSRectEdge)fullScreenDrawerEdge
{
    NSView *side = self.myDocument.pdfKitWindow.pdfKitSplitView.superview;
    return side != nil && side == side.superview.subviews.firstObject ? NSMinXEdge : NSMaxXEdge;
}

- (BOOL)showsPreviewOfDrawer
{
    return ![self.myDocument.fullSplitDivider isFolded:NO];
}

- (void)toggleDrawer: sender
{
    [[self myDocument].myPDFKitView toggleDrawer:sender];
}

- (void)toggleExplColor: sender
{
    [[self myDocument] toggleExplColor:sender];
}

- (void)previousPage: sender;
{
    [[self myDocument].myPDFKitView previousPage:sender];
}


- (void)nextPage: sender;
{
    [[self myDocument].myPDFKitView nextPage:sender];
}

- (void)goBack: sender;
{
    [[self myDocument].myPDFKitView nextPage:sender];
}

- (void)goForward: sender;
{
    [[self myDocument].myPDFKitView goForward:sender];
}

- (void)rotateClockwise: sender;
{
    [[self myDocument].myPDFKitView rotateClockwise:sender];
}

- (void)rotateCounterclockwise: sender;
{
    [[self myDocument].myPDFKitView rotateCounterclockwise:sender];
}

// The current page of the part in use (#81).
- (void)rotatePageClockwise: sender;
{
    [(MyPDFKitView *)([[self myDocument] pdfKitView] ?: [self myDocument].myPDFKitView) rotatePageClockwise:sender];
}

- (void)rotatePageCounterclockwise: sender;
{
    [(MyPDFKitView *)([[self myDocument] pdfKitView] ?: [self myDocument].myPDFKitView) rotatePageCounterclockwise:sender];
}

- (void)saveSelectionToFile: sender;
{
    [[self myDocument].myPDFKitView saveSelectionToFile:sender];
}

// The magnification commands act on the active part of the preview, as in the Preview window
// and as the toolbar does; the menu shows the magnification of that part.
- (void)changePDFViewSize: sender;
{
    [(MyPDFKitView *)[[self myDocument] pdfKitView] changePDFViewSize:sender];
}

- (void)zoomIn: sender;
{
    [(MyPDFKitView *)[[self myDocument] pdfKitView] zoomIn:sender];
}

- (void)zoomOut: sender;
{
    [(MyPDFKitView *)[[self myDocument] pdfKitView] zoomOut:sender];
}

- (void)zoomToContent: (id)sender
{
    [(MyPDFKitView *)[[self myDocument] pdfKitView] zoomToContent:sender];
}

- (void)zoomToContentWidth: (id)sender
{
    [(MyPDFKitView *)[[self myDocument] pdfKitView] zoomToContentWidth:sender];
}

// Preview > Show Annotation Toolbar / Hide Annotation Toolbar, also while the source is focused.
- (void)displayChoicesPanel:(id)sender
{
    [self.myDocument displayChoicesPanel: sender];
}

// Preview › Page Box: the document's choice, for both parts of the Preview.
- (void)changePreviewDisplayBox:(id)sender
{
    [self.myDocument changePreviewDisplayBox:sender];
}

- (void)togglePreviewBoxOutline:(id)sender
{
    [self.myDocument togglePreviewBoxOutline:sender];
}

- (void)showAllPreviewBoxOutlines:(id)sender
{
    [self.myDocument showAllPreviewBoxOutlines:sender];
}

- (void)hideAllPreviewBoxOutlines:(id)sender
{
    [self.myDocument hideAllPreviewBoxOutlines:sender];
}

// The source and the PDF the window shows; not for a panel in front of it.
- (IBAction)showInFinder:(id)sender
{
    if (self.isKeyWindow)
        [self.myDocument showFilesInFinder:TSFinderFilesBoth];
}

// Preview › Open Combined Spreads works on the Preview side, while it has the keyboard.
- (void)combineSpreadSideBySide:(id)sender { if ([self spreadCombineReady]) [self.myDocument combineSpreadSideBySide:sender]; }
- (void)combineSpreadTopToBottom:(id)sender { if ([self spreadCombineReady]) [self.myDocument combineSpreadTopToBottom:sender]; }
- (void)combineAllSpreadsSideBySide:(id)sender { if ([self spreadCombineReady]) [self.myDocument combineAllSpreadsSideBySide:sender]; }
- (void)combineAllSpreadsTopToBottom:(id)sender { if ([self spreadCombineReady]) [self.myDocument combineAllSpreadsTopToBottom:sender]; }

- (BOOL)spreadCombineReady
{
    return self.isKeyWindow && self.myDocument && [self.myDocument fullSplitFocusIsInPreview];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (TSSpreadCombineKindOfAction(item.action) >= 0)
        return [self spreadCombineReady] && [self.myDocument validateSpreadCombineItem:item];
    if (item.action == @selector(showInFinder:))
        return self.isKeyWindow && [self.myDocument canShowFilesInFinder:TSFinderFilesBoth];
    if ([self.myDocument isPreviewPageBoxAction:item.action])
        return [self.myDocument validatePreviewPageBoxItem:item];
    // Split Window splits the side with the keyboard and is checked as that side is split.
    if (item.action == @selector(splitWindow:) && [self.myDocument fullSplitFocusIsInPreview])
        return [self.myDocument.pdfKitWindow validateMenuItem:item];
    // Not while the console shows the log file, which gives no errors to go to.
    if (item.action == @selector(doError:) && ! [self.myDocument canGotoError])
        return NO;
    if (item.action == @selector(abort:))
        return [self.myDocument canAbort];
    // Use One Window is checked: the document says so.
    if (item.action == @selector(splitWindow:) || item.action == @selector(doMove:))
        return [self.myDocument validateMenuItem:item];
    // Swap Views works on the side with the keyboard: always in the Preview, in the source while it is
    // split; not from the console or another window in front of this one.
    if (item.action == @selector(switchSplitViews:))
        return self.isKeyWindow && ([self.myDocument fullSplitFocusIsInPreview] || [self.myDocument validateMenuItem:item]);
    if (item.action == @selector(displayChoicesPanel:))
        return [self.myDocument validateAnnotationBarItem: item];
    if (item.action == @selector(changePageStyle:))
        return [self.myDocument validatePreviewLayoutItem:item];
    // The magnification of the active part of the preview.
    if (item.action == @selector(changePDFViewSize:))
        item.state = item.tag == [(MyPDFKitView *)[[self myDocument] pdfKitView] resizeOption] ? NSControlStateValueOn : NSControlStateValueOff;
    // The drawer toggleDrawer: opens and closes.
    if (item.action == @selector(toggleDrawer:))
        TSCheckDrawerItem(item, [self myDocument].myPDFKitView.drawer);
    if (item.action == @selector(zoomToContent:) || item.action == @selector(zoomToContentWidth:))
        return [[[[self myDocument] pdfKitView] document] pageCount] > 0;
    return [super validateMenuItem:item];
}

- (void)changePageStyle: sender;
{
    [[self myDocument] changePreviewLayout:sender];
}

// Swap Views works on the side with the keyboard. The Preview window keeps the split of the preview,
// also in the combined window, so it swaps the parts or the views; the document swaps the parts of the source.
- (void)switchSplitViews: (id)sender
{
    if ([self.myDocument fullSplitFocusIsInPreview])
        [self.myDocument.pdfKitWindow switchSplitViews: sender];
    else
        [self.myDocument switchSplitViews: sender];
}


/* WARNING: These do not make sense in single user mode
- (void)duplicateDocument: sender;
{
    [[self myDocument] duplicateDocument:sender];
}

- (void)renameDocument: sender;
{
    [[self myDocument] renameDocument:sender];
}

- (void)moveDocument: sender;
{
    [[self myDocument] moveDocument:sender];
}

- (void)saveDocumentTo: sender;
{
    [[self myDocument] saveDocumentTo:sender];
}

- (void)revertDocumentToSaved: sender;
{
    [[self myDocument] revertDocumentToSaved:sender];
}
*/


- (void) doTextMagnify: sender
{
    [self.myDocument doTextMagnify: sender];
}

- (void) doTextPage: sender
{
    [self.myDocument doTextPage: sender];
}

- (void)displayConsole: (id)sender
{
    [self.myDocument displayConsole: sender];
}

- (void)displayLog: (id)sender
{
    [self.myDocument displayLog:sender];
}

- (void)doMove: (id)sender
{
    [self.myDocument doMove: sender];
}

// The state of the single window is kept with its document, as that of the Preview window (#71): what
// renews the window's state, as a change in the Preview, renews the document's as well.
- (void)invalidateRestorableState
{
    static BOOL forwarding = NO;
    [super invalidateRestorableState];
    if (forwarding) return;
    forwarding = YES;
    [self.myDocument invalidateRestorableState];
    forwarding = NO;
}

- (void)doSeparateWindows: (id)sender
{
    [self.myDocument doSeparateWindows: sender];
}

- (void)doTemplate: (id)sender
{
    [self.myDocument doTemplate: sender];
}

- (void)doTag: (id)sender;
{
    [self.myDocument doTag: sender];
}

- (void)newTag: (id)sender
{
    [self.myDocument newTag: sender];
}

- (void) doChooseMethod: sender
{
	[self.myDocument doChooseMethod: sender];
}

- (void) abort: sender
{
	[self.myDocument abort: sender];
}

- (void) trashAUXFiles: sender
{
	[self.myDocument trashAUXFiles: sender];
}


- (void) doTypeset: sender
{
	[self.myDocument doTypeset: sender];
}

- (void) doAlternateTypeset: sender
{
    [self.myDocument doAlternateTypeset: sender];
}

- (void) doTex: sender
{
	[self.myDocument doTex: sender];
}

- (void) doLatex: sender
{
	[self.myDocument doLatex: sender];
}

- (void) doBibtex: sender
{
	[self.myDocument doBibtex: sender];
}

- (void) doIndex: sender
{
	[self.myDocument doIndex: sender];
}

- (void) doMetapost: sender
{
	[self.myDocument doMetapost: sender];
}

/*
- (void) doContext: sender
{
	[self.myDocument doContext: sender];
}
*/

- (void) closeCurrentEnvironment: sender
{
	[self.myDocument closeCurrentEnvironment: sender];
}

- (void) changeAutoComplete: sender
{
	[self.myDocument changeAutoComplete: sender];
}

- (void) showHideLineNumbers: sender
{
	[self.myDocument showHideLineNumbers: sender];
}

- (void) showHideInvisibleCharacters:(id)sender
{
	[self.myDocument showHideInvisibleCharacters: sender];
}

- (void) saveSourcePosition: sender
{
	[self.myDocument saveSourcePosition];
}

- (void) savePortableSourcePosition:(id)sender
{
	[self.myDocument savePortableSourcePosition];
}

- (void)doCommentOrIndent: (id)sender
{
    [self.myDocument doCommentOrIndent: sender];
}

- (void)setLineBreakMode: (id)sender
{
    [self.myDocument setLineBreakMode: sender];
}

- (void)hardWrapSelection: (id)sender
{
    [self.myDocument hardWrapSelection: sender];
}

- (void)removeNewLinesFromSelection: (id)sender
{
    [self.myDocument removeNewLinesFromSelection: sender];
}

- (void)doNextBullet: (id)sender
{
    [self.myDocument doNextBullet: sender];
}

- (void)doNextBulletAndDelete: (id)sender
{
    [self.myDocument doNextBulletAndDelete: sender];
}

- (void)doPreviousBullet: (id)sender
{
    [self.myDocument doPreviousBullet: sender];
}

- (void)doPreviousBulletAndDelete: (id)sender
{
    [self.myDocument doPreviousBulletAndDelete: sender];
}

- (void)placeBullet: (id)sender
{
    [self.myDocument placeBullet: sender];
}

- (void)placeComment: (id)sender
{
    [self.myDocument placeComment: sender];
}

- (void)registerForCommandCompletion: (id)sender
{
     [[self.myDocument textView] registerForCommandCompletion: sender];
}


- (void)tryScrap: (id)sender
{
    [self.myDocument tryScrap: sender];
}

- (void)doLine: (id)sender
{
    [self.myDocument doLine: sender];
}

- (void)doError: (id)sender
{
    [self.myDocument doError: sender];
}

- (void)showStatistics: (id)sender
{
    [self.myDocument showStatistics: sender];
}


- (void)runPageLayout: (id)sender
{
    return;
}

- (void)printDocument: (id)sender
{
    [self.myDocument printDocument: sender];
}

- (void)printSource: (id)sender
{
    [self.myDocument printSource: sender];
}

- (void)convertTiff: (id)sender
{
    [self.myDocument convertTiff: sender];
}

// Split Window splits the side with the keyboard: the Preview, or else the source.
- (void)splitWindow: (id)sender
{
    if ([self.myDocument fullSplitFocusIsInPreview])
        [self.myDocument.pdfKitWindow splitPdfKitWindow: sender];
    else
        [self.myDocument splitWindow: sender];
}

- (void)performFindPanelAction: sender
{
   // [self.myDocument.textView performFindPanelAction: sender];
    NSLog(@"oh no");
}


- (void)close
{
    self.wasClosed = YES;
    // The document asked about unsaved annotations (with the text being edited) and unsaved text
    // before this window closes (shouldCloseWindowController:...); closing the source closes the
    // document, which takes the annotation toolbar off; then this is a no-op.
    // A document already closing closes the source window itself, after this one: closing it here
    // too would take both window controllers away in one step of -[NSDocument close], which throws.
    if (! self.myDocument.closingDocument)
        [[self.myDocument textWindow] close];
    [self.myDocument annotationWindowWillClose: self];
    // MAYBE NOW IRRELEVANT?
    
    // Yusuke Terada addition to fix crash at close
    if(([[[TSDocumentController sharedDocumentController] documents] count] > 0) && self.myDocument && [self.myDocument respondsToSelector:@selector(pdfView)] && [self.myDocument pdfView])
        [[NSNotificationCenter defaultCenter] removeObserver:[self.myDocument pdfView]];
    // end of patch
    // this fixes a bug; the application crashed when closing
 	// the last window in multi-page mode; investigation shows that the
	// myPDFView "wasScrolled" method was called from the notification center before dealloc, but after other items in the window
	// were released
	NSArray *myDocuments = [[NSDocumentController sharedDocumentController] documents];
	if (myDocuments != nil) {
		NSEnumerator *enumerator = [myDocuments objectEnumerator];
		id anObject;
		while ((anObject = [enumerator nextObject])) {
			if ([anObject getCallingWindow] == self)
				[anObject setCallingWindow: nil];
		}
	}
    
    [NSObject cancelPreviousPerformRequestsWithTarget:self]; // added by Terada
    
    /*
     TSDocument *aDocument = self.myDocument;
     self.myDocument = nil;
     [aDocument close];
     */
    
    
	[super close];
}


- (id)initWithContentRect:(NSRect)contentRect styleMask:(NSWindowStyleMask)styleMask backing:(NSBackingStoreType)backingType defer:(BOOL)flag
{
	id  result;
	result = [super initWithContentRect:contentRect styleMask:styleMask backing:backingType defer:flag];
    self.wasClosed = NO;
    return result;
    
/*
	CGFloat alpha = [SUD floatForKey: SourceWindowAlphaKey];
	if (alpha < 0.999)
        //[self setAlphaValue:alpha]; // removed by Terada
        [self performSelector:@selector(setAlpha:) withObject:[NSNumber numberWithFloat:alpha] afterDelay:0.5]; // added by Terada   
    [self performSelector:@selector(refreshTitle) withObject:nil afterDelay:1]; // added by Terada
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshTitle) name:NSApplicationDidBecomeActiveNotification object:NSApp]; // added by Terada
	return result;
 */
}

/*
-(void)setAlpha:(NSNumber*)alpha // added by Terada
{
    [self setAlphaValue:[alpha floatValue]];
}

- (void)refreshTitle // added by Terada
{
	if([self.myDocument fileURL] != nil) [self setTitle:[self.myDocument fileTitleName]];
}

// In the pair of commands below, becomeMainWindow and resignMainWindow should do nothing
// unless the window has a "% !TEX" command. In this case
// becomeMainWindow should remember the current language, set the spell to the
// % !TEX choice, and set a global saying "don't use UID to record language

// If the window has % !TEX, then resign Main Window should
// reset the language to the remebered current language, and unset
// the global for "dont use UID to record language"
*/

- (void)setAutoSaveRelatedMenuItemsEnabled:(BOOL)enabled
{
    
    
    NSString    *theTitle, *theAction;
    SEL         anAction;
    
    NSMenu *fileMenu = [[[NSApp mainMenu] itemAtIndex:1] submenu];
    NSInteger saveMenuItemIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(saveDocument:)];
    
    [fileMenu setAutoenablesItems:enabled];
    for (NSInteger i=1; i<=7; i++) {
        
        anAction = [[fileMenu itemAtIndex:saveMenuItemIndex+i] action];
        theAction = NSStringFromSelector(anAction);
        
        if ([theAction isEqualToString: @"submenuAction:"])
             {
               theTitle = [[fileMenu itemAtIndex:saveMenuItemIndex+i] title];
            if ([theTitle isEqualToString: NSLocalizedString(@"Revert To", @"Revert To")])
            /*
            if (([theTitle isEqualToString: @"Revert To"]) ||           // English
                ([theTitle isEqualToString: @"Volver a"]) ||            // Spanich
                ([theTitle isEqualToString: @"Revenir à"]) ||           // French
                ([theTitle isEqualToString: @"Zurücksetzen auf"]) ||    // German
                ([theTitle isEqualToString: @"バージョンを戻す"]) ||        // Japanese
                ([theTitle isEqualToString: @"다음으로 복귀"]) ||           // Korean
                ([theTitle isEqualToString: @"复原到"]) ||                // Simplified Chinese
                ([theTitle isEqualToString: @"Ripristina a"]) ||         // Italian
                ([theTitle isEqualToString: @"Vorige versie"]) ||        // Netherlands
                ([theTitle isEqualToString: @"Reverter Para"]) ||       // Portuguese Brazil
                ([theTitle isEqualToString: @"Restabelecer"]) ||       // Portuguese
                ([theTitle isEqualToString: @"Revino la"])          // Romanian
                )
             */
                 [[fileMenu itemAtIndex:saveMenuItemIndex+i] setEnabled:enabled];
             }
        else if (([theAction isEqualToString:@"saveDocumentAs:"]) ||
            ([theAction isEqualToString:@"duplicateDocument:"]) ||
            ([theAction isEqualToString:@"renameDocument:"]) ||
            ([theAction isEqualToString:@"moveDocument:"]) ||
            ([theAction isEqualToString:@"saveDocumentTo:"]) ||
            ([theAction isEqualToString:@"revertDocumentToSaved:"])
            )
                [[fileMenu itemAtIndex:saveMenuItemIndex+i] setEnabled:enabled];
        
        // 1: Save As; saveDocumentAs:
        // 2: Duplicate; duplicateDocument:
        // 3: Rename…; renameDocument:
        // 4: Move To…; moveDocument:
        // 5: Export…; saveDocumentTo:
        // 6: Revert To Saved; revertDocumentToSaved:
        // 7: Revert To: subMenu
    }

    if (enabled == NO)
    {
        NSInteger anIndex;
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(displayConsole:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(displayLog:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(performClose:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(saveDocument:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(saveDocumentAs:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
   //     anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(saveDocumentTo:)];
   //     [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
  
   //     anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(showConsole:)];
   //     [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(printDocument:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
    
  
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(printSource:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
        
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(convertTiff:)];
       [[fileMenu itemAtIndex:anIndex] setEnabled:YES];

    
        anIndex = [fileMenu indexOfItemWithTarget:nil andAction:@selector(trashAUXFiles:)];
        [[fileMenu itemAtIndex:anIndex] setEnabled:YES];
   
     }

    
}



- (void) becomeMainWindow
{
    NSMenu      *menuBar;
    NSMenu      *fileMenu;

    [self setAutoSaveRelatedMenuItemsEnabled: NO];
    
// 	[self refreshTitle]; // added by Terada
	[super becomeMainWindow];
	[self.myDocument resetSpelling];
    [self.myDocument fixExplMenu];
	[self.myDocument fixMacroMenuForWindowChange];
// WARNING: The following line caused a BIG delay when switching from the pdf window to the text window!!
// It can be turned on with a hidden preference, but the only users who need it
// a) use Japanese input methods and b) customize the background and foreground source colors and c) have a dark background color
    if ([SUD boolForKey:ResetSourceTextColorEachTimeKey])
        [self.myDocument setSourceTextColorFromPreferences:nil]; // added by Terada
    
    menuBar = [[NSApplication sharedApplication ] mainMenu];
    fileMenu = [[menuBar itemAtIndex:1] submenu];
    [[fileMenu itemWithTitle:@"Duplicate"] setEnabled: NO];

}

- (void) resignMainWindow
{
    NSMenu  *menuBar;
    NSMenu  *fileMenu;
    

    [self setAutoSaveRelatedMenuItemsEnabled: YES];

    [super resignMainWindow];
    [self.myDocument resignSpelling];
    
    menuBar = [[NSApplication sharedApplication ] mainMenu];
    fileMenu = [[menuBar itemAtIndex:1] submenu];
    [[fileMenu itemWithTitle:@"Duplicate"] setEnabled: YES];

}

- (BOOL)makeFirstResponder:(NSResponder *)aResponder
{
    BOOL	result;
    
    // Not into a side folded away (a window without its document sends it where it is asked).
    if (self.myDocument != nil)
        aResponder = [self.myDocument fullSplitResponderFor: aResponder];
    result = [super makeFirstResponder:aResponder];
    // The line along the part with the keyboard follows it between the sides (#89).
    if (result)
        [self.myDocument fullSplitKeyboardMovedTo: aResponder];
    // FIXME: This is kind of ugly...
    if (result && [[aResponder className] isEqualTo:@"TSTextView"]) {
        [self.myDocument setTextView:aResponder];
    }
    return result;
}

// A window that shows a source beside its Preview opens the side that holds a view, when it is folded away.
- (void)revealSideOfView:(NSView *)view
{
    [self.myDocument revealFullSplitSideOfView: view];
}

- (void)associatedWindow:(id)sender
{
    if ([self.myDocument experimentActive])
       [self.myDocument switchExperimentWindows];
    else
        [self.myDocument doAssociatedWindow];
/*
    if ([self.myDocument documentType] == isTeX) {
        [self.myDocument bringPdfWindowFront];
    }
*/
}

- (void)sendEvent:(NSEvent *)theEvent
{
    // Command-click, right-click and Control-click on the title open the path menu, as they do in the source window.
    NSEvent *titleEvent = TSPreviewTitlePathMenuEvent(self, theEvent);
    if (titleEvent) {
        [super sendEvent:titleEvent];
        return;
    }

    //    if (([theEvent type] == NSEventTypeFlagsChanged) && ([theEvent modifierFlags] & NSEventModifierFlagCommand))
    //        NSLog(@"yes");
    
    if (([theEvent type] == NSEventTypeKeyDown) && ([theEvent modifierFlags] & NSEventModifierFlagCommand)) {
        
        if  ([[theEvent characters] characterAtIndex:0] == '[') {
            [self.myDocument doCommentOrIndentForTag:Munindent];
            return;
        }
        
        if  ([[theEvent characters] characterAtIndex:0] == ']') {
            [self.myDocument doCommentOrIndentForTag:Mindent];
            return;
        }
    }
    
    if (([self.myDocument fromKit]) && ([theEvent type] == NSEventTypeLeftMouseDown) && ([[self.myDocument pdfKitView] toolIsMagnification]))
    {
        NSUInteger modifiers = NSEvent.modifierFlags;
        NSUInteger modifiersPressed = modifiers & (NSEventModifierFlagControl | NSEventModifierFlagCommand | NSEventModifierFlagOption);
        if (! modifiersPressed)
        {
            NSPoint thePoint = [theEvent locationInWindow];
            NSPoint aPoint = [[self.myDocument pdfKitView] convertPoint:thePoint fromView:nil];
            NSView *aView = [self.myDocument pdfKitView];
            // The part of the Preview under the title bar and the toolbar is theirs: a click there
            // goes to the toolbar, not to the magnifying glass (#44).
            NSRect Inside = TSDocumentWindowRectBelowToolbar(aView, aView.bounds);
            Inside = NSInsetRect(Inside, 15, 15);
            BOOL inPDF = [aView mouse: aPoint inRect: Inside];
            // A click in a pinned link popup goes to the popup, which handles every tool (#14).
            if (inPDF && ! [(MyPDFKitView *)aView pinnedLinkPreviewContainsWindowPoint: thePoint])
            {
                if ([self isMainWindow])
                {
                    [[self.myDocument pdfKitView] fancyMouseDown: theEvent];
                    // [super sendEvent: theEvent]; This kills scrolling with the track pad
                    return;
                }
            }
        }
    }
    
    [super sendEvent: theEvent];
}



/*

// added by mitsu --(H) Macro menu; used to detect the document from a window
- (TSDocument *)document
{
	return self.myDocument;
}
// end addition

- (void)makeKeyAndOrderFront:(id)sender
{
    
	if (
		(! [self.myDocument externalEditor]) &&
		(([self.myDocument documentType] == isTeX) || ([self.myDocument documentType] == isOther))
		)
		[super makeKeyAndOrderFront: sender];
	[self.myDocument tryBadEncodingDialog:self];
}


- (void) doChooseMethod: sender
{
	[self.myDocument doChooseMethod: sender];
}

- (void) abort: sender
{
	[self.myDocument abort: sender];
}

- (void) trashAUXFiles: sender
{
	[self.myDocument trashAUXFiles: sender];
}


// forsplit
- (BOOL)makeFirstResponder:(NSResponder *)aResponder
{
	BOOL	result;

	result = [super makeFirstResponder:aResponder];
	// FIXME: This is kind of ugly...
	if (result && [[aResponder className] isEqualTo:@"TSTextView"]) {
		[self.myDocument setTextView:aResponder];
	}
	return result;
}
// end forsplit

- (void)close
{
    
// MAYBE NOW IRRELEVANT?
 
// Yusuke Terada addition to fix crash at close
    if(([[[TSDocumentController sharedDocumentController] documents] count] > 0) && self.myDocument && [self.myDocument respondsToSelector:@selector(pdfView)] && [self.myDocument pdfView])
        [[NSNotificationCenter defaultCenter] removeObserver:[self.myDocument pdfView]];
// end of patch
    // this fixes a bug; the application crashed when closing
 	// the last window in multi-page mode; investigation shows that the
	// myPDFView "wasScrolled" method was called from the notification center before dealloc, but after other items in the window
	// were released
	NSArray *myDocuments = [[NSDocumentController sharedDocumentController] documents];
	if (myDocuments != nil) {
		NSEnumerator *enumerator = [myDocuments objectEnumerator];
		id anObject;
		while ((anObject = [enumerator nextObject])) {
			if ([anObject getCallingWindow] == self)
				[anObject setCallingWindow: nil];
		}
	}

    [NSObject cancelPreviousPerformRequestsWithTarget:self]; // added by Terada
    
//
//    TSDocument *aDocument = self.myDocument;
//    self.myDocument = nil;
//    [aDocument close];
//
    

	[super close];
}


- (void)saveSourcePosition: sender
{
	[self.myDocument saveSourcePosition];
}


- (void)savePortableSourcePosition: sender
{
	[self.myDocument savePortableSourcePosition];
}


- (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame
{
	NSRect	newFrame;
	
	newFrame = defaultFrame;
	if (defaultFrame.size.width > 1024)
		newFrame.size.width = 1024;
	return newFrame;
}

*/


@end
