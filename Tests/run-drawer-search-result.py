#!/usr/bin/env python3
"""Check that choosing a search result in the Preview drawer brings the result into view,
also when it is lower on the page already shown, with the production methods in hidden
PDFKit views. Check also that the search put back on the next launch searches the PDF shown then,
and leaves the page in view, and that a search of the toolbar meanwhile spoils neither of the two."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['page-only', 'not-searched-again', 'goes-to-result', 'not-stopped', 'given-up', 'other-part-flag'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
def method(signature):
    start = source.rindex(signature)
    return source[start:source.index('\n}', start) + 2]
methods = '\n'.join(method(signature) for signature in (
    '- (void)keepHorizontalPositionDuring:', '- (BOOL)scrollingKeepsPage', '- (BOOL)isPageTurnFromScrolling:',
    '- (NSPoint)shownTopOfPage:', '- (void)revealCurrentPageBelowToolbar', '- (void)goToPage:(PDFPage *)page',
    '- (void)revealSelectionBelowToolbar', 'static NSRect TSSyncResultInBox(', '- (void)putSyncResult:', '- (void)scrollSelectionToVisible:',
    '- (void) tableViewSelectionDidChange:',
    '- (NSString *)drawerSearch', '- (void)setDrawerSearch:', '- (void)searchDrawerAgain', '- (void) doFind: (id) sender',
    '- (void) documentDidBeginDocumentFind:', '- (void) documentDidFindMatch:',
    '- (PDFSelection *)findString:(NSString *)string afterSelection:')).replace('MyPDFKitView *drawerPart', 'PreviewView *drawerPart')
if args.mutation == 'page-only':
    # The behavior up to 6.00 RC5: only the page of the result was shown.
    old = '        [self scrollSelectionToVisible: self];\n'
    assert old in methods
    methods = methods.replace(old, '')
for name, old, new in (('not-stopped', '        [[self document] cancelFindString];\n    drawerPart.', '        ;\n    drawerPart.'),
                       ('given-up', '        [drawerPart searchDrawerAgain];\n', '        ;\n'),
                       ('other-part-flag', 'drawerPart.toolbarFind = YES', 'self.toolbarFind = YES')):
    if args.mutation == name:
        assert methods.count(old) == 1
        methods = methods.replace(old, new)
for name, new in (('not-searched-again', '        ;\n'), ('goes-to-result', '        [self doFind:_searchField];\n    [self goToPage:[self.document pageAtIndex:0]];\n')):
    if args.mutation == name:
        assert methods.count('        [self doFind:_searchField];\n') == 1
        methods = methods.replace('        [self doFind:_searchField];\n', new)

program = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import <PDFKit/PDFKit.h>
#import "TSExternalPDFReload.h"
#import "TSPreviewHorizontalPosition.h"
#import "TSPageBoxGeometry.h"
#import "TSScrollPageTurn.h"
#import "TSPreviewAppearance.h"
#import "TSPreviewScrollerKeeper.h"
static NSView *keysTo;
void TSDrawerGiveKeysTo(NSView *view) { keysTo=view; }
#define SUD NSUserDefaults.standardUserDefaults
#define LeftRightArrowsAlwaysPageKey @"LeftRightArrowsAlwaysPage"
#define NoScrollPageTurnKey @"NoScrollPageTurn"
#define PDF_SINGLE_PAGE_STYLE 1
#define PDF_TWO_PAGE_STYLE 2
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
static NSString *context;
static void check(BOOL ok, NSString *message) {
 if(!ok) { fprintf(stderr,"FAIL: %s [%s]\n",message.UTF8String,context.UTF8String); exit(1); }
}
static void pump(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]]; }
@class PreviewView;
@interface Rows:NSObject<NSTableViewDataSource> @property NSInteger count; @end
@implementation Rows
-(NSInteger)numberOfRowsInTableView:(NSTableView *)t { return self.count; }
-(id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { return @(r); }
@end
@interface FakeWindow:NSObject @property (weak) PDFView *activeView; @end
@implementation FakeWindow @end
@interface FakeDocument:NSObject @property (weak) PreviewView *topView, *myPDFKitView; @property FakeWindow *pdfKitWindow; @end
@implementation FakeDocument @end
@interface PreviewView:PDFView { NSInteger pageStyle, resizeOption; BOOL protectFind; NSProgressIndicator *_searchProgress; @public NSSearchField *_searchField; NSTableView *_searchTable; NSMutableArray *_searchResults; }
@property (weak) FakeDocument *myDocument;
@property (nonatomic) BOOL showingSyncResult;
@property BOOL toolbarFind;
@property NSInteger stateChanges;
@property (copy) NSString *drawerSearch;
-(void)searchDrawerAgain;
-(PDFSelection *)findString:(NSString *)string afterSelection:(PDFSelection *)selection options:(NSStringCompareOptions)options;
-(void)keepContentWidthPlaceDuring:(void (NS_NOESCAPE ^)(void))navigation;
-(NSMutableArray *)getSearchResults;
@end
@implementation PreviewView
-(void)keepContentWidthPlaceDuring:(void (NS_NOESCAPE ^)(void))navigation { navigation(); }
-(void)keepPinnedLinkPreviewThroughMove {}
-(void)previewStateChanged { self.stateChanges++; }
-(NSMutableArray *)getSearchResults { return _searchResults; }
METHODS
@end

// Three pages of 40 lines; "pression" is on lines 2 and 37 of page 1 and line 20 of page 3.
static PDFDocument *makePDF(void) {
 NSMutableData *data=[NSMutableData data];
 CGDataConsumerRef consumer=CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
 CGContextRef pdf=CGPDFContextCreate(consumer,NULL,NULL);
 NSDictionary *attributes=@{NSFontAttributeName:[NSFont fontWithName:@"Helvetica" size:12]};
 for(NSInteger n=0;n<3;n++) {
  CGRect box=CGRectMake(0,0,600,800);
  CGContextBeginPage(pdf,&box);
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO];
  for(NSInteger line=0;line<40;line++) {
   BOOL hit=(n==0&&(line==2||line==37))||(n==2&&line==20);
   [[NSString stringWithFormat:@"Line %02ld of page %ld %@",line,n+1,hit?@"has the word pression here":@"runs across the column"]
     drawAtPoint:NSMakePoint(60,760-18*line) withAttributes:attributes];
  }
  [NSGraphicsContext restoreGraphicsState];
  CGContextEndPage(pdf);
 }
 CGPDFContextClose(pdf);CGContextRelease(pdf);CGDataConsumerRelease(consumer);
 return [[PDFDocument alloc] initWithData:data];
}
static NSClipView *clipOf(PDFView *v) { return v.documentView.enclosingScrollView.contentView; }
static BOOL inView(PDFView *v, PDFSelection *selection) {
 PDFPage *page=selection.pages.firstObject;
 NSRect r=[clipOf(v) convertRect:[v convertRect:[selection boundsForPage:page] fromPage:page] fromView:v];
 NSRect visible=clipOf(v).bounds;
 return NSMinY(r)>=NSMinY(visible)-0.5&&NSMaxY(r)<=NSMaxY(visible)+0.5&&NSIntersectsRect(r,visible);
}

int main(void) { @autoreleasepool {
 TSInstallAppKitIsolation(); [NSApplication sharedApplication];
 PDFDocument *doc=makePDF();
 NSArray<PDFSelection *> *found=[doc findString:@"pression" withOptions:NSCaseInsensitiveSearch];
 check(found.count==3&&[doc indexForPage:found[2].pages.firstObject]==2,@"Fixture: three results, the last on page 3");
 NSUInteger checked=0;
 for(NSNumber *mode in @[@(kPDFDisplaySinglePageContinuous),@(kPDFDisplaySinglePage),@(kPDFDisplayTwoUpContinuous),@(kPDFDisplayTwoUp)]) {
  context=[NSString stringWithFormat:@"mode=%@",mode];
  NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,500,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
  w.releasedWhenClosed=NO;
  PreviewView *v=[[PreviewView alloc]initWithFrame:NSMakeRect(0,0,500,500)];
  FakeDocument *document=[FakeDocument new];FakeWindow *pdfWindow=[FakeWindow new];
  document.topView=v;document.pdfKitWindow=pdfWindow;pdfWindow.activeView=v;v.myDocument=document;
  [w.contentView addSubview:v];v.document=doc;v.displayMode=mode.integerValue;v.scaleFactor=1.5;pump();
  [v goToPage:[doc pageAtIndex:0]];pump();
  NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,100,100)];
  [table addTableColumn:[[NSTableColumn alloc]initWithIdentifier:@"page"]];
  v->_searchTable=table;v->_searchResults=[found mutableCopy];Rows *rows=[Rows new];rows.count=found.count;table.dataSource=rows;table.delegate=(id)v;[table reloadData];
  check(inView(v,found[0])&&!inView(v,found[1]),@"Fixture: the first result shows, the one lower on page 1 does not");
  for(NSInteger row=0;row<3;row++) {
   keysTo=nil;[table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];pump();
   check(keysTo==v,@"the pages take the keys");
   check(v.currentSelection!=nil,[NSString stringWithFormat:@"result %ld is selected",row+1]);
   check(inView(v,found[row]),[NSString stringWithFormat:@"result %ld comes into view",row+1]);
   checked++;
  }
  // Back to the first result: it comes into view again.
  [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];pump();
  check(inView(v,found[0]),@"the first result comes into view again");
  v.document=nil;[w close];
 }
 // The next launch: the PDF shown then is searched, and the page in view stays.
 context=@"next launch";
 {
  NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,500,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
  w.releasedWhenClosed=NO;
  PreviewView *v=[[PreviewView alloc]initWithFrame:NSMakeRect(0,0,500,500)];
  FakeDocument *document=[FakeDocument new];FakeWindow *pdfWindow=[FakeWindow new];
  document.topView=v;document.pdfKitWindow=pdfWindow;pdfWindow.activeView=v;v.myDocument=document;
  PDFDocument *now=makePDF();[now removePageAtIndex:0];now.delegate=(id)v;
  [w.contentView addSubview:v];v.document=now;v.displayMode=kPDFDisplaySinglePageContinuous;v.scaleFactor=1.5;pump();
  [v goToPage:[now pageAtIndex:1]];pump();
  NSRect place=clipOf(v).bounds;
  v->_searchField=[[NSSearchField alloc]initWithFrame:NSMakeRect(0,0,100,22)];
  NSTableView *table=[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,100,100)];
  v->_searchTable=table;
  v.drawerSearch=@"";[v searchDrawerAgain];
  check(!now.isFinding&&v->_searchResults==nil,@"without a search nothing is searched for");
  v.drawerSearch=@"pression";[v searchDrawerAgain];
  for(NSInteger i=0;i<200&&(now.isFinding||v->_searchResults.count<1);i++) pump();
  check([v.drawerSearch isEqual:@"pression"]&&[v->_searchField.stringValue isEqual:@"pression"],@"the search is in its field");
  check(v->_searchResults.count==1&&[now indexForPage:[v->_searchResults.firstObject pages].firstObject]==1,[NSString stringWithFormat:@"the PDF shown now is searched (%lu results)",v->_searchResults.count]);
  check(NSEqualRects(clipOf(v).bounds,place)&&v.currentSelection==nil,@"the place in view stays");
  check(v.stateChanges>0,@"a search renews the state kept");
  v.document=nil;[w close];
 }
 // Find Next, in either part of a split, while the drawer searches a long PDF.
 for(NSNumber *other in @[@NO,@YES]) {
  context=[NSString stringWithFormat:@"meanwhile, other part=%@",other];
  PDFDocument *six=makePDF(), *length=[PDFDocument new];
  for(NSInteger i=0;i<300;i++) [length insertPage:[[six pageAtIndex:i%3] copy] atIndex:i];
  PDFDocument *now=[[PDFDocument alloc]initWithData:length.dataRepresentation];
  PreviewView *v=[[PreviewView alloc]initWithFrame:NSMakeRect(0,0,500,500)], *second=[[PreviewView alloc]initWithFrame:NSMakeRect(0,0,500,500)];
  FakeDocument *document=[FakeDocument new];document.topView=document.myPDFKitView=v;v.myDocument=second.myDocument=document;
  v.document=second.document=now;now.delegate=(id)v;
  id began=[NSNotificationCenter.defaultCenter addObserverForName:PDFDocumentDidBeginFindNotification object:now queue:nil usingBlock:^(NSNotification *n){ [v documentDidBeginDocumentFind:n]; }];
  v->_searchField=[[NSSearchField alloc]initWithFrame:NSMakeRect(0,0,100,22)];
  v.drawerSearch=@"pression";[v searchDrawerAgain];
  for(NSInteger i=0;i<200&&v->_searchResults.count<1;i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.001]];
  check(now.isFinding,@"Fixture: the drawer is still searching");
  PreviewView *part=other.boolValue?second:v;
  check([part findString:@"pression" afterSelection:nil options:NSCaseInsensitiveSearch]!=nil,@"Find Next finds");
  for(NSInteger i=0;i<1000&&now.isFinding;i++) pump();
  check(v->_searchResults.count==300,[NSString stringWithFormat:@"the drawer gets all its results (%lu)",v->_searchResults.count]);
  [part findString:@"pression" afterSelection:nil options:NSCaseInsensitiveSearch];pump();
  check(v->_searchResults.count==300,[NSString stringWithFormat:@"and keeps them through another Find Next (%lu)",v->_searchResults.count]);
  [NSNotificationCenter.defaultCenter removeObserver:began];
 }
 check(checked==12,@"all results in all modes were checked");
 puts("PASS: a search result chosen in the drawer comes into view, on the page shown and on another page, in single and two-page, continuous and not");
}return 0;}
'''.replace('METHODS', methods)
with tempfile.TemporaryDirectory(prefix='texshop-drawer-search-') as directory:
    temp = Path(directory)
    (temp / 'home' / 'Library' / 'Preferences').mkdir(parents=True)
    (temp / 'test.m').write_text(program)
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-mmacosx-version-min=14.6', '-w', '-fobjc-arc',
                    '-framework', 'Cocoa', '-framework', 'Quartz', '-framework', 'PDFKit', *include_args(root), str(temp / 'test.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    subprocess.run([str(temp / 'test')], check=True, timeout=300,
                   env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home')))
