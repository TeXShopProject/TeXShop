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
 * $Id: TSPrintView.m 153 2006-05-23 21:42:59Z fingolfin $
 *
 * Originally part of TSDocument. Broken out by dirk on Tue Jan 09 2001.
 *
 */

#import <AppKit/AppKit.h>
#import "TSPrintView.h"

@implementation TSPrintView : NSView

- (TSPrintView *)initWithImageRep: (NSImageRep *) aRep
{
	NSRect	frame;

	frame.origin.x = 0;
	frame.origin.y = 0;
	frame.size = [aRep size];
	// Pages of other sizes print whole: the view is as large as the largest page.
	if ([aRep isKindOfClass:[NSPDFImageRep class]]) {
		NSPDFImageRep *pdfRep = (NSPDFImageRep *)aRep;
		NSInteger current = pdfRep.currentPage;
		for (NSInteger page = 0; page < pdfRep.pageCount; page++) {
			pdfRep.currentPage = page;
			frame.size.width = MAX(frame.size.width, pdfRep.bounds.size.width);
			frame.size.height = MAX(frame.size.height, pdfRep.bounds.size.height);
		}
		pdfRep.currentPage = current;
	}
	if ((self = [super initWithFrame: frame])) {
		self.imageRep = aRep;
	}
	// end
	return self;
}

/*
- (void)dealloc {
	[self.imageRep release];
	[super dealloc];
}
*/

- (BOOL)isVerticallyCentered
{
	return YES;
}

- (BOOL)isHorizontallyCentered
{
	return YES;
}

- (void)drawRect:(NSRect)aRect
{
	NSRect  myRect;

	myRect = [self bounds];
	if ([self.imageRep isKindOfClass:[NSPDFImageRep class]]) {
		NSPrintInfo *printInfo = [[NSPrintOperation currentOperation] printInfo];
		CGFloat scale = [[[printInfo dictionary] objectForKey:NSPrintScalingFactor] doubleValue];
		// The page being printed, at its own size.
		myRect.size = [(NSPDFImageRep *)self.imageRep bounds].size;
		myRect.size.height = myRect.size.height * scale;
		myRect.size.width = myRect.size.width * scale;

		[self.imageRep drawInRect: myRect];
	} else {
		NSEraseRect(myRect);
		[self.imageRep draw];
	}
}


- (BOOL)knowsPageRange:(NSRangePointer)range
{
	if ([self.imageRep isKindOfClass:[NSPDFImageRep class]]) {
		range->location = 1;
		range->length = [(NSPDFImageRep *)self.imageRep pageCount];
		return YES;
	} else {
		return NO;
	}
}

- (NSRect)rectForPage:(NSInteger)pageNumber
{
	// This method will only be called when knowsPageRange: return YES, i.e. only
	// if self.imageRep is a NSPDFImageRep.
	NSPDFImageRep *pdfRep = (NSPDFImageRep *)self.imageRep;
	NSInteger		thePage;
	NSRect	aRect;

	thePage = pageNumber;
	if (thePage < 1)
		thePage = 1;
	if (thePage > [pdfRep pageCount])
		thePage = [pdfRep pageCount];
	[pdfRep setCurrentPage: thePage - 1];

	aRect.origin.x = 0;
	aRect.origin.y = 0;
	aRect.size = [pdfRep bounds].size;

	NSPrintInfo *printInfo = [[NSPrintOperation currentOperation] printInfo];
	CGFloat scale = [[[printInfo dictionary] objectForKey:NSPrintScalingFactor] doubleValue];
	aRect.size.height = aRect.size.height * scale;
	aRect.size.width = aRect.size.width * scale;
	// A page larger than the view at this scale is not cut.
	NSSize frame = self.frame.size;
	if (aRect.size.width > frame.width || aRect.size.height > frame.height)
		[self setFrameSize:NSMakeSize(MAX(frame.width, aRect.size.width), MAX(frame.height, aRect.size.height))];

	return aRect;
}

@end
