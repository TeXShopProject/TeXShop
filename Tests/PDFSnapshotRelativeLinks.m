// A link to a file relative to a PDF read from its private clone opens the file next to the PDF.
#import "TSExternalPDFReload.h"
#import <objc/runtime.h>

static void Check(BOOL ok, NSString *message) { if (!ok) { NSLog(@"FAIL: %@", message); exit(1); } }

// No file is opened and no alert is shown: both are recorded instead.
static NSMutableArray<NSString *> *opened, *checked;
static NSInteger alerts;
static IMP originalExists;
static BOOL RecordExists(id self, SEL _cmd, NSString *path)
{
    if (path.length) [checked addObject:path];
    return ((BOOL (*)(id, SEL, NSString *))originalExists)(self, _cmd, path);
}
static BOOL RecordOpen(id self, SEL _cmd, NSURL *url) { [opened addObject:url.absoluteString]; return YES; }
static NSModalResponse RecordAlert(id self, SEL _cmd) { alerts++; return NSAlertFirstButtonReturn; }

@interface PDFView (TSLinkClick)
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url;
@end
// The same handling as MyPDFKitView's.
@interface TestPDFView : PDFView
@end
@implementation TestPDFView
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url
{
    [super PDFViewWillClickOnLink:sender withURL:TSExternalPDFLinkURL(self.document, url)];
}
@end

// Clicks the link of the given text and returns what was opened, or nil if nothing was.
static NSString *Click(PDFView *view, NSString *name)
{
    [opened removeAllObjects];
    for (PDFAnnotation *annotation in [view.document pageAtIndex:0].annotations) {
        if (![annotation.contents isEqual:name]) continue;
        [view performAction:annotation.action];
        return opened.firstObject;
    }
    Check(NO, [@"Link not found: " stringByAppendingString:name]);
    return nil;
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    opened = [NSMutableArray array]; checked = [NSMutableArray array];
    originalExists = method_setImplementation(class_getInstanceMethod(NSFileManager.class, @selector(fileExistsAtPath:)), (IMP)RecordExists);
    method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)), (IMP)RecordOpen);
    method_setImplementation(class_getInstanceMethod(NSAlert.class, @selector(runModal)), (IMP)RecordAlert);

    NSString *pdf = @(argv[1]);
    NSString *folder = pdf.stringByDeletingLastPathComponent.stringByStandardizingPath;
    NSString *up = folder.stringByDeletingLastPathComponent;
    NSURL *(^file)(NSString *) = ^(NSString *path) { return [NSURL fileURLWithPath:path]; };

    PDFDocument *clone = TSInitialPDFSnapshot(pdf, TSExternalPDFSignature(pdf));
    Check(TSExternalPDFCloneURL(clone) != nil, @"The PDF is read from a clone");
    Check(![clone.documentURL.path.stringByDeletingLastPathComponent.stringByStandardizingPath isEqual:folder],
          @"The clone is in a folder of its own");

    TestPDFView *view = [[TestPDFView alloc] initWithFrame:NSMakeRect(0, 0, 600, 800)];
    view.document = clone;
    Check([Click(view, @"same") isEqual:file([folder stringByAppendingPathComponent:@"target.pdf"]).absoluteString],
          @"run:./target.pdf opens the file next to the PDF");
    Check([Click(view, @"bare") isEqual:file([folder stringByAppendingPathComponent:@"target.pdf"]).absoluteString],
          @"run:target.pdf opens the file next to the PDF");
    Check([Click(view, @"space") isEqual:file([folder stringByAppendingPathComponent:@"sub dir/a b.pdf"]).absoluteString],
          @"A path with a folder and spaces opens the file below the PDF's folder");
    Check([Click(view, @"up") isEqual:file([up stringByAppendingPathComponent:@"other.pdf"]).absoluteString],
          @"run:../other.pdf opens the file in the folder above the PDF");
    Check([Click(view, @"web") isEqual:@"https://texshop.app/"], @"A web link is unchanged");
    Check(alerts == 0, @"No alert for files that exist next to the PDF");

    // A missing file is still reported by PDFKit, at the place it is looked for next to the PDF.
    [checked removeAllObjects];
    Check(Click(view, @"missing") == nil && alerts == 1, @"A missing file shows PDFKit's alert");
    Check([checked containsObject:[folder stringByAppendingPathComponent:@"missing.pdf"]],
          @"The missing file is looked for next to the PDF");

    // A PDF read in place keeps PDFKit's own resolution, and other URLs pass through.
    PDFDocument *inPlace = [[PDFDocument alloc] initWithURL:file(pdf)];
    NSURL *beside = file([folder stringByAppendingPathComponent:@"target.pdf"]);
    Check(TSExternalPDFLinkURL(inPlace, beside) == beside, @"A PDF read in place keeps its URLs");
    NSURL *elsewhere = file(@"/Library/elsewhere.pdf");
    Check(TSExternalPDFLinkURL(clone, elsewhere) == elsewhere, @"A file outside the clone's folder is unchanged");
    Check(TSExternalPDFLinkURL(clone, nil) == nil, @"No URL stays none");
    printf("PASS: relative links of a cloned PDF open next to the PDF\n");
} return 0; }
