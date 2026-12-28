//
//  MyPDFKitView-Magnification.m
//  TeXShop
//
//  Created by Richard Koch on 10/11/15.
//
//

#import "MyPDFKitView.h"
#import "Globals.h"
#import "TSMagnifyingGlass.h"
#import "TSPreviewPageBox.h"
#import "TSDocumentWindowGlass.h"


@implementation MyPDFKitView (Magnification)


- (void)doMagnifyingGlass:(NSEvent *)theEvent level: (NSInteger)level
{
    // The glass draws only the lens (TSMagnifyingGlassDrawPage), so it works at any
    // magnification. It used to make an image of the whole page, which took
    // gigabytes when the Preview was enlarged, and was refused above 250%.
    
    [self doMagnifyingGlassElCapitanNew: theEvent level:level] ;
}



// Routine for El Capitan
- (void)doMagnifyingGlassElCapitanNew:(NSEvent *)theEvent level: (NSInteger)level
{
     NSPoint mouseLocWindow, mouseLocView;
    NSRect magRectWindow, thePageOriginalRect;
    BOOL cursorVisible;
    CGFloat magWidth = 0.0, magHeight = 0.0;
    NSInteger originalLevel, currentLevel = 0.0;
    CGFloat magScale = 1.5;
    
    cursorVisible = YES;
    originalLevel = level+[theEvent clickCount];
    
    OverView *theOverView = [[OverView alloc] initWithFrame: [[self documentView] frame] ];
    [self setOverView: theOverView];
    [[self documentView] addSubview: [self overView]];
    /*
    mySelectedRect = [self convertRect: selectedRect fromView: [self documentView]];
    
    NSData *mydata = [self dataWithPDFInsideRect:mySelectedRect];
    filePath = [[DraggedImagePath stringByStandardizingPath]
            stringByAppendingPathExtension: extensionForType(IMAGE_TYPE_PDF)];
  //  [mydata writeToFile:filePath atomically:NO];
    */
    
    
    
    
    // The page under the click, where the glass starts.
    NSPoint myLocation = [self convertPoint: [theEvent locationInWindow] fromView:nil];
  
    // The lens draws the page as the preview shows it (TSMagnifyingGlass.h), so a page
    // whose boxes do not start at the origin, or a rotated page, shows the right place.
    PDFPage *myPage = [self pageForPoint: myLocation nearest:YES];
    
    
    do {
        
        if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
            
            // set up the size, in points on screen, and the magnification of the screen
            if ([theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
                currentLevel = originalLevel; // +(([theEvent modifierFlags] & NSEventModifierFlagOption)?1:0);
                NSSize lensSize = TSMagnifyingGlassSize(currentLevel);
                magWidth = lensSize.width; magHeight = lensSize.height;
            }
            magScale = TSMagnifyingGlassScale([theEvent modifierFlags]);

            
            // get Mouse location and check if it is with the view's rect
            
            if (!([theEvent type]==NSEventTypeFlagsChanged)) {
                mouseLocWindow = [theEvent locationInWindow];
                mouseLocView = [self convertPoint: mouseLocWindow fromView:nil];
            }
            // check if the mouse is in the rect; the part of the view under the title bar
            // and the toolbar does not count, so the glass stops at the toolbar (#44)
            
            if([self mouse:mouseLocView inRect:TSDocumentWindowRectBelowToolbar(self, [self visibleRect])]) {
                if (cursorVisible) {
                    [NSCursor hide];
                    cursorVisible = NO;
                }
                
                // The glass follows the page under the pointer.
                PDFPage *pageUnder = [self pageForPoint: mouseLocView nearest:YES];
                if (pageUnder && pageUnder != myPage) {
                    myPage = pageUnder;
                }
                NSRect lensInView;
                TSMagnifyingGlassLayout(self, myPage, self.displayBox, mouseLocView, NSMakeSize(magWidth, magHeight),
                                        magScale, &lensInView, &thePageOriginalRect);
                magRectWindow = [[self documentView] convertRect: lensInView fromView: self];
                
                [[self overView] setDrawRubberBand: NO];
                [[self overView] setDrawMagnifiedRect: NO];
                [[self overView] setDrawMagnifiedImage: YES];
                [[self overView] setSelectionRect: magRectWindow];
                [[self overView] setMagnifiedRect: thePageOriginalRect];
                [[self overView] setMagnifiedPage: myPage];
                [[self overView] setMagnifiedBox: self.displayBox];
                [[self overView] setMagnifiedPaperColor: self.previewPaperColor];
                // The outlines of the page boxes show in the lens as on the pages.
                [[self overView] setOutlinedView: self];
                [[self overView] setMagnifiedOutlines: self.myDocument.previewBoxOutlines];
                // A pinned popup in the lens is magnified with the page under it.
                [[self overView] setMagnifiedViewRect: [[self documentView] convertRect:
                    TSMagnifyingGlassSourceInView(mouseLocView, NSMakeSize(magWidth, magHeight), magScale) fromView: self]];
                [[self overView] setNeedsDisplayInRect: [[self documentView] visibleRect]];
                // The letters above the pages leave the place of the lens to it.
                TSPageBoxLabelsNeedDisplay(self);
                
                
            } else { // mouse is not in the rect
                // show cursor
                if (!cursorVisible) {
                    [NSCursor unhide];
                    cursorVisible = YES;
                }
            }
            
        } else if ([theEvent type] == NSEventTypeLeftMouseUp) {
            break;
        }
        theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp |
                    NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged];
    } while (YES);
    
    if (theOverView) {
        [theOverView removeFromSuperview];
        [self setOverView: nil];
        TSPageBoxLabelsNeedDisplay(self);
    }
    
    if (!cursorVisible) {
        [NSCursor unhide];
        cursorVisible = YES;
    }
    [self flagsChanged: theEvent]; // update cursor
    
}

@end
