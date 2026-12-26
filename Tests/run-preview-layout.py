#!/usr/bin/env python3
"""Exercise production layout actions with real PDFKit and isolated preferences."""
from pathlib import Path
import subprocess, tempfile, plistlib, sys
from pane_fixtures import bundles, sources
root=Path(__file__).resolve().parents[1]
from production_fragments import method as production_method, verify_embedded
from source_tree import include_args
fragments=[]
def method(source, signature):
 fragment=production_method(source,signature);fragments.append(('complete method:'+signature,source,fragment));return fragment
toolbar=(root/'Sources/Windows/TSToolbarController.m').read_text()
view=(root/'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
# The annotations of the PDF shown before (run-annotation-undo.py checks them) are not part of this test.
view = view.replace('\n    if (document != previousDocument)\n        [self annotationDocumentWillChange];', '', 1)
doc=(root/'Sources/Document/TSDocument.m').read_text()
prefs=(root/'Sources/Settings/TSPreferences.m').read_text()
controller='\n'.join(method(toolbar,s) for s in ['- (BOOL)previewDisplaysAsBook','- (BOOL)previewDisplaysRTL','- (void)changePreviewLayout:', '- (void)changePreviewArrangement:', '- (BOOL)validatePreviewLayoutItem:', '- (void)updatePreviewLayoutControls'])
viewmethods='\n'.join(method(view,s) for s in ['- (void) setupPageStyle','- (void) setupMagnificationStyle','- (void)performPreviewLayoutChange:','- (void)applyPreviewArrangement','- (void)changePageStyleTo:', '- (void)setDisplayMode:', '- (void)setScaleFactor:', '- (NSInteger)pageStyle', '- (void)setDocument:(PDFDocument *)document', '- (BOOL)hasPinnedLinkPreview', '- (BOOL)beginKeepingPinnedLinkPreviewOnPage', '- (void)endKeepingPinnedLinkPreviewOnPage:', '- (void)settlePagedScrollers'])
parse=method(doc,'- (void)readPreviewArrangementFromData:')
# updatePreviewLayoutControls also validates the Back/Forward item: compile its class too.
item_start=toolbar.index('@interface TSBackForwardToolbarItem : NSToolbarItem')
item_end=toolbar.index('    [control setEnabled: view.canGoForward forSegment: 1];\n}\n@end',item_start)+len('    [control setEnabled: view.canGoForward forSegment: 1];\n}\n@end')
backforward=toolbar[item_start:item_end];fragments.append(('statements:@interface TSBackForwardToolbarItem',toolbar,backforward))
# Guard the production call paths as well as exercising the production parser.
assert '[self readPreviewArrangementFromData:myData];' in method(doc, '- (BOOL)readFromURL:')
assert all(name not in method(doc, '- (NSStringEncoding)dataEncoding:') for name in ('bookDisplay', 'RTLDisplay', 'previewHasDirectionComment'))
assert 'readPreviewArrangementFromData' not in method(doc, '- (void) doTemplate:')

initialize=doc[doc.index('    self.bookDisplay = [SUD boolForKey:DisplayAsBookKey];'):doc.index('    self.previewInitialRTLDisplay = self.RTLDisplay;')+len('    self.previewInitialRTLDisplay = self.RTLDisplay;')]
program=r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import <PDFKit/PDFKit.h>
#import "TSPreviewLayout.h"
#import "MemoryDefaults.h"
#import "TSPrefPreviewController.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSAnnotationSharpness.h"
#import "TSContentWidth.h"
#import "TSPreviewAppearance.h"
#import "TSLinkPreviewGeometry.h"
#import "TSLinkPreviewView.h"
// Links found in the text have a test of their own (run-preview-detected-links.py).
static void TSPreviewApplyDetectedLinks(PDFView *view) { (void)view; }
// The split buttons follow the display format (TSToolbarController.m); run-split-toggle-option.py checks them.
static NSInteger splitButtonUpdates;
static void TSSplitToggleItemsFollowSplit(void) { splitButtonUpdates++; }
static NSUserDefaults *defaults;
#define SUD defaults
static NSStringEncoding NSISOLatin9StringEncoding = 0x8000020f;
#define DisplayAsBookKey @"DisplayAsBook"
#define LinkPopupsKey @"LinkPopups"
#define LeftRightArrowsAlwaysPageKey @"LeftRightArrowsAlwaysPage"
#define KeepPreviewDisplayInFullScreenKey @"KeepPreviewDisplayInFullScreen"
#define LinkPopupPageLabelKey @"LinkPopupPageLabel"
#define PdfFirstPageStyleKey @"PdfFirstPageStyle"
#define PdfMagnificationKey @"PdfMagnification"
#define PDF_MAX_SCALE 10000
#define atLeastHighSierra YES
#define PDF_SINGLE_PAGE_STYLE 1
#define PDF_TWO_PAGE_STYLE 2
#define PDF_MULTI_PAGE_STYLE 3
#define PDF_DOUBLE_MULTI_PAGE_STYLE 4
#define PDF_FIRST_LEFT 1
#define PDF_FIRST_RIGHT 2
#define NEW_PDF_ACTUAL_SIZE 1
#define NEW_PDF_FIT_TO_NONE 2
#define NEW_PDF_FIT_TO_WINDOW 3
#define NEW_PDF_FIT_TO_WIDTH 4
#define NEW_PDF_FIT_TO_HEIGHT 5
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
static inline BOOL TSContentAllMeasured(PDFDocument *document, PDFDisplayBox box) { return NO; }
@class TSDocument,MyPDFKitView;
@interface TestWindow : NSWindow
@property MyPDFKitView *activeView;
@end
@implementation TestWindow
@end
@interface TSDocument : NSObject <NSToolbarDelegate>
@property BOOL bookDisplay, RTLDisplay,previewInitialBookDisplay,previewInitialRTLDisplay,previewHasDirectionComment;
@property NSNumber *previewBookOverride,*previewDirectionOverride;
@property MyPDFKitView *myPDFKitView,*myPDFKitView2;
@property TestWindow *pdfKitWindow;
- (BOOL)canSharePreview;
@property NSWindow *fullSplitWindow;
// The page box of Preview › Page Box: CropBox, as in a new document (run-preview-page-box.py).
@property PDFDisplayBox previewDisplayBox;
@property NSUInteger previewBoxOutlines;
- (void)updatePreviewPageBoxControls;
- (BOOL)previewDisplaysAsBook;
- (BOOL)previewDisplaysRTL;
- (MyPDFKitView *)pdfKitView;
- (void)updatePreviewLayoutControls;
- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item;
@end
BACKFORWARDITEM
@interface MyPDFKitView : PDFView {
 @public NSInteger pageStyle,firstPageStyle,resizeOption; id myStepper,myStepper1; BOOL _pdfViewReady, _fittingContentWidth, _measuringContent;
 TSLinkPreviewView *pinnedLinkPreview;
 BOOL keepsPinnedLinkPreviewOnPage;
}
@property (weak) TSDocument *myDocument;
@property BOOL doScroll;
@property NSInteger handlingLink;
- (NSInteger)pageStyle;
- (void)changePageStyleTo:(NSInteger)style;
- (void)applyPreviewArrangement;
@end
@implementation MyPDFKitView
// The state kept for the next launch of TeXShop has its own test, run-preview-restore-state.py.
- (void)previewStateChanged {}
- (void)doKillPopup { self.handlingLink = 0; }
- (void)cleanupMarquee:(BOOL)b {}
- (void)cleanupMarqueeKeepingPinnedLinkPreview {}
- (void)keepPinnedLinkPreviewInView {}
- (void)updateDarkModeInversion {}
- (void)updateBoxOutlines {}
- (void)scaleChanged:(id)sender {}
// Fit to Content Width has its own test, run-fit-content-width.py.
- (void)fitContentWidth {}
- (void)measureContentLater {}
// As production, without the sideways place of Fit to Content Width (run-fit-content-width.py).
- (void)keepContentWidthPlaceDuring:(void (NS_NOESCAPE ^)(void))navigation { navigation(); TSPreviewPlaceChosenByProgram(self); }
VIEWMETHODS
@end
@implementation TSDocument
- (instancetype)init { if((self=[super init])) { _previewDisplayBox = kPDFDisplayBoxCropBox; INITIALIZE } return self; }
- (MyPDFKitView *)pdfKitView {return self.pdfKitWindow.activeView;}
- (void)updatePreviewPageBoxControls {}
CONTROLLER
PARSE
- (void)comments:(NSString *)source {
 [self readPreviewArrangementFromData:[source dataUsingEncoding:NSUTF8StringEncoding]];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)b {return TSPreviewLayoutItem(self,ident);}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {return @[TSPreviewLayoutToolbarID,TSPreviewArrangementToolbarID];}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {return [self toolbarDefaultItemIdentifiers:toolbar];}
- (BOOL)validateMenuItem:(NSMenuItem *)item {return [self validatePreviewLayoutItem:item];}
// The Share item is tested by run-illustrator-preview.py.
- (BOOL)canSharePreview {return YES;}
@end
@interface TSPreferenceWindow:NSWindow @end
@implementation TSPreferenceWindow
- (BOOL)setFrameAutosaveName:(NSString *)name { return NO; }
- (void)saveFrameUsingName:(NSString *)name {}
@end
@interface TSPreferences : NSObject { @public NSButton *_displayAsBookButton; NSButton *_linkPopupsButton; NSButton *_arrowKeysPageButton; NSButton *_fullScreenKeepsDisplayButton; NSButton *_linkPopupPageLabelButton; }
@property NSMutableDictionary *outlets;
@end
@implementation TSPreferences
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {self.outlets[key]=value;}
PREFMETHODS
@end
static void Check(BOOL ok,NSString *message){if(!ok){NSLog(@"FAIL: %@",message);exit(1);}}
static void Pump(void){[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.03]];}
static NSMenuItem *Choice(SEL action,NSInteger tag){NSMenuItem *i=[[NSMenuItem alloc]initWithTitle:@"Test" action:action keyEquivalent:@""];i.tag=tag;return i;}
static PDFDocument *PDF(void){
 NSMutableData *data=[NSMutableData data];CGDataConsumerRef consumer=CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
 CGRect box=CGRectMake(0,0,400,600);CGContextRef c=CGPDFContextCreate(consumer,&box,NULL);
 for(int i=0;i<8;i++) {CGPDFContextBeginPage(c,NULL);CGContextSetRGBFillColor(c,.1+i*.06,.4,.6,1);CGContextFillRect(c,CGRectMake(40,150,320,280));CGPDFContextEndPage(c);}
 CGPDFContextClose(c);CGContextRelease(c);CGDataConsumerRelease(consumer);return [[PDFDocument alloc]initWithData:data];
}
// Small deterministic PDFs with catalog preferences, not Info dictionary metadata.
static PDFDocument *DirectedPDF(NSString *entry) {
 NSArray *objects=@[[NSString stringWithFormat:@"<< /Type /Catalog /Pages 2 0 R %@ >>",entry],
  @"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
  @"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 420 595] /Contents 4 0 R >>",
  @"<< /Length 0 >>\nstream\nendstream"];
 NSMutableString *pdf=[NSMutableString stringWithString:@"%PDF-1.4\n"];
 NSMutableArray *offsets=[NSMutableArray array];
 for(NSUInteger i=0;i<objects.count;i++){[offsets addObject:@(pdf.length)];[pdf appendFormat:@"%lu 0 obj\n%@\nendobj\n",i+1,objects[i]];}
 NSUInteger xref=pdf.length;[pdf appendString:@"xref\n0 5\n0000000000 65535 f \n"];
 for(NSNumber *offset in offsets)[pdf appendFormat:@"%010lu 00000 n \n",offset.unsignedIntegerValue];
 [pdf appendFormat:@"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%lu\n%%%%EOF\n",xref];
 return [[PDFDocument alloc]initWithData:[pdf dataUsingEncoding:NSASCIIStringEncoding]];
}
static TSDocument *MakeDocument(void){
 TSDocument *d=[TSDocument new];
 d.pdfKitWindow=[[TestWindow alloc]initWithContentRect:NSMakeRect(0,0,850,650) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
 d.pdfKitWindow.releasedWhenClosed=NO;
 d.myPDFKitView=[[MyPDFKitView alloc]initWithFrame:NSMakeRect(0,0,850,650)]; d.myPDFKitView.myDocument=d;
 d.myPDFKitView2=[[MyPDFKitView alloc]initWithFrame:NSMakeRect(0,0,400,400)];d.myPDFKitView2.myDocument=d;
 d.pdfKitWindow.contentView=d.myPDFKitView;d.pdfKitWindow.activeView=d.myPDFKitView;
 d.myPDFKitView.document=PDF();
 d.myPDFKitView->resizeOption=2;d.myPDFKitView2->resizeOption=2;
 d.myPDFKitView.scaleFactor=.8;d.myPDFKitView2.scaleFactor=.7;
 NSToolbar *bar=[[NSToolbar alloc]initWithIdentifier:NSUUID.UUID.UUIDString];bar.delegate=d;bar.displayMode=NSToolbarDisplayModeIconAndLabel;d.pdfKitWindow.toolbar=bar;
 Pump();return d;
}
static NSTabView *Tabs(NSView *v){if([v isKindOfClass:NSTabView.class])return (id)v;for(NSView *c in v.subviews){NSTabView *t=Tabs(c);if(t)return t;}return nil;}
static void Snapshot(NSView *v,NSString *path){[v layoutSubtreeIfNeeded];[v display];NSBitmapImageRep *rep=[v bitmapImageRepForCachingDisplayInRect:v.bounds];[v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];NSImage *image=[[NSImage alloc]initWithSize:v.bounds.size];[image lockFocus];[v.effectiveAppearance performAsCurrentDrawingAppearance:^{[NSColor.windowBackgroundColor setFill];NSRectFill(NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height));}];NSImage *capture=[[NSImage alloc]initWithSize:v.bounds.size];[capture addRepresentation:rep];[capture drawInRect:NSMakeRect(0,0,v.bounds.size.width,v.bounds.size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];[image unlockFocus];NSBitmapImageRep *opaque=[[NSBitmapImageRep alloc]initWithData:image.TIFFRepresentation];[[opaque representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:path atomically:YES];}
int main(int argc,char **argv){@autoreleasepool{
 TSInstallAppKitIsolation(); [NSApplication sharedApplication];
 NSString *domain=NSBundle.mainBundle.bundleIdentifier;
 Check([domain hasPrefix:@"org.texshop.LayoutTest."],@"Isolated test preferences");
 defaults=[TSMemoryDefaults new];[defaults registerDefaults:@{DisplayAsBookKey:@NO,PdfFirstPageStyleKey:@1,PdfMagnificationKey:@1}];
 TSDocument *d=MakeDocument(),*other=MakeDocument();
 PDFDocument *rtlPDF=DirectedPDF(@"/ViewerPreferences << /Direction /R2L >>"), *ltrPDF=DirectedPDF(@"/ViewerPreferences << /Direction /L2R >>");
 Check(rtlPDF && ltrPDF,@"Valid direction fixtures");
 Check([TSPreviewPDFDirection(rtlPDF) isEqual:@YES] && [TSPreviewPDFDirection(ltrPDF) isEqual:@NO],@"Catalog direction names");
 for(NSString *entry in @[@"",@"/ViewerPreferences 8",@"/ViewerPreferences << /Direction (R2L) >>",@"/ViewerPreferences << /Direction /Unknown >>"])
  Check(TSPreviewPDFDirection(DirectedPDF(entry))==nil,@"Invalid or absent direction falls back");
 d.myPDFKitView.document=rtlPDF;
 Check(d.previewDisplaysRTL && d.myPDFKitView.displaysRTL,@"First load honors PDF R2L");
 [d comments:@"% !TEX PageDirectionL2R"]; d.myPDFKitView.document=rtlPDF;
 Check(!d.previewDisplaysRTL && !d.myPDFKitView.displaysRTL,@"Explicit L2R comment beats PDF R2L on load");
 [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),2)];
 Check(d.previewDisplaysRTL,@"Toolbar choice overrides comment");
 d.myPDFKitView.document=ltrPDF;
 Check(d.previewDisplaysRTL && d.myPDFKitView.displaysRTL,@"Reload metadata does not erase user choice");
 [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),4)];
 Check(!d.previewDisplaysRTL,@"Restore respects source comment");
 [d comments:@"% !TEX PageDirectionR2L"];d.myPDFKitView.document=ltrPDF;
 Check(d.previewDisplaysRTL && d.myPDFKitView.displaysRTL,@"R2L comment beats PDF L2R");
 [d comments:@""]; d.myPDFKitView.document=ltrPDF;Check(!d.previewDisplaysRTL,@"Removing comment exposes PDF L2R");
 d.myPDFKitView.document=rtlPDF;Check(d.previewDisplaysRTL,@"Replacing PDF updates direction without a user override");
 d.myPDFKitView.document=PDF();Check(!d.previewDisplaysRTL,@"Missing PDF direction returns to app default");
 for(NSString *arg in NSProcessInfo.processInfo.arguments)if([arg hasPrefix:@"--sample="]){
  PDFDocument *sample=[[PDFDocument alloc]initWithURL:[NSURL fileURLWithPath:[arg substringFromIndex:9]]];
  Check(sample.pageCount>0 && [TSPreviewPDFDirection(sample) isEqual:@YES],@"Supplied real PDF has R2L catalog direction");
  d.myPDFKitView.document=sample;Check(d.previewDisplaysRTL && d.myPDFKitView.displaysRTL,@"Real PDF opens right to left");d.myPDFKitView.document=PDF();
 }
 for(NSToolbarItem *item in d.pdfKitWindow.toolbar.items)
  Check(item.visibilityPriority==NSToolbarItemVisibilityPriorityUser,@"Both controls have highest visibility priority");

 [d comments:@"% !TEX bookDisplay\n% !TEX PageDirectionR2L"];
 Check(d.previewDisplaysAsBook && d.previewDisplaysRTL,@"Magic comments override defaults");
 [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),1)];
 Check(!d.previewDisplaysRTL && d.previewDisplaysAsBook,@"A direction override preserves the cover comment");
 [d comments:@"% !TEX standardDisplay\n% !TEX PageDirectionR2L"];
 Check(!d.previewDisplaysRTL && !d.previewDisplaysAsBook,@"Reparse preserves override, updates independent field");
 [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),4)];
 Check(d.previewDisplaysRTL && !d.previewDisplaysAsBook,@"Restore latest document comments");
 [d comments:@""];Check(!d.previewDisplaysRTL && !d.previewDisplaysAsBook,@"Removed comments restore opening defaults");
 for(int style=1;style<=4;style++)for(int rtl=0;rtl<2;rtl++)for(int book=0;book<2;book++){
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),style)];
  [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),rtl?2:1)];
  if(d.previewDisplaysAsBook!=book)[d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),3)];
  Check(d.myPDFKitView.pageStyle==style,@"Arrangement does not change layout");
  if(style==2||style==4){Check(d.myPDFKitView.displaysRTL==rtl && d.myPDFKitView.displaysAsBook==book,@"PDFKit arrangement");}
  NSMenuToolbarItem *layoutItem=(id)d.pdfKitWindow.toolbar.items.firstObject;
  [layoutItem.menu update];
  Check(layoutItem.menu.itemArray.count==4,@"Four actual toolbar choices");
  for(NSMenuItem *choice in layoutItem.menu.itemArray)
   Check(choice.target==d && choice.action==@selector(changePreviewLayout:) && (choice.state==NSControlStateValueOn)==(choice.tag==style),@"Actual toolbar menu target and check state");
  for(int n=1;n<=4;n++){
   NSMenuItem *menu=Choice(@selector(changePageStyle:),n),*tool=Choice(@selector(changePreviewLayout:),n);
   Check([d validatePreviewLayoutItem:menu] && [d validatePreviewLayoutItem:tool] && menu.state==tool.state && (menu.state==NSControlStateValueOn)==(style==n),@"Main menu and toolbar agree");
  }
 }
 Check(!other.previewDisplaysAsBook && !other.previewDisplaysRTL,@"Other documents unaffected");
 // Select the second pane; layout is pane-local but arrangement is document-wide.
 Check(d.myPDFKitView2.document==nil,@"Unsplit secondary pane has no document");
 d.myPDFKitView2.document=d.myPDFKitView.document;[d.myPDFKitView2 setupPageStyle];
 Check(d.myPDFKitView2.displaysRTL==d.previewDisplaysRTL && d.myPDFKitView2.displaysAsBook==d.previewDisplaysAsBook,@"Splitting inherits earlier arrangement");
 NSInteger first=d.myPDFKitView.pageStyle;d.pdfKitWindow.activeView=d.myPDFKitView2;
 [d changePreviewLayout:Choice(@selector(changePreviewLayout:),2)];
 Check(d.myPDFKitView2.pageStyle==2 && d.myPDFKitView.pageStyle==first,@"Active split pane");
 [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),2)];
 Check(d.myPDFKitView2.displaysRTL && d.myPDFKitView.displaysRTL,@"Arrangement shared across panes");
 d.myPDFKitView2.document=PDF();[d.myPDFKitView2 setupPageStyle];
 Check(d.myPDFKitView2.displaysRTL && d.previewDirectionOverride!=nil,@"Reload preserves arrangement");
 // Defaults changed now do not retroactively change this document's baseline.
 [defaults setBool:YES forKey:DisplayAsBookKey];[defaults setInteger:2 forKey:PdfFirstPageStyleKey];
 [d comments:@""];[d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),4)];
 Check(!d.previewDisplaysAsBook && !d.previewDisplaysRTL,@"Existing document keeps initial defaults");
 TSDocument *fresh=[TSDocument new];Check(fresh.previewDisplaysAsBook && fresh.previewDisplaysRTL,@"New document reads updated defaults");
 Check(![d validatePreviewLayoutItem:Choice(@selector(changePreviewArrangement:),4)],@"Restore disabled without overrides");
 // Position and manually chosen scale survive layout and cover changes.
 d.pdfKitWindow.activeView=d.myPDFKitView;[d changePreviewLayout:Choice(@selector(changePreviewLayout:),3)];
 PDFPage *page=[d.myPDFKitView.document pageAtIndex:4];[d.myPDFKitView goToDestination:[[PDFDestination alloc]initWithPage:page atPoint:NSMakePoint(0,420)]];Pump();
 CGFloat scale=d.myPDFKitView.scaleFactor;[d changePreviewLayout:Choice(@selector(changePreviewLayout:),4)];Pump();
 Check([d.myPDFKitView.visiblePages containsObject:page],@"Viewed page stays visible");Check(fabs(d.myPDFKitView.scaleFactor-scale)<.01,@"Manual zoom retained");
 d.myPDFKitView->resizeOption=3;[d.myPDFKitView setupMagnificationStyle];[d changePreviewLayout:Choice(@selector(changePreviewLayout:),2)];
 Check(d.myPDFKitView.autoScales && d.myPDFKitView->resizeOption==3,@"Auto fit retained");
 // A pinned link popup stays at its place on its page when the display format or the
 // arrangement of the pages changes, as long as its page is shown; otherwise it comes into
 // view (#56). The popup and the layout methods are the real ones.
 {
  MyPDFKitView *v=d.myPDFKitView;
  d.myPDFKitView->resizeOption=2;[d changePreviewLayout:Choice(@selector(changePreviewLayout:),3)];v.scaleFactor=.8;
  PDFPage *popupPage=[v.document pageAtIndex:3];[v goToPage:popupPage];Pump();
  NSSize popupSize;CGAffineTransform popupTransform;
  Check(TSLinkPreviewPageGeometry(popupPage,&popupSize,&popupTransform),@"Popup page geometry");
  TSLinkPreviewView *popup=[[TSLinkPreviewView alloc]initWithFrame:NSMakeRect(0,0,200,60) image:TSLinkPreviewImage(popupPage,popupSize)
   source:NSMakeRect(0,0,300,90) pageSize:popupSize page:popupPage transform:popupTransform];
  popup.pinned=YES;
  NSRect onPage=NSMakeRect(60,300,200,60);
  [v.documentView addSubview:popup];
  popup.frame=[v.documentView convertRect:[v convertRect:onPage fromPage:popupPage] fromView:v];
  v->pinnedLinkPreview=popup;
  NSRect (^place)(void)=^NSRect{return [v convertRect:[v convertRect:popup.frame fromView:popup.superview] toPage:popupPage];};
  BOOL (^atPlace)(void)=^BOOL{NSRect r=place();return popup.superview==v.documentView && fabs(NSMinX(r)-60)<.5 && fabs(NSMinY(r)-300)<.5 && fabs(NSWidth(r)-200)<.5 && fabs(NSHeight(r)-60)<.5;};
  Check(atPlace(),@"Popup fixture on its page");
  for(NSNumber *style in @[@4,@1,@2,@3,@2,@4,@1,@3]){
   [d changePreviewLayout:Choice(@selector(changePreviewLayout:),style.intValue)];Pump();
   if(!atPlace())NSLog(@"display format %@: %@",style,NSStringFromRect(place()));
   Check(atPlace(),@"A pinned popup stays at its place on its page when the display format changes");
  }
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),4)];Pump();
  for(NSNumber *choice in @[@2,@3,@1,@3]){
   [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),choice.integerValue)];Pump();
   if(!atPlace())NSLog(@"arrangement %@: %@",choice,NSStringFromRect(place()));
   Check(atPlace(),@"A pinned popup stays at its place on its page when the arrangement of the pages changes");
  }
  [d changePreviewArrangement:Choice(@selector(changePreviewArrangement:),4)];
  // PDFKit's contextual menu changes the display format through setDisplayMode:, not through
  // changePageStyleTo:. Its real items are used.
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),3)];[v goToPage:popupPage];Pump();
  Check(atPlace(),@"Popup fixture back on its page");
  NSEvent *right=[NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(400,300) modifierFlags:0 timestamp:0
   windowNumber:d.pdfKitWindow.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
  NSInteger contextualFormats=0;
  for(NSString *name in @[@"_setDoublePageScrolling:",@"_setSinglePage:",@"_setDoublePage:",@"_setSinglePageScrolling:",@"_setDoublePageScrolling:"]){
   NSMenu *contextual=[v menuForEvent:right];
   NSInteger index=[contextual indexOfItemWithTarget:v andAction:NSSelectorFromString(name)];
   if(index<0)continue;
   contextualFormats++;
   PDFDisplayMode before=v.displayMode;
   [contextual performActionForItemAtIndex:index];Pump();
   Check(v.displayMode!=before,@"The contextual menu item changes the display format");
   if(!atPlace())NSLog(@"contextual %@: %@",name,NSStringFromRect(place()));
   Check(atPlace(),@"A pinned popup stays at its place on its page when the display format changes from the contextual menu");
  }
  Check(contextualFormats==5,@"PDFKit's contextual menu offers the four display formats");
  // Single Page display of another page: the popup's page is not shown, so it comes into view.
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),3)];[v goToPage:[v.document pageAtIndex:0]];Pump();
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),1)];Pump();
  Check(![v.visiblePages containsObject:popupPage] && popup.superview==v.documentView
        && NSIntersectsRect(popup.frame,v.documentView.visibleRect),@"A pinned popup whose page is not shown comes into view");
  [popup removeFromSuperview];v->pinnedLinkPreview=nil;
  [d changePreviewLayout:Choice(@selector(changePreviewLayout:),3)];
 }
 d.pdfKitWindow.title=@"TeXShop — PDF Layout Controls";
 if(argc>2 && strcmp(argv[2],"-")!=0)Snapshot(d.pdfKitWindow.contentView.superview,[@(argv[2]) stringByAppendingPathComponent:@"pdf-layout.png"]);
 REGRESSION
 // Nib + actual preferences action, without loading TeXShop or its user settings.
 TSPreferences *owner=[TSPreferences new];owner.outlets=[NSMutableDictionary new];
 TSPrefPreviewController *pane=[[TSPrefPreviewController alloc] initWithNibName:@"SettingsPreview" bundle:[NSBundle bundleWithPath:@(argv[1])]];
 pane.preferences=(id)owner;[pane loadView];owner->_displayAsBookButton=pane.displayAsBookButton;
 NSButton *cover=owner->_displayAsBookButton;Check(cover && cover.action==@selector(displayAsBookChanged:),@"Cover outlet and action");
 [defaults setBool:NO forKey:DisplayAsBookKey];cover.state=NSControlStateValueOff;[cover performClick:nil];
 Check([defaults boolForKey:DisplayAsBookKey],@"Cover preference saved");Check([defaults boolForKey:DisplayAsBookKey],@"cover preference remains saved");
 owner->_linkPopupsButton=pane.linkPopupsButton;NSButton *popups=owner->_linkPopupsButton;
 Check(popups && popups.action==@selector(linkPopupsChanged:) && [popups.identifier isEqual:@"settings.preview-link-popups-button"],@"Link Popups outlet and action");
 [defaults setBool:YES forKey:LinkPopupsKey];popups.state=NSControlStateValueOn;[popups performClick:nil];
 Check(![defaults boolForKey:LinkPopupsKey],@"Link Popups switch turns the default off");
 [popups performClick:nil];Check([defaults boolForKey:LinkPopupsKey],@"Link Popups switch turns the default on");
 owner->_arrowKeysPageButton=pane.arrowKeysPageButton;NSButton *arrows=owner->_arrowKeysPageButton;
 Check(arrows && arrows.action==@selector(arrowKeysPageChanged:) && [arrows.identifier isEqual:@"settings.preview-arrow-keys-page-button"],@"Arrow keys outlet and action");
 [defaults removeObjectForKey:LeftRightArrowsAlwaysPageKey];arrows.state=NSControlStateValueOff;[arrows performClick:nil];
 Check([defaults boolForKey:LeftRightArrowsAlwaysPageKey],@"Arrow keys switch sets the setting the Preview reads");
 [arrows performClick:nil];Check(![defaults boolForKey:LeftRightArrowsAlwaysPageKey],@"Arrow keys switch clears the setting");
 owner->_fullScreenKeepsDisplayButton=pane.fullScreenKeepsDisplayButton;NSButton *keeps=owner->_fullScreenKeepsDisplayButton;
 Check(keeps && keeps.action==@selector(fullScreenKeepsDisplayChanged:) && [keeps.identifier isEqual:@"settings.preview-full-screen-keeps-display-button"],@"Full screen switch outlet and action");
 [defaults removeObjectForKey:KeepPreviewDisplayInFullScreenKey];keeps.state=NSControlStateValueOff;[keeps performClick:nil];
 Check([defaults boolForKey:KeepPreviewDisplayInFullScreenKey],@"Full screen switch sets the setting the document reads");
 [keeps performClick:nil];Check(![defaults boolForKey:KeepPreviewDisplayInFullScreenKey],@"Full screen switch clears the setting");
 owner->_linkPopupPageLabelButton=pane.linkPopupPageLabelButton;NSButton *pageLabel=owner->_linkPopupPageLabelButton;
 Check(pageLabel && pageLabel.action==@selector(linkPopupPageLabelChanged:) && [pageLabel.identifier isEqual:@"settings.preview-link-popup-page-label-button"],@"Page number switch outlet and action");
 [defaults setBool:YES forKey:LinkPopupPageLabelKey];pageLabel.state=NSControlStateValueOn;[pageLabel performClick:nil];
 Check(![defaults boolForKey:LinkPopupPageLabelKey],@"Page number switch clears the setting the link popups read");
 [pageLabel performClick:nil];Check([defaults boolForKey:LinkPopupPageLabelKey],@"Page number switch sets the setting");
 NSWindow *settings=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,620,900) styleMask:0 backing:NSBackingStoreBuffered defer:NO];
 settings.releasedWhenClosed=NO;settings.contentView=pane.view;[pane.view layoutSubtreeIfNeeded];
 if(argc>2 && strcmp(argv[2],"-")!=0) Snapshot(pane.view,[@(argv[2]) stringByAppendingPathComponent:@"preferences.png"]);
 d.myPDFKitView.document=nil;Check(![d validatePreviewLayoutItem:Choice(@selector(changePreviewLayout:),1)],@"No PDF disables actions");
 NSLog(@"PASS: PDF catalog direction and precedence, toolbar priority, 16 layout combinations, precedence, split panes, menu synchronization, reload, position/zoom, pinned popup on its page, immediate preferences");
}}
'''
for key,value in [('VIEWMETHODS',viewmethods),('INITIALIZE',initialize),('CONTROLLER',controller),('PARSE',parse),('BACKFORWARDITEM',backforward),('REGRESSION',(root/'Tests/PreviewLayoutRegression.inc').read_text()),('PREFMETHODS',method(prefs,'- (IBAction)displayAsBookChanged:')+'\n'+method(prefs,'- (IBAction)linkPopupsChanged:')+'\n'+method(prefs,'- (IBAction)arrowKeysPageChanged:')+'\n'+method(prefs,'- (IBAction)fullScreenKeepsDisplayChanged:')+'\n'+method(prefs,'- (IBAction)linkPopupPageLabelChanged:'))]:program=program.replace(key,value)
verify_embedded(program,[f for f in fragments if f[0] not in ['complete method:- (BOOL)readFromURL:', 'complete method:- (NSStringEncoding)dataEncoding:', 'complete method:- (void) doTemplate:']]+[('preview initialization',doc,initialize)])
lang=next((a for a in sys.argv[1:] if a in ('en','ja')),'en')
with tempfile.TemporaryDirectory(prefix='TeXShop-layout-test-') as tmp:
 app=Path(tmp)/'LayoutTest.app';mac=app/'Contents/MacOS';mac.mkdir(parents=True)
 (app/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.texshop.LayoutTest.'+Path(tmp).name,'CFBundleExecutable':'LayoutTest','CFBundlePackageType':'APPL','LSUIElement':True}))
 import shutil
 for l in ('en','ja'):
  res=app/f'Contents/Resources/{l}.lproj';res.mkdir(parents=True);shutil.copy(root/f'Resources/Interfaces/{l}.lproj/ToolbarItems.strings',res)
 source=Path(tmp)/'Test.m';source.write_text(program)
 subprocess.run(['xcrun','clang','-fobjc-arc','-fmodules',*include_args(root),'-I'+str(root/'Tests'),'-framework','Cocoa','-framework','Quartz','-framework','PDFKit',str(source),*map(str,sources(root,['Preview'])),str(root/'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root/'Sources/Preview/TSAnnotationSharpness.m'),str(root/'Sources/Preview/TSContentWidth.m'),str(root/'Sources/Preview/TSExternalPDFSnapshot.m'),str(root/'Sources/Preview/TSLinkPreviewView.m'),str(root/'Sources/Windows/TSDocumentWindowGlass.m'),'-o',str(mac/'LayoutTest')],check=True)
 fixture=Path(tmp)/'Fixtures';fixture.mkdir()
 nib=next(b for b in bundles(root,fixture,names=['Preview']) if b.stem==('Base' if lang=='en' else lang))
 snapshot=next((a.split('=',1)[1] for a in sys.argv if a.startswith('--snapshots=')),None)
 args=[str(mac/'LayoutTest'),str(nib)]
 if snapshot:Path(snapshot).mkdir(parents=True,exist_ok=True)
 args.append(snapshot or "-")
 args += [a for a in sys.argv[1:] if a.startswith("--sample=")]
 args+=['-AppleLanguages',f'({lang})']
 try:
  import os
  home=Path(tmp)/'Home';home.mkdir()
  subprocess.run(args,check=True,env={**os.environ,'CFFIXED_USER_HOME':str(home)})
 finally:
  subprocess.run(['/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister','-u',str(app)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
