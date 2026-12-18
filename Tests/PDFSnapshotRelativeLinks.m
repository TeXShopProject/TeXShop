// A link to a file relative to a PDF read from its private clone opens the file next to the PDF.
// The click and tool tip methods are MyPDFKitView's own, extracted into ProductLinkMethods.inc.
#import "TSExternalPDFReload.h"
#import "TSLinkPreviewView.h"
#import <objc/runtime.h>
#include <stdlib.h>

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
static BOOL RecordOpen(id self, SEL _cmd, NSURL *url) { [opened addObject:url.isFileURL ? url.path : url.absoluteString]; return YES; }
static NSModalResponse RecordAlert(id self, SEL _cmd) { alerts++; return NSAlertFirstButtonReturn; }

@interface PDFView (TSLinkClick)
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url;
@end
@interface TestPDFView : PDFView
@end
@implementation TestPDFView
#include "ProductLinkMethods.inc"
@end

// The file a path names, through the file system; a missing file by its folder and name.
static NSString *Real(NSString *path)
{
    char buffer[PATH_MAX];
    if (realpath(path.fileSystemRepresentation, buffer)) return @(buffer);
    if (realpath(path.stringByDeletingLastPathComponent.fileSystemRepresentation, buffer))
        return [@(buffer) stringByAppendingPathComponent:path.lastPathComponent];
    return path;
}

static PDFAnnotation *Link(PDFView *view, NSString *name)
{
    for (PDFAnnotation *annotation in [view.document pageAtIndex:0].annotations)
        if ([annotation.contents isEqual:name]) return annotation;
    Check(NO, [@"Link not found: " stringByAppendingString:name]);
    return nil;
}

// Clicks the link of the given text and returns what was opened, or nil if nothing was.
static NSString *Click(PDFView *view, NSString *name)
{
    [opened removeAllObjects];
    [view performAction:Link(view, name).action];
    return opened.firstObject;
}

static BOOL Opens(PDFView *view, NSString *name, NSString *file)
{
    NSString *path = Click(view, name);
    return path && [Real(path) isEqual:Real(file)];
}

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    opened = [NSMutableArray array]; checked = [NSMutableArray array];
    originalExists = method_setImplementation(class_getInstanceMethod(NSFileManager.class, @selector(fileExistsAtPath:)), (IMP)RecordExists);
    method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)), (IMP)RecordOpen);
    method_setImplementation(class_getInstanceMethod(NSAlert.class, @selector(runModal)), (IMP)RecordAlert);

    NSString *pdf = @(argv[1]);
    NSString *folder = pdf.stringByDeletingLastPathComponent, *up = folder.stringByDeletingLastPathComponent;

    PDFDocument *clone = TSInitialPDFSnapshot(pdf, TSExternalPDFSignature(pdf));
    Check(TSExternalPDFCloneURL(clone) != nil, @"The PDF is read from a clone");
    Check(![Real(clone.documentURL.path.stringByDeletingLastPathComponent) isEqual:Real(folder)], @"The clone is in a folder of its own");

    TestPDFView *view = [[TestPDFView alloc] initWithFrame:NSMakeRect(0, 0, 600, 800)];
    view.document = clone;
    Check(Opens(view, @"same", [folder stringByAppendingPathComponent:@"target.pdf"]), @"run:./target.pdf opens the file next to the PDF");
    Check(Opens(view, @"bare", [folder stringByAppendingPathComponent:@"target.pdf"]), @"run:target.pdf opens the file next to the PDF");
    Check(Opens(view, @"space", [folder stringByAppendingPathComponent:@"sub dir/a b.pdf"]), @"A path with a folder and spaces opens the file below the PDF's folder");
    Check(Opens(view, @"up", [up stringByAppendingPathComponent:@"other.pdf"]), @"run:../other.pdf opens the file in the folder above the PDF");
    // sym is a link to ../extra/sub, so sym/../decoy.pdf is extra/decoy.pdf, not the decoy next to the PDF.
    Check(Opens(view, @"through", [up stringByAppendingPathComponent:@"extra/decoy.pdf"]), @"sym/../decoy.pdf goes through the symbolic link");
    Check([Click(view, @"web") isEqual:@"https://texshop.app/"], @"A web link is unchanged");
    Check(alerts == 0, @"No alert for files that exist");

    // A missing file is reported by PDFKit, at the place it is looked for next to the PDF, and never replaced by another.
    [checked removeAllObjects];
    Check(Click(view, @"missing") == nil && alerts == 1, @"A missing file shows PDFKit's alert");
    BOOL lookedBeside = NO;
    for (NSString *path in checked) lookedBeside |= [Real(path) isEqual:Real([folder stringByAppendingPathComponent:@"missing.pdf"])];
    Check(lookedBeside, @"The missing file is looked for next to the PDF");
    [[NSFileManager defaultManager] removeItemAtPath:[up stringByAppendingPathComponent:@"extra/decoy.pdf"] error:NULL];
    Check(Click(view, @"through") == nil && alerts == 2, @"Without extra/decoy.pdf the decoy next to the PDF is not opened");
    Check(Click(view, @"nofolder") == nil && alerts == 3, @"nosuch/../decoy.pdf is not taken for decoy.pdf");

    // The tool tip PDFKit gives for the link, through TeXShop's filter, names the file a click opens.
    Check(TSLinkPreviewInstallToolTipFilter(), @"The tool tip filter is installed");
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-5000, -5000, 600, 800) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.contentView = view;
    [view layoutDocumentView];
    NSView *pageView = nil;
    NSMutableArray<NSView *> *queue = [NSMutableArray arrayWithObject:view];
    while (queue.count && !pageView) {
        NSView *next = queue.firstObject; [queue removeObjectAtIndex:0];
        if ([next isKindOfClass:NSClassFromString(@"PDFPageView")]) pageView = next; else [queue addObjectsFromArray:next.subviews];
    }
    Check(pageView != nil, @"The page view is found");
    NSString *(^tipOf)(NSString *) = ^NSString *(NSString *name) {
        PDFAnnotation *link = Link(view, name);
        NSPoint center = [view convertPoint:NSMakePoint(NSMidX(link.bounds), NSMidY(link.bounds)) fromPage:link.page];
        return [(id<NSViewToolTipOwner>)pageView view:pageView stringForToolTip:0 point:[pageView convertPoint:center fromView:view]
                                             userData:(__bridge void *)link];
    };
    NSString *tip = tipOf(@"same");
    Check([Real([NSURL URLWithString:tip].path) isEqual:Real([folder stringByAppendingPathComponent:@"target.pdf"])],
          [@"The tool tip of a relative link names the file next to the PDF: " stringByAppendingString:tip ?: @"(none)"]);
    Check([tipOf(@"web") isEqual:@"https://texshop.app/"], @"The tool tip of a web link is unchanged");
    Check([[view toolTip:@"Go to page 2" forLinkAnnotation:Link(view, @"web")] isEqual:@"Go to page 2"], @"Other tool tips are unchanged");

    // The clone's folder written with or without /private matches.
    NSString *cloneFolder = clone.documentURL.path.stringByDeletingLastPathComponent;
    NSString *other = [cloneFolder hasPrefix:@"/private/"] ? [cloneFolder substringFromIndex:8] : [@"/private" stringByAppendingString:cloneFolder];
    for (NSString *spelling in @[cloneFolder, other]) {
        NSURL *link = [NSURL fileURLWithPath:[spelling stringByAppendingPathComponent:@"../other.pdf"]];
        NSURL *moved = TSExternalPDFLinkURL(clone, link);
        Check([Real(moved.path) isEqual:Real([up stringByAppendingPathComponent:@"other.pdf"])], [@"../ is moved from the clone's folder written as " stringByAppendingString:spelling]);
    }

    // A PDF read in place keeps PDFKit's own resolution, and other URLs pass through.
    PDFDocument *inPlace = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:pdf]];
    NSURL *beside = [NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"target.pdf"]];
    Check(TSExternalPDFLinkURL(inPlace, beside) == beside, @"A PDF read in place keeps its URLs");
    NSURL *elsewhere = [NSURL fileURLWithPath:@"/Library/elsewhere.pdf"];
    Check(TSExternalPDFLinkURL(clone, elsewhere) == elsewhere, @"A file outside the clone's folder is unchanged");
    Check(TSExternalPDFLinkURL(clone, nil) == nil, @"No URL stays none");
    printf("PASS: relative links of a cloned PDF open next to the PDF\n");
} return 0; }
