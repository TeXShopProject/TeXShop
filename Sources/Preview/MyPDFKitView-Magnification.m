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

#define NSAppKitVersionNumber10_10_Max 1349

@implementation MyPDFKitView (Magnification)


- (void)doMagnifyingGlass:(NSEvent *)theEvent level: (NSInteger)level
{
    // The glass draws only the lens (TSMagnifyingGlassDrawPage), so it works at any
    // magnification. It used to make an image of the whole page, which took
    // gigabytes when the Preview was enlarged, and was refused above 250%.
    
    if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_7)
        //        [self doMagnifyingGlassML: theEvent level:level] ;
        return;
    
    if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_10_Max)
    {
        [self doMagnifyingGlassMavericks: theEvent level:level] ;
        return;
    }
    
    [self doMagnifyingGlassElCapitanNew: theEvent level:level] ;
    return;
    
}



// Routine for Mavericks
// -------------------------------------------------------------------------

- (void)doMagnifyingGlassMavericks:(NSEvent *)theEvent level: (NSInteger)level
{
    
    NSPoint mouseLocWindow, mouseLocView, mouseLocDocumentView;
    NSRect magRectWindow, tempRect;
    BOOL cursorVisible;
    CGFloat magWidth = 0.0, magHeight = 0.0, magOffsetX = 0.0, magOffsetY = 0.0;
    NSInteger originalLevel, currentLevel = 0.0;
    CGFloat magScale = 2.5; // 4.0
    NSString *filePath;
    
    NSData          *thePDFData;
    NSImage         *theImage;
    NSRect          theOriginalRect;
    
    tempRect = [[self documentView] visibleRect];
    NSRect mySelectedRect = [self convertRect: tempRect fromView: [self documentView]];
    
    __block NSData *mydata = nil;
    [TSPageBoxOutlineView hideInView:self during:^{ mydata = [self dataWithPDFInsideRect:mySelectedRect]; }];
    filePath = [[DraggedImagePath stringByStandardizingPath]
            stringByAppendingPathExtension: @"pdf"];
    [mydata writeToFile:filePath atomically:NO];
    theImage = [[NSImage alloc] initWithData: thePDFData];
    // NSLog(@"got here");
    
     
     cursorVisible = YES;
    originalLevel = level+[theEvent clickCount];
    
    OverView *theOverView = [[OverView alloc] initWithFrame: [[self documentView] frame] ];
    [self setOverView: theOverView];
    [[self documentView] addSubview: [self overView]];
    
 //   tempRect = [[self documentView] visibleRect];
 //   thePDFData = [[self documentView] dataWithPDFInsideRect:[[self documentView] visibleRect]];
    
//    thePDFImageRep = [NSPDFImageRep imageRepWithData: thePDFData];
//    theImage = [[NSImage alloc] initWithData: thePDFData];
    
    [[self overView] setMagnifiedImage: theImage];
    
    
    do {
        
        if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
            
            // set up the size and magScale
            if ([theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
                currentLevel = originalLevel+(([theEvent modifierFlags] & NSEventModifierFlagOption)?1:0);
                if (currentLevel <= 1) {
                    magWidth = 150; magHeight = 100;
                    magOffsetX = magWidth/2; magOffsetY = magHeight/2;
                } else if (currentLevel == 2) {
                    magWidth = 380; magHeight = 250;
                    magOffsetX = magWidth/2; magOffsetY = magHeight/2;
                } else {
                    magWidth = 1800; magHeight = 1500;
                    magOffsetX = magWidth / 2; magOffsetY = magHeight / 2;
                }
            }
            
            // get Mouse location and check if it is with the view's rect
            
            if (!([theEvent type]==NSEventTypeFlagsChanged)) {
                mouseLocWindow = [theEvent locationInWindow];
                mouseLocView = [self convertPoint: mouseLocWindow fromView:nil];
            //    mouseLocDocumentView = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
                mouseLocDocumentView = [self convertPoint: mouseLocWindow fromView: nil];
            }
            // check if the mouse is in the rect
            
            if([self mouse:mouseLocView inRect:[self visibleRect]]) {
                if (cursorVisible) {
                    [NSCursor hide];
                    cursorVisible = NO;
                }
				            
                magRectWindow = NSMakeRect(mouseLocDocumentView.x-magOffsetX, mouseLocDocumentView.y-magOffsetY,
                                           magWidth, magHeight);
                theOriginalRect = NSMakeRect(mouseLocDocumentView.x - tempRect.origin.x - magOffsetX / magScale,
                                             mouseLocDocumentView.y - tempRect.origin.y - magOffsetY / magScale,
                                             magWidth / magScale, magHeight / magScale);
                
                
                [[self overView] setDrawRubberBand: NO];
                [[self overView] setDrawMagnifiedRect: NO];
                [[self overView] setDrawMagnifiedImage: YES];
                [[self overView] setSelectionRect: magRectWindow];
                [[self overView] setMagnifiedRect: theOriginalRect];
                [[self overView] setNeedsDisplayInRect: [[self documentView] visibleRect]];
                
                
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
        theEvent = [[self window] nextEventMatchingMask: NSLeftMouseDownMask | NSEventMaskLeftMouseUp |
                    NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged];
    } while (YES);
    
    if (theOverView) {
        [theOverView removeFromSuperview];
        [self setOverView: nil];
    }
    
    if (!cursorVisible) {
        [NSCursor unhide];
        cursorVisible = YES;
    }
    [self flagsChanged: theEvent]; // update cursor
    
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
                [[self overView] setMagnifiedDefinedBoxes: self.myDocument.previewShowsDefinedBoxes];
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



// Routine for Mountain Lion and lower; now obsolete and never called
// -------------------------------------------------------------------------

- (void)doMagnifyingGlassML:(NSEvent *)theEvent level: (NSInteger)level
{
    NSPoint mouseLocWindow, mouseLocView, mouseLocDocumentView;
    NSRect oldBounds, newBounds, magRectWindow, magRectView;
    BOOL postNote, cursorVisible;
    CGFloat magWidth = 0.0, magHeight = 0.0, magOffsetX = 0.0, magOffsetY = 0.0;
    NSInteger originalLevel, currentLevel = 0.0;
    CGFloat magScale = 0.0; 	//0.4	// you may want to change this
    
    postNote = [[self documentView] postsBoundsChangedNotifications];
    [[self documentView] setPostsBoundsChangedNotifications: NO];
    
    oldBounds = [[self documentView] bounds];
    cursorVisible = YES;
    originalLevel = level+[theEvent clickCount];
    
    //[self cleanupMarquee: NO];
    rect = NSMakeRect(0, 0, 1, 1); // [[self window] discardCachedImage]; // make sure not use the cached image
    
    [[self window] disableFlushWindow];
    
    do {
        
        if ([theEvent type]==NSEventTypeLeftMouseDragged || [theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
            
            // [[self window] disableFlushWindow];
            
            // set up the size and magScale
            if ([theEvent type]==NSEventTypeLeftMouseDown || [theEvent type]==NSEventTypeFlagsChanged) {
                currentLevel = originalLevel+(([theEvent modifierFlags] & NSEventModifierFlagOption)?1:0);
                if (currentLevel <= 1) {
                    magWidth = 150; magHeight = 100;
                    magOffsetX = magWidth/2; magOffsetY = magHeight/2;
                } else if (currentLevel == 2) {
                    magWidth = 380; magHeight = 250;
                    magOffsetX = magWidth/2; magOffsetY = magHeight/2;
                } else { // currentLevel >= 3 // need to cache the image
                    [self updateBackground: rect]; // [[self window] restoreCachedImage];
                    // [[self window] cacheImageInRect:[self convertRect:[self visibleRect] toView: nil]];
                    rect = [self visibleRect];
                }
                if (!([theEvent modifierFlags] & NSEventModifierFlagShift)) {
                    if ([theEvent modifierFlags] & NSEventModifierFlagCommand)
                        magScale = 0.25; 	// x4
                    else if ([theEvent modifierFlags] & NSEventModifierFlagControl)
                        magScale = 0.66666; // x1.5
                    else
                        magScale = 0.4; 	// x2.5
                } else { // shrink the image with shift key -- can be very slow
                    if ([theEvent modifierFlags] & NSEventModifierFlagCommand)
                        magScale = 4.0; 	// /4
                    else if ([theEvent modifierFlags] & NSEventModifierFlagControl)
                        magScale = 1.5; 	// /1.5
                    else
                        magScale = 2.5; 	// /2.5
                }
            }
            // get Mouse location and check if it is with the view's rect
            
            if (!([theEvent type]==NSEventTypeFlagsChanged))
                mouseLocWindow = [theEvent locationInWindow];
            mouseLocView = [self convertPoint: mouseLocWindow fromView:nil];
            mouseLocDocumentView = [[self documentView] convertPoint: mouseLocWindow fromView:nil];
            // check if the mouse is in the rect
            
            if([self mouse:mouseLocView inRect:[self visibleRect]]) {
                if (cursorVisible) {
                    [NSCursor hide];
                    cursorVisible = NO;
                }
                // define rect for magnification in window coordinate
                if (currentLevel >= 3) { // mitsu 1.29 (S5) set magRectWindow here
                    magRectWindow = [self convertRect:[self visibleRect] toView:nil];
                    rect = [self visibleRect];
                } else { // currentLevel <= 2
                    magRectWindow = NSMakeRect(mouseLocWindow.x-magOffsetX, mouseLocWindow.y-magOffsetY,
                                               magWidth, magHeight);
                    // restore the cached image in order to clear the rect
                    [self updateBackground:rect]; // [[self window] restoreCachedImage];
                    // [[self window] cacheImageInRect:
                    //	NSIntersectionRect(NSInsetRect(magRectWindow, -2, -2),
                    //					   [[self superview] convertRect:[[self superview] bounds]
                    //
                    rect = NSIntersectionRect(NSInsetRect(magRectWindow, -2, -2), [[self superview] convertRect:[[self superview] bounds]  toView:nil]); // mitsu 1.29b
                    rect = [self convertRect: rect fromView: nil];
                }
                // draw marquee
                if (self.selRectTimer)
                    [self updateMarquee: nil];
                
                // resize bounds around mouseLocView
                newBounds = NSMakeRect(mouseLocDocumentView.x+magScale*(oldBounds.origin.x-mouseLocDocumentView.x),
                                       mouseLocDocumentView.y+magScale*(oldBounds.origin.y-mouseLocDocumentView.y),
                                       magScale*(oldBounds.size.width), magScale*(oldBounds.size.height));
                
                // mitsu 1.29 (S1) fix for rotated view
                
                [[self documentView] setBounds: newBounds];
                magRectView = NSInsetRect([self convertRect:magRectWindow fromView:nil],1,1);
                [self displayRect: magRectView]; // this flushes the buffer
                // reset bounds
                [[self documentView] setBounds: oldBounds];
                
            } else { // mouse is not in the rect
                // show cursor
                if (!cursorVisible) {
                    [NSCursor unhide];
                    cursorVisible = YES;
                }
                // restore the cached image in order to clear the rect
                // [self updateBackground: rect]; // [[self window] restoreCachedImage];
                [self updateBackground:rect];
                // autoscroll
                if (!([theEvent type]==NSEventTypeFlagsChanged))
                    [self autoscroll: theEvent];
                if (currentLevel >= 3)
                    ; // [[self window] cacheImageInRect:magRectWindow];
                else
                    rect = NSMakeRect(0, 0, 1, 1); // [[self window] discardCachedImage];
            }
            
            [[self window] enableFlushWindow];
            [[self window] flushWindow];
            [[self window] disableFlushWindow];
            
        } else if ([theEvent type] == NSEventTypeLeftMouseUp) {
            break;
        }
        theEvent = [[self window] nextEventMatchingMask: NSEventMaskLeftMouseUp |
                    NSEventMaskLeftMouseDragged | NSEventMaskFlagsChanged];
    } while (YES);
    
    [[self window] enableFlushWindow];
    
    
    [self updateBackground:rect]; // [[self window] restoreCachedImage];
    // [[self window] flushWindow];
    if (!cursorVisible) {
        [NSCursor unhide];
        cursorVisible = YES;
    }
    [[self documentView] setPostsBoundsChangedNotifications: postNote];
    [self flagsChanged: theEvent]; // update cursor
    // recache the image around marquee for quicker response
    oldVisibleRect.size.width = 0;
    [self cleanupMarquee: NO];
    [self recacheMarquee];
    // The line below was added to clean up marks in gray border
    // QUESTIONABLE_BUG_FIX
    [[self window] display];
    
}
// end Magnifying Glass
//
// End of special routines for Mountain Lion and below
// -----------------------------------------------------------------




@end
