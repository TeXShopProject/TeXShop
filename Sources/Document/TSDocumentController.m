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
 * $Id: TSDocumentController.m 260 2007-08-08 22:51:09Z richard_koch $
 *
 * Created by Richard Koch on Sun Feb 16 2003.
 * Parts of this code are taken from Apple's example SimpleToolbar
 *
 */


#import "TSDocumentController.h"
#import "TSOlderPanelLayout.h"
#import "TSEncodingSupport.h"
#import "TSDocument.h"
#import "TSAnnotationGuard.h"
#import <objc/message.h>
#import "TSSpreadCombineJob.h"

// The names a file is known by: its path, which stays when the file is saved anew, and its number on its volume,
// which is the same through a hard link or in other letter case.
static NSSet<NSString *> *TSNamesOfFile(NSURL *url)
{
	if (! url.isFileURL)
		return [NSSet set];
	NSString *path = url.path.stringByResolvingSymlinksInPath;
	NSDictionary<NSFileAttributeKey, id> *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath: path error: NULL];
	NSNumber *volume = attributes[NSFileSystemNumber], *number = attributes[NSFileSystemFileNumber];
	if (volume == nil || number == nil)
		return [NSSet setWithObject: path];
	return [NSSet setWithObjects: path, [NSString stringWithFormat: @"%@:%@", volume, number], nil];
}

/// A file being opened, and what waits for its document.
@interface TSFileOpening : NSObject
@property (nonatomic, readonly, copy) NSSet<NSString *> *names;
@property (nonatomic, readonly) NSMutableArray<void (^)(NSDocument *)> *handlers;
- (instancetype)initWithNames:(NSSet<NSString *> *)names;
@end

@implementation TSFileOpening

- (instancetype)initWithNames:(NSSet<NSString *> *)names
{
	if ((self = [super init])) {
		_names = [names copy];
		_handlers = [NSMutableArray array];
	}
	return self;
}

@end

@implementation TSDocumentController : NSDocumentController

- (id)init
{
    id result = [super init];
	doList = YES;
    return result;
}


- (void)initializeEncoding  // the idea is that this is called after preferences is set up
{
	// We use the _encoding field to store the encoding to be used for the
	// next openend file. Normally, this is just the default encoding, and
	// we use that as the initial value of _encoding. However, in the open
	// dialog, the user can choose a custom encoding; if that happens, then
	// the value of _encoding is modified (see runModalOpenPanel below).
	// This happens before openDocument: is called.
	_encoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
}

- (NSStringEncoding)encoding
{
    	return _encoding;
}

- (NSString *)defaultType
{
 //   return @"org.tug.tex";
    return @"edu.uo.texshop.tex";
}

- (IBAction)newDocument:(id)sender
{
	_encoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
	[super newDocument: sender];
}



- (IBAction)openDocument:(id)sender
{
	[super openDocument: sender];
	// _encoding = [[TSEncodingSupport sharedInstance] defaultEncoding]; Terada Yusuke says to comment it out
}


- (NSInteger)runModalOpenPanel:(NSOpenPanel *)openPanel forTypes:(NSArray *)extensions
{
	NSInteger					result;

	// Set an accessory view, with the encoding popup button in it.
	TSFitLabelsBeforePopUps(encodingView);
	[openPanel setAccessoryView: encodingView];
//	[encodingView retain];	// FIXME: Is this line really necessary?

	// Create the contents of the encoding menu on the fly & select the active encoding
	[encodingMenu removeAllItems];
	[[TSEncodingSupport sharedInstance] addEncodingsToMenu:[encodingMenu menu] withTarget:0 action:0];
	[encodingMenu selectItemWithTag: [[TSEncodingSupport sharedInstance] defaultEncoding]];

	_chosenEncodingURLs = nil;
	result = [super runModalOpenPanel: openPanel forTypes: extensions];
	if (result == YES) {
		_encoding = [[encodingMenu selectedCell] tag];
		// An encoding other than the default is the user's choice for these files;
		// with the default, the encoding of each file is detected.
		_chosenEncoding = _encoding;
		_chosenEncodingURLs = nil;
		if (_encoding != [[TSEncodingSupport sharedInstance] defaultEncoding]) {
			_chosenEncodingURLs = [NSMutableSet set];
			for (NSURL *url in openPanel.URLs)
				[_chosenEncodingURLs addObject: url.URLByStandardizingPath];
		}
	}
	return result;
}

// An encoding chosen in the Open panel is for the opening it was chosen for. When the file is
// already open, or the opening fails, it is not read; the choice must not be left for a later
// reading of the file, such as a reload after an external change. Every way of opening asks
// documentForURL: for an open document first; the completion handler covers failures.
- (NSDocument *)documentForURL:(NSURL *)url
{
	NSDocument *document = [super documentForURL: url];
	NSURL *key = url.URLByStandardizingPath;
	if (document && key)
		[_chosenEncodingURLs removeObject: key];
	return document;
}

// A document that cannot be made is never read, whichever way it is opened.
- (id)makeDocumentWithContentsOfURL:(NSURL *)url ofType:(NSString *)typeName error:(NSError **)outError
{
	id document = [super makeDocumentWithContentsOfURL: url ofType: typeName error: outError];
	NSURL *key = url.URLByStandardizingPath;
	if (! document && key)
		[_chosenEncodingURLs removeObject: key];
	return document;
}

- (void)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)displayDocument completionHandler:(void (^)(NSDocument *, BOOL, NSError *))completionHandler
{
	NSURL *key = url.URLByStandardizingPath;
	TSFileOpening *opening = [self beginOpeningURL: url];
	[super openDocumentWithContentsOfURL: url display: displayDocument completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error) {
		[self endOpening: opening document: document];
		if (key)
			[self->_chosenEncodingURLs removeObject: key];
		if (completionHandler)
			completionHandler(document, documentWasAlreadyOpen, error);
	}];
}

// macOS opens the files of the last launch again through here.
- (void)reopenDocumentForURL:(NSURL *)urlOrNil withContentsOfURL:(NSURL *)contentsURL display:(BOOL)displayDocument completionHandler:(void (^)(NSDocument *, BOOL, NSError *))completionHandler
{
	TSFileOpening *opening = [self beginOpeningURL: urlOrNil];
	[super reopenDocumentForURL: urlOrNil withContentsOfURL: contentsURL display: displayDocument completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error) {
		[self endOpening: opening document: document];
		if (completionHandler)
			completionHandler(document, documentWasAlreadyOpen, error);
	}];
}

// macOS checks whether each file is open as it is asked for, before it opens any of several files: one opened
// in between, as the root of another, would be opened twice.
- (TSFileOpening *)beginOpeningURL:(NSURL *)url
{
	NSSet<NSString *> *names = TSNamesOfFile(url);
	if (names.count == 0)
		return nil;
	TSFileOpening *opening = [[TSFileOpening alloc] initWithNames: names];
	if (_openings == nil)
		_openings = [NSMutableArray array];
	[_openings addObject: opening];
	return opening;
}

- (TSFileOpening *)openingOfFileNamed:(NSSet<NSString *> *)names
{
	for (TSFileOpening *opening in _openings)
		if ([opening.names intersectsSet: names])
			return opening;
	return nil;
}

- (void)endOpening:(TSFileOpening *)opening document:(NSDocument *)document
{
	if (opening == nil)
		return;
	[_openings removeObjectIdenticalTo: opening];
	if (document == nil)
		return;
	for (void (^handler)(NSDocument *) in opening.handlers)
		handler(document);
}

- (BOOL)isOpeningDocumentAtURL:(NSURL *)url whenOpen:(void (^)(NSDocument *document))handler
{
	TSFileOpening *opening = [self openingOfFileNamed: TSNamesOfFile(url)];
	if (opening == nil)
		return NO;
	NSDocument *document = [self documentForURL: url];
	if (document != nil)
		handler(document); // read already; its windows follow
	else
		[opening.handlers addObject: [handler copy]];
	return YES;
}

- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url
{
	NSURL *key = url.URLByStandardizingPath;
	if (! key || ! [_chosenEncodingURLs containsObject: key])
		return NO;
	[_chosenEncodingURLs removeObject: key];
	*encoding = _chosenEncoding;
	return YES;
}

// A combined PDF is a temporary file: it is not a recent document.
- (void)noteNewRecentDocument:(NSDocument *)aDocument
{
	if (doList && ! TSSpreadCombineURLIsTemporary(aDocument.fileURL))
		[super noteNewRecentDocument:aDocument];
}

- (void)noteNewRecentDocumentURL:(NSURL *)url
{
	if (! TSSpreadCombineURLIsTemporary(url))
		[super noteNewRecentDocumentURL:url];
}

- (void)listDocument:(BOOL)value;
{
	doList = value;
}



/* The code below was an attempt to support the "Stationery Bit", but I don't know how to find its
 value in Cocoa. NSFileImmutable isn't it.
 
 

- (id)openDocumentWithContentsOfURL:(NSURL *)absoluteURL display:(BOOL)displayDocument error:(NSError **)outError
{
	
	NSString *path = [absoluteURL path];
	if (path) {
		NSFileManager *fileManager = [NSFileManager defaultManager];
		NSDictionary *values = [fileManager attributesOfItemAtPath: path error: NULL];
		NSNumber *theResult = [values objectForKey: NSFileImmutable];
		if ([theResult boolValue])
			NSLog(@"it is stationery");
		NSLog([theResult stringValue]);
	}
	
	return [super openDocumentWithContentsOfURL:absoluteURL display:displayDocument error:outError];
}
*/

/*

- (void)closeAllDocumentsWithDelegate:(id)delegate didCloseAllSelector:(SEL)didCloseAllSelector contextInfo:(void *)contextInfo
{
    NSLog(@"documents should terminate");
    
    NSArray *myDocuments = [self documents];
    NSInteger i;
    id obj;
    i = 1;
    while (i < [myDocuments count]) {
        obj = [myDocuments objectAtIndex: (i - 1)];
        i++;
        if ([(TSDocument *)obj skipTextWindow])
            [(TSDocument *)obj close];
    }
    [super closeAllDocumentsWithDelegate:delegate didCloseAllSelector:didCloseAllSelector contextInfo: contextInfo];

}
*/

+ (TSDocumentController *)sharedTeXShopController
{
	NSDocumentController *shared = NSDocumentController.sharedDocumentController;
	if (![shared isKindOfClass:TSDocumentController.class])
		return nil;
	return (TSDocumentController *)shared; // Swift: shared as? TSDocumentController
}

- (void)openOwnTextFileAtURL:(NSURL *)url completionHandler:(void (^)(NSDocument *document))completionHandler
{
	// A symbolic link is opened as the file it points to: its type is the link's own.
	NSURL *file = url.URLByStandardizingPath.URLByResolvingSymlinksInPath;
	// A copy of the file open for preview only (opened before it became one of TeXShop's files,
	// or through another name) has no source. It is left as it is, with its annotations, and the
	// file is opened for editing beside it; a copy open for editing is used.
	BOOL previewOnly = NO;
	for (NSDocument *document in [self documents]) {
		if (! [document isKindOfClass: [TSDocument class]] || ! [(TSDocument *)document isSameFileAs: file])
			continue;
		if (! [(TSDocument *)document externalEditor]) {
			[document showWindows];
			if (completionHandler)
				completionHandler(document);
			return;
		}
		previewOnly = YES;
	}
	if (previewOnly) {
		NSError *error = nil;
		NSString *type = [self typeForContentsOfURL: file error: &error];
		NSDocument *document = type ? [self makeDocumentWithContentsOfURL: file ofType: type error: &error] : nil;
		if (document) {
			[self addDocument: document];
			[document makeWindowControllers];
			[document showWindows];
		} else if (error)
			[self presentError: error];
		if (completionHandler)
			completionHandler(document);
		return;
	}
	[self openDocumentWithContentsOfURL: file display: YES
		completionHandler: ^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error) {
			if (completionHandler)
				completionHandler(document);
		}];
}

#pragma mark Unsaved annotations when quitting (Issue #92)

static BOOL TSReviewingForQuit;

+ (BOOL)reviewingForQuit
{
    return TSReviewingForQuit;
}

- (NSArray<TSDocument *> *)documentsWithUnsavedAnnotations
{
    NSMutableArray<TSDocument *> *documents = [NSMutableArray array];
    for (NSDocument *document in [self documents])
        if ([document isKindOfClass: [TSDocument class]] && [(TSDocument *)document annotationsUnsaved])
            [documents addObject: (TSDocument *)document];
    return documents;
}

- (BOOL)hasEditedDocuments
{
    return [super hasEditedDocuments] || [self documentsWithUnsavedAnnotations].count > 0;
}

- (BOOL)annotationsMayBeDiscardedOnQuit
{
    for (TSDocument *document in [self documentsWithUnsavedAnnotations])
        if (! [document annotationModelMayBeDiscardedWithToken: TSAnnotationTokenQuit])
            return NO;
    return YES;
}

- (void)revokeAnnotationDiscardsForQuit
{
    for (NSDocument *document in [self documents])
        if ([document isKindOfClass: [TSDocument class]])
            [(TSDocument *)document revokeAnnotationDiscardWithToken: TSAnnotationTokenQuit];
}

// Each PDF with unsaved annotations is asked about first, then the unsaved text as before.
- (void)reviewUnsavedDocumentsWithAlertTitle:(NSString *)title cancellable:(BOOL)cancellable delegate:(id)delegate
                        didReviewAllSelector:(SEL)didReviewAllSelector contextInfo:(void *)contextInfo
{
    BOOL goOn = YES;
    // Quitting that cannot be cancelled asks without Cancel.
    for (TSDocument *document in [self documentsWithUnsavedAnnotations])
        if (! TSAnnotationGuardGoesOn([document guardAnnotationsWithToken: TSAnnotationTokenQuit interactive: YES cancellable: cancellable]) && cancellable) {
            goOn = NO;
            break;
        }
    if (goOn && [super hasEditedDocuments]) {
        TSReviewingForQuit = YES;
        __weak TSDocumentController *weakSelf = self;
        void (^answer)(BOOL) = ^(BOOL didReviewAll) {
            TSReviewingForQuit = NO;
            if (! didReviewAll)
                [weakSelf revokeAnnotationDiscardsForQuit];
            if (delegate && didReviewAllSelector)
                ((void (*)(id, SEL, NSDocumentController *, BOOL, void *))objc_msgSend)(delegate, didReviewAllSelector, self, didReviewAll, contextInfo);
        };
        [super reviewUnsavedDocumentsWithAlertTitle: title cancellable: cancellable delegate: self
                               didReviewAllSelector: @selector(documentController:didReviewAll:contextInfo:)
                                        contextInfo: (void *)CFBridgingRetain(answer)];
        return;
    }
    if (! goOn)
        [self revokeAnnotationDiscardsForQuit];
    if (delegate && didReviewAllSelector)
        ((void (*)(id, SEL, NSDocumentController *, BOOL, void *))objc_msgSend)(delegate, didReviewAllSelector, self, goOn, contextInfo);
}

- (void)documentController:(NSDocumentController *)controller didReviewAll:(BOOL)didReviewAll contextInfo:(void *)contextInfo
{
    void (^answer)(BOOL) = CFBridgingRelease(contextInfo);
    answer(didReviewAll);
}

@end
