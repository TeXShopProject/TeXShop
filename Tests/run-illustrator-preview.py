#!/usr/bin/env python3
"""An Illustrator (.ai) file that holds PDF content is shown as a PDF; its original is never written.

The production code runs verbatim in a stand-in document of a real NSDocumentController: deciding from
what the file holds (the header %PDF- at the very start, then PDFKit reading it), reading it once with the
model shown first, a restore that reads the document's own file, the original and the private clone
protected against writes and removal (also through links, in either case, and in the folders that hold
them), the save panels and the annotation saves that refuse them and let another name be chosen, and
sharing the selection or the file itself, never a PDF of the same name beside it. Nothing appears on
screen and no settings are read or written: the defaults are in memory.

--mutations runs each mutation and expects a failure."""
from pathlib import Path
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
document = (root / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8')
guard = (root / 'Sources/Preview/TSAnnotationGuard.m').read_text(encoding='utf-8')

FUNCTIONS = ['static BOOL TSIsIllustratorPath(NSString *path)',
             'static NSArray<NSString *> *TSIllustratorNamedComponents(NSURL *url)',
             'static BOOL TSIllustratorComponentsHold(NSArray<NSString *> *outer, NSArray<NSString *> *inner)',
             'static BOOL TSIllustratorIsFile(NSURL *url)',
             'static BOOL TSTrashAuxItemIsGone(NSError *error)',
             'static NSError *TSTrashAuxUnknownError(void)',
             'static NSArray<NSDictionary *> *TSTrashAuxFiles(NSArray<NSString *> *paths, NSFileManager *manager, BOOL (^protects)(NSString *file))']
METHODS = ['- (BOOL) readIllustratorFileAtURL: (NSURL *)url error: (NSError **)outError',
           '- (BOOL) illustratorShownUnconfirmed',
           '- (void) setIllustratorShownUnconfirmed: (BOOL)unconfirmed',
           '-(BOOL)doNotReadSource;\n{',
           '- (BOOL) isIllustratorPreview',
           '+ (NSArray<NSURL *> *) illustratorProtectedURLs',
           '+ (BOOL) illustratorProtectsURL: (NSURL *)url',
           '- (TSDocument *)sharedPreviewDocument',
           '- (BOOL)canSharePreview',
           '+ (NSArray *)illustratorShareItemsOfDocument:(TSDocument *)shared view:(MyPDFKitView *)view',
           '- (BOOL) documentIsPDF',
           '- (NSString *)externalPDFPath\n{',
           '+ (BOOL) isIllustratorPath: (NSString *)path',
           '- (BOOL) readIllustratorFileOpenedAtURL: (NSURL *)absoluteURL result: (BOOL *)result error: (NSError **)outError',
           '- (BOOL) illustratorAllowsWriteToURL: (NSURL *)url error: (NSError **)error',
           '- (void)autosaveWithImplicitCancellability:(BOOL)autosavingIsImplicitlyCancellable completionHandler:',
           '- (void)savePresentedItemChangesWithCompletionHandler:',
           '- (void)doSharePreview:(id)sender',
           '+ (void) saveIllustratorRefusedData: (NSData *)data extension: (NSString *)extension window: (NSWindow *)window']
PANEL = '- (BOOL)panel:(id)sender validateURL:(NSURL *)url error:(NSError **)outError'

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSExternalPDFReload.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *const PdfFileRefreshKey = @"PdfFileRefresh";
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, m); failures++; } } while (0)

// The encodings the Open panel chose: each opening takes the choice for its URL.
@interface TSDocumentController : NSDocumentController
@property NSMutableArray<NSString *> *taken;
- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url;
@end
@implementation TSDocumentController
- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url
{
    if (!self.taken) self.taken = [NSMutableArray array];
    [self.taken addObject:url.path.lastPathComponent];
    return NO;
}
@end

// The Preview: its PDF and its selection, as MyPDFKitView gives them.
@interface MyPDFKitView : NSObject
@property PDFDocument *document;
@property BOOL selected;
@property NSData *selectionData;
@property NSRect bounds;
@end
@implementation MyPDFKitView
- (BOOL)hasSelectionToShare { return self.selected; }
- (NSData *)PDFImageDataFromSelection { return self.selectionData; }
@end

FUNCTIONS

@interface TSDocument : NSDocument {
@public
    BOOL _illustratorPreview, fileIsTex, _illustratorShownUnconfirmed, _hasReadSource, _choosingEncoding;
    NSInteger _presenterSaves;
    PDFDocument *_illustratorModel;
    NSString *_illustratorSignature, *_illustratorChangeTime;
}
@property MyPDFKitView *myPDFKitView;
@property (weak) TSDocument *rootDocument;
@property BOOL readAsSource;
@end
@implementation TSDocument
- (instancetype)init { if ((self = [super init])) fileIsTex = YES; return self; }
- (MyPDFKitView *)pdfKitView { return self.myPDFKitView; }
- (BOOL)opensForPreview { return NO; }
- (BOOL)isBeingReplacedIn { return NO; }
// The sharing picker and the ordinary share: recorded.
static NSMutableArray *pickedItems; static NSUInteger pickers, ordinaryShares;
- (void)showSharingPickerForItems:(NSArray *)items view:(MyPDFKitView *)view sender:(id)sender { pickers++; pickedItems = [items mutableCopy]; }
- (void)shareOrdinaryPreview:(id)sender { ordinaryShares++; }
// The alert telling a refused file: counted, not shown.
static NSUInteger protectedReports;
+ (void) reportIllustratorProtectedURL: (NSURL *)url { protectedReports++; }
+ (id<NSOpenSavePanelDelegate>) illustratorSavePanelGuard { return [NSClassFromString(@"TSIllustratorSavePanelGuard") new]; }
// The end of trashAUXWithAggressiveness:, given the files kept after filtering.
- (void)trashKept:(NSArray<NSString *> *)kept
{
    NSMutableArray *pathsToBeMoved;
TRASH
}
- (BOOL)readFromURL:(NSURL *)absoluteURL ofType:(NSString *)typeName error:(NSError **)outError
{
READ
	self.readAsSource = YES;
	return YES;
}
METHODS
@end

@interface TSIllustratorSavePanelGuard : NSObject <NSOpenSavePanelDelegate>
@end
@implementation TSIllustratorSavePanelGuard
PANEL
@end

// The user of the save panel of the annotations: files chosen in order.
@interface User : NSObject <TSAnnotationGuardUI>
@property NSMutableArray *choices;
@property NSUInteger forbidden, protectedTold, failed;
@end
@implementation User
- (TSAnnotationAnswer)askToSaveAnnotationsOf:(NSString *)name cancellable:(BOOL)cancellable { return TSAnnotationAnswerSave; }
- (NSURL *)chooseURLWithName:(NSString *)name inDirectory:(NSURL *)directory
{
    id c = self.choices.firstObject; if (c) [self.choices removeObjectAtIndex:0];
    return c;
}
- (void)reportForbiddenURL:(NSURL *)url { self.forbidden++; }
- (void)reportFailureToWriteURL:(NSURL *)url { self.failed++; }
- (void)reportProtectedURL:(NSURL *)url { self.protectedTold++; }
@end
// One that cannot tell the reason: told as a forbidden file.
@interface OlderUser : User
@end
@implementation OlderUser
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(reportProtectedURL:) ? NO : [super respondsToSelector:s]; }
@end

// The file system calls of trashing: recorded, and what happens while trashing is up to the test.
static NSUInteger trashCalls, removeCalls;
static BOOL (^whileTrashing)(NSURL *url, NSError **error);
static BOOL StandInTrash(id self, SEL _cmd, NSURL *url, NSURL **resulting, NSError **error)
{
    trashCalls++;
    return whileTrashing(url, error);
}
static BOOL StandInRemove(id self, SEL _cmd, NSString *path, NSError **error) { removeCalls++; return YES; }

// Save panels: answered in turn from a script, never shown.
static NSMutableArray *panelAnswers; static NSUInteger panelsShown; static NSArray *panelTypes; static id panelDelegate;
static NSURL *panelURL;
static void StandInBeginSheet(NSSavePanel *self, SEL _cmd, NSWindow *window, void (^handler)(NSInteger))
{
    panelsShown++; panelTypes = self.allowedContentTypes; panelDelegate = self.delegate;
    id answer = panelAnswers.firstObject; if (answer) [panelAnswers removeObjectAtIndex:0];
    panelURL = [answer isKindOfClass:[NSURL class]] ? answer : nil;
    handler(panelURL ? NSModalResponseOK : NSModalResponseCancel);
}
static NSURL *StandInPanelURL(NSSavePanel *self, SEL _cmd) { return panelURL; }
static void Spin(void) { for (int i = 0; i < 5; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true); }

static NSString *dir;
static NSURL *U(NSString *name) { return [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]]; }
static void WritePDF(NSString *name, NSUInteger pages)
{
    PDFDocument *pdf = [PDFDocument new];
    for (NSUInteger i = 0; i < pages; i++) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(60 + i, 80)];
        [image lockFocus]; [[NSColor blackColor] set]; NSRectFill(NSMakeRect(5, 5, 10, 10)); [image unlockFocus];
        [pdf insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    }
    CHECK([pdf.dataRepresentation writeToURL:U(name) atomically:YES], "write PDF");
}
static void WriteBytes(NSString *name, NSString *text) { [[text dataUsingEncoding:NSASCIIStringEncoding] writeToURL:U(name) atomically:YES]; }
static NSString *Digest(NSURL *url)
{
    NSData *d = [NSData dataWithContentsOfURL:url]; unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string]; for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", h[i]];
    return s;
}
static TSDocument *Open(NSString *name, NSError **error)
{
    return [[TSDocument alloc] initWithContentsOfURL:U(name) ofType:@"public.data" error:error];
}

static void TestDecision(void)
{
    TSDocumentController *controller = (TSDocumentController *)[TSDocumentController sharedDocumentController];
    [SUD setBool:NO forKey:PdfFileRefreshKey];
    WritePDF(@"figure.ai", 2);
    WritePDF(@"figure.pdf", 5);
    controller.taken = nil;
    NSError *error = nil;
    TSDocument *doc = Open(@"figure.ai", &error);
    CHECK(doc && doc.isIllustratorPreview && !doc.readAsSource, "a PDF-compatible .ai is shown as a PDF, not read as a source");
    CHECK(doc->_illustratorModel.pageCount == 2, "the PDF read from the file itself is the one shown, not the PDF beside it");
    CHECK(doc->_illustratorSignature.length > 0, "the file state it was read in is kept");
    CHECK(TSExternalPDFCloneURL(doc->_illustratorModel) == nil, "without file checks the file itself is read, as for a PDF");
    CHECK([controller.taken containsObject:@"figure.ai"], "an encoding chosen in the Open panel is taken and not kept for another document");
    doc->fileIsTex = NO;
    CHECK([doc documentIsPDF], "it counts as a PDF document");
    CHECK([[doc externalPDFPath] isEqualToString:U(@"figure.ai").path], "the file followed is the .ai itself");

    // Read again (a revert): the PDF shown stays, even when the file no longer reads.
    PDFDocument *shown = doc->_illustratorModel;
    WriteBytes(@"figure.ai", @"%!PS-Adobe-3.0 no longer a PDF");
    CHECK([doc readFromURL:U(@"figure.ai") ofType:@"public.data" error:NULL] && doc->_illustratorModel == shown, "reading again keeps the PDF shown");

    WritePDF(@"UPPER.AI", 1);
    CHECK(Open(@"UPPER.AI", NULL).isIllustratorPreview, "the extension is told in either case");

    error = nil;
    WriteBytes(@"postscript.ai", @"%!PS-Adobe-3.0 EPSF-3.0\n%%Creator: Adobe Illustrator\n");
    CHECK(Open(@"postscript.ai", &error) == nil, "an .ai without PDF content is not opened");
    CHECK(error.code == NSFileReadCorruptFileError && [error.localizedDescription containsString:@"postscript.ai"] &&
          error.localizedRecoverySuggestion.length > 0, "it is told why, with what to check in Illustrator");
    NSString *notPDF = error.localizedDescription;

    error = nil;
    WriteBytes(@"broken.ai", @"%PDF-1.7\nthis is not a PDF at all\n");
    CHECK(Open(@"broken.ai", &error) == nil && error.code == NSFileReadCorruptFileError, "a header without a readable PDF is not opened");
    CHECK(![error.localizedDescription isEqualToString:notPDF] && [error.localizedDescription containsString:@"broken.ai"], "and is told apart from one without PDF content");

    WritePDF(@"shifted.pdf", 1);
    NSMutableData *shifted = [NSMutableData dataWithBytes:" " length:1];
    [shifted appendData:[NSData dataWithContentsOfURL:U(@"shifted.pdf")]];
    [shifted writeToURL:U(@"shifted.ai") atomically:YES];
    CHECK(Open(@"shifted.ai", NULL) == nil, "the header is looked for at the very start only");

    error = nil;
    CHECK(Open(@"missing.ai", &error) == nil, "a missing file is not opened");
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    CHECK([underlying.domain isEqualToString:NSPOSIXErrorDomain] && underlying.code == ENOENT, "with the error of the file system");

    WritePDF(@"template.ait", 1);
    TSDocument *template = Open(@"template.ait", NULL);
    CHECK(template && !template.isIllustratorPreview && template.readAsSource, "an Illustrator template is not taken for one");

    [SUD setBool:YES forKey:PdfFileRefreshKey];
    WritePDF(@"checked.ai", 3);
    TSDocument *checked = Open(@"checked.ai", NULL);
    CHECK(checked.isIllustratorPreview && checked->_illustratorModel.pageCount == 3, "with file checks it is read as well");
    CHECK(TSExternalPDFCloneURL(checked->_illustratorModel) != nil, "from a private clone, as a PDF opened by itself is");
    [SUD setBool:NO forKey:PdfFileRefreshKey];

    // AppKit restores a document from another file: the file read is shown, and the original is compared at the first check.
    WritePDF(@"restored.ai", 4);
    WritePDF(@"restored copy", 2);
    controller.taken = nil;
    error = nil;
    TSDocument *restored = [[TSDocument alloc] initForURL:U(@"restored.ai") withContentsOfURL:U(@"restored copy") ofType:@"public.data" error:&error];
    CHECK(restored.isIllustratorPreview && restored->_illustratorModel.pageCount == 2, "a restored Illustrator file shows the copy it was restored from");
    CHECK(restored.illustratorShownUnconfirmed && restored->_illustratorSignature == nil, "and its original is not taken for what is shown");
    CHECK([restored.fileURL.path isEqualToString:U(@"restored.ai").path], "and stays the document of its own file");
    CHECK([controller.taken containsObject:@"restored.ai"] && [controller.taken containsObject:@"restored copy"], "no encoding is kept for either URL");
    CHECK(!doc.illustratorShownUnconfirmed, "a file opened from itself is what is shown");
    WriteBytes(@"restored text", @"%!PS-Adobe-3.0 not a PDF");
    CHECK([[TSDocument alloc] initForURL:U(@"restored2.ai") withContentsOfURL:U(@"restored text") ofType:@"public.data" error:NULL] == nil,
          "a copy without PDF content is not opened");

    // Renamed to another extension it stays shown as a PDF, and its source is not read.
    doc.fileURL = U(@"figure.artwork");
    CHECK([doc doNotReadSource], "a renamed Illustrator file is not read as a source");
    CHECK(![Open(@"other.pdf", NULL) isIllustratorPreview], "the PDF beside it is not one");
}

static void TestProtection(void)
{
    NSDocumentController *controller = [NSDocumentController sharedDocumentController];
    for (NSDocument *d in [controller.documents copy]) [controller removeDocument:d];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"art"] withIntermediateDirectories:YES attributes:nil error:NULL];
    WritePDF(@"art/drawing.ai", 1);
    WritePDF(@"other.pdf", 1);
    [fm createSymbolicLinkAtPath:[dir stringByAppendingPathComponent:@"link.pdf"] withDestinationPath:[dir stringByAppendingPathComponent:@"art/drawing.ai"] error:NULL];
    [fm createSymbolicLinkAtPath:[dir stringByAppendingPathComponent:@"artlink"] withDestinationPath:[dir stringByAppendingPathComponent:@"art"] error:NULL];
    [SUD setBool:YES forKey:PdfFileRefreshKey];
    TSDocument *drawing = Open(@"art/drawing.ai", NULL);
    [SUD setBool:NO forKey:PdfFileRefreshKey];
    TSDocument *plain = Open(@"other.pdf", NULL);
    [controller addDocument:drawing];
    [controller addDocument:plain];
    NSURL *original = U(@"art/drawing.ai");
    NSURL *clone = TSExternalPDFCloneURL(drawing->_illustratorModel);
    NSString *before = Digest(original);

    NSArray<NSURL *> *protectedURLs = [TSDocument illustratorProtectedURLs];
    CHECK(protectedURLs.count == 2 && clone && [protectedURLs containsObject:clone], "the original and its private clone are protected");
    CHECK([TSDocument illustratorProtectsURL:original], "the original");
    CHECK([TSDocument illustratorProtectsURL:clone], "the clone it is read from");
    CHECK([TSDocument illustratorProtectsURL:U(@"ART/Drawing.AI")], "in another case of the name");
    CHECK([TSDocument illustratorProtectsURL:U(@"link.pdf")], "through a link named .pdf");
    CHECK([TSDocument illustratorProtectsURL:U(@"art")], "the folder that holds it");
    CHECK([TSDocument illustratorProtectsURL:U(@"artlink")], "a link to that folder");
    CHECK([TSDocument illustratorProtectsURL:[NSURL fileURLWithPath:dir]], "any folder above it");
    CHECK(![TSDocument illustratorProtectsURL:U(@"other.pdf")], "not a PDF opened by itself");
    CHECK(![TSDocument illustratorProtectsURL:U(@"art/drawing-Annotated.pdf")], "not another file beside it");

    // Trash Aux keeps them (TSAnnotationFilterProtected is given the protected files).
    NSArray<NSString *> *kept = nil;
    NSArray<NSString *> *candidates = @[original.path, U(@"art").path, U(@"other.pdf").path];
    CHECK(TSAnnotationFilterProtected(candidates, protectedURLs, &kept) && [kept isEqual:@[U(@"other.pdf").path]], "aux files that are or hold them stay");

    // A save panel asks for another name.
    TSIllustratorSavePanelGuard *panelGuard = [TSIllustratorSavePanelGuard new];
    NSError *error = nil;
    CHECK(![panelGuard panel:nil validateURL:U(@"link.pdf") error:&error] && [error.localizedDescription containsString:@"link.pdf"], "a save panel refuses it, with the reason");
    CHECK([panelGuard panel:nil validateURL:U(@"art/selection.png") error:NULL], "and takes another name");

    // Annotations saved: the original is refused, another name is then written.
    PDFDocument *model = [[PDFDocument alloc] initWithURL:U(@"other.pdf")];
    TSAnnotationNoteEdit(model);
    TSAnnotationSaveTarget *target = [TSAnnotationSaveTarget new];
    target.isProtected = ^BOOL(NSURL *url) { return [TSDocument illustratorProtectsURL:url]; };
    User *user = [User new];
    user.choices = [@[original, U(@"annotated.pdf")] mutableCopy];
    TSAnnotationGuardResult result = TSAnnotationGuardRun(model, TSAnnotationTokenClose, YES, target, user);
    CHECK(result == TSAnnotationGuardContinue && user.protectedTold == 1 && user.forbidden == 0, "annotations are not saved over the original, and it is told why");
    CHECK([target.savedURL isEqual:U(@"annotated.pdf")] && [fm fileExistsAtPath:U(@"annotated.pdf").path], "another name chosen is written");
    TSAnnotationNoteEdit(model);
    OlderUser *older = [OlderUser new];
    older.choices = [@[U(@"link.pdf")] mutableCopy];
    result = TSAnnotationGuardRun(model, TSAnnotationTokenQuit, YES, target, older);
    CHECK(result == TSAnnotationGuardCancelled && older.forbidden == 1, "told as a forbidden file where the reason cannot be told");
    CHECK([Digest(original) isEqualToString:before], "the original is unchanged");

    // Saving: the Illustrator document never writes; no document writes over the original or its folder.
    error = nil;
    CHECK(![drawing illustratorAllowsWriteToURL:U(@"art/copy.tex") error:&error] && error.code == NSFileWriteNoPermissionError, "an Illustrator document saves nowhere");
    CHECK(![plain illustratorAllowsWriteToURL:U(@"link.pdf") error:NULL] && ![plain illustratorAllowsWriteToURL:U(@"art") error:NULL], "no document saves over the original or its folder");
    CHECK([plain illustratorAllowsWriteToURL:U(@"elsewhere.tex") error:NULL], "other places are saved to");
    CHECK([TSDocument isIllustratorPath:@"/x/A.Ai"] && ![TSDocument isIllustratorPath:@"/x/a.ait"], "the name tells an Illustrator file");

    // A moved original is protected where it is now.
    NSURL *moved = U(@"art/drawing.pdf");
    CHECK([fm moveItemAtURL:original toURL:moved error:NULL], "move the original");
    drawing.fileURL = moved;
    CHECK([TSDocument illustratorProtectsURL:moved] && ![TSDocument illustratorProtectsURL:original], "protection follows the file");

    // A document that is not an Illustrator file protects nothing.
    [controller removeDocument:drawing];
    CHECK([TSDocument illustratorProtectedURLs].count == 0 && ![TSDocument illustratorProtectsURL:moved], "closed, nothing is protected");
    [controller removeDocument:plain];
}

static void TestTrashAndAutosave(void)
{
    NSDocumentController *controller = [NSDocumentController sharedDocumentController];
    for (NSDocument *d in [controller.documents copy]) [controller removeDocument:d];
    WritePDF(@"keep.ai", 1);
    WriteBytes(@"main.log", @"log");
    TSDocument *drawing = Open(@"keep.ai", NULL);
    [controller addDocument:drawing];
    Method trash = class_getInstanceMethod([NSFileManager class], @selector(trashItemAtURL:resultingItemURL:error:));
    Method remove = class_getInstanceMethod([NSFileManager class], @selector(removeItemAtPath:error:));
    IMP trashBefore = method_setImplementation(trash, (IMP)StandInTrash);
    IMP removeBefore = method_setImplementation(remove, (IMP)StandInRemove);
    BOOL (^unsupported)(NSURL *, NSError **) = ^BOOL(NSURL *url, NSError **error) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil];
        return NO;
    };
    whileTrashing = unsupported;
    TSDocument *any = [TSDocument new];
    trashCalls = removeCalls = 0;
    [any trashKept:@[U(@"keep.ai").path]];
    CHECK(trashCalls == 0 && removeCalls == 0, "an original kept is neither trashed nor removed");
    trashCalls = removeCalls = 0;
    [any trashKept:@[U(@"main.log").path]];
    CHECK(trashCalls == 1 && removeCalls == 1, "without a trash a file is removed");
    // It becomes the original while trashing is tried: it is not removed.
    whileTrashing = ^BOOL(NSURL *url, NSError **error) { drawing.fileURL = url; return unsupported(url, error); };
    trashCalls = removeCalls = 0;
    [any trashKept:@[U(@"main.log").path]];
    CHECK(trashCalls == 1 && removeCalls == 0, "a file that became the original meanwhile is not removed");
    method_setImplementation(trash, trashBefore);
    method_setImplementation(remove, removeBefore);
    drawing.fileURL = U(@"keep.ai");

    // Autosaving fails, edited or not, and writes nothing; file coordination goes on.
    NSString *before = Digest(U(@"keep.ai"));
    __block NSError *autosaved = nil, *presented = [NSError errorWithDomain:NSCocoaErrorDomain code:1 userInfo:nil];
    __block BOOL autosaveDone = NO;
    [drawing autosaveWithImplicitCancellability:NO completionHandler:^(NSError *e) { autosaved = e; autosaveDone = YES; }];
    CHECK(autosaveDone && autosaved.code == NSFileWriteNoPermissionError, "autosaving an Illustrator file fails");
    [drawing savePresentedItemChangesWithCompletionHandler:^(NSError *e) { presented = e; }];
    CHECK(presented == nil, "another process writing it goes on");
    CHECK([Digest(U(@"keep.ai")) isEqualToString:before], "the original is unchanged");

    // A selection refused just before writing: the same data goes to the name chosen next.
    Method begin = class_getInstanceMethod([NSSavePanel class], @selector(beginSheetModalForWindow:completionHandler:));
    Method url = class_getInstanceMethod([NSSavePanel class], @selector(URL));
    IMP beginBefore = method_setImplementation(begin, (IMP)StandInBeginSheet);
    IMP urlBefore = method_setImplementation(url, (IMP)StandInPanelURL);
    NSData *selection = [@"the selection as it was" dataUsingEncoding:NSUTF8StringEncoding];
    panelAnswers = [@[U(@"keep.ai"), U(@"selection.png")] mutableCopy];
    panelsShown = protectedReports = 0;
    [TSDocument saveIllustratorRefusedData:selection extension:@"png" window:nil];
    Spin();
    CHECK(panelsShown == 2 && protectedReports == 1, "a refused name is told, and another is asked for");
    CHECK([[NSData dataWithContentsOfURL:U(@"selection.png")] isEqual:selection], "the data made first is written");
    CHECK([panelTypes isEqual:@[UTTypePNG]] && [panelDelegate isKindOfClass:[TSIllustratorSavePanelGuard class]], "in the same format, with the panel refusing such files");
    panelAnswers = [@[[NSNull null]] mutableCopy];
    panelsShown = 0;
    [TSDocument saveIllustratorRefusedData:selection extension:@"png" window:nil];
    Spin();
    CHECK(panelsShown == 1 && [Digest(U(@"keep.ai")) isEqualToString:before], "cancelled, nothing is written");
    method_setImplementation(begin, beginBefore);
    method_setImplementation(url, urlBefore);

    // Made from stationery: no file, edited. Autosaving fails all the same.
    drawing.fileURL = nil;
    [drawing updateChangeCount:NSChangeDone];
    __block NSUInteger calls = 0;
    autosaved = nil;
    [drawing autosaveWithImplicitCancellability:NO completionHandler:^(NSError *e) { autosaved = e; calls++; }];
    CHECK(calls == 1 && autosaved.code == NSFileWriteNoPermissionError, "without a file autosaving fails too");
    [controller removeDocument:drawing];
}

static void TestSharing(void)
{
    WritePDF(@"share.ai", 1);
    WritePDF(@"share.pdf", 3);
    TSDocument *doc = Open(@"share.ai", NULL);
    MyPDFKitView *view = [MyPDFKitView new];
    view.document = doc->_illustratorModel;
    doc.myPDFKitView = view;
    CHECK([doc canSharePreview], "without a selection the file itself can be shared");
    NSArray *items = [TSDocument illustratorShareItemsOfDocument:doc view:view];
    CHECK(items.count == 1 && [items.firstObject isEqual:U(@"share.ai")], "it is the .ai itself, not the PDF of the same name beside it");

    view.selected = YES;
    PDFDocument *page = [[PDFDocument alloc] initWithURL:U(@"share.pdf")];
    view.selectionData = [[page pageAtIndex:0] dataRepresentation];
    items = [TSDocument illustratorShareItemsOfDocument:doc view:view];
    CHECK(items.count == 1 && [items.firstObject isKindOfClass:[NSImage class]], "a selection is shared as its image");
    view.selectionData = nil;
    CHECK([TSDocument illustratorShareItemsOfDocument:doc view:view] == nil, "a selection without an image shares nothing, not the whole file");

    TSDocument *chapter = Open(@"other.pdf", NULL);
    chapter.rootDocument = doc;
    view.selected = NO;
    [NSFileManager.defaultManager removeItemAtURL:U(@"share.ai") error:NULL];
    CHECK(![doc canSharePreview] && ![chapter canSharePreview], "a missing file is not shared, also from a document whose root it is");
    CHECK([TSDocument illustratorShareItemsOfDocument:doc view:view] == nil, "nothing to share");
    TSDocument *tex = [TSDocument new];
    CHECK([tex canSharePreview], "other documents share as they always have");

    // A folder where the original was is not shared; a selection still is.
    [NSFileManager.defaultManager createDirectoryAtURL:U(@"share.ai") withIntermediateDirectories:NO attributes:nil error:NULL];
    CHECK(![doc canSharePreview] && [TSDocument illustratorShareItemsOfDocument:doc view:view] == nil, "a folder in its place is not shared");
    view.selected = YES; view.selectionData = [[page pageAtIndex:0] dataRepresentation];
    items = [TSDocument illustratorShareItemsOfDocument:doc view:view];
    CHECK([doc canSharePreview] && items.count == 1 && [items.firstObject isKindOfClass:[NSImage class]], "a selection is shared as its image");
    view.selected = NO;
    WritePDF(@"share-target.ai", 1);
    [NSFileManager.defaultManager removeItemAtURL:U(@"share.ai") error:NULL];
    [NSFileManager.defaultManager createSymbolicLinkAtPath:U(@"share.ai").path withDestinationPath:U(@"share-target.ai").path error:NULL];
    CHECK([doc canSharePreview], "a link to a file is shared");

    // The Share command: the picker is given what is shared; nothing to share is a beep.
    pickers = ordinaryShares = 0;
    [chapter doSharePreview:nil];
    CHECK(pickers == 1 && pickedItems.count == 1 && [pickedItems.firstObject isEqual:U(@"share.ai")], "a chapter shares its Illustrator root itself");
    [NSFileManager.defaultManager removeItemAtURL:U(@"share.ai") error:NULL];
    [chapter doSharePreview:nil];
    CHECK(pickers == 1, "a missing file gives no picker");
    // A selection is shared as its image, from the root too, whether or not the file is there.
    view.selected = YES; view.selectionData = [[page pageAtIndex:0] dataRepresentation];
    CHECK([chapter canSharePreview] && [chapter canSharePreview], "a selection can be shared, asked any number of times");
    [chapter doSharePreview:nil];
    CHECK(pickers == 2 && pickedItems.count == 1 && [pickedItems.firstObject isKindOfClass:[NSImage class]], "the picker is given the image of the selection");
    view.selectionData = nil;
    [chapter doSharePreview:nil];
    CHECK(pickers == 2, "a selection without an image gives no picker");
    view.selected = NO;
    // Renamed: the file where it is now, not its old name nor a PDF beside it.
    WritePDF(@"renamed.artwork", 1); WritePDF(@"renamed.pdf", 2); WriteBytes(@"share.ai", @"old");
    doc.fileURL = U(@"renamed.artwork");
    [chapter doSharePreview:nil];
    CHECK(pickers == 3 && pickedItems.count == 1 && [pickedItems.firstObject isEqual:U(@"renamed.artwork")], "a renamed file is shared where it is now");
    NSUInteger pickersBefore = pickers;
    [tex doSharePreview:nil];
    CHECK(pickers == pickersBefore && ordinaryShares == 1, "other documents share as they always have");
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    dir = [[NSString stringWithUTF8String:argv[1]] stringByResolvingSymlinksInPath];
    [TSDocumentController sharedDocumentController];
    CHECK([[NSDocumentController sharedDocumentController] isKindOfClass:[TSDocumentController class]], "the controller of the test");
    TestDecision();
    TestProtection();
    TestTrashAndAutosave();
    TestSharing();
    if (failures) return 1;
    printf("PASS: Illustrator files with PDF content are shown as PDFs, their originals are kept and shared as they are\n");
} return 0; }
'''


def build(doc_text, guard_text):
    functions = [method(doc_text, f) for f in FUNCTIONS]
    methods = [method(doc_text, m) for m in METHODS]
    panel = method(doc_text, PANEL)
    start = doc_text.index('\tBOOL illustratorRead;\n')
    end = doc_text.index('return illustratorRead;\n', start) + len('return illustratorRead;\n')
    read = doc_text[start:end]
    assert doc_text.count(read) == 1
    start = doc_text.index('    pathsToBeMoved = [NSMutableArray array];\n')
    end = doc_text.index('    failures = [unlisted', start)
    trash = doc_text[start:end]
    assert doc_text.count(trash) == 1
    program = (PROGRAM.replace('FUNCTIONS', '\n'.join(functions))
               .replace('METHODS', '\n'.join(methods)).replace('PANEL', panel).replace('READ\n', read)
               .replace('TRASH\n', trash))
    fragments = [(f, doc_text, t) for f, t in zip(FUNCTIONS, functions)] + [(m, doc_text, t) for m, t in zip(METHODS, methods)]
    fragments += [(PANEL, doc_text, panel), ('readFromURL: the Illustrator decision', doc_text, read),
                  ('trashAUXWithAggressiveness: the files trashed', doc_text, trash)]
    return program, fragments


def run(doc_text, guard_text, label):
    program, fragments = build(doc_text, guard_text)
    with tempfile.TemporaryDirectory(prefix='texshop-illustrator-') as tmp:
        tmp = Path(tmp)
        (tmp / 'test.m').write_text(program, encoding='utf-8')
        (tmp / 'TSAnnotationGuard.m').write_text(guard_text, encoding='utf-8')
        (tmp / 'files').mkdir()
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'UniformTypeIdentifiers', '-I', str(root / 'Tests'),
                        *include_args(root), str(tmp / 'test.m'), str(tmp / 'TSAnnotationGuard.m'),
                        str(root / 'Sources/Preview/TSExternalPDFSnapshot.m'), '-o', str(tmp / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, fragments)
        return subprocess.run([str(tmp / 'test'), str(tmp / 'files')], capture_output=True, text=True, timeout=120)


result = run(document, guard, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: Illustrator files shown as PDFs')

if '--mutations' in sys.argv:
    D, G = 'document', 'guard'
    mutations = {
        'any header': (D, 'if (length < sizeof(head) || memcmp(head, "%PDF-", sizeof(head)) != 0) {', 'if (length < sizeof(head)) {'),
        'the PDF beside it followed': (D, 'if ([path.pathExtension.lowercaseString isEqualToString:@"pdf"] || [self isIllustratorPreview]) return path;',
                                       'if ([path.pathExtension.lowercaseString isEqualToString:@"pdf"]) return path;'),
        'annotations over the original': (G, '                    if (target.isProtected && target.isProtected(url)) {', '                    if (NO) {'),
        'the original read for a restore': (D, '	*result = [self readIllustratorFileAtURL: absoluteURL error: outError];',
                                            '	*result = [self readIllustratorFileAtURL: illustratorURL error: outError];'),
        'the original taken as shown': (D, '		_illustratorShownUnconfirmed = YES;\n', ''),
        'a folder shared': (D, '	return [attributes.fileType isEqualToString: NSFileTypeRegular];', '	return attributes != nil;'),
        'a renamed file read as a source': (D, '	else if ([self isIllustratorPreview] || [TSDocument isIllustratorPath: theFileName])',
                                            '	else if ([TSDocument isIllustratorPath: theFileName])'),
        'folders not held': (D, '		if (TSAnnotationSameFile(url, file) || TSAnnotationDirectoryHoldsFile(url, file))\n			return YES;\n		if (TSIllustratorComponentsHold',
                             '		if (TSAnnotationSameFile(url, file))\n			return YES;\n		if (NO && TSIllustratorComponentsHold'),
        'removed without a second look': (D, '            if (protects(file))\n                continue;\n            NSError *removeError', '            NSError *removeError'),
        'autosaving succeeds': (D, '    if ([self isIllustratorPreview] && ! [self illustratorAllowsWriteToURL: self.fileURL error: &illustratorError]) {',
                                '    if (NO) {'),
        'a refused selection drawn again': (D, '				[TSDocument saveIllustratorRefusedData: data extension: extension window: window];', ''),
        'the URL told without a file': (D, '		if (url)\n			info[NSURLErrorKey] = url;', '		[info addEntriesFromDictionary: @{NSURLErrorKey: url}];'),
        'the image not given to the picker': (D, '        [self showSharingPickerForItems: items view: view sender: sender];\n        return;\n    }\n    [self shareOrdinaryPreview: sender];',
                                              '        if (! [items.firstObject isKindOfClass: [NSImage class]])\n            [self showSharingPickerForItems: items view: view sender: sender];\n        return;\n    }\n    [self shareOrdinaryPreview: sender];'),
        'whole file for a selection': (D, '        if (rep == nil)\n            return nil;', '        if (rep == nil)\n            return @[shared.fileURL];'),
    }
    texts = {D: document, G: guard}
    failed = []
    for name, (which, old, new) in mutations.items():
        assert texts[which].count(old) == 1, name
        changed = dict(texts); changed[which] = texts[which].replace(old, new)
        # The fragments are taken from the mutated text, so the mutation reaches the harness.
        r = run(changed[D], changed[G], name)
        if r.returncode == 0:
            failed.append(name)
        print(('caught' if r.returncode else 'MISSED') + ': ' + name)
    if failed:
        raise SystemExit('FAIL: mutations not caught: ' + ', '.join(failed))
