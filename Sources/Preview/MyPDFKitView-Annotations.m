/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2019 Richard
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
 */

/*
 Variables for Annotations defined in MyPDFKitView.h
 
 PDFAnnotation    *_activeAnnotation;
 NSPoint            _mouseDownLoc;
 NSPoint            _clickDelta;
 NSRect            _wasBounds;
 NSPoint           _wasPoint;
 BOOL            _mouseDownInAnnotation;
 BOOL            _dragging;
 BOOL            _resizing;
 BOOL           _resizeLineUsingEnd;
 BOOL           _resizeLineUsingStart;
 BOOL            _editMode;
 NSRect         selectedBounds;
 PDFPage        selectedPage;
 BOOL           withBorder;
 BOOL           annotationsFound;

  
 also BOOL useAnnotationMenu is a property of MyPDFKitView
 */

#import "MyPDFKitView.h"
#import "TSContentWidth.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationList.h"
#import "TSAnnotationHistory.h"
#import "TSAnnotationTextPopover.h"
#import "TSAnnotationToolMemory.h"
#import "TSDocument.h"
#import "TSFontKeyZoom.h"
#import "globals.h"

@implementation MyPDFKitView (Annotations)


BOOL    annotationsFound;



    
    - (void)strikeoutAnnotation: (id)sender
    {
        PDFSelection        *theSelection, *aSelection;
        PDFAnnotation       *theAnnotation;
        NSArray             *thePages;
        NSArray             *theSelections;
        NSInteger           theCount, i;
        PDFPage             *initialPage, *thePage;
        
        if (_editMode == NO)
            return;
        if (! [self annotationEditAllowed])
            return;
        theSelection = self.currentSelection;
        if (theSelection != NULL)
        {
            
            theSelections = [theSelection selectionsByLine];
            theCount = [theSelections count];
            if (theCount > 0)
                for (i = 0; i < theCount; i++)
                     {
                         aSelection = (PDFSelection *)theSelections[i];
                         thePages = [aSelection pages];
                         thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
                         if (i == 0)
                             initialPage = thePage;
                         if (initialPage == thePage)
                         {
                             theAnnotation = [[PDFAnnotation alloc] initWithBounds: [aSelection boundsForPage: thePage] forType: PDFAnnotationSubtypeStrikeOut withProperties: nil];
                             [theAnnotation setColor: [NSColor redColor]];
                             [self deSelectAll];
                             [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolStrikeout];
                             [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
                         }
                }
            if ([self.myDocument useFullSplitWindow])
                [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
            else
                [self.myPDFWindow makeKeyAndOrderFront:self];
                    
        }
       
    }
   
 




- (void)highlightAnnotation: (id)sender
{
    PDFSelection        *theSelection, *aSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    NSArray             *theSelections;
    NSInteger           theCount, i;
    PDFPage             *initialPage, *thePage;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        theSelections = [theSelection selectionsByLine];
        theCount = [theSelections count];
        if (theCount > 0)
            for (i = 0; i < theCount; i++)
                 {
                     aSelection = (PDFSelection *)theSelections[i];
                     thePages = [aSelection pages];
                     thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
                     if (i == 0)
                         initialPage = thePage;
                     if (initialPage == thePage)
                     {
                         theAnnotation = [[PDFAnnotation alloc] initWithBounds: [aSelection boundsForPage: thePage] forType: PDFAnnotationSubtypeHighlight withProperties: nil];
                         [self deSelectAll];
                        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolHighlight];
                        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
                     }
            }
        if ([self.myDocument useFullSplitWindow])
            [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
        else
            [self.myPDFWindow makeKeyAndOrderFront:self];
    }
   
}

- (void)underlineAnnotation: (id)sender
{
    PDFSelection        *theSelection, *aSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    NSArray             *theSelections;
    NSInteger           theCount, i;
    PDFPage             *initialPage, *thePage;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        theSelections = [theSelection selectionsByLine];
        theCount = [theSelections count];
        if (theCount > 0)
            for (i = 0; i < theCount; i++)
                 {
                     aSelection = (PDFSelection *)theSelections[i];
                     thePages = [aSelection pages];
                     thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
                     if (i == 0)
                         initialPage = thePage;
                     if (initialPage == thePage)
                     {
                         theAnnotation = [[PDFAnnotation alloc] initWithBounds: [aSelection boundsForPage: thePage] forType: PDFAnnotationSubtypeUnderline withProperties: nil];
                         [theAnnotation setColor: [NSColor redColor]];
                         [self deSelectAll];
                         [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolUnderline];
                         [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
                     }
            }
        if ([self.myDocument useFullSplitWindow])
            [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
        else
            [self.myPDFWindow makeKeyAndOrderFront:self];
    }
   
}

// A new annotation with nothing selected goes to the middle of what can be seen of this part of the
// Preview, on the page there (or the page nearest to it), inside that page. A fixed place on the page
// shown was often out of sight.
- (PDFPage *)pageForNewAnnotation
{
    NSPoint middle = [self middleOfSeenArea];
    PDFPage *page = [self pageForPoint: middle nearest: YES];
    return page ?: self.currentPage;
}

// What a new text annotation says at first: the word Preview uses, in the language of the menus.
static NSString *TSNewTextAnnotationContents(void)
{
    return NSLocalizedString(@"Text of a new text annotation", @"What a new text annotation says at first, as in Preview (Issue #92)");
}

// On a page smaller than the annotation, the annotation is made as small as the page.
- (NSRect)boundsForNewAnnotationOfSize: (NSSize)size onPage: (PDFPage *)page
{
    if (page == nil)
        return (NSRect){NSMakePoint(200, 200), size};
    NSPoint middle = [self convertPoint: [self middleOfSeenArea] toPage: page];
    NSRect box = [page boundsForBox: [self displayBox]];
    size.width = fmin(size.width, NSWidth(box));
    size.height = fmin(size.height, NSHeight(box));
    NSPoint origin = NSMakePoint(middle.x - size.width / 2, middle.y - size.height / 2);
    origin.x = fmax(NSMinX(box), fmin(origin.x, NSMaxX(box) - size.width));
    origin.y = fmax(NSMinY(box), fmin(origin.y, NSMaxY(box) - size.height));
    return (NSRect){origin, size};
}

// What the title bar, the toolbar and the annotation bar leave to be seen of this part.
- (NSRect)seenArea
{
    NSRect seen = NSIntersectionRect(self.bounds, self.safeAreaRect);
    return NSIsEmptyRect(seen) ? self.bounds : seen;
}

- (NSPoint)middleOfSeenArea
{
    NSRect seen = [self seenArea];
    return NSMakePoint(NSMidX(seen), NSMidY(seen));
}

- (void)squareAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 100; theBounds.size.height = 100;
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 100; theBounds.size.height = 100;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
         
        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeSquare withProperties: nil];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolSquare];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
    
   
}

- (void)bsquareAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 100; theBounds.size.height = 100;
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 100; theBounds.size.height = 100;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
    
  
         
        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeSquare withProperties: nil];
        [[theAnnotation border] setLineWidth: 7.0];
        [theAnnotation setColor: [NSColor greenColor]];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolBorderedSquare];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   
   
}


- (void)circleAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 100; theBounds.size.height = 100;
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 100; theBounds.size.height = 100;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
    

         theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeCircle withProperties: nil];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolCircle];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
    }
   


- (void)bcircleAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 100; theBounds.size.height = 100;
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 100; theBounds.size.height = 100;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
    

        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeCircle withProperties: nil];
        [[theAnnotation border] setLineWidth: 7.0];
        [theAnnotation setColor: [NSColor greenColor]];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolBorderedCircle];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
    

}




- (void)arrowAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 100; theBounds.size.height = 100;
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 100; theBounds.size.height = 100;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }

    
        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeLine withProperties: nil];
        [[theAnnotation border] setLineWidth: 3.0];
        [theAnnotation setEndLineStyle: kPDFLineStyleClosedArrow];
        [theAnnotation setColor: [NSColor purpleColor]];
        [theAnnotation setStartPoint: NSMakePoint(0, 0)];
        [theAnnotation setEndPoint: NSMakePoint(theBounds.size.width, theBounds.size.height)];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolArrow];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
  
 }




- (void)textAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    NSInteger           rotation;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        rotation = [thePage rotation];
        
        theBounds = [theSelection boundsForPage: thePage];
        
        // theBounds.size.width = 100; theBounds.size.height = 24;
        if ((rotation == 90) || (rotation == 270))
            {theBounds.size.width = 24; theBounds.size.height = 100;}
        else
        {   theBounds.size.width = 100; theBounds.size.height = 24;}
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        rotation = [thePage rotation];
        // theBounds.size.width = 100; theBounds.size.height = 24;
        if ((rotation == 90) || (rotation == 270))
            {theBounds.size.width = 24; theBounds.size.height = 100;}
        else
        {   theBounds.size.width = 100; theBounds.size.height = 24;}
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }

    selectedBounds = theBounds;
    selectedPage = thePage;
    withBorder = NO;
    

    

  
         
        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeFreeText withProperties: nil];
        [theAnnotation setColor: [NSColor clearColor]];
        [theAnnotation setAlignment: NSTextAlignmentCenter];
        [theAnnotation setContents: TSNewTextAnnotationContents()];
        [theAnnotation setFontColor: [NSColor redColor]];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolText];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }


    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   
}
 


- (void)btextAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    NSInteger           rotation;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        rotation = [thePage rotation];
        
        theBounds = [theSelection boundsForPage: thePage];
        
       // theBounds.size.width = 100; theBounds.size.height = 24;
        if ((rotation == 90) || (rotation == 270))
            {theBounds.size.width = 24; theBounds.size.height = 100;}
        else
        {   theBounds.size.width = 100; theBounds.size.height = 24;}
    }
    
    else
    {
        thePage = [self pageForNewAnnotation];
        rotation = [thePage rotation];
        if ((rotation == 90) || (rotation == 270))
            {theBounds.size.width = 24; theBounds.size.height = 100;}
        else
        {   theBounds.size.width = 100; theBounds.size.height = 24;}
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
    
    selectedBounds = theBounds;
    selectedPage = thePage;
    withBorder = YES;
   
    

        theAnnotation = [[PDFAnnotation alloc] initWithBounds: theBounds forType: PDFAnnotationSubtypeFreeText withProperties: nil];
        [theAnnotation setAlignment: NSTextAlignmentCenter];  // could be Left, Center, Right
        [theAnnotation setContents: TSNewTextAnnotationContents()];
        [theAnnotation setColor: [NSColor greenColor]];
        [self deSelectAll];
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolBorderedText];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: NO];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }

    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   
}

- (void)popupAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    [self deSelectAll];
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 20.0; theBounds.size.height = 20.0;
    }
    
    else
    {
        // The size PDFKit gives a note when it reads the PDF again, keeping the top left corner:
        // a smaller note placed at the bottom or right edge of a page would be partly off it then.
        thePage = [self pageForNewAnnotation];
        theBounds.size.width = 24.0; theBounds.size.height = 24.0;
        theBounds = [self boundsForNewAnnotationOfSize: theBounds.size onPage: thePage];
     }
    
    /*
    PDFAnnotation *textAnnotation = [[PDFAnnotation alloc] initWithBounds:theBounds forType:PDFAnnotationSubtypeText withProperties:nil];
        [theAnnotation setIconType:0];
        [theAnnotation setColor: [NSColor greenColor]];
        [textAnnotation setContents:@"Hello world!"];

        // Create a popup annotation
        CGRect annotationRect = CGRectMake(100, 100, 200, 50);
        PDFAnnotation *popupAnnotation = [[PDFAnnotation alloc] initWithBounds:annotationRect forType:PDFAnnotationSubtypePopup withProperties:nil];
        [popupAnnotation setBackgroundColor: [NSColor whiteColor]];

    // Set the default font and text size for the popup annotation
        NSDictionary *textAttributes = @{NSFontAttributeName: [NSFont systemFontOfSize:14]};
        NSAttributedString *attributedString = [[NSAttributedString alloc] initWithString:@"Hello, world" attributes:textAttributes];
       // [textAnnotation setAttributedContents:attributedString];
    
    [textAnnotation setPopup:popupAnnotation];
    
    [thePage addAnnotation:textAnnotation];
    [thePage addAnnotation:popupAnnotation];
    
    [self delete: popupAnnotation];

    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   */
    

        theAnnotation = [[PDFAnnotation alloc] initWithBounds:theBounds forType:PDFAnnotationSubtypeText withProperties:nil];
        [theAnnotation setIconType:0];
       // [theAnnotation setContents: @"Goodbye, world!"];
        [theAnnotation setColor: [NSColor greenColor]];
        //if  (theAnnotation.popup.shouldDisplay)
        //    NSLog(@"yes, should display");
        [self delete: theAnnotation.popup];
        
        // PDFKit puts the popup on the page with the note: it is taken off before the note counts as added.
        [[self annotationToolMemory] prepareNewAnnotation: theAnnotation ofTool: TSAnnotationToolPopup];
        [self putNewAnnotation: theAnnotation onPage: thePage withoutPopup: YES];
        if (theAnnotation.page != nil)  // a new annotation starts out selected, as when it is clicked
        {
            [self selectAnnotation: theAnnotation];
            [self reflectFont];
        }
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   
}



/*
- (void)popupAnnotation: (id)sender
{
    PDFSelection        *theSelection;
    PDFAnnotation       *theAnnotation;
    NSArray             *thePages;
    PDFPage             *thePage;
    NSRect              theBounds;
    
    if (_editMode == NO)
        return;
    if (! [self annotationEditAllowed])
        return;
    
    [self deSelectAll];
    
    theSelection = self.currentSelection;
    if (theSelection != NULL)
    {
        
        thePages = [theSelection pages];
        
        thePage = (PDFPage *)(thePages.firstObject ?: self.currentPage); // a selection may have no page
        
        theBounds = [theSelection boundsForPage: thePage];
        
        theBounds.size.width = 20.0; theBounds.size.height = 20.0;
    }
    
    else
    {
        thePage = self.currentPage;
        theBounds.origin.x = 200; theBounds.origin.y = 200;
        theBounds.size.width = 20.00; theBounds.size.height = 20.0;
     }
    
       
        theAnnotation = [[PDFAnnotation alloc] initWithBounds:theBounds forType:PDFAnnotationSubtypeText withProperties:nil];
        [theAnnotation setIconType:0];
       // [theAnnotation setContents: @"Goodbye, world!"];
        [theAnnotation setColor: [NSColor greenColor]];
        //if  (theAnnotation.popup.shouldDisplay)
        //    NSLog(@"yes, should display");
        [self delete: theAnnotation.popup];
        
        [thePage  addAnnotation: theAnnotation];
        [self noteAnnotationEdit];
        [thePage removeAnnotation: theAnnotation.popup];
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
}
*/
        
- (BOOL) isArrow: (PDFAnnotation *)theAnnotation
{
    NSString    *theType;
    
    theType = theAnnotation.type;
    theType = theType.length > 0 ? [@"/" stringByAppendingString: theType] : @""; // an annotation without a type, or none
    return [theType isEqualToString: PDFAnnotationSubtypeLine];
}

- (BOOL) isPopup: (PDFAnnotation *) theAnnotation
{
    NSString    *theType;
    
    theType = _activeAnnotation.type;
    theType = theType.length > 0 ? [@"/" stringByAppendingString: theType] : @""; // an annotation without a type, or none
    return [theType isEqualToString: PDFAnnotationSubtypeText];
}

// PDFKit does not draw a closed Popup annotation: a note's closed popup (as other apps write it,
// after the other annotations) is not seen, so it is not clicked or moved to with Tab either.
// An open popup is drawn, and is clicked as any other annotation.
- (BOOL) annotationCanBeSelected: (PDFAnnotation *) theAnnotation
{
    return TSAnnotationIsShown(theAnnotation) && (! [theAnnotation.type isEqualToString: @"Popup"] || theAnnotation.isOpen);
}

- (BOOL) isTextLine: (PDFAnnotation *) theAnnotation
{
    NSString    *theType;
    
    theType = _activeAnnotation.type;
    theType = theType.length > 0 ? [@"/" stringByAppendingString: theType] : @""; // an annotation without a type, or none
    return (([theType isEqualToString: PDFAnnotationSubtypeHighlight]) ||
            ([theType isEqualToString: PDFAnnotationSubtypeStrikeOut]) ||
            ([theType isEqualToString: PDFAnnotationSubtypeUnderline]));
}

// A mark of another application may have several lines, each of a length of its own. It is moved, but not
// resized, as that would make one box of them.
- (BOOL) marksSeveralLines: (PDFAnnotation *) theAnnotation
{
    return [self isTextLine: theAnnotation] && theAnnotation.quadrilateralPoints.count > 4;
}

- (BOOL) isCircleOrSquare: (PDFAnnotation *) theAnnotation
{
    NSString    *theType;
    
    theType = _activeAnnotation.type;
    theType = theType.length > 0 ? [@"/" stringByAppendingString: theType] : @""; // an annotation without a type, or none
    return (([theType isEqualToString: PDFAnnotationSubtypeCircle]) || ([theType isEqualToString: PDFAnnotationSubtypeSquare]));
}

// Note: The arrow annotation will be treated in a special way. The bounds rect for this
// annotation always has origin at the start of the arrow and opposite vertex at the end
// of the arrow. In this case only, we allow bounds.size.width and bounds.size.height to
// be positive or negative. Below are two procedures useful for dealing with arrow annotations.

- (NSRect) lineEndRectFromBounds: (NSRect)bounds
{
    NSPoint originPoint, endPoint;
    NSRect  theRect;
    
    originPoint = bounds.origin;
    endPoint.x = originPoint.x + bounds.size.width;
    endPoint.y = originPoint.y + bounds.size.height;
    theRect.origin.x = endPoint.x - 8;
    theRect.origin.y = endPoint.y - 8;
    theRect.size.width = 16;
    theRect.size.height = 16;

    return theRect;
}


// Whether a point is at one of the ends of the selected arrow, and at which: the nearer one of a short arrow.
- (BOOL) selectedArrowHasEndAtPoint: (NSPoint)point isStart: (BOOL *)isStart
{
    if (_activeAnnotation == NULL || ! [self isArrow: _activeAnnotation])
        return NO;
    NSRect  bounds = [_activeAnnotation bounds];
    NSRect  startRect = NSMakeRect(bounds.origin.x - 8, bounds.origin.y - 8, 16, 16);
    BOOL    atStart = NSPointInRect(point, startRect);
    BOOL    atEnd = NSPointInRect(point, [self lineEndRectFromBounds: bounds]);
    
    if (atStart && atEnd)
        atStart = hypot(point.x - bounds.origin.x, point.y - bounds.origin.y)
            < hypot(point.x - bounds.origin.x - bounds.size.width, point.y - bounds.origin.y - bounds.size.height);
    *isStart = atStart;
    return atStart || atEnd;
}

- (NSRect) lineEndRectFromBoundsRestricted: (NSRect)bounds
{
    NSPoint originPoint, endPoint;
    NSRect  theRect;
    
    originPoint = bounds.origin;
    endPoint.x = originPoint.x + bounds.size.width;
    endPoint.y = originPoint.y + bounds.size.height;
    theRect.origin.x = endPoint.x - 8;
    theRect.origin.y = endPoint.y - 8;
    theRect.size.width = 8;
    theRect.size.height = 8;
    
    
    if ((bounds.size.width >= 0) && (bounds.size.height >= 0))
    {
        theRect.origin.x = endPoint.x - 8;
        theRect.origin.y = endPoint.y - 8;
    }
    else if ((bounds.size.width >= 0) && (bounds.size.height < 0))
    {
        theRect.origin.x = endPoint.x - 8;
        theRect.origin.y = endPoint.y ;
    }
    else if ((bounds.size.width < 0) && (bounds.size.height >= 0))
    {
        theRect.origin.x = endPoint.x ;
        theRect.origin.y = endPoint.y - 8;
    }
    else if ((bounds.size.width < 0) && (bounds.size.height < 0))
    {
        theRect.origin.x = endPoint.x ;
        theRect.origin.y = endPoint.y ;
    }
    
    
    return theRect;
}



- (BOOL) specialPointInRect: (NSPoint)point : (NSRect)bounds
{
    BOOL xOK, yOK;
    float a, b, x, y;
    
    xOK = NO; yOK = NO;
    x = point.x - bounds.origin.x;
    y = point.y - bounds.origin.y;
    a = bounds.size.width;
    b = bounds.size.height;
    
    if (((a <= x) && (x <= 0)) || ((0 <= x) && (x <= a)))
        xOK = YES;
    if (((b <= y) && (y <= 0)) || ((0 <= y) && (y <= b)))
        yOK = YES;
    if (xOK && yOK)
        return YES;
    else
        return NO;
}



    
- (void) setEditMode: (id)sender
{
    [self.myDocument setAnnotationEditMode: YES ofPart: self];
}

- (void) removeStreams: (id)sender
{
    if (! [self annotationEditAllowed])
        return;
    // The annotations of this PDF leave the history: a drag going on is not recorded, only ended.
    for (MyPDFKitView *part in [self annotationParts])
        [part cancelAnnotationDrag];
    // Walk array of annotations.
      NSArray           *annotations;
      NSUInteger        annotCount;
      NSUInteger        i;
      PDFPage           *thePage;
      PDFAnnotation     *theAnnotation;
      
      thePage = self.currentPage;
      annotations = [thePage annotations];
      annotCount = [annotations count];
      for (i = 0; i < annotCount; i++)
      {
          theAnnotation = [annotations objectAtIndex: i];
          [theAnnotation removeAllAppearanceStreams];
      }
      if (annotCount > 0)
      {
          TSAnnotationNoteEdit([self document]);
          [self annotationAppearanceChanged: [annotations firstObject]];
          [self drawAnnotationsInEveryPartSoon: annotations];
          // The streams cannot be brought back: Undo and Redo of the annotations before would not
          // give them as they were.
          TSAnnotationHistoryForget([self annotationUndoManager], [self document]);
      }

    
    [self setNeedsDisplay: YES];
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
}

- (void) setRunMode: (id)sender
{
    [self.myDocument setAnnotationEditMode: NO ofPart: self];
}

// Puts this part of the Preview in or out of edit mode; the other part keeps its own.
// The document calls it; see -[TSDocument setAnnotationEditMode:ofPart:].
- (void) applyAnnotationEditMode: (BOOL)edit
{
    if (_editMode == edit)
        return;
    
    _editMode = edit;
    
    if (! _editMode)
    {
        // The mouse may still be down on an annotation (Close Window with the keyboard): the drag
        // so far is one action, and the mouse going up later does nothing.
        [self endAnnotationDrag];
        _mouseDownInAnnotation = NO;
        _dragging = NO;
        [self deSelectAll];
    }
    
    [self setNeedsDisplay: YES];
}

- (BOOL) annotationEditMode
{
    return _editMode;
}

// The annotation selected for editing in this part, or nil.
- (PDFAnnotation *) selectedAnnotationForEditing
{
    return _activeAnnotation;
}


static NSRect RectPlusScale (NSRect aRect, float scale)
{
    float        maxX;
    float        maxY;
    NSPoint        origin;
    
    // Determine edges.
    maxX = ceilf(aRect.origin.x + aRect.size.width) + scale;
    maxY = ceilf(aRect.origin.y + aRect.size.height) + scale;
    origin.x = floorf(aRect.origin.x) - scale;
    origin.y = floorf(aRect.origin.y) - scale;
    
    return NSMakeRect(origin.x, origin.y, maxX - origin.x, maxY - origin.y);
}


// Annotation toolbar › Save Annotations…. With All Pages the PDF is saved: it is no longer
// unsaved (Issue #92). Otherwise the pages with annotations are exported, and the PDF stays
// unsaved. The edit mode and the selection stay as they are, whatever happens.
- (void) saveAnnotations: (id)sender
{
    PDFDocument *model = [self document];
    if (model == nil || [self.myDocument fileURL] == nil)
        return;
    if (TSAnnotationIsBusy(model)) {
        NSBeep();
        return;
    }
    // The text being edited goes into the annotation before anything is saved.
    [self.myDocument annotationsWillBeSaved];
    BOOL allPages = self.myDocument.annotationSaveAllPages;
    PDFDocument *output = model;
    if (! allPages) {
        annotationsFound = NO;
        output = [self constructOutput];
        if (! annotationsFound) {
            NSAlert *alert = [[NSAlert alloc] init];
            [alert addButtonWithTitle:NSLocalizedString(@"OK", @"OK")];
            [alert setMessageText:NSLocalizedString(@"PDF File Has No Annotations",@"PDF File Has No Annotations")];
            [alert setAlertStyle:NSAlertStyleInformational];
            [alert runModal];
            return;
        }
    }
    [self.myDocument saveAnnotationsOfModel: model output: output allPages: allPages];
}


- (PDFDocument *)constructOutput
{
    BOOL pagesExist, desiredType;
    pagesExist = NO;
    
    PDFDocument *originalDocument = self.document;
    PDFDocument *modifiedDocument = [[PDFDocument alloc] init];
    
    for (NSInteger i = 0; i < [originalDocument pageCount]; i++) {
        PDFPage *originalPage = [originalDocument pageAtIndex:i];
        NSArray<PDFAnnotation *> *annotations = [originalPage annotations];
        NSArray<PDFAnnotation *> *copiedAnnotations = [annotations copy];
        // Check if the page contains annotations
        if (annotations.count > 0) {
            desiredType = NO;
            for (NSInteger j = 0; j < annotations.count; j++)
            {
                // The annotations the list in the drawer shows, ink and stamps of other applications included.
                if (TSAnnotationIsListed(annotations[j]))
                {
                    desiredType = YES;
                    pagesExist = YES;
                }
              }
            
             if (desiredType)
            {
                
                // If annotations exist, add the page to the modified document
                // Oct 17,2024; Koch; the line below fixes doubling annotations when selected pages are saved
                PDFPage *copiedPage = [originalPage copy]; // [originalPage copy];
               
               for (PDFAnnotation *annotation in copiedAnnotations)
                    [copiedPage removeAnnotation: annotation];
                    
                // Optionally, you can copy the annotations if needed
                // Oct 17, 2024; Koch; omit next three lines
                
              //  for (PDFAnnotation *annotation in annotations) {
              //       PDFAnnotation *copiedAnnotation = [annotation copy];
              //       [copiedPage addAnnotation:copiedAnnotation];
                  //  theType = annotation.type;
                  //  if (([theType isEqualToString: @"StrikeOut"]) ||
                  //      ([theType isEqualToString: @"Highlight"]) ||
                  //      ([theType isEqualToString: @"Underline"]))
                  //      [originalPage removeAnnotation: annotation];
              //   }
              
                [modifiedDocument insertPage:copiedPage atIndex:[modifiedDocument pageCount]];
                annotationsFound = YES;
               
            }
        }
    }
          
    if (pagesExist)
        return modifiedDocument;
    else
        return self.document;
}

/*

- (PDFDocument *)constructOutputSecond
{
    BOOL pagesExist, desiredType;
    NSString    *theType;
    pagesExist = NO;
    NSString    *theLabel;
    
    PDFDocument *originalDocument = self.document;
    PDFDocument *modifiedDocument = [[PDFDocument alloc] init];
    
    for (NSInteger i = 0; i < [originalDocument pageCount]; i++) {
        PDFPage *originalPage = [originalDocument pageAtIndex:i];
        NSArray<PDFAnnotation *> *annotations = [originalPage annotations];
        NSArray<PDFAnnotation *> *copiedAnnotations = [annotations copy];
        // Check if the page contains annotations
        if (annotations.count > 0) {
            desiredType = NO;
            for (NSInteger j = 0; j < annotations.count; j++)
            {
                theType = annotations[j].type;
                 if (([theType isEqualToString: @"StrikeOut"]) ||
                    ([theType isEqualToString: @"Highlight"]) ||
                    ([theType isEqualToString: @"Underline"]) ||
                    ([theType isEqualToString: @"Circle"]) ||
                    ([theType isEqualToString: @"Square"]) ||
                    ([theType isEqualToString: @"Line"])||
                    ([theType isEqualToString: @"FreeText"]) ||
                    ([theType isEqualToString: @"Text"]))
                {
                    desiredType = YES;
                    pagesExist = YES;
                }
              }
            
             if (desiredType)
            {
                
                // If annotations exist, add the page to the modified document
                // Oct 17,2024; Koch; the line below fixes doubling annotations when selected pages are saved
                PDFPage *copiedPage = [originalPage copy]; // [originalPage copy];
                
                for (PDFAnnotation *annotation in copiedAnnotations)
                    [copiedPage removeAnnotation: annotation];
                    
                // Optionally, you can copy the annotations if needed
                // Oct 17, 2024; Koch; omit next three lines
                
                for (PDFAnnotation *annotation in annotations) {
                     PDFAnnotation *copiedAnnotation = [annotation copy];
                     [copiedPage addAnnotation:copiedAnnotation];
                    theType = annotation.type;
                    if (([theType isEqualToString: @"StrikeOut"]) ||
                        ([theType isEqualToString: @"Highlight"]) ||
                        ([theType isEqualToString: @"Underline"]))
                        [originalPage removeAnnotation: annotation];
                 }
                
                [modifiedDocument insertPage:copiedPage atIndex:[modifiedDocument pageCount]];
            }
        }
    }
          
    if (pagesExist)
        return modifiedDocument;
    else
        return self.document;
}

- (PDFDocument *)constructOutputOld
{
    BOOL pagesExist, desiredType;
    NSString    *theType;
    pagesExist = NO;
    NSString    *theLabel;
    
    PDFDocument *originalDocument = self.document;
    PDFDocument *modifiedDocument = [[PDFDocument alloc] init];
    
    for (NSInteger i = 0; i < [originalDocument pageCount]; i++) {
        PDFPage *originalPage = [originalDocument pageAtIndex:i];
        NSArray<PDFAnnotation *> *annotations = [originalPage annotations];
        
        // Check if the page contains annotations
        if (annotations.count > 0) {
            desiredType = NO;
            for (NSInteger j = 0; j < annotations.count; j++)
            {
                theType = annotations[j].type;
                 if (([theType isEqualToString: @"StrikeOut"]) ||
                    ([theType isEqualToString: @"Highlight"]) ||
                    ([theType isEqualToString: @"Underline"]) ||
                    ([theType isEqualToString: @"Circle"]) ||
                    ([theType isEqualToString: @"Square"]) ||
                    ([theType isEqualToString: @"Line"])||
                    ([theType isEqualToString: @"FreeText"]) ||
                    ([theType isEqualToString: @"Text"]))
                {
                    desiredType = YES;
                    pagesExist = YES;
                }
              }
            
             if (desiredType)
            {
                
                // If annotations exist, add the page to the modified document
                // Oct 17,2024; Koch; the line below fixes doubling annotations when selected pages are saved
                PDFPage *copiedPage = originalPage; // [originalPage copy];
                
                // Optionally, you can copy the annotations if needed
                // Oct 17, 2024; Koch; omit next three lines
                
               //  for (PDFAnnotation *annotation in annotations) {
               //     PDFAnnotation *copiedAnnotation = [annotation copy];
               //     [copiedPage addAnnotation:copiedAnnotation];
               // }
                
                [modifiedDocument insertPage:copiedPage atIndex:[modifiedDocument pageCount]];
            }
        }
    }
          
    if (pagesExist)
        return modifiedDocument;
    else
        return self.document;
}
*/


/*
// --------------------------------------------------- printDocument

- (void) printDocument: (id) sender
{
    // Pass to PDF view.
    [self printWithInfo: [[[[self window] windowController] document] printInfo] autoRotate: YES];
}
 
*/



- (BOOL) annotationDrawPage: (PDFPage *)page
{
    
    // Let PDFView do most of the hard work.
   //  [super drawPage: pdfPage];
    
    // Skip out unless we are in 'edit mode'.
    if (_editMode == NO)
        return NO;
    
    // Save.
    [NSGraphicsContext saveGraphicsState];
    
    // Tranform.
    [self transformContextForPage: page];
    
    // Frame all annotations in gray.
    [[NSColor colorWithDeviceRed: 0.0 green: 0.0 blue: 0.0 alpha: 0.3] set];
    
    // Walk array of annotations.
   // for (i = 0; i < annotCount; i++)
   //     NSFrameRectWithWidthUsingOperation([[annotations objectAtIndex: i] bounds], 1.0, NSCompositingOperationSourceOver);
    
    // Handle the selected annotation.
    if ((_activeAnnotation) && ([_activeAnnotation page] == page))
    {
        NSRect            bounds;
        NSBezierPath    *path;
        
      
        bounds = [_activeAnnotation bounds];
        path = [NSBezierPath bezierPathWithRect: bounds];
        [path setLineJoinStyle: NSRoundLineJoinStyle];
        [[NSColor colorWithDeviceRed: 1.0 green: 0.0 blue: 0.0 alpha: 0.1] set];
        [path fill];
        [[NSColor redColor] set];
        [path stroke];
            
        // Draw resize handle.
        if ((! [self isPopup: _activeAnnotation]) && (!  [self isArrow: _activeAnnotation]) && ! [self marksSeveralLines: _activeAnnotation])
            NSRectFill(NSIntegralRect([self resizeThumbForRectSmall: bounds rotation: [page rotation]]));
        
        
        if ([self isArrow: _activeAnnotation])
        { ;
              //  [[NSColor redColor] set];
              //  NSRectFill([self lineEndRectFromBoundsRestricted: [_activeAnnotation bounds]]);
         // NSRectFill([self lineEndRectFromBounds: [_activeAnnotation bounds]]);
            }
        
     }
    
    // Restore.
    [NSGraphicsContext restoreGraphicsState];

    return NO;
}


// --------------------------------------------------------------------------------------------- transformContextForPage

- (void) transformContextForPage: (PDFPage *) page
{
    NSAffineTransform   *transform;
    NSRect              boxRect;
    NSInteger           rotation;
    
    // Identity.
    transform = [NSAffineTransform transform];
    
    // Bounds for page.
    boxRect = [page boundsForBox: [self displayBox]];
    
    // Handle rotation.
    rotation = [page rotation];
    switch (rotation)
    {
        case 90:
        [transform rotateByDegrees: -90];
        [transform translateXBy: -boxRect.size.width yBy: 0.0];
        break;
        
        case 180:
        [transform rotateByDegrees: 180];
       // [transform translateXBy: -boxRect.size.height yBy: -boxRect.size.width];
        [transform translateXBy: -boxRect.size.width yBy: -boxRect.size.height];
        break;
        
        case 270:
        [transform rotateByDegrees: 90];
        [transform translateXBy: 0.0 yBy: -boxRect.size.height];
        break;
    }
    
    // Origin.
    [transform translateXBy: -boxRect.origin.x yBy: -boxRect.origin.y];
    
    // Concatenate.
    [transform concat];
}

// ---------------------------------------------------------------------------------------------------- selectAnnotation

- (void) selectAnnotation: (PDFAnnotation *) annotation
{
    // Deselect old annotation when appropriate.
    if ((_activeAnnotation != NULL) && (_activeAnnotation != annotation))
    {

        if ([self isArrow: _activeAnnotation])
            [self normalizeArrowAnnotation: _activeAnnotation];
        
        [self setNeedsDisplayInRect: RectPlusScale([self convertRect: [_activeAnnotation bounds]
                fromPage: [_activeAnnotation page]], [self scaleFactor])];
    }
    
    // Assign.
    _activeAnnotation = annotation;
    
    // Display in panel.
//    [[AnnotationPanel sharedAnnotationPanel] setAnnotation: _activeAnnotation];
    
    if (_activeAnnotation)
    {
        if ([self isArrow: _activeAnnotation])
            [self specializeArrowAnnotation: _activeAnnotation];
        
        // Old (current) annotation location.
        _wasBounds = [_activeAnnotation bounds];
        _wasPoint = _wasBounds.origin;
        _wasPoint.x = _wasPoint.x + _wasBounds.size.width;
        _wasPoint.y =  _wasPoint.y + _wasBounds.size.height;
        
        // Force redisplay.
        [self setNeedsDisplayInRect: RectPlusScale([self convertRect: [_activeAnnotation bounds]
                fromPage: [_activeAnnotation page]], [self scaleFactor])];
    }
}


- (void)deSelectAll
{
   if (_activeAnnotation)
   {
       [self setNeedsDisplayInRect: [self convertRect: [_activeAnnotation bounds]
                                             fromPage: [_activeAnnotation page]]];
       _activeAnnotation = NULL;
   }
    
}

// --------------------------------------------------------------------------------------------------- annotationChanged

- (void) annotationChanged
{
    // NOP.
    if (_activeAnnotation == NULL)
        return;
    
    // Get bounds.
    NSRect bounds = [_activeAnnotation bounds];
    
    
    // Handle line start and end points.
    if ([self isArrow: _activeAnnotation])
    {
        //PDFBorder    *border = [_activeAnnotation border];
        
     }

    // One that is only moved takes its corners along.
    else if ([self isTextLine: _activeAnnotation] && _resizing)
    {
        if (_dragLook != nil && NSEqualRects(bounds, _dragLook.bounds))
            [_activeAnnotation setQuadrilateralPoints: _dragLook.quadrilateralPoints];
        else
        [_activeAnnotation setQuadrilateralPoints: [NSArray arrayWithObjects:
                [NSValue valueWithPoint: NSMakePoint(0.0, bounds.size.height)],
                [NSValue valueWithPoint: NSMakePoint(bounds.size.width, bounds.size.height)],
                [NSValue valueWithPoint: NSMakePoint(0.0, 0.0)],
                [NSValue valueWithPoint: NSMakePoint(bounds.size.width, 0.0)],
                NULL]];
    }
    TSContentWidthNoteAnnotationChange(_activeAnnotation.page.document);
}

// --------------------------------------------------------------------------------------------------------- setEditMode


#pragma mark -------- event overrides



// Whether an annotation takes the click on what lies under it: a link, a field of a form, or a text with a background.
static BOOL TSAnnotationCovers(PDFAnnotation *annotation)
{
    NSString *type = [annotation type];
    if ([type isEqualToString: @"Link"] || [type isEqualToString: @"Widget"])
        return YES;
    return [type isEqualToString: @"FreeText"] && [[annotation color] alphaComponent] > 0;
}

// The note whose icon is at a point of the view, or nil: the one drawn last where some overlap.
- (PDFAnnotation *) noteAtPoint: (NSPoint)point
{
    PDFPage *page = [self pageForPoint: point nearest: NO];
    if (page == nil)
        return nil;
    NSPoint pagePoint = [self convertPoint: point toPage: page];
    for (PDFAnnotation *annotation in [[page annotations] reverseObjectEnumerator])
    {
        if (! NSPointInRect(pagePoint, [annotation bounds]) || ! [self annotationCanBeSelected: annotation])
            continue;
        if ([TSAnnotationTextPopover isNote: annotation])
            return annotation;
        if (TSAnnotationCovers(annotation))
            return nil;
    }
    return nil;
}

static BOOL TSIsCommentIcon(NSView *view)
{
    return [view isKindOfClass: [NSImageView class]] && [NSBundle bundleForClass: [view class]] == [NSBundle bundleForClass: [PDFView class]];
}

// PDFKit's icon of a commented highlight, underline or strikethrough at a point of the view, or
// nil: an image view of PDFKit's own, unlike those of TeXShop's previews of links.
- (NSImageView *) commentIconAtPoint: (NSPoint)point
{
    NSView *icon = [super hitTest: [self convertPoint: point toView: [self superview]]];
    return TSIsCommentIcon(icon) ? (NSImageView *)icon : nil;
}

// The annotation an icon belongs to, or nil where that cannot be told. PDFKit has the icons of a
// page in the order of its annotations, and leaves an icon where it was when its annotation is
// moved; so the place tells only where there are not as many icons as comments, and only for an
// icon and a comment that have no other there.
- (PDFAnnotation *) commentOfIcon: (NSImageView *)icon
{
    // The icon may be beyond the edge of its page: the view it is on is the page's.
    NSView *sheet = [icon superview];
    PDFPage *page = [self pageForPoint: [self convertPoint: NSMakePoint(NSMidX([sheet bounds]), NSMidY([sheet bounds])) fromView: sheet] nearest: YES];
    if (page == nil)
        return nil;
    NSArray<PDFAnnotation *> *comments = [TSAnnotationTextPopover commentsOfIconsOnPage: page];
    NSMutableArray<NSView *> *icons = [NSMutableArray array];
    for (NSView *view in [sheet subviews])
    {
        if (TSIsCommentIcon(view))
            [icons addObject: view];
    }
    NSRect place = [self convertRect: [icon convertRect: [icon bounds] toView: self] toPage: page];
    CGFloat (^distanceOf)(PDFAnnotation *) = ^CGFloat(PDFAnnotation *comment) {
        NSRect expected = [TSAnnotationTextPopover iconPlaceOf: comment];
        return hypot(NSMinX(place) - NSMinX(expected), NSMinY(place) - NSMinY(expected));
    };
    if ([icons count] == [comments count])
    {
        PDFAnnotation *inOrder = comments[[icons indexOfObjectIdenticalTo: icon]];
        if (distanceOf(inOrder) <= 3)
            return inOrder;
        // It was moved, unless the icon is just where another has its own: then neither is sure.
        for (PDFAnnotation *annotation in comments)
        {
            if (annotation != inOrder && distanceOf(annotation) <= 0.5)
                return nil;
        }
        return inOrder;
    }

    PDFAnnotation *found = nil;
    for (PDFAnnotation *annotation in comments)
    {
        if (distanceOf(annotation) > 3)
            continue;
        if (found != nil && found != annotation)
            return nil;
        found = annotation;
    }
    if (found == nil)
        return nil;
    NSRect expected = [TSAnnotationTextPopover iconPlaceOf: found];
    for (NSView *other in icons)
    {
        NSRect otherPlace = [self convertRect: [other convertRect: [other bounds] toView: self] toPage: page];
        BOOL there = hypot(NSMinX(otherPlace) - NSMinX(expected), NSMinY(otherPlace) - NSMinY(expected)) <= 3;
        // The two icons of a comment with a popup are at the same place.
        if (there && hypot(NSMinX(otherPlace) - NSMinX(place), NSMinY(otherPlace) - NSMinY(place)) > 0.01)
            return nil;
    }
    return found;
}

// PDFKit's icon of a comment would open PDFKit's own view of the text: the click comes here instead.
- (NSView *) hitTest: (NSPoint)point
{
    if ([self commentIconAtPoint: [self convertPoint: point fromView: [self superview]]] != nil)
        return self;
    return [super hitTest: point];
}

// PDFKit would open its own small view of a note on a click, and on an Option-click in edit mode.
// The click is taken here instead, so that view never opens, and the note opens when the mouse
// goes up. YES if the mouse went down on such a note.
- (BOOL)noteMouseDown: (NSEvent *)theEvent
{
    _pressedNote = nil;
    _pressedOnIcon = NO;
    if ([[self document] isLocked])
        return NO;
    // Command syncs with the source, and Control opens the contextual menu.
    if ([theEvent modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagControl))
        return NO;
    NSPoint point = [self convertPoint: [theEvent locationInWindow] fromView: nil];
    NSImageView *icon = [self commentIconAtPoint: point];
    PDFAnnotation *note = icon != nil ? [self commentOfIcon: icon] : [self noteAtPoint: point];
    if (note == nil)
        return NO;
    // In edit mode a click selects and moves the note, as any other annotation. The icon of a
    // comment cannot be moved, and a click opens it.
    if (_editMode && icon == nil && ! ([theEvent modifierFlags] & NSEventModifierFlagOption))
        return NO;
    // PDFKit has an icon also for a hidden annotation, which is not selected.
    if (_editMode && ! [self annotationCanBeSelected: note])
        return NO;
    _pressedOnIcon = icon != nil;
    _pressedNote = note;
    // The second click of a double click leaves the note as the first one did, open or closed.
    _pressedNoteWasOpen = [theEvent clickCount] > 1 || [self.myDocument annotationNoteIsOpen: note];
    if (_editMode)
    {
        [self endAnnotationDrag];
        _mouseDownInAnnotation = NO;
        [self selectAnnotation: note];
    }
    return YES;
}

- (BOOL)noteMouseUp: (NSEvent *)theEvent
{
    PDFAnnotation *note = _pressedNote;
    if (note == nil)
        return NO;
    _pressedNote = nil;
    NSPoint point = [self convertPoint: [theEvent locationInWindow] fromView: nil];
    NSImageView *icon = [self commentIconAtPoint: point];
    // PDFKit may have made the icon again meanwhile, as in a split Preview when the text being
    // written goes into its annotation.
    BOOL releasedOnIt = _pressedOnIcon ? icon != nil && [self commentOfIcon: icon] == note : icon == nil && [self noteAtPoint: point] == note;
    _pressedOnIcon = NO;
    if (_pressedNoteWasOpen || ! releasedOnIt)
        return YES;
    if (_editMode)
        [self.myDocument editAnnotationText: self];
    else
        [self.myDocument showAnnotationNote: note inView: self];
    return YES;
}

- (BOOL)annotationMouseDown: (NSEvent *)theEvent
{
    PDFPage            *activePage;
    PDFAnnotation    *newActiveAnnotation = NULL;
    NSArray            *annotations;
    NSInteger       numAnnotations, i;
    NSPoint            pagePoint;
    BOOL            optionPressed;
    NSUInteger     modifiers;
    
   // _rejectDrag = NO;
   // NSLog(@"mouse Down");
    
    modifiers = ([NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask);
    optionPressed = (modifiers == NSEventModifierFlagOption);
    
    if (optionPressed)
        return NO;
    
    // Defer to super for locked PDF or if not in 'edit mode'.
    if (([[self document] isLocked]) || (_editMode == NO))
    {
        return NO;
    }
    
    // A new press: nothing is left of an earlier drag.
    [self endAnnotationDrag];
    _mouseDownInAnnotation = NO;
    
    // Mouse in display view coordinates.
    _mouseDownLoc = [self convertPoint: [theEvent locationInWindow] fromView: NULL];
    
    // Page we're on.
    activePage = [self pageForPoint: _mouseDownLoc nearest: YES];
    
    // Get mouse in "page space".
    pagePoint = [self convertPoint: _mouseDownLoc toPage: activePage];
    
    // Hit test for annotation.
    annotations = [activePage annotations];
    numAnnotations = [annotations count];
    if (numAnnotations == 0)
    {
        // A selection left on another page, or on one taken off in the other part, goes.
        [self selectAnnotation: NULL];
        _dragLook = nil;
        _dragAnnotation = nil;
        return NO;
    }
    
    newActiveAnnotation = NULL;
    
    // From the top: the annotation drawn last is the one seen and clicked. New annotations are
    // placed in the same spot, so one may lie hidden under another.
    BOOL atStart = NO;
    // The ends of the selected arrow come first, also just outside its frame.
    if ([_activeAnnotation page] == activePage && [annotations containsObject: _activeAnnotation]
        && [self annotationCanBeSelected: _activeAnnotation] && [self selectedArrowHasEndAtPoint: pagePoint isStart: &atStart])
        newActiveAnnotation = _activeAnnotation;
    for (i = numAnnotations - 1; newActiveAnnotation == NULL && i >= 0; i--)
    {
        NSRect        annotationBounds;
        
        if (! [self annotationCanBeSelected: [annotations objectAtIndex: i]])
            continue;
        // Hit test annotation.
        annotationBounds = [[annotations objectAtIndex: i] bounds];
       // if (NSPointInRect(pagePoint, annotationBounds))
         if ([self specialPointInRect: pagePoint : annotationBounds])
            
        {
             
            newActiveAnnotation = [annotations objectAtIndex: i];
            
            // Update font panel.
            [self reflectFont];
            break;
        }
    }
    
   // if (newActiveAnnotation == NULL)
   //     return NO;
    
    // Select annotation.
    [self selectAnnotation: newActiveAnnotation];
    
    if (_activeAnnotation == NULL)
    {
        _dragLook = nil;
        _dragAnnotation = nil;
        return NO;
    }
    else
    {
        _mouseDownInAnnotation = YES;
        // Remember click point relative to annotation origin, which for an arrow is its start once it is selected.
        _clickDelta.x = pagePoint.x - _wasBounds.origin.x;
        _clickDelta.y = pagePoint.y - _wasBounds.origin.y;
        // The drag is one action, of this annotation, whatever is selected when it ends.
        _dragAnnotation = _activeAnnotation;
        _dragLook = [TSAnnotationLook lookOfAnnotation: _activeAnnotation];
        _dragContent = TSAnnotationContent([self document]);
        _dragEditContent = _dragContent;
        // Selecting is allowed; moving and resizing are not while the PDF may not be edited.
        if (! TSAnnotationEditingAllowed([self document]))
            NSBeep();
        
        // Hit-test for resize box.
        

        if ([self isPopup: _activeAnnotation] || [self marksSeveralLines: _activeAnnotation])
            _resizing = NO;
        
        else if ([self isArrow: _activeAnnotation])
        {
            _resizing = [self selectedArrowHasEndAtPoint: pagePoint isStart: &atStart];
            _resizeLineUsingStart = atStart;
        }
         
        else
         
            _resizing = NSPointInRect(pagePoint, [self resizeThumbForRect: _wasBounds
                rotation: [[_activeAnnotation page] rotation]]);
        
        return YES;
    }
    

}



// -------------------------------------------------------------------------------------------------------- mouseDragged

- (BOOL) annotationMouseDragged: (NSEvent *)theEvent
{
    // Defer to super for locked PDF or if not in 'edit mode'.
    if (([[self document] isLocked]) || (_editMode == NO))
    {
        // _rejectDrag = NO;
        return NO;
    }
    
    BOOL dragStarts = ! _dragging;
    _dragging = YES;
    
    // The drag was ended before the mouse went up (Delete, Tab, a change of the annotation's
    // text): the rest of it moves nothing.
    if (_mouseDownInAnnotation && (_dragLook == nil || _activeAnnotation == nil || _activeAnnotation != _dragAnnotation
                                   || [[_dragAnnotation page] document] != [self document]))
        return YES;
    // The annotation is seen moving in the part it is dragged in. The other part draws what changed
    // just before, and not in the middle of the drag.
    if (dragStarts && _mouseDownInAnnotation && [self onePartDrawsChanges])
    {
        [self drawAnnotations: [self takeAnnotationsToDraw] inEveryPartShowing: [self document]];
    }
    
    // Handle link-edit mode.
    if (_mouseDownInAnnotation && ! TSAnnotationEditingAllowed([self document]))
        return YES;
    if (_mouseDownInAnnotation)
    {
        NSRect        newBounds;
        NSRect        currentBounds;
        NSRect        dirtyRect;
        NSPoint        mouseLoc;
        NSPoint        endPt;
        NSPoint        newEnd, theEndPoint;
        BOOL           optionPressed;
        NSUInteger     modifiers;
        
        /*
        if //((NSColorPanel.sharedColorPanelExists) &&
         ([NSColorPanel dragColor: aColor withEvent: theEvent fromView: [NSColorPanel sharedColorPanel]])
        {
            //(@"got here");
            return NO;
        }
        */
            
            
        modifiers = ([NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask);
        optionPressed = (modifiers == NSEventModifierFlagOption);
                
        // Where is annotation now?
        currentBounds = [_activeAnnotation bounds];
        NSPoint wasEndPoint = [self isArrow: _activeAnnotation] ? [_activeAnnotation endPoint] : NSZeroPoint;
        
        // Mouse in display view coordinates.
        mouseLoc = [self convertPoint: [theEvent locationInWindow] fromView: NULL];
        
        // Convert end point to page space.
        endPt = [self convertPoint: mouseLoc toPage: [_activeAnnotation page]];
        
        if (_resizing)
        {
            NSPoint     startPoint;
            // Convert start point to page space.
            startPoint = [self convertPoint: _mouseDownLoc toPage: [_activeAnnotation page]];
            
            if ([self isArrow: _activeAnnotation])
            {
                CGFloat deltaX = endPt.x - startPoint.x, deltaY = endPt.y - startPoint.y;
                
                newBounds = _wasBounds;
                if (_resizeLineUsingStart)
                {
                    // The other end stays where it is.
                    newBounds.origin.x += deltaX;
                    newBounds.origin.y += deltaY;
                    deltaX = - deltaX;
                    deltaY = - deltaY;
                }
                newBounds.size.width += deltaX;
                newBounds.size.height += deltaY;
                theEndPoint.x = newBounds.size.width;
                theEndPoint.y = newBounds.size.height;
                [_activeAnnotation setEndPoint: theEndPoint];
            }
            else
            {
                
                
                // Resize the annotation.
                switch ([[_activeAnnotation page] rotation])
                {
                    case 0:
                        newBounds.origin.x = _wasBounds.origin.x;
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.origin.y = _wasBounds.origin.y;
                        else
                            newBounds.origin.y = _wasBounds.origin.y + (endPt.y - startPoint.y);
                        newBounds.size.width = _wasBounds.size.width + (endPt.x - startPoint.x);
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.size.height = _wasBounds.size.height;
                        else if (([self isCircleOrSquare: _activeAnnotation]) && (optionPressed))
                        {
                            newBounds.size.height = _wasBounds.size.height - (endPt.y - startPoint.y);
                            newBounds.size.width = newBounds.size.height;
                        }
                        else
                            newBounds.size.height = _wasBounds.size.height - (endPt.y - startPoint.y);
                        break;
                        
                    case 90:
                       // newBounds.origin.x = _wasBounds.origin.x;
                       // newBounds.origin.y = _wasBounds.origin.y;
                       // newBounds.size.width = _wasBounds.size.width + (endPt.x - startPoint.x);
                       // newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                       // break;
                        newBounds.origin.x = _wasBounds.origin.x;
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.origin.y = _wasBounds.origin.y;
                        else
                           // newBounds.origin.y = _wasBounds.origin.y + (endPt.y - startPoint.y);
                            newBounds.origin.y = _wasBounds.origin.y;
                        newBounds.size.width = _wasBounds.size.width + (endPt.x - startPoint.x);
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.size.height = _wasBounds.size.height;
                        else if (([self isCircleOrSquare: _activeAnnotation]) && (optionPressed))
                        {
                            newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                            newBounds.size.width = newBounds.size.height;
                        }
                        else
                            newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                        break;
                        
                    case 180:
                       // newBounds.origin.x = _wasBounds.origin.x + (endPt.x - startPoint.x);
                       // newBounds.origin.y = _wasBounds.origin.y;
                       // newBounds.size.width = _wasBounds.size.width - (endPt.x - startPoint.x);
                       // newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                       // break;
                        newBounds.origin.x = _wasBounds.origin.x + (endPt.x - startPoint.x);;
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.origin.y = _wasBounds.origin.y;
                        else
                            newBounds.origin.y = _wasBounds.origin.y;
                        
                        newBounds.size.width = _wasBounds.size.width - (endPt.x - startPoint.x);
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.size.height = _wasBounds.size.height;
                        else if (([self isCircleOrSquare: _activeAnnotation]) && (optionPressed))
                        {
                            newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                            newBounds.size.width = newBounds.size.height;
                        }
                        else
                            newBounds.size.height = _wasBounds.size.height + (endPt.y - startPoint.y);
                        break;
                        
                    case 270:
                        // newBounds.origin.x = _wasBounds.origin.x + (endPt.x - startPoint.x);
                        // newBounds.origin.y = _wasBounds.origin.y + (endPt.y - startPoint.y);
                        // newBounds.size.width = _wasBounds.size.width - (endPt.x - startPoint.x);
                        // newBounds.size.height = _wasBounds.size.height - (endPt.y - startPoint.y);
                        // break;
                        newBounds.origin.x = _wasBounds.origin.x + (endPt.x - startPoint.x);
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.origin.y = _wasBounds.origin.y;
                        else
                            newBounds.origin.y = _wasBounds.origin.y + (endPt.y - startPoint.y);
                        newBounds.size.width = _wasBounds.size.width - (endPt.x - startPoint.x);
                        if ([self isTextLine: _activeAnnotation])
                            newBounds.size.height = _wasBounds.size.height;
                        else if (([self isCircleOrSquare: _activeAnnotation]) && (optionPressed))
                        {
                            newBounds.size.height = _wasBounds.size.height - (endPt.y - startPoint.y);
                            newBounds.size.width = newBounds.size.height;
                        }
                        else
                            newBounds.size.height = _wasBounds.size.height - (endPt.y - startPoint.y);
                        break;
                }
                
                // Keep integer.
                if (! [self isArrow: _activeAnnotation])
                {
                    newBounds = NSIntegralRect(newBounds);
                    /*
                    if ([self isFreeText: _activeAnnotation])
                    {
                        theColor = [_activeAnnotation color];
                        [_activeAnnotation setColor: theColor];
                    }
                    */
                }
                else
                {
                    //newBounds = NSIntegralRect(newBounds);
                    newEnd.x = newBounds.size.width;
                    newEnd.y = newBounds.size.height;
                    [_activeAnnotation setEndPoint: newEnd];
                }
                [self annotationChanged];
                // /abbitatuibreturn YES;
            }
        }
            else
       //    {
       //     { // Snap back to initial location.
        //        newBounds = _wasBounds;
        //    }
       // }
        //else
        {
            // Move annotation.
            // Hit test, is mouse still within page bounds?
            if (NSPointInRect([self convertPoint: mouseLoc toPage: [_activeAnnotation page]],
                    [[_activeAnnotation page] boundsForBox: [self displayBox]]))
            {
                // Calculate new bounds for annotation.
                newBounds = currentBounds;
                newBounds.origin.x = roundf(endPt.x - _clickDelta.x);
                // A mark is not moved up or down, and not at all without being moved sideways.
                if ([self isTextLine: _activeAnnotation] && fabs(endPt.x - _clickDelta.x - _wasBounds.origin.x) < 0.01)
                    newBounds.origin.x = _wasBounds.origin.x;
                if (! [self isTextLine: _activeAnnotation])
                    newBounds.origin.y = roundf(endPt.y - _clickDelta.y);
            }
            else
            {
                // Snap back to initial location.
                newBounds = _wasBounds;
            }
        }
        
        // Change annotation's location.
        [_activeAnnotation setBounds: newBounds];
        
        // Call our method to handle updating annotation geometry.
        [self annotationChanged];
        if (! NSEqualRects(newBounds, currentBounds) ||
            ([self isArrow: _activeAnnotation] && ! NSEqualPoints([_activeAnnotation endPoint], wasEndPoint)))
        {
            [self noteAnnotationEdit];
            _dragEditContent = TSAnnotationContent([self document]);
        }
        
        // Force redraw.
        // The bounds of an arrow may have a negative or no width or height.
        dirtyRect = NSRectFromCGRect(CGRectUnion(NSRectToCGRect(currentBounds), NSRectToCGRect(newBounds)));
        [self setNeedsDisplayInRect:
                RectPlusScale([self convertRect: dirtyRect fromPage: [_activeAnnotation page]], [self scaleFactor])];
        return YES;
    }
    else
    {
        return NO;
    }

}


// ------------------------------------------------------------------------------------------------------------- mouseUp

- (BOOL) annotationMouseUp: (NSEvent *)theEvent
{
       // _rejectDrag = NO;
    
        // Defer to super for locked PDF or if not in 'edit mode'.
        if (([[self document] isLocked]) || (_editMode == NO))
        {
            [self endAnnotationDrag];
            _mouseDownInAnnotation = NO;
            _dragging = NO;
            return NO;
        }
        
        _dragging = NO;
        
        // Handle link-edit mode.
        if (_mouseDownInAnnotation)
        {
            _mouseDownInAnnotation = NO;
            // A double click opens the text of the annotation, unless it moved or resized it.
            BOOL opensText = [theEvent clickCount] == 2 && _dragAnnotation != nil && _dragAnnotation == _activeAnnotation
                && _dragEditContent == _dragContent && [TSAnnotationTextPopover canEditAnnotation: _activeAnnotation];
            [self endAnnotationDrag];
            if (opensText)
                [self.myDocument editAnnotationText: self];
            return YES;
        }
        else
        {
            return NO;
        }
 
}



// ------------------------------------------------------------------------------------------------------------- keyDown

- (BOOL)annotationKeyDown: (NSEvent *)theEvent // return YES if the event was handled and nothing more need be done
{
    unichar            oneChar;
    
    // Skip out if not in 'edit mode'.
    if (_editMode == NO)
        return NO;
    
    // Get the character from the keyDown event. A dead key (^ or ´ on German and French keyboards) has none.
    if ([[theEvent charactersIgnoringModifiers] length] == 0)
        return NO;
    oneChar = [[theEvent charactersIgnoringModifiers] characterAtIndex: 0];
    
    // Delete?
    if ((oneChar == NSDeleteCharacter) || (oneChar == NSDeleteFunctionKey))
    {
        [self delete: self];
        return YES;
    }
    
    else if (oneChar == NSTabCharacter) // JOEL NORVELL ADDITION
    {
        [self advanceFocus];            // JOEL NORVELL ADDITION
        return YES;
    }
    
    

    else
    {
       // _rejectDrag = YES;
        return NO;
    }
       
}



// -------------------------------------------------------------------------------------------------------------- advanceFocus - JOEL NORVELL ADDITION

// Tab key was hit; move focus to the next widget.
- (void) advanceFocus
{
    // A drag going on ends with the annotation it began with.
    [self annotationWillChange];
    
    if (_activeAnnotation != NULL)
    {
        PDFPage * currentPage = [_activeAnnotation page];
        
        // Walk array of annotations.
        NSArray *annotations = [currentPage annotations];
        NSUInteger annotCount = [annotations count];
        
        NSUInteger activeIndex = [annotations indexOfObject: _activeAnnotation];
        if (annotCount == 0)
            return;
        
        // The next one that can be seen, or the same one again; with none, the selection stays.
        NSUInteger index = (activeIndex == NSNotFound) ? annotCount - 1 : activeIndex;
        PDFAnnotation * newActiveAnnotation = nil;
        for (NSUInteger step = 0; step < annotCount && newActiveAnnotation == nil; step++)
        {
            index = [self nextAnnotIndex: index withinCount: annotCount];
            if ([self annotationCanBeSelected: [annotations objectAtIndex: index]])
                newActiveAnnotation = [annotations objectAtIndex: index];
        }
        
        if (newActiveAnnotation != nil)
            [self selectAnnotation: newActiveAnnotation];
       
    }
}

// -------------------------------------------------------------------------------------------------------------- nextAnnotIndex - JOEL NORVELL ADDITION

- (NSUInteger) nextAnnotIndex: (NSUInteger) activeIndex withinCount: (NSUInteger) annotCountForPage
{
    NSUInteger nextIndex = -1;
    
    if (activeIndex +1 < annotCountForPage)
    {
        nextIndex = activeIndex + 1;
    }
    else
    {
        nextIndex = 0; // Wrap around on page.
    }
    
    return nextIndex;
}

// -------------------------------------------------------------------------------------------------------------- delete

- (void) delete: (id) sender
{
    if (_activeAnnotation != NULL)
    {
        if (! [self annotationEditAllowed])
            return;
        PDFAnnotation *removed = _activeAnnotation;
        // Text still being written for it goes in first, as an action of its own, so that Undo brings
        // the annotation back with it.
        NSUInteger contentBeforeText = TSAnnotationContent([self document]);
        [self.myDocument keepAnnotationTextOf: removed];
        NSUndoManager *undo = [self rotationUndoManager];
        if (TSAnnotationContent([self document]) != contentBeforeText && undo.groupsByEvent && undo.groupingLevel == 1)
        {
            // The group of this event ends with the text; its end closes the one begun here.
            [undo endUndoGrouping];
            [undo beginUndoGrouping];
        }
        PDFPage *page = [removed page];
        NSArray<PDFAnnotation *> *order = [[page annotations] copy];
        // One already taken off (a popup that went with its note in the other part) is only deselected.
        if (page == nil || [order indexOfObjectIdenticalTo: removed] == NSNotFound)
        {
            [self selectAnnotation: NULL];
            return;
        }
        // A drag going on is an action of its own before the deletion.
        [self annotationWillChange];
        order = [[page annotations] copy];
        // Text being edited for it is dropped, and no part keeps it or its popup selected.
        [self annotationHistoryWillRemove: removed];
        NSUInteger contentBefore = TSAnnotationContent([self document]);
        TSAnnotationReadStyledTexts(page);
        // A note's popup is taken off first: taken off with the note, an open one is still saved.
        PDFAnnotation *popup = [removed popup];
        if (popup != nil && [order indexOfObjectIdenticalTo: popup] != NSNotFound)
            [page removeAnnotation: popup];
        [page removeAnnotation: removed];
        _activeAnnotation = NULL;
        TSAnnotationNoteRemoval([self document], removed, page, order);
        [self showAnnotationEdit];
        TSAnnotationHistoryRecordDelete(self, removed, page, order, contentBefore);
        
        // Lazy, redraw entire view.
        [self setNeedsDisplay: YES];
        
        // No annotation selected.
//        [[AnnotationPanel sharedAnnotationPanel] setAnnotation: NULL];

        // Set edited flag.
        [[self window] setDocumentEdited: YES];
    }
}

- (void) showColorPanel: (id) sender
{
    [[NSColorPanel sharedColorPanel] makeKeyAndOrderFront: self];
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
}

- (void) showFontPanel: (id) sender
{
    [[NSFontPanel sharedFontPanel] makeKeyAndOrderFront: self];
    if ([self.myDocument useFullSplitWindow])
        [ [self.myDocument fullSplitWindow] makeKeyAndOrderFront:self];
    else
        [self.myPDFWindow makeKeyAndOrderFront:self];
   [self reflectFont];
}

// Preview > Show Annotation Toolbar / Hide Annotation Toolbar.
- (void) displayChoicesPanel: (id) sender
{
    [self.myDocument displayChoicesPanel: sender];
}

// The annotation menu's Edit Text item: the same as the text button of the annotation toolbar.
- (void) showTextPanel: (id) sender
{
    [self.myDocument editAnnotationText: sender];
}

- (void) toggleEditMode: (id) sender
{
    [self.myDocument setAnnotationEditMode: ! _editMode ofPart: self];
}

// ---------------------------------------------------------------------------------------------------------- reflectFont

- (void) reflectFont
{
    if ([NSFontPanel sharedFontPanelExists] == NO)
        return;
    
    if (_activeAnnotation == NULL)
        return;
    
    NSString* type = [_activeAnnotation valueForAnnotationKey:PDFAnnotationKeySubtype];
    
    if ([type isEqualToString:PDFAnnotationSubtypeFreeText])
        [[NSFontPanel sharedFontPanel] setPanelFont: [_activeAnnotation font] isMultiple: NO];
}

// ----------------------------------------------------------------------------------------------------------- changeFont



- (void) changeFont: (id) sender
{
    NSFont        *newFont;
    
    // Bigger and Smaller change the font of a selected text box while annotations are edited,
    // and otherwise zoom the PDF.
    BOOL textBox = _editMode && _activeAnnotation != nil &&
        [[_activeAnnotation valueForAnnotationKey:PDFAnnotationKeySubtype] isEqualToString:PDFAnnotationSubtypeFreeText];
    if (! textBox && TSFontKeyZoom(self, sender))
        return;
    
     // Skip out if not in 'edit mode'.
    if (_editMode == NO)
        return;
    // A drag going on is an action of its own before this change.
    [self annotationWillChange];
    
    if (_activeAnnotation == NULL)
        return;
    
    NSString* type = [_activeAnnotation valueForAnnotationKey:PDFAnnotationKeySubtype];
    
    if ([type isEqualToString:PDFAnnotationSubtypeFreeText])
    {
        if (! [self annotationEditAllowed])
            return;
        newFont = [sender convertFont: [_activeAnnotation font]];
        if (! [newFont isEqual: [_activeAnnotation font]]) {
            TSAnnotationLook *before = [TSAnnotationLook lookOfAnnotation: _activeAnnotation];
            NSUInteger contentBefore = TSAnnotationContent([self document]);
            [_activeAnnotation setFont: newFont];
            [[self annotationToolMemory] noteTrait: TSAnnotationToolFont ofAnnotation: _activeAnnotation
                                              tool: [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation]];
            [self noteAnnotationEdit];
            TSAnnotationHistoryRecordChange(self, _activeAnnotation, before, TSAnnotationChangeFont, contentBefore);
        }
        TSContentWidthNoteAnnotationChange(_activeAnnotation.page.document);
    }
    
    
//     if ([type isEqualToString:PDFAnnotationSubtypeText])
//    {
//        newFont = [sender convertFont: [_activeAnnotation font]];
//        [_activeAnnotation setFont: newFont];
//    }
    
    
    
    // Lazy.
    [self setNeedsDisplay: YES];
}


 
 


- (void) changeColor: (id) sender
{
    NSUInteger      modifiers;
    BOOL            optionPressed;
    NSColor         *theColor;
    
    // Skip out if not in 'edit mode'.
    if (_editMode == NO)
        return;
    // A drag going on is an action of its own before this change.
    [self annotationWillChange];
    
    if (_activeAnnotation == NULL)
        return;
    
    modifiers = ([NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask);
    optionPressed = (modifiers == NSEventModifierFlagOption);
    
    if (! [self annotationEditAllowed])
        return;
    
    theColor = [(NSColorPanel *)sender color];
    
  
    NSString* type = [_activeAnnotation valueForAnnotationKey:PDFAnnotationKeySubtype];
    
    // The text of a note has the color of the theme, not one of its own.
    if (optionPressed && [type isEqualToString:PDFAnnotationSubtypeFreeText])
    {
        if (! [theColor isEqual: [_activeAnnotation fontColor]]) {
            TSAnnotationLook *before = [TSAnnotationLook lookOfAnnotation: _activeAnnotation];
            NSUInteger contentBefore = TSAnnotationContent([self document]);
            [_activeAnnotation setFontColor: theColor];
            [[self annotationToolMemory] noteTrait: TSAnnotationToolTextColor ofAnnotation: _activeAnnotation
                                              tool: [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation]];
            [self noteAnnotationEdit];
            TSAnnotationHistoryRecordChange(self, _activeAnnotation, before, TSAnnotationChangeColor, contentBefore);
        }
    }
    // A text without a background has no color, and stays without one.
    else if (! [theColor isEqual: [_activeAnnotation color]]
             && ! ([type isEqualToString: PDFAnnotationSubtypeFreeText] && [_activeAnnotation color] == nil && [theColor alphaComponent] == 0)) {
        TSAnnotationLook *before = [TSAnnotationLook lookOfAnnotation: _activeAnnotation];
        NSUInteger contentBefore = TSAnnotationContent([self document]);
        TSAnnotationToolName tool = [[self annotationToolMemory] toolOfAnnotation: _activeAnnotation];
        TSAnnotationSetColor(_activeAnnotation, theColor);
        [[self annotationToolMemory] noteTrait: TSAnnotationToolColor ofAnnotation: _activeAnnotation tool: tool];
        [self noteAnnotationEdit];
        TSAnnotationHistoryRecordChange(self, _activeAnnotation, before, TSAnnotationChangeColor, contentBefore);
    }
    TSContentWidthNoteAnnotationChange(_activeAnnotation.page.document);

    // Lazy.
    [self setNeedsDisplay: YES];
}


// ----------------------------------------------------------------------------------------------------------- changeFont

// --------------------------------------------------------------------------------------------------- resizeThumbForRect

- (NSRect) resizeThumbForRect: (NSRect) inRect rotation: (NSInteger) rotation
{
    NSRect        thumb;
    
    // Start with inRect.
    thumb = inRect;
    
    // Use rotation to determine thumb origin.
    switch (rotation)
    {
        case 0:
        thumb.origin.x += inRect.size.width - 8.0;
        break;
        
        case 90:
        thumb.origin.x += inRect.size.width - 8.0;
        thumb.origin.y += inRect.size.height - 8.0;
        break;
        
        case 180:
        thumb.origin.y += inRect.size.height - 8.0;
        break;
    }
    
    thumb.size.width = 16.0;
    thumb.size.height = 16.0;
    
    return thumb;
}

- (NSRect) resizeThumbForRectSmall: (NSRect) inRect rotation: (NSInteger) rotation
{
    NSRect        thumb;
    
    // Start with inRect.
    thumb = inRect;
    
    // Use rotation to determine thumb origin.
    switch (rotation)
    {
        case 0:
        thumb.origin.x += inRect.size.width - 8.0;
        break;
        
        case 90:
        thumb.origin.x += inRect.size.width - 8.0;
        thumb.origin.y += inRect.size.height - 8.0;
        break;
        
        case 180:
        thumb.origin.y += inRect.size.height - 8.0;
        break;
    }
    
    thumb.size.width = 8.0;
    thumb.size.height = 8.0;
    
    return thumb;
}

// The routine below starts with an arrow annotation with start at the origin
// and both width and height possibly negative, and produces the same annotation
// with a normal bounds rectangle haveing width and height non-negative, but
// start and end at different corners

- (void)normalizeArrowAnnotation: (PDFAnnotation *) theAnnotation
{
    float   width, height;
    NSRect  bounds, newbounds;
    NSPoint startPoint, endPoint;
    
    if (! [self isArrow: theAnnotation])
        return;
    
    bounds = theAnnotation.bounds;
    width = bounds.size.width;
    height = bounds.size.height;
    
    if ((width >= 0) && (height >= 0))
        ; //do nothing
    else if ((width >= 0) && (height < 0))
        {
            height = - height;
            newbounds = bounds;
            newbounds.origin.x = bounds.origin.x + 0; newbounds.origin.y = bounds.origin.y  -height;
            newbounds.size.height = height;
            startPoint.x = 0; startPoint.y = height;
            endPoint.x = width; endPoint.y = 0;
            [theAnnotation setBounds: newbounds];
            [theAnnotation setStartPoint: startPoint];
            [theAnnotation setEndPoint: endPoint];
         }
    else if ((width < 0) && (height >= 0))
    {
        width = - width;
        newbounds = bounds;
        newbounds.origin.x = bounds.origin.x - width ; newbounds.origin.y = bounds.origin.y;
        newbounds.size.width = width;
        startPoint.x = width; startPoint.y = 0;
        endPoint.x = 0; endPoint.y = height;
        [theAnnotation setBounds: newbounds];
        [theAnnotation setStartPoint: startPoint];
        [theAnnotation setEndPoint: endPoint];
    }
    else
    {
        width = - width; height = - height;
        newbounds = bounds;
        newbounds.origin.x = bounds.origin.x - width; newbounds.origin.y = bounds.origin.y - height;
        newbounds.size.width = width;
        newbounds.size.height = height;
        startPoint.x = width; startPoint.y = height;
        endPoint.x = 0; endPoint.y = 0;
        [theAnnotation setBounds: newbounds];
        [theAnnotation setStartPoint: startPoint];
        [theAnnotation setEndPoint: endPoint];
    }
}

// The routine below reverses the previous step. It starts with an arrow annotations with width and
// height non-negative, and produces an equivalent annotation with the start of the arrow at the
// origin, but possibly negative width, height, or both.

- (void)specializeArrowAnnotation: (PDFAnnotation *) theAnnotation
    {
        if (! [self isArrow: theAnnotation])
            return;
        NSRect  bounds = theAnnotation.bounds;
        NSPoint startPoint = theAnnotation.startPoint, endPoint = theAnnotation.endPoint;
        // Already with its ends at the corners (selected again, or put back by Undo): nothing to do.
        if (NSEqualPoints(startPoint, NSZeroPoint) && endPoint.x == bounds.size.width && endPoint.y == bounds.size.height)
            return;
        
        // The arrow stays where it is, also one whose ends lie inside its bounds, as other applications write it.
        NSSize size = NSMakeSize(endPoint.x - startPoint.x, endPoint.y - startPoint.y);
        [theAnnotation setBounds: NSMakeRect(bounds.origin.x + startPoint.x, bounds.origin.y + startPoint.y, size.width, size.height)];
        [theAnnotation setStartPoint: NSZeroPoint];
        [theAnnotation setEndPoint: NSMakePoint(size.width, size.height)];
    }

    
- (void)endTheSheetWithOK:(id)sender __attribute__((ibaction)) {
}


// Edits are refused while a typeset run may replace the PDF, or while its question is up (Issue #92).
- (BOOL) annotationEditAllowed
{
    if (TSAnnotationEditingAllowed([self document]))
        return YES;
    NSBeep();
    return NO;
}

// The selected annotation was changed.
- (void) noteAnnotationEdit
{
    TSAnnotationNoteChange([self document], _activeAnnotation);
    [self showAnnotationEdit];
}

- (void) showAnnotationEdit
{
    // A drag is drawn again in every part once it ends (annotationMouseUp:).
    if (_activeAnnotation && ! _dragging)
        [self annotationAppearanceChanged: _activeAnnotation];
}

// Before macOS 27, a page has only one view that draws the changes of its annotations: the one that
// laid the page out last. In a split Preview an annotation added then is not seen in the other part, or
// not even in the part in use, and one taken off stays in sight there.
- (BOOL) onePartDrawsChanges
{
    if (@available(macOS 27.0, *))
        return NO;
    PDFDocument *document = [self document];
    PDFView *first = [self.myDocument myPDFKitView];
    PDFView *second = [self.myDocument myPDFKitView2];
    return document != nil && first != nil && second != nil && first != second
        && [first document] == document && [second document] == document && [first window] != nil && [second window] != nil;
}

// From here on, this part draws the changes of the annotations.
- (void) becomePartThatDrawsChanges
{
    NSScrollView *scroll = self.documentView.enclosingScrollView;
    NSPoint place = scroll.contentView.bounds.origin;
    [self layoutDocumentView];
    [self layoutSubtreeIfNeeded];
    if (scroll != nil && ! NSEqualPoints(scroll.contentView.bounds.origin, place))
    {
        [scroll.contentView scrollToPoint: place];
        [scroll reflectScrolledClipView: scroll.contentView];
    }
}

// Each part in turn draws what changed: an annotation is put on its page again, and one that was taken off
// is put there and taken off once more. The part in use comes last, so that it draws the changes that
// follow as they are made.
- (void) drawAnnotations: (nullable NSMapTable<PDFAnnotation *, PDFPage *> *) changed inEveryPartShowing: (PDFDocument *) document
{
    NSMapTable<PDFPage *, NSMutableArray<PDFAnnotation *> *> *pages = [NSMapTable strongToStrongObjectsMapTable];
    for (PDFAnnotation *annotation in changed)
    {
        PDFPage *page = [changed objectForKey: annotation];
        if (page == nil || [page document] != document)
            continue;
        NSMutableArray<PDFAnnotation *> *onPage = [pages objectForKey: page] ?: [NSMutableArray array];
        [onPage addObject: annotation];
        [pages setObject: onPage forKey: page];
    }
    for (MyPDFKitView *part in [[self annotationParts] reverseObjectEnumerator])
    {
        if ([part window] == nil || [part document] != document)
            continue;
        [part becomePartThatDrawsChanges];
        for (PDFPage *page in pages)
            TSAnnotationsDrawAnew([pages objectForKey: page] ?: @[], page);
    }
}

- (void) drawAnnotationInEveryPartSoon: (PDFAnnotation *) annotation
{
    [self drawAnnotationsInEveryPartSoon: @[annotation]];
}

// Annotations of one page that were changed or added, or are about to be taken off. Once for changes that
// follow each other closely, and now and then while a color is being chosen.
- (void) drawAnnotationsInEveryPartSoon: (NSArray<PDFAnnotation *> *) annotations
{
    PDFPage *page = [[annotations firstObject] page];
    PDFDocument *document = [self document];
    if (page == nil || [page document] != document || ! [self onePartDrawsChanges])
        return;
    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime], askedAt = now;
    for (MyPDFKitView *part in [self annotationParts])
        if (part->_documentToDraw == document)
        {
            askedAt = MIN(askedAt, part->_drawingAskedAt);
            if (now - askedAt > 0.25)
            {
                for (PDFAnnotation *annotation in annotations)
                    [part->_annotationsToDraw setObject: page forKey: annotation];
                return;
            }
        }
    NSMapTable<PDFAnnotation *, PDFPage *> *changed = [self takeAnnotationsToDraw];
    for (PDFAnnotation *annotation in annotations)
        [changed setObject: page forKey: annotation];
    _annotationsToDraw = changed;
    _documentToDraw = document;
    _drawingAskedAt = askedAt;
    [self performSelector: @selector(drawChangedAnnotations) withObject: nil afterDelay: 0.05 inModes: @[NSRunLoopCommonModes]];
}

// Those that wait to be drawn in the parts, which then wait no longer.
- (NSMapTable<PDFAnnotation *, PDFPage *> *) takeAnnotationsToDraw
{
    NSMapTable<PDFAnnotation *, PDFPage *> *changed = [NSMapTable mapTableWithKeyOptions: NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                                                            valueOptions: NSPointerFunctionsStrongMemory];
    for (MyPDFKitView *part in [self annotationParts])
    {
        [NSObject cancelPreviousPerformRequestsWithTarget: part selector: @selector(drawChangedAnnotations) object: nil];
        for (PDFAnnotation *annotation in part->_annotationsToDraw)
            [changed setObject: [part->_annotationsToDraw objectForKey: annotation] forKey: annotation];
        part->_annotationsToDraw = nil;
        part->_documentToDraw = nil;
    }
    return changed;
}

// Another PDF, or none, needs nothing. When the Preview is no longer split, the part that is left
// still has to draw them, also those changed in the part that is gone.
- (void) drawChangedAnnotations
{
    PDFDocument *document = _documentToDraw;
    NSMapTable<PDFAnnotation *, PDFPage *> *changed = _annotationsToDraw;
    _documentToDraw = nil;
    _annotationsToDraw = nil;
    if (document != nil)
        [self drawAnnotations: changed inEveryPartShowing: document];
}

// PDFKit draws a change to an annotation (its text, place, size, color) in only one of the views that
// show its PDF; the other keeps drawing it as it was. While the Preview is split, both parts show this
// PDF: the annotation, and those drawn over it, are put on its page again, which every part draws anew.
- (void) annotationAppearanceChanged: (PDFAnnotation *) annotation
{
    PDFPage *page = [annotation page];
    PDFDocument *document = [page document];
    if (page == nil || document == nil || document != [self document])
        return;
    PDFView *first = [self.myDocument myPDFKitView];
    PDFView *second = [self.myDocument myPDFKitView2];
    if (first == nil || second == nil || first == second || [first document] != document || [second document] != document
        || [first window] == nil || [second window] == nil)
        return;
    TSAnnotationPutOnPageAgain(annotation);
    [self drawAnnotationInEveryPartSoon: annotation];
    // A part that has it selected marks it where it is now.
    [first setNeedsDisplay: YES];
    [second setNeedsDisplay: YES];
}


// ------------------------------------------------------------------------------------------------------ Undo and Redo

- (TSAnnotationToolMemory *) annotationToolMemory
{
    return [[TSAnnotationToolMemory alloc] initWithDefaults: SUD];
}

static const CGFloat TSNewAnnotationStep = 12;

static BOOL TSAnnotationMarksText(PDFAnnotation *annotation)
{
    return [@[@"Highlight", @"Underline", @"StrikeOut"] containsObject: annotation.type ?: @""];
}

// An annotation that starts at the same corner would hide the new one, or be hidden by it.
static const CGFloat TSSameCornerDistance = 4;

// Nearer than the distance; just that far, but for the rounding of the calculation, is far enough.
static BOOL TSIsNearer(CGFloat a, CGFloat b, CGFloat distance)
{
    return fabs(a - b) < distance - 1e-6;
}

static BOOL TSCornerIsFree(NSPoint corner, NSArray<NSValue *> *corners, CGFloat distance)
{
    for (NSValue *other in corners)
        if (TSIsNearer(other.pointValue.x, corner.x, distance) && TSIsNearer(other.pointValue.y, corner.y, distance))
            return NO;
    return YES;
}

// The nearest corner in the area that is at least the distance away from every other one, in x or in y; nil when there
// is none. Such a corner can always be moved sideways until it is above or below the first one or at that distance
// from another one, so the places to try follow from the other corners. corners: sorted by y. way: the direction taken when two are as near.
static NSValue *TSNearestFreeCorner(NSPoint from, NSRect area, NSArray<NSValue *> *corners, CGFloat distance, NSSize way)
{
    NSMutableSet<NSNumber *> *columns = [NSMutableSet setWithObjects: @(from.x), nil];
    for (NSValue *other in corners)
        for (NSNumber *side in @[@(-1), @1])
        {
            CGFloat x = other.pointValue.x + side.doubleValue * distance;
            if (x >= NSMinX(area) && x <= NSMaxX(area))
                [columns addObject: @(x)];
        }
    NSArray<NSNumber *> *nearestFirst = [columns.allObjects sortedArrayUsingComparator: ^NSComparisonResult(NSNumber *a, NSNumber *b) {
        CGFloat aWay = (a.doubleValue - from.x) * way.width, bWay = (b.doubleValue - from.x) * way.width;
        if (fabs(aWay) != fabs(bWay))
            return fabs(aWay) < fabs(bWay) ? NSOrderedAscending : NSOrderedDescending;
        return aWay > bWay ? NSOrderedAscending : aWay < bWay ? NSOrderedDescending : NSOrderedSame;
    }];
    NSValue *best = nil;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (NSNumber *column in nearestFirst)
    {
        CGFloat x = column.doubleValue;
        if (fabs(x - from.x) >= bestDistance)
            break;
        // The first free place up and down this column.
        CGFloat up = from.y, down = from.y;
        for (NSValue *other in corners)
            if (TSIsNearer(other.pointValue.x, x, distance) && TSIsNearer(other.pointValue.y, up, distance))
                up = other.pointValue.y + distance;
        for (NSValue *other in corners.reverseObjectEnumerator)
            if (TSIsNearer(other.pointValue.x, x, distance) && TSIsNearer(other.pointValue.y, down, distance))
                down = other.pointValue.y - distance;
        for (NSNumber *y in way.height > 0 ? @[@(up), @(down)] : @[@(down), @(up)])
        {
            CGFloat length = hypot(x - from.x, y.doubleValue - from.y);
            if (y.doubleValue < NSMinY(area) || y.doubleValue > NSMaxY(area) || length >= bestDistance)
                continue;
            best = [NSValue valueWithPoint: NSMakePoint(x, y.doubleValue)];
            bestDistance = length;
        }
    }
    return best;
}

// The place for an annotation in the box off the corners of the others, or nil; way: a step to the right and down on the screen.
static NSValue *TSFreePlace(NSRect wanted, NSRect box, NSArray<NSValue *> *corners, NSSize way)
{
    if (NSWidth(box) < NSWidth(wanted) || NSHeight(box) < NSHeight(wanted))
        return nil;
    NSRect bounds = wanted;
    bounds.origin.x = fmax(NSMinX(box), fmin(NSMinX(wanted), NSMaxX(box) - NSWidth(wanted)));
    bounds.origin.y = fmax(NSMinY(box), fmin(NSMinY(wanted), NSMaxY(box) - NSHeight(wanted)));
    if (TSCornerIsFree(NSMakePoint(NSMinX(bounds), NSMaxY(bounds)), corners, TSSameCornerDistance))
        return [NSValue valueWithRect: bounds];
    for (NSRect place = NSOffsetRect(bounds, way.width, way.height); NSContainsRect(box, place); place = NSOffsetRect(place, way.width, way.height))
        if (TSCornerIsFree(NSMakePoint(NSMinX(place), NSMaxY(place)), corners, TSSameCornerDistance))
            return [NSValue valueWithRect: place];
    // Where the corner can be with the whole annotation in the box.
    NSRect area = NSMakeRect(NSMinX(box), NSMinY(box) + NSHeight(bounds), NSWidth(box) - NSWidth(bounds), NSHeight(box) - NSHeight(bounds));
    area = NSInsetRect(area, -1e-6, -1e-6);  // the rounding of the calculation does not put the edges out of it
    // Only the others near enough to it to be in the way.
    NSRect near = NSInsetRect(area, -TSNewAnnotationStep, -TSNewAnnotationStep);
    NSArray<NSValue *> *others = [corners filteredArrayUsingPredicate: [NSPredicate predicateWithBlock: ^BOOL(NSValue *other, NSDictionary *bindings) {
        return NSPointInRect(other.pointValue, near);
    }]];
    NSPoint corner = NSMakePoint(NSMinX(bounds), NSMaxY(bounds));
    // A whole step away; with too little room for that, just off the others.
    NSValue *free = TSNearestFreeCorner(corner, area, others, TSNewAnnotationStep, way)
        ?: TSNearestFreeCorner(corner, area, others, TSSameCornerDistance, way);
    return free == nil ? nil : [NSValue valueWithRect: NSOffsetRect(bounds, free.pointValue.x - corner.x, free.pointValue.y - corner.y)];
}

// Where a new annotation goes: off the ones already at its place, a step to the right and down on
// the screen for each, also on a turned page; where that leaves what can be seen, the nearest free place.
- (NSRect) boundsClearOfAnnotations: (NSRect) bounds onPage: (PDFPage *) page
{
    NSMutableArray<NSValue *> *corners = [NSMutableArray array];
    for (PDFAnnotation *other in page.annotations)
        if ([self annotationCanBeSelected: other] && ! TSAnnotationMarksText(other)
            && ! [@[@"Link", @"Widget"] containsObject: other.type ?: @""])
            [corners addObject: [NSValue valueWithPoint: NSMakePoint(NSMinX(other.bounds), NSMaxY(other.bounds))]];
    if (TSCornerIsFree(NSMakePoint(NSMinX(bounds), NSMaxY(bounds)), corners, TSSameCornerDistance))
        return bounds;
    [corners sortUsingComparator: ^NSComparisonResult(NSValue *a, NSValue *b) {
        return a.pointValue.y < b.pointValue.y ? NSOrderedAscending : a.pointValue.y > b.pointValue.y ? NSOrderedDescending : NSOrderedSame;
    }];
    NSPoint here = [self convertPoint: NSZeroPoint toPage: page];
    NSPoint there = [self convertPoint: NSMakePoint(1, self.isFlipped ? 1 : -1) toPage: page];
    NSSize way = NSMakeSize(there.x < here.x ? -TSNewAnnotationStep : TSNewAnnotationStep, there.y < here.y ? -TSNewAnnotationStep : TSNewAnnotationStep);
    // On the page; one that is larger than the page no farther off it than the place asked for. There all
    // of it in sight, else its middle, else anywhere.
    NSRect sheet = [page boundsForBox: [self displayBox]];
    if (NSWidth(sheet) < NSWidth(bounds) || NSHeight(sheet) < NSHeight(bounds))
        sheet = NSUnionRect(sheet, bounds);
    NSRect sight = [self convertRect: [self seenArea] toPage: page];
    NSRect middle = NSInsetRect(sight, -NSWidth(bounds) / 2, -NSHeight(bounds) / 2);
    NSRect boxes[] = { NSIntersectionRect(sight, sheet), NSIntersectionRect(middle, sheet), sheet };
    for (int i = 0; i < 3; i++)
    {
        NSValue *free = i > 0 && NSEqualRects(boxes[i], boxes[i - 1]) ? nil : TSFreePlace(bounds, boxes[i], corners, way);
        if (free != nil)
            return free.rectValue;
    }
    return bounds;
}

// The same words marked again in the same way would only lie on the first mark.
- (BOOL) page: (PDFPage *) page hasMarkLike: (PDFAnnotation *) annotation
{
    NSString *type = annotation.type;
    if (type == nil || ! TSAnnotationMarksText(annotation))
        return NO;
    for (PDFAnnotation *other in page.annotations)
        if ([other.type isEqualToString: type] && [self annotationCanBeSelected: other]
            && NSContainsRect(NSInsetRect(other.bounds, -0.5, -0.5), annotation.bounds)
            && NSContainsRect(NSInsetRect(annotation.bounds, -0.5, -0.5), other.bounds))
            return YES;
    return NO;
}

// A new annotation goes on its page, and Undo takes it off again.
- (void) putNewAnnotation: (PDFAnnotation *) annotation onPage: (PDFPage *) page withoutPopup: (BOOL) withoutPopup
{
    if ([self page: page hasMarkLike: annotation])
        return;
    if (! TSAnnotationMarksText(annotation))
        annotation.bounds = [self boundsClearOfAnnotations: annotation.bounds onPage: page];
    [self annotationWillChange];
    NSUInteger contentBefore = TSAnnotationContent([self document]);
    TSAnnotationReadStyledTexts(page);
    NSArray<PDFAnnotation *> *order = [[page annotations] copy] ?: @[];
    TSAnnotationNoteCreation(annotation);
    [page addAnnotation: annotation];
    if (withoutPopup && [annotation popup])
        [page removeAnnotation: [annotation popup]];
    TSAnnotationNoteAddition([self document], annotation, page, order);
    [self showAnnotationEdit];
    [self drawAnnotationInEveryPartSoon: annotation];
    if ([annotation page] != nil)
        TSAnnotationHistoryRecordAdd(self, annotation, contentBefore);
}

// The popover wrote a new text into the annotation.
- (void) annotationTextChanged: (PDFAnnotation *) annotation from: (TSAnnotationLook *) before content: (NSUInteger) contentBefore
{
    TSAnnotationHistoryRecordChange(self, annotation, before, TSAnnotationChangeText, contentBefore);
}

// The mouse went down on an annotation and has not gone up: Undo and Redo wait until the drag ends.
- (BOOL) annotationDragUnderway
{
    return _mouseDownInAnnotation && _dragLook != nil && [[_dragAnnotation page] document] == [self document];
}

// The drag of an annotation so far becomes one action, from the mouse going down to now; the
// rest of the drag, if the mouse is still down, moves nothing.
- (void) endAnnotationDrag
{
    TSAnnotationLook *before = _dragLook;
    PDFAnnotation *moved = _dragAnnotation;
    _dragLook = nil;
    _dragAnnotation = nil;
    if (before == nil || moved == nil || [[moved page] document] != [self document])
        return;
    // Moved or resized: every part of a split Preview draws it at its new place.
    if (_dragEditContent != _dragContent)
        [self annotationAppearanceChanged: moved];
    TSAnnotationLook *after = [TSAnnotationLook lookOfAnnotation: moved];
    if ([after isEqualToLook: before])
    {
        // Taken back to where it was: as before the drag, unless something else changed meanwhile.
        if (_dragEditContent != _dragContent && TSAnnotationContent([self document]) == _dragEditContent)
            TSAnnotationRestoreContent([self document], _dragContent);
    }
    else
        TSAnnotationHistoryRecordChange(self, moved, before,
            [after differsOnlyInPlaceFrom: before] ? TSAnnotationChangeMove : TSAnnotationChangeResize, _dragContent);
}

// The drag ends without becoming an action: what it did leaves the history anyway.
- (void) cancelAnnotationDrag
{
    _dragLook = nil;
    _dragAnnotation = nil;
}

// The part is about to show another PDF, or none: a drag of an annotation of the PDF it showed
// ends here (the PDF may still be shown in the other part), and nothing of it stays selected.
- (void) annotationDocumentWillChange
{
    [self endAnnotationDrag];
    _mouseDownInAnnotation = NO;
    _dragging = NO;
    _pressedNote = nil;
    _pressedOnIcon = NO;
    [self deSelectAll];
}

// Something else is about to change an annotation of this PDF: a drag going on in any part ends first.
- (void) annotationWillChange
{
    for (MyPDFKitView *part in [self annotationParts])
        [part endAnnotationDrag];
}

- (NSUndoManager *) annotationUndoManager
{
    return [self rotationUndoManager];
}

// Both parts of a split Preview.
- (NSArray<MyPDFKitView *> *) annotationParts
{
    NSMutableArray<MyPDFKitView *> *parts = [NSMutableArray arrayWithObject: self];
    for (PDFView *part in @[(PDFView *)[self.myDocument myPDFKitView] ?: (PDFView *)self, (PDFView *)[self.myDocument myPDFKitView2] ?: (PDFView *)self])
        if ([part isKindOfClass: [MyPDFKitView class]] && [parts indexOfObjectIdenticalTo: (MyPDFKitView *)part] == NSNotFound)
            [parts addObject: (MyPDFKitView *)part];
    return parts;
}

- (void) annotationHistoryWillRemove: (PDFAnnotation *) annotation
{
    // Text being edited for it is dropped, as when it is deleted; a note's popup goes with it.
    PDFAnnotation *popup = [annotation popup];
    [self.myDocument annotationWillBeRemoved: annotation];
    if (popup != nil)
        [self.myDocument annotationWillBeRemoved: popup];
    [self drawAnnotationInEveryPartSoon: annotation];
    if (popup != nil)
        [self drawAnnotationInEveryPartSoon: popup];
    for (MyPDFKitView *part in [self annotationParts])
        if (part->_activeAnnotation == annotation || (popup != nil && part->_activeAnnotation == popup))
        {
            part->_activeAnnotation = NULL;
            [part setNeedsDisplay: YES];
        }
}

- (void) annotationHistoryShow: (PDFAnnotation *) annotation
{
    PDFDocument *document = [[annotation page] document];
    if (document == nil)
        return;
    // A note open for reading may show the text from before.
    [self.myDocument closeAnnotationNote];
    [self annotationAppearanceChanged: annotation];
    TSContentWidthNoteAnnotationChange(document);
    if (document == [self document])
    {
        [self selectAnnotation: annotation];
        // An open Fonts panel shows the font the annotation has again.
        [self reflectFont];
    }
    for (MyPDFKitView *part in [self annotationParts])
        [part setNeedsDisplay: YES];
}

@end

