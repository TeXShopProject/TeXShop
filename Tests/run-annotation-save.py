#!/usr/bin/env python3
"""Execute the production Save Annotations… action of the Preview with noninteractive doubles.

The action commits the text being edited, refuses while the question about unsaved annotations
is up, shows the alert without saving when the pages with annotations are asked for and there
are none, and otherwise hands the PDF to the document, which runs the save panel (Issue #92).
Edit mode and the selection stay as they are.
"""
from pathlib import Path
import subprocess,tempfile,sys
r=Path(__file__).resolve().parents[1]
s=(r/'Sources/Preview/MyPDFKitView-Annotations.m').read_text()
a=s.index('- (void) saveAnnotations:');b=s.index('- (PDFDocument *)constructOutput',a)
method=s[a:b].replace('NSAlert *','AlertProbe *').replace('[[NSAlert alloc]','[[AlertProbe alloc]').replace('NSBeep()','beeps++')
if '--mutation' in sys.argv:
    assert method.count('if (! annotationsFound) {')==1
    method=method.replace('if (! annotationsFound) {','if (NO) {')
if '--mutation-no-commit' in sys.argv:
    assert method.count('[self.myDocument annotationsWillBeSaved];')==1
    method=method.replace('[self.myDocument annotationsWillBeSaved];', ';')
if '--mutation-busy' in sys.argv:
    assert method.count('if (TSAnnotationIsBusy(model)) {')==1
    method=method.replace('if (TSAnnotationIsBusy(model)) {','if (NO) {')
source=r'''#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static BOOL found=YES, busy=NO;static NSUInteger alerts, beeps;
static void Check(BOOL b,NSString *s){if(!b){NSLog(@"FAIL: %@",s);exit(1);}}
@interface PDFDocument:NSObject
@end
@implementation PDFDocument
@end
static BOOL TSAnnotationIsBusy(PDFDocument *model) { return busy; }
@interface AlertProbe:NSObject
- (void)addButtonWithTitle:(id)title; - (void)setMessageText:(id)text; - (void)setAlertStyle:(NSInteger)style; - (NSInteger)runModal;
@end
@implementation AlertProbe
- (void)addButtonWithTitle:(id)title {} - (void)setMessageText:(id)text {} - (void)setAlertStyle:(NSInteger)style {}
- (NSInteger)runModal {alerts++;return NSAlertFirstButtonReturn;}
@end
@interface Owner:NSObject
@property(strong)NSURL *fileURL;
@property BOOL annotationSaveAllPages;
@property NSUInteger committed, saves, alertsAtCommit, editModeChanges;
@property(strong) PDFDocument *savedModel, *savedOutput;
@property BOOL savedAllPages;
- (void)annotationsWillBeSaved;
- (void)setAnnotationEditMode:(BOOL)on;
- (void)saveAnnotationsOfModel:(PDFDocument *)model output:(PDFDocument *)output allPages:(BOOL)allPages;
@end
@implementation Owner
- (void)annotationsWillBeSaved { self.committed++; self.alertsAtCommit=alerts; }
- (void)setAnnotationEditMode:(BOOL)on { self.editModeChanges++; }
- (void)saveAnnotationsOfModel:(PDFDocument *)model output:(PDFDocument *)output allPages:(BOOL)allPages
{ self.saves++; self.savedModel=model; self.savedOutput=output; self.savedAllPages=allPages; }
@end
@interface Probe:NSObject {
BOOL annotationsFound;
}
@property(strong) Owner *myDocument;
@property(strong) PDFDocument *document, *pages;
@property NSUInteger deselects;
- (void)saveAnnotations:(id)sender;
- (PDFDocument *)constructOutput;
- (void)deSelectAll;
@end
@implementation Probe
- (instancetype)init {if((self=[super init])){self.myDocument=[Owner new];self.myDocument.fileURL=[NSURL fileURLWithPath:@"/tmp/input.custom-extension"];self.document=[PDFDocument new];self.pages=[PDFDocument new];}return self;}
- (void)deSelectAll {self.deselects++;}
- (PDFDocument *)constructOutput {annotationsFound=found;return self.pages;}
'''+method+r'''
@end
int main(){@autoreleasepool {
TSInstallAppKitIsolation(); [NSApplication sharedApplication];Probe *p=[Probe new];
for(int full=0;full<2;full++) {
p.myDocument.annotationSaveAllPages=full;found=YES;alerts=0;
NSUInteger committed=p.myDocument.committed, saves=p.myDocument.saves;
[p saveAnnotations:nil];
Check(p.myDocument.committed==committed+1,@"Saving commits the text being edited");
Check(p.myDocument.alertsAtCommit==0,@"The text is committed before anything is asked");
Check(p.myDocument.saves==saves+1 && p.myDocument.savedModel==p.document && p.myDocument.savedAllPages==full,@"The PDF goes to the document's save");
Check(p.myDocument.savedOutput==(full?p.document:p.pages),@"All Pages saves the PDF; otherwise the pages with annotations");
}
Check(p.myDocument.editModeChanges==0 && p.deselects==0,@"Edit mode and the selection stay");
NSUInteger saves=p.myDocument.saves;
p.myDocument.annotationSaveAllPages=NO;found=NO;alerts=0;[p saveAnnotations:nil];
Check(p.myDocument.saves==saves && alerts==1,@"No annotations: the alert, and nothing is saved");
found=YES;busy=YES;beeps=0;NSUInteger committed=p.myDocument.committed;[p saveAnnotations:nil];
Check(p.myDocument.saves==saves && beeps==1 && p.myDocument.committed==committed,@"While the question is up, nothing is saved");
busy=NO;p.myDocument.fileURL=nil;[p saveAnnotations:nil];Check(p.myDocument.saves==saves,@"No file URL: nothing is saved");
puts("PASS: production saveAnnotations: commit first, full/annotated-only, no annotations, busy, no URL");
}return 0;}
'''
with tempfile.TemporaryDirectory(prefix='texshop-annotation-') as tmp:
 p=Path(tmp);(p/'main.m').write_text(source)
 subprocess.run(['xcrun','clang', '-I', str(r/'Tests'),'-fobjc-arc','-Wno-unused-variable','-Wno-unused-function','-framework','Cocoa',str(p/'main.m'),'-o',str(p/'probe')],check=True)
 subprocess.run([str(p/'probe')],check=True,timeout=20)
