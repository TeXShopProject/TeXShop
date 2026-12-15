// The picture of the Macro Editor in the manual (Graphics/manual-macro-editor.png), drawn offscreen by
// render-manual-macro-editor.py: the window as it opens, with the macros TeXShop comes with in the list,
// Figures › figure selected, its contents colored with their placeholders as tokens, and the test document below
// them, in the default light theme and the default source font. Included by MacroShortcutLayout.m when it is
// compiled with TS_MANUAL_FIGURE, with the application's styles (TSAppDelegate.m, MacroManualStyle.inc) and the
// contents' tokens (TSMacroContentTokens.m).
#import "TSMacroContentTokens.h"
#import "TSAdvancedFindPanelController.h"
#import "TSSyntaxMacroContentScanner.h"
#import "TSSyntaxHighlighter.h"
#import "TSSyntaxColorScheme.h"
#import "TSColorSupport.h"
#import "TSThemeSystemColor.h"
#import "TSFontSupport.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSSourceScannerOptions.h"
#import "TSPreferenceEffects.h"
#import "TSTestDocumentView.h"
#import "globals.h"
// The source's text view and the Advanced Find controllers are not needed here, only their classes.
@implementation TSTextView
@end
@implementation TSAdvancedFindController
@end
@implementation TSAdvancedFindPanelController
@end
#include "MacroManualStyle.inc"

static TSMacroTreeNode *ManualChild(TSMacroTreeNode *parent, NSString *name) {
    for (TSMacroTreeNode *child in parent.children) if ([child.name isEqual:name]) return child;
    return nil;
}

// argv: the nib, the macros file, the light and the dark theme, and the picture to write.
static void RenderManualFigure(const char *nibPath, NSString *macros, NSString *lite, NSString *dark, NSString *output) {
    DrawAsKeyWindow();
    liteColors = [NSDictionary dictionaryWithContentsOfFile:lite];
    darkColors = [NSDictionary dictionaryWithContentsOfFile:dark];
    REQUIRE(liteColors && darkColors);
    [memoryDefaults setBool:YES forKey:SyntaxColoringEnabledKey];
    g_texChar = '\\';
    TSInstallAdvancedFindFieldStyle();
    TSInstallTestDocumentStyle();
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    [memoryDefaults setObject:@"414 289 585 584 0 0 1920 1080 " forKey:@"NSWindow Frame Macro Editor"];
    TSMacroEditor *owner = [TSMacroEditor new]; Editor = owner;
    NSNib *nib = [[NSNib alloc] initWithNibData:[NSData dataWithContentsOfFile:@(nibPath)] bundle:nil];
    NSArray *objects; REQUIRE([nib instantiateWithOwner:owner topLevelObjects:&objects]);
    NSWindow *window = [owner valueForKey:@"window"]; REQUIRE(window && !window.visible);
    window.appearance = NSApp.appearance;
    UseNameCells(owner);
    [window setFrameUsingName:@"Macro Editor"];
    // The contents as loadUI makes them (makeContentTextViewWithSize:): the placeholders show as tokens.
    NSTextView *nibContents = [owner valueForKey:@"contentTextView"];
    NSScrollView *scroll = nibContents.enclosingScrollView;
    NSSize size = scroll.contentSize;
    NSTextStorage *storage = [NSTextStorage new];
    TSMacroContentLayoutManager *layout = [TSMacroContentLayoutManager new];
    [storage addLayoutManager:layout];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(size.width, CGFLOAT_MAX)];
    container.widthTracksTextView = YES;
    [layout addTextContainer:container];
    NSTextView *contents = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height) textContainer:container];
    contents.minSize = NSMakeSize(0, size.height); contents.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    contents.verticallyResizable = YES; contents.horizontallyResizable = NO; contents.autoresizingMask = NSViewWidthSizable;
    contents.richText = NO;
    contents.textContainerInset = nibContents.textContainerInset;
    scroll.documentView = contents;
    [owner setValue:contents forKey:@"contentTextView"];
    NSFont *font = TSUsableDocumentFont(nil);
    REQUIRE(font != nil);
    [owner useSystemFont]; [owner installShortcutStatus]; [owner hideNibShortcutRows]; [owner installPlaceholderControls]; [owner layoutDialogButtons]; [owner installSidebar];
    contents.font = font;
    // The contents in the colors of the light theme, as applyContentAppearance: gives them.
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    contents.drawsBackground = YES;
    contents.backgroundColor = [colors colorFromDictionary:liteColors andKey:@"EditorBackground"] ?: [[colors colorForKey:@"EditorBackground" fromDictionary:liteColors isWindowDark:NO] colorWithAlphaComponent:1];
    contents.textColor = [colors colorFromDictionary:liteColors andKey:@"EditorText"] ?: [[colors colorForKey:@"EditorText" fromDictionary:liteColors isWindowDark:NO] colorWithAlphaComponent:1];
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:liteColors dark:NO];
    TSMutableSyntaxTeXOptions *options = [TSMutableSyntaxTeXOptions new];
    options.texCharacter = '\\';
    TSSyntaxHighlighter *highlighter = [[TSSyntaxHighlighter alloc] initWithTextView:contents scanner:[[TSSyntaxMacroContentScanner alloc] initWithTeXOptions:options] scheme:scheme];
    [highlighter followEdits];
    // The macros TeXShop comes with, Figures › figure selected.
    SampleRoot = [TSMacroTreeNode nodeFromDictionary:[NSDictionary dictionaryWithContentsOfFile:macros]];
    TSMacroTreeNode *figures = ManualChild(SampleRoot, @"Figures"), *shown = ManualChild(figures, @"figure");
    REQUIRE(shown != nil && [shown.content containsString:@"#SEL##INS#"]);
    NSOutlineView *rows = [owner valueForKey:@"outlineView"];
    [rows reloadData]; [rows expandItem:figures];
    NSInteger row = [rows rowForItem:shown]; [rows selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    REQUIRE(owner.previousItem == shown);
    [[owner valueForKey:@"nameField"] setStringValue:shown.name];
    contents.editable = YES; contents.string = shown.content; [owner syncPlaceholderControls]; [owner syncTestButtonTitle];
    { NSButton *test = [owner valueForKey:@"testButton"]; test.enabled = YES; [test highlight:YES]; [test highlight:NO]; }
    [window setFrame:window.frame display:NO]; [window.contentView layoutSubtreeIfNeeded];
    // Open quickly…, with its shortcut, as the first whole row under the title bar, and the selected macro below.
    TSMacroTreeNode *open = ManualChild(SampleRoot, @"Open quickly…");
    REQUIRE(open != nil && open.key.length > 0);
    NSClipView *clip = rows.enclosingScrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, NSMinY([rows rectOfRow:[rows rowForItem:open]]) - rows.enclosingScrollView.contentInsets.top)];
    [rows.enclosingScrollView reflectScrolledClipView:clip];
    REQUIRE(NSContainsRect(rows.visibleRect, [rows rectOfRow:row]));
    [window makeFirstResponder:rows];
    [owner layoutTestDocument];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    REQUIRE(owner.testDocument.style.scheme != nil && !window.visible);
    WritePNG(window.contentView.superview, NSApp.appearance, output);
    window.releasedWhenClosed = NO; [window close];
}
