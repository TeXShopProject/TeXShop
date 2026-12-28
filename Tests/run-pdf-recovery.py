#!/usr/bin/env python3
# added by Terada: Test the application reload methods in an independent PDFKit view.
from pathlib import Path
import os, subprocess, tempfile, sys
from source_tree import include_args
root=Path(__file__).resolve().parents[1]
s=(root/'Sources/Preview/MyPDFKitView.m').read_bytes().decode('utf-8', errors='replace')
# The annotations of the PDF shown before (run-annotation-undo.py checks them) are not part of this test.
s = s.replace('\n    if (document != previousDocument)\n        [self annotationDocumentWillChange];', '', 1)
def method(signature):
    start=s.rindex(signature);return s[start:s.index('\n}',start)+2]
methods='\n'.join(method(x) for x in ['- (void)reShowWithPath:', '- (void)reShowWithDocument:', '- (void)shareDocumentWithSecondView', '- (void)prepareSecond', '- (void) reShowForSecond', '- (void) initializeDisplay', '- (void)removeHideView1:', '- (void)removeHideView2:', '- (void)setDocument:(PDFDocument *)document', '- (instancetype)initWithFrame:'])
window_source=(root/'Sources/Windows/TSPreviewWindow.m').read_text()
def window_method(signature):
    start=window_source.index(signature)
    return window_source[start:window_source.index('\n}',start)+2]
window_methods='\n'.join(window_method(x) for x in ['- (void)close', '- (void)orderWindow:'])
program=r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import <PDFKit/PDFKit.h>
#import "TSExternalPDFReload.h"
#import "TSPreviewAppearance.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSAnnotationSharpness.h"
#import "TSContentWidth.h"
static BOOL atLeastHighSierra=YES,atLeastMojave=YES;
#define SUD NSUserDefaults.standardUserDefaults
#define FlashFixKey @"flash"
#define FlashDelayKey @"delay"
#define LinkPopupsKey @"links"
#define ShowSyncMarksKey @"sync"
#define PdfPageStyleKey @"pageStyle"
#define PdfFirstPageStyleKey @"firstPage"
#define PdfKitFitSizeKey @"fit"
#define NEW_PDF_FIT_TO_WIDTH 2
#define NEW_PDF_FIT_TO_HEIGHT 3
#define PDF_FIT_TO_WINDOW 4
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
static inline BOOL TSContentAllMeasured(PDFDocument *document, PDFDisplayBox box) { return NO; }
static NSInteger screenUpdates=0;
#define NSDisableScreenUpdates() (screenUpdates++)
#define NSEnableScreenUpdates() (screenUpdates--)
// Links found in the text have a test of their own (run-preview-detected-links.py).
static void TSPreviewApplyDetectedLinks(PDFView *view) { (void)view; }
#import "HideView.h"
// Exercise the production close/order methods without displaying a real window.
@interface WindowOrdering:NSObject
@property (getter=isVisible) BOOL visible;
@property BOOL refuseOrdering;
@property NSInteger relativeWindowNumber;
- (void)close;
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)number;
@end
@implementation WindowOrdering
- (void)close {[self orderWindow:NSWindowOut relativeTo:0];}
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)number {
 self.relativeWindowNumber=number;
 if (!self.refuseOrdering) self.visible=(place!=NSWindowOut);
}
@end
@class TestDocument;
@interface TestWindow:WindowOrdering
@property (weak) id delegate;
@property BOOL noPdfFile,previewClosed,windowIsSplit,willClose;
@property (readonly) BOOL orderedIn;
@property (weak) PDFView *activeView;
@property (weak) TestDocument *myDocument;
@end
@interface TestDocument:NSObject
@property BOOL externalEditor,pdfSinglePage,previewDisplaysRTL,previewDisplaysAsBook;
@property BOOL annotationsExist,skipTextWindow;
@property NSInteger stringWindowAlignment;
@property NSInteger numberingCorrection;
@property TestWindow *pdfKitWindow;
@property NSTimer *pdfRefreshTimer;
@property PDFView *myPDFKitView2;
// The page box of Preview › Page Box: CropBox, as in a new document (run-preview-page-box.py).
@property PDFDisplayBox previewDisplayBox;
@property NSUInteger previewBoxOutlines;
- (void)resetPreviewPageBox;
- (void)annotationWindowWillClose:(id)window;
- (void)invalidateRestorableState;
@end
@implementation TestDocument
- (instancetype)init {if ((self=[super init])) _previewDisplayBox=kPDFDisplayBoxCropBox; return self;}
- (void)resetPreviewPageBox {self.previewDisplayBox=kPDFDisplayBoxCropBox;}
- (void)invalidateRestorableState {}
- (void)updatePreviewLayoutControls {}
- (void)notePDFLoadedAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime {}
- (BOOL)externalPDFChecksAllowed {return self.pdfRefreshTimer != nil;}
- (void)callSaveAnnotations {}
- (void)annotationWindowWillClose:(id)window {}
- (void)close {}
@end
@implementation TestWindow
static BOOL TSPreviewWindowsTerminating = NO;
WINDOW_METHODS
@end
@interface RecoveryView:PDFView <TSContentWidthMeasuring> {
    BOOL _pdfViewReady;
    BOOL _editMode,protectFind,downOverLink,showSync,fromTypesetOrQuit,firstTimeSave;
    NSInteger pageStyle,firstPageStyle,resizeOption;
    NSMutableArray *_searchResults;
    NSTableView *_searchTable;
    NSInteger totalPages,totalRotation,secondTheIndex;
    NSTextField *totalPage,*stotalPage,*totalPage1,*currentPage0,*scurrentPage,*currentPage1;
    BOOL drawMark,secondNeedsInitialization;
    NSRect secondVisibleRect,secondFullRect;
    TSExternalPDFPosition secondViewport;
    NSView *pinnedLinkPreview;
    BOOL _measuringContent;
}
@property BOOL firstTime,oldUsed,doScroll,skipLinks,globalLongTerm;
@property NSInteger handlingLink,timerNumber,stringAlignment;
@property NSString *oneOffSearchString;
@property TestWindow *myPDFWindow;
@property TestDocument *myDocument;
@property id sourceFiles;
@property (weak) PDFDocument *searched;
@property BOOL PDFFlashFix,releaseDocument;
@property NSTimeInterval PDFFlashDelay;
@property HideView *myHideView1,*myHideView2;
-(BOOL)doReleaseDocument;
-(void)setup;
-(void)setupPageStyle;
-(void)setupMagnificationStyle;
-(void)setupOutline;
-(void)showActivePartInOutline;
-(void)initializeDisplay;
-(void)cleanupMarquee:(BOOL)b;
-(NSImage*)screenCacheImageForView:(NSView*)v;
-(void)reShowWithPath:(NSString*)path;
-(void)reShowWithDocument:(PDFDocument*)document;
-(void)prepareSecond;
-(void)reShowForSecond;
@end
@implementation RecoveryView
-(void)doKillPopup {self.handlingLink=0; self.globalLongTerm=NO; self.timerNumber++;}
-(void)increaseTimerNumber {self.timerNumber++;}
-(void)updateDarkModeInversion {}
-(void)updateBoxOutlines {}
-(void)scaleChanged:(id)sender {}
-(BOOL)doReleaseDocument{return self.releaseDocument;}
-(void)setup{[self initializeDisplay];}
-(void)setupPageStyle{}
-(void)setupMagnificationStyle{}
// Fit to Content Width has its own test, run-fit-content-width.py.
-(void)fitContentWidth{}
-(void)measureContentLater{}
// The turns of the pages have their own test, run-preview-switch-views.py.
-(BOOL)turnsPages{return NO;}
-(void)turnPagesOfNewDocument{}
// Without a drawer the production method returns at once; the drawer's Find has its own test.
-(void)observePreviewDrawerFind{}
-(void)setupAnnotationList{}
-(void)setupOutline{}
// The search itself has its own test, run-drawer-search-result.py.
-(void)searchDrawerAgain{self.searched=self.document;}
// The drawer has its own test, run-preview-reopen-outline.py.
-(void)showActivePartInOutline{}

-(void)cleanupMarquee:(BOOL)b{}
-(NSImage*)screenCacheImageForView:(NSView*)v{
 NSImage *image=[[NSImage alloc]initWithSize:v.bounds.size];[image lockFocus];[NSColor.grayColor setFill];NSRectFill(v.bounds);[image unlockFocus];return image;
}

METHODS
@end
static void check(BOOL ok,NSString *message){if(!ok){NSLog(@"FAIL: %@",message);exit(1);}}
int main(int argc,char**argv){@autoreleasepool{
 TSInstallAppKitIsolation();[NSApplication sharedApplication];
 [SUD registerDefaults:@{FlashFixKey:@YES,FlashDelayKey:@0.01}];
 NSString *good=[NSString stringWithUTF8String:argv[1]],*bad=[NSString stringWithUTF8String:argv[2]];
 NSData *goodData=[NSData dataWithContentsOfFile:good],*badData=[NSData dataWithContentsOfFile:bad];
 NSString *live=[NSString stringWithUTF8String:argv[3]];
 if(!goodData){
 NSImage *image=[[NSImage alloc]initWithSize:NSMakeSize(400,600)];[image lockFocus];[NSColor.whiteColor setFill];NSRectFill(NSMakeRect(0,0,400,600));[image unlockFocus];
 PDFDocument *pdf=[PDFDocument new];for(int i=0;i<3;i++)[pdf insertPage:[[PDFPage alloc]initWithImage:image] atIndex:i];goodData=pdf.dataRepresentation;
 badData=[@"%PDF-1.4\n1 0 obj\n<< /Type /Catalog" dataUsingEncoding:NSASCIIStringEncoding];
 }
 check(goodData.length>0 && badData.length>0,@"Input PDF");
 for(NSNumber *flash in @[@NO,@YES])for(NSNumber *release in @[@NO,@YES])for(NSNumber *mode in @[@(kPDFDisplaySinglePage),@(kPDFDisplaySinglePageContinuous),@(kPDFDisplayTwoUp),@(kPDFDisplayTwoUpContinuous)]) {
 [goodData writeToFile:live atomically:NO];
 [SUD setVolatileDomain:@{FlashFixKey:flash} forName:NSArgumentDomain];
 NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,900,600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
 RecoveryView *v=[[RecoveryView alloc]initWithFrame:NSMakeRect(0,0,450,600)],*second=[[RecoveryView alloc]initWithFrame:NSMakeRect(450,0,450,600)];
 for(RecoveryView *view in @[v,second]) {view.myPDFWindow=[TestWindow new];view.myDocument=[TestDocument new];view.myDocument.pdfKitWindow=view.myPDFWindow;view.releaseDocument=release.boolValue;view.PDFFlashFix=flash.boolValue;view.PDFFlashDelay=.01;view.displayMode=mode.integerValue;[w.contentView addSubview:view];view.document=[[PDFDocument alloc]initWithURL:[NSURL fileURLWithPath:live]];view.scaleFactor=1.25;}
 @try {
 [badData writeToFile:live atomically:NO];[v reShowWithPath:live];[second prepareSecond];second.document=v.document;[second reShowForSecond];
 [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
 check(v.document==nil,@"壊れたPDFを読み込んだ状態の再現");
 [goodData writeToFile:live atomically:NO];[v reShowWithPath:live];[second prepareSecond];second.document=v.document;[second reShowForSecond];
 }@catch(NSException *e){NSLog(@"EXCEPTION: %@ %@",e.name,e.reason);return 2;}
 [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
 
 check(v.document.pageCount>0 && v.currentPage!=nil,@"正常PDFへの復旧");
 check(second.document.pageCount>0 && second.currentPage!=nil,@"第2ペインの復旧");
 for(NSView *child in w.contentView.subviews)check(![child isKindOfClass:HideView.class],@"灰色のキャッシュ画像が残らない");
 NSBitmapImageRep *bitmap=[w.contentView bitmapImageRepForCachingDisplayInRect:w.contentView.bounds];[w.contentView cacheDisplayInRect:w.contentView.bounds toBitmapImageRep:bitmap];
 NSUInteger white=0;for(NSInteger y=0;y<bitmap.pixelsHigh;y+=8)for(NSInteger x=0;x<bitmap.pixelsWide;x+=8){NSColor *c=[[bitmap colorAtX:x y:y]colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];if(c.redComponent>.95&&c.greenComponent>.95&&c.blueComponent>.95)white++;}
 check(white>100,@"灰色の画像に遮られずPDFの白いページが描画される");
 check(screenUpdates==0,@"画面更新の抑制解除");
 if (mode.integerValue==kPDFDisplaySinglePage && v.document.pageCount>=3) {
  v.myPDFWindow.myDocument=v.myDocument;
  for (NSNumber *ordering in @[@(NSWindowAbove),@(NSWindowBelow)]) {
   [v.myPDFWindow close];
   check(v.myPDFWindow.previewClosed && !v.myPDFWindow.isVisible,@"Closing preserves pending initial-page state");
   [v.myPDFWindow orderWindow:NSWindowOut relativeTo:0];
   check(v.myPDFWindow.previewClosed,@"Ordering out does not clear close state");
   v.myPDFWindow.refuseOrdering=YES;
   [v.myPDFWindow orderWindow:ordering.integerValue relativeTo:7];
   check(v.myPDFWindow.previewClosed,@"Unsuccessful reopening does not clear close state");
   v.myPDFWindow.refuseOrdering=NO;
   [v.myPDFWindow orderWindow:ordering.integerValue relativeTo:7];
   check(!v.myPDFWindow.previewClosed && v.myPDFWindow.relativeWindowNumber==7,@"Reopening clears close state without becoming main");
   [v goToPage:[v.document pageAtIndex:1]];
   // The user can navigate again after SyncTeX and before typesetting finishes.
   [v goToPage:[v.document pageAtIndex:2]];
   [v reShowWithPath:live];
   check([v.document indexForPage:v.currentPage]==2,@"Reload preserves the most recent page after reopening");
  }
  // A Preview that stays closed until typesetting finishes keeps its place too (#70).
  [v.myPDFWindow close];
  [v reShowWithPath:live];
  check([v.document indexForPage:v.currentPage]==2,@"Reload while still closed keeps the page");
  check(v.myPDFWindow.previewClosed,@"Reload while still closed leaves the window closed until it is shown");
  v.myPDFWindow.noPdfFile=YES;
  [v.myPDFWindow orderWindow:NSWindowAbove relativeTo:0];
  check(v.myPDFWindow.noPdfFile,@"Reopening does not discard first-PDF initialization");
  [v reShowWithPath:live];
  check(!v.myPDFWindow.noPdfFile && [v.document indexForPage:v.currentPage]==0,@"First PDF initializes at the beginning");
 }
 }
 printf("PASS: invalid-to-valid reload, both panes, four display modes, data/URL loading, close/reopen position preservation\n");
}}
'''.replace('WINDOW_METHODS',window_methods.replace('TSDocument *theDocument', 'TestDocument *theDocument')).replace('METHODS',methods.replace('MyPDFKitView *weakSelf', 'RecoveryView *weakSelf'))
with tempfile.TemporaryDirectory(prefix='texshop-recovery-') as directory:
    p=Path(directory);(p/'test.m').write_text(program)
    (p/'home'/'Library'/'Preferences').mkdir(parents=True)
    subprocess.run(['xcrun','clang','-I',str(root/'Tests'),'-fobjc-arc','-framework','Cocoa','-framework','Quartz','-framework','PDFKit',*include_args(root),str(p/'test.m'),str(root/'Sources/Preview/HideView.m'),str(root/'Sources/Preview/TSExternalPDFSnapshot.m'),str(root/'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root/'Sources/Preview/TSAnnotationSharpness.m'),str(root/'Sources/Preview/TSContentWidth.m'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test'),*(sys.argv[1:] or [str(p/'good.pdf'),str(p/'bad.pdf')]),str(p/'live.pdf')],env=dict(os.environ,HOME=str(p/'home'),CFFIXED_USER_HOME=str(p/'home')),check=True)
