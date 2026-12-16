// The macro editor's test document (TSTestDocumentView): the sample and where it starts, the font, the theme colors
// and the syntax coloring of the source window of the light or dark appearance (the application's own provider,
// MacroTestDocumentStyle.inc), and Test (MacroTestDocumentTest.inc): a text macro is inserted into the test
// document as a source inserts it, undone there with its own undo manager, while an AppleScript macro still goes to
// the Macros menu's controller, which runs it on the front document. No window is shown and the defaults stay in
// memory.
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSTestDocumentView.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSColorSupport.h"
#import "TSSyntaxColorScheme.h"
#import "TSSyntaxTeXOptions.h"
#import "TSSourceScannerOptions.h"
#import "TSFontSupport.h"
#import "TSMacroContentKind.h"
#import "globals.h"
#import "TSPreferenceKey.h"
#import "TSPreferenceEffects.h"
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while(0)

// The application's styles (TSAppDelegate.m, "BEGIN Advanced Find field style" and "BEGIN test document style" to their ends).
#include "MacroTestDocumentStyle.inc"

// What Test calls for a macro it does not insert itself.
@interface TSMacroMenuController : NSObject
@property (nonatomic) NSMutableArray<NSString *> *ran;
+ (instancetype)sharedInstance;
- (void)doMacro:(id)sender;
@end
@implementation TSMacroMenuController
+ (instancetype)sharedInstance { static TSMacroMenuController *shared; if (!shared) { shared = [self new]; shared.ran = [NSMutableArray array]; } return shared; }
- (void)doMacro:(id)sender { [self.ran addObject:sender]; }
@end

// Test, as TSMacroEditor.m has it, in an editor that has only the contents and the test document.
@interface TSMacroEditor : NSObject {
@public
    NSTextView *contentTextView;
}
@property (retain) TSTestDocumentView *testDocument;
- (IBAction)doMacroTest:(id)sender;
@end
@implementation TSMacroEditor
#include "MacroTestDocumentTest.inc"
@end

static BOOL Same(NSColor *a, NSColor *b) {
    NSColor *x=[a colorUsingColorSpace:NSColorSpace.genericRGBColorSpace], *y=[b colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
    return x && y && fabs(x.redComponent-y.redComponent)<.002 && fabs(x.greenComponent-y.greenComponent)<.002 && fabs(x.blueComponent-y.blueComponent)<.002 && fabs(x.alphaComponent-y.alphaComponent)<.002;
}
// The color syntax coloring gives the character at index (a temporary attribute of the layout manager), or nil.
static NSColor *Colored(NSTextView *view, NSUInteger index) {
    return [view.layoutManager temporaryAttribute:NSForegroundColorAttributeName atCharacterIndex:index effectiveRange:NULL];
}

// Syntax coloring follows an edit once the text storage has processed it, in the next turn of the run loop.
static void Spin(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }

// Whether the whole of range is in the visible part of the text view.
static BOOL SelectionVisible(NSTextView *text, NSRange range) {
    NSLayoutManager *layout = text.layoutManager;
    [layout ensureLayoutForTextContainer:text.textContainer];
    // An insertion point: the character after it, whose rectangle is not empty.
    if (range.length == 0 && range.location < text.string.length)
        range.length = 1;
    NSRange glyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:NULL];
    NSRect rect = NSOffsetRect([layout boundingRectForGlyphRange:glyphs inTextContainer:text.textContainer], text.textContainerOrigin.x, text.textContainerOrigin.y);
    return NSHeight(text.visibleRect) > 0 && NSContainsRect(text.visibleRect, rect);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    liteColors = [NSDictionary dictionaryWithContentsOfFile:@(argv[1])];
    darkColors = [NSDictionary dictionaryWithContentsOfFile:@(argv[2])];
    REQUIRE(liteColors && darkColors);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSFont *source = [NSFont fontWithName:@"Menlo-Regular" size:15];
    [defaults setObject:[NSArchiver archivedDataWithRootObject:source] forKey:DocumentFontKey];
    [defaults setBool:YES forKey:SyntaxColoringEnabledKey];
    g_texChar = '\\';
    TSInstallAdvancedFindFieldStyle();
    TSInstallTestDocumentStyle();
    REQUIRE(TSTestDocumentView.styleProvider != nil);

    // The sample, with nothing selected and the insertion point at the beginning.
    NSString *sample = TSTestDocumentView.sampleText;
    REQUIRE([sample hasPrefix:@"\\section{Euclid's Formula}\n\nEarlier we proved that if $u > v > 0$"]);
    REQUIRE([sample containsString:@"$(x, y) = \\left(\\frac{a}{c}, \\frac{b}{c} \\right)$"] && [sample containsString:@"\\[\n  \\left( \\frac{a}{c}, \\frac{b}{c} \\right) = "]);
    NSRange first = [sample rangeOfString:@"$a^2 + b^2 = c^2$"];
    REQUIRE(first.location != NSNotFound && NSEqualRanges(TSTestDocumentView.sampleSelectedRange, NSMakeRange(0, 0)));
    // What the user selects in it: a^2 + b^2 of the first $a^2 + b^2 = c^2$.
    NSRange math = NSMakeRange(first.location + 1, 9);

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    NSTextView *other = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 200, 400, 100)];
    other.allowsUndo = YES;
    TSTestDocumentView *document = [[TSTestDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    [window.contentView addSubview:other];
    [window.contentView addSubview:document];
    NSTextView *text = document.textView;
    REQUIRE([text.string isEqual:sample] && NSEqualRanges(text.selectedRange, TSTestDocumentView.sampleSelectedRange));
    REQUIRE(document.scrollView.superview == document && document.scrollView.documentView == text && !text.isRichText);

    // The font, colors and syntax coloring of the source window of the light and the dark appearance, following it.
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    for (NSAppearanceName mode in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua, NSAppearanceNameAqua]) {
        BOOL dark = [mode isEqual:NSAppearanceNameDarkAqua];
        NSDictionary *theme = dark ? darkColors : liteColors;
        NSApp.appearance = [NSAppearance appearanceNamed:mode];
        [document updateStyle];
        REQUIRE([text.font isEqual:source]);
        REQUIRE(text.drawsBackground && Same(text.backgroundColor, [colors colorFromDictionary:theme andKey:@"EditorBackground"] ?: [[colors colorForKey:@"EditorBackground" fromDictionary:theme isWindowDark:dark] colorWithAlphaComponent:1]));
        REQUIRE(Same(text.textColor, [colors colorFromDictionary:theme andKey:@"EditorText"]));
        REQUIRE(Same(text.insertionPointColor, [colors insertionPointColorFromDictionary:theme isWindowDark:dark]));
        TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
        NSColor *command = [scheme attributesForRole:TSSyntaxRoleCommand][NSForegroundColorAttributeName];
        NSColor *marker = [scheme attributesForRole:TSSyntaxRoleMarker][NSForegroundColorAttributeName];
        REQUIRE(command && marker && Same(Colored(text, 0), command) && Same(Colored(text, first.location), marker));
        // Plain text keeps the theme's text color: no syntax color on "Euclid".
        REQUIRE(Colored(text, [sample rangeOfString:@"Euclid"].location) == nil);
        // As a source of this theme: the application's style, with the scanner options of a source window.
        TSAdvancedFindFieldStyle *style = document.style;
        REQUIRE(style.texOptions.colorsExpl3 == [defaults boolForKey:expl3SyntaxColoringKey] && !style.texOptions.isXML);
    }
    // Light and dark differ in these themes, so the checks above tell them apart.
    REQUIRE(!Same([colors colorFromDictionary:liteColors andKey:@"EditorBackground"] ?: NSColor.whiteColor, [colors colorFromDictionary:darkColors andKey:@"EditorBackground"]));
    // Syntax coloring off in Settings: the text is plain; on again, colored.
    [defaults setBool:NO forKey:SyntaxColoringEnabledKey];
    [TSAdvancedFindFieldStyle styleDidChange];
    REQUIRE(Colored(text, 0) == nil);
    [defaults setBool:YES forKey:SyntaxColoringEnabledKey];
    [TSAdvancedFindFieldStyle styleDidChange];
    REQUIRE(Colored(text, 0) != nil);
    // The application's appearance changing restyles the view by itself.
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    REQUIRE(Same(text.textColor, [colors colorFromDictionary:darkColors andKey:@"EditorText"]));
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    REQUIRE(Same(text.textColor, [colors colorFromDictionary:liteColors andKey:@"EditorText"]));

    // Test: a text macro goes into the test document as a source inserts it, the front document untouched.
    TSMacroEditor *editor = [TSMacroEditor new];
    NSTextView *contents = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    editor->contentTextView = contents;
    editor.testDocument = document;
    TSMacroMenuController *menu = [TSMacroMenuController sharedInstance];
    [window makeFirstResponder:other];
    [other insertText:@"typed elsewhere" replacementRange:NSMakeRange(0, 0)];
    NSUndoManager *otherUndo = other.undoManager;
    REQUIRE(otherUndo.canUndo);
    contents.string = @"\\frac{#SEL#}{#INS#}";
    [text setSelectedRange:math];
    [editor doMacroTest:nil];
    NSString *inserted = @"$\\frac{a^2 + b^2}{} = c^2$";
    REQUIRE(menu.ran.count == 0);
    REQUIRE([text.string containsString:inserted] && ![text.string isEqual:sample]);
    NSUInteger insertion = [text.string rangeOfString:inserted].location + [@"$\\frac{a^2 + b^2}{" length];
    REQUIRE(NSEqualRanges(text.selectedRange, NSMakeRange(insertion, 0)));
    REQUIRE(window.firstResponder == text);
    // The inserted command is colored once the edit is done.
    Spin();
    REQUIRE(Same(Colored(text, insertion - [@"\\frac{a^2 + b^2}{" length]), [[[TSSyntaxColorScheme alloc] initWithTheme:liteColors dark:NO] attributesForRole:TSSyntaxRoleCommand][NSForegroundColorAttributeName]));
    // ⌘Z undoes it in the test document, as one change named Macro; the other text keeps its own undo.
    NSUndoManager *undo = text.undoManager;
    REQUIRE(undo != nil && undo != otherUndo && undo.canUndo && [undo.undoActionName isEqual:@"Macro"]);
    [undo undo];
    REQUIRE([text.string isEqual:sample] && NSEqualRanges(text.selectedRange, math));
    REQUIRE(otherUndo.canUndo && [other.string isEqual:@"typed elsewhere"]);
    // Without #INS#, the insertion point goes after the text.
    contents.string = @"\\mathbf{#SEL#}";
    [editor doMacroTest:nil];
    NSRange bold = [text.string rangeOfString:@"$\\mathbf{a^2 + b^2} = c^2$"];
    REQUIRE(bold.location != NSNotFound && NSEqualRanges(text.selectedRange, NSMakeRange(bold.location + 1 + [@"\\mathbf{a^2 + b^2}" length], 0)));
    [undo undo];
    REQUIRE([text.string isEqual:sample]);

    // An AppleScript macro runs as from the Macros menu: the test document is not changed.
    for (NSString *script in @[@"--applescript\ntell application \"TeXShop\" to beep", @"-- AppleScript direct\nbeep"]) {
        REQUIRE(TSMacroContentKindForString(script) != TSMacroContentKindTeX);
        contents.string = script;
        [editor doMacroTest:nil];
        REQUIRE([menu.ran.lastObject isEqual:script] && [text.string isEqual:sample]);
    }
    REQUIRE(menu.ran.count == 2);

    // A yen as the character of commands (the Japanese encodings), chosen while the editor is open: the test document
    // starts again in it, as when the editor opens: the sample with a yen, the insertion point at the beginning, no undo, colored. Then back
    // to a backslash the same way. What was typed before is not converted: a yen typed stays a yen until then, also
    // after undo and redo.
    NSColor *commandColor = [[[TSSyntaxColorScheme alloc] initWithTheme:liteColors dark:NO] attributesForRole:TSSyntaxRoleCommand][NSForegroundColorAttributeName];
    for (NSNumber *character in @[@0x00A5, @'\\']) {
        unichar to = character.unsignedShortValue, from = to == '\\' ? 0x00A5 : '\\';
        NSString *toString = [NSString stringWithCharacters:&to length:1], *fromString = [NSString stringWithCharacters:&from length:1];
        NSString *expected = [sample stringByReplacingOccurrencesOfString:@"\\" withString:toString];
        // Edited first: a price typed with a yen, a macro inserted, undone and redone.
        [text setSelectedRange:NSMakeRange(text.string.length, 0)];
        [text insertText:@"Price: ¥100" replacementRange:text.selectedRange];
        Spin();
        [undo undo];
        [undo redo];
        REQUIRE([text.string hasSuffix:@"Price: ¥100"]);
        [text setSelectedRange:NSMakeRange(0, 0)];
        contents.string = @"\\mathbf{#SEL#}";
        [editor doMacroTest:nil];
        Spin();
        REQUIRE(undo.canUndo && [text.string hasSuffix:@"Price: ¥100"]);
        // Low, scrolled to the end, far from the beginning where the sample starts.
        NSRect frame = document.frame;
        [document setFrameSize:NSMakeSize(400, 64)];
        [document layoutSubtreeIfNeeded];
        [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
        [text scrollRangeToVisible:NSMakeRange(text.string.length, 0)];
        REQUIRE(!SelectionVisible(text, TSTestDocumentView.sampleSelectedRange));
        g_texChar = to;
        // As Settings has it: the encoding's notification (TSAppDelegate's test document style) restyles the view.
        [NSNotificationCenter.defaultCenter postNotificationName:TSPreferenceEncodingChangedNotification object:nil];
        Spin();
        REQUIRE(document.style.texOptions.texCharacter == to);
        REQUIRE([text.string isEqual:expected] && ![text.string containsString:fromString]);
        REQUIRE(NSEqualRanges(text.selectedRange, TSTestDocumentView.sampleSelectedRange) && !undo.canUndo && !undo.canRedo);
        // In sight again, as when the editor opens.
        REQUIRE(SelectionVisible(text, text.selectedRange));
        [document setFrameSize:frame.size];
        REQUIRE(Same(Colored(text, 0), commandColor) && Same(Colored(text, [text.string rangeOfString:[toString stringByAppendingString:@"left"]].location), commandColor));
        // The same character again does not start it again: what is typed stays, with its undo.
        [text setSelectedRange:NSMakeRange(text.string.length, 0)];
        [text insertText:@"Price: ¥200" replacementRange:text.selectedRange];
        Spin();
        [NSNotificationCenter.defaultCenter postNotificationName:TSPreferenceEncodingChangedNotification object:nil];
        Spin();
        [undo undo];
        [undo redo];
        REQUIRE([text.string isEqual:[expected stringByAppendingString:@"Price: ¥200"]] && undo.canUndo);
        // Test inserts with the new character, colored.
        [text setSelectedRange:[text.string rangeOfString:@"a^2 + b^2"]];
        contents.string = @"\\mathbf{#SEL#}";
        [editor doMacroTest:nil];
        Spin();
        NSString *mathbf = [toString stringByAppendingString:@"mathbf{a^2 + b^2}"];
        // Only the yen typed is not a command: the text is the sample of the character and what was typed and inserted.
        REQUIRE([text.string containsString:mathbf] && ![[text.string stringByReplacingOccurrencesOfString:@"Price: \u00A5200" withString:@""] containsString:fromString]);
        REQUIRE(Same(Colored(text, [text.string rangeOfString:mathbf].location), commandColor));
    }
    [document resetText];

    // What spell checking leaves out is colored differently: changing those settings colors the text again. With
    // the parameters of commands left out, the brackets of \foo[abc]{def} are colored as the arguments they enclose.
    // A theme whose braces and square brackets differ: red and blue.
    NSMutableDictionary *bracketTheme = [liteColors mutableCopy];
    bracketTheme[@"SyntaxMarkerCurly"] = @[@1, @0, @0, @1];
    bracketTheme[@"SyntaxMarkerSquare"] = @[@0, @0, @1, @1];
    liteColors = bracketTheme;
    [defaults setBool:NO forKey:TSTeXAwareSpellCheckingKey];
    [defaults setBool:NO forKey:TurnOffParameterSpellCheckKey];
    [defaults setBool:YES forKey:ExceptionListExcludesParametersKey];
    TSPostPreferenceNotifications([NSSet setWithObject:TurnOffParameterSpellCheckKey], defaults);
    Spin();
    [text setSelectedRange:NSMakeRange(0, 0)];
    [text insertText:@"\\foo[abc]{def}\n" replacementRange:text.selectedRange];
    Spin();
    NSColor *bracketOff = Colored(text, 4);
    for (NSString *key in @[TurnOffParameterSpellCheckKey, TurnOffCommandSpellCheckKey, TurnOffCommentSpellCheckKey, ExceptionListExcludesParametersKey, TSTeXAwareSpellCheckingKey])
        REQUIRE([TSPreferenceNotificationsForKeys([NSSet setWithObject:key]) containsObject:TSPreferenceNeedsRecolorNotification]);
    [defaults setBool:YES forKey:TurnOffParameterSpellCheckKey];
    TSPostPreferenceNotifications([NSSet setWithObject:TurnOffParameterSpellCheckKey], defaults);
    Spin();
    NSColor *bracketOn = Colored(text, 4);
    // The same as a test document made now with the setting on.
    TSTestDocumentView *fresh = [[TSTestDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    fresh.textView.string = text.string;
    Spin();
    NSColor *red = [NSColor colorWithRed:1 green:0 blue:0 alpha:1], *blue = [NSColor colorWithRed:0 green:0 blue:1 alpha:1];
    REQUIRE(Same(bracketOff, blue) && Same(bracketOn, red) && Same(Colored(fresh.textView, 4), red));
    // Off again: blue again.
    [defaults setBool:NO forKey:TurnOffParameterSpellCheckKey];
    TSPostPreferenceNotifications([NSSet setWithObject:TurnOffParameterSpellCheckKey], defaults);
    Spin();
    REQUIRE(Same(Colored(text, 4), blue));
    [defaults setBool:NO forKey:TurnOffParameterSpellCheckKey];
    [defaults setBool:NO forKey:ExceptionListExcludesParametersKey];
    puts("PASS: the test document is a source of the theme, and Test inserts text macros there and runs AppleScript macros as before");
} return 0; }
