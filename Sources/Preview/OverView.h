//
//  OverView.h
//  TeXShop
//
//  Created by Richard Koch on 6/8/13.
//  Copyright (c) 2013 Richard Koch. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <Quartz/Quartz.h>





@interface OverView : NSView
{
    NSRect          theSelectionRect;
    NSRect          magnifiedRect;
    BOOL            drawRubberBand;
    BOOL            drawMagnifiedRect;
    BOOL            drawMagnifiedImage;
}

@property (retain) NSImage *magnifiedImage;
// The magnifying glass: when set, the lens shows magnifiedRect of this page, drawn
// as TSMagnifyingGlassDrawPage takes it, instead of magnifiedImage.
@property (retain) PDFPage *magnifiedPage;
@property PDFDisplayBox magnifiedBox;
// The paper of the lens, the preview's paper; white when nil.
@property (strong) NSColor *magnifiedPaperColor;
// The part of this view that the lens shows. Views lying on the pages in it, such as a pinned
// link popup, are shown magnified over the page (TSMagnifyingGlassDrawViews); none when empty.
@property NSRect magnifiedViewRect;

// - (void) dealloc;
- (void) setDrawRubberBand: (BOOL)value;
- (void) setDrawMagnifiedRect: (BOOL)value;
- (void) setSelectionRect: (NSRect) theRect;
- (void) setMagnifiedRect: (NSRect) theRect;
- (void) setDrawMagnifiedImage: (BOOL)value;


@end
