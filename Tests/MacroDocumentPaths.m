// The document an AppleScript macro works on and the paths put in its placeholders (TSMacroDocumentPaths): from the
// Macros menu with a source window, the single window or a Preview window in front, and from Run Script in the Macro
// Editor, whose window has no document, with a document behind it or none. No window is shown.
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSMacroDocumentPaths.h"
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while(0)

// A document at a path, as TSDocument is.
@interface TestDocument : NSDocument
@end
@implementation TestDocument
- (NSString *)displayName { return self.fileURL.lastPathComponent ?: @"Untitled"; }
@end
// The source window, the single window, the Preview window and the HTML preview window answer -document with their TSDocument; so does a
// console, with the document it typesets, but it is not a window of the document.
@interface TestDocumentWindow : NSWindow
@property (weak) NSDocument *document;
@end
@implementation TestDocumentWindow
@end
@interface TSTextEditorWindow : TestDocumentWindow
@end
@implementation TSTextEditorWindow
@end
@interface TSFullSplitWindow : TestDocumentWindow
@end
@implementation TSFullSplitWindow
@end
@interface TSPreviewWindow : TestDocumentWindow
@end
@implementation TSPreviewWindow
@end
@interface TSHTMLWindow : TestDocumentWindow
@end
@implementation TSHTMLWindow
@end
@interface TSConsoleWindow : TestDocumentWindow
@end
@implementation TSConsoleWindow
@end

static NSString *const Macro = @"--applescript\nset f to #FILEPATH#\nset p to #PDFPATH#\nset n to #DOCUMENTNAME#\nset d to #FOLDERPATH#\n"
                                @"#DVIPATH# #PSPATH# #LOGPATH# #AUXPATH# #INDPATH# #BBLPATH# #HTMLPATH# #NAMEPATH# #TEXPATH#";

static NSString *Expanded(NSWindow *main, NSArray<NSWindow *> *ordered) {
    NSDocument *document = TSMacroDocumentForWindows(main, ordered);
    return TSMacroExpandDocumentPlaceholders(Macro, document.fileURL.path, document.displayName);
}
static NSString *ForWork(NSString *folder, NSString *name) {
    NSString *base = [folder stringByAppendingPathComponent:name];
    return [NSString stringWithFormat:@"--applescript\nset f to \"%@.tex\"\nset p to \"%@.pdf\"\nset n to \"%@.tex\"\nset d to \"%@/\"\n"
            @"\"%@.dvi\" \"%@.ps\" \"%@.log\" \"%@.aux\" \"%@.ind\" \"%@.bbl\" \"%@.html\" \"%@\" \"%@.tex\"",
            base, base, name, folder, base, base, base, base, base, base, base, base, base];
}

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    TestDocument *work = [TestDocument new], *other = [TestDocument new];
    work.fileURL = [NSURL fileURLWithPath:@"/isolated/work.tex"];
    other.fileURL = [NSURL fileURLWithPath:@"/isolated/b/other.tex"];
    NSRect frame = NSMakeRect(0, 0, 200, 100);
    TestDocumentWindow *source = [[TSTextEditorWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    TestDocumentWindow *single = [[TSFullSplitWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    TestDocumentWindow *preview = [[TSPreviewWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    TestDocumentWindow *html = [[TSHTMLWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    NSWindow *editor = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    TestDocumentWindow *console = [[TSConsoleWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    source.document = work; single.document = other; preview.document = work; console.document = other; html.document = work;
    NSString *forWork = ForWork(@"/isolated", @"work"), *forOther = ForWork(@"/isolated/b", @"other");
    // The Macros menu: the document of the main window, whatever is in front of it.
    REQUIRE([Expanded(source, @[panel, single, source]) isEqual:forWork]);
    REQUIRE([Expanded(single, @[single, source]) isEqual:forOther]);
    REQUIRE([Expanded(preview, @[preview, single]) isEqual:forWork]);
    // Run Script in the Macro Editor: the editor is main and has no document; the document in front of the others.
    REQUIRE([Expanded(editor, @[panel, editor, source, single]) isEqual:forWork]);
    REQUIRE([Expanded(editor, @[editor, single, source]) isEqual:forOther]);
    REQUIRE([Expanded(editor, @[editor, preview]) isEqual:forWork]);
    // A console of other.tex in front of the window of work.tex: the window of work.tex, the console main or the
    // editor; the other way round, other.tex.
    REQUIRE([Expanded(console, @[console, source, single]) isEqual:forWork]);
    REQUIRE([Expanded(editor, @[editor, console, source, single]) isEqual:forWork]);
    REQUIRE([Expanded(console, @[console, single, source]) isEqual:forOther]);
    REQUIRE([Expanded(editor, @[editor, single, console, source]) isEqual:forOther]);
    // The HTML preview of work.tex in front of the single window of other.tex, main or behind the editor: work.tex;
    // alone, work.tex too; a console of other.tex in front of it changes nothing.
    REQUIRE([Expanded(html, @[html, single]) isEqual:forWork]);
    REQUIRE([Expanded(editor, @[editor, html, single]) isEqual:forWork]);
    REQUIRE([Expanded(editor, @[editor, html]) isEqual:forWork]);
    REQUIRE([Expanded(editor, @[editor, console, html, single]) isEqual:forWork]);
    // Only a console: no document, as with no window.
    REQUIRE([Expanded(console, @[console, editor]) isEqual:Expanded(nil, @[])]);
    // A window whose document has been closed counts as none.
    single.document = nil;
    REQUIRE([Expanded(editor, @[editor, single, source]) isEqual:forWork]);
    // No document at all: as the Macros menu has always expanded them.
    NSString *none = Expanded(editor, @[editor, panel]);
    REQUIRE([none isEqual:@"--applescript\nset f to \"\"\nset p to \".pdf\"\nset n to \"(null)\"\nset d to \"/\"\n"
                          @"\".dvi\" \".ps\" \".log\" \".aux\" \".ind\" \".bbl\" \".html\" \"\" \".tex\""]);
    REQUIRE([Expanded(nil, @[]) isEqual:none]);
    // A document that was never saved: its name, no path.
    TestDocument *untitled = [TestDocument new];
    source.document = untitled;
    REQUIRE([Expanded(editor, @[editor, source]) containsString:@"set n to \"Untitled\""] && [Expanded(editor, @[editor, source]) containsString:@"set f to \"\""]);
    puts("PASS: an AppleScript macro gets the paths of the document of the main window, or of the document in front when the Macro Editor is main, and none without a document");
} return 0; }
