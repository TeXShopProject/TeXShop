// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSTestDocumentView.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSSyntaxHighlighter.h"
#import "TSSyntaxTeXScanner.h"
#import "TSThemeSystemColor.h"
#import "NSMutableString-Extras.h"
#import "NSText-Extras.h"

BOOL TSInsertSpecialText(NSTextView *textView, NSString *string, NSString *_Nullable undoActionName,
                         NSString *_Nonnull (^_Nullable filter)(NSString *text))
{
    NSMutableString *buffer = [NSMutableString stringWithString:string];
    NSRange oldRange = textView.selectedRange;
    NSString *oldString = [textView.string substringWithRange:oldRange];
    // Every #SEL# becomes the selected text, every #PASTE# the text on the clipboard.
    [buffer replaceOccurrencesOfString:@"#SEL#" withString:oldString options:0 range:NSMakeRange(0, buffer.length)];
    [buffer replacePasteMarkersWithClipboardText];
    // The insertion point goes where the first #INS# was, which is removed; without one, after the text.
    NSRange insertion = [buffer rangeOfString:@"#INS#" options:NSLiteralSearch];
    if (insertion.location != NSNotFound)
        [buffer replaceCharactersInRange:insertion withString:@""];
    NSString *newString = filter ? filter(buffer) : buffer;
    // Apple's "Subclassing NSTextView / Notifying About Changes to the Text": the change is bracketed by
    // shouldChangeTextInRange:replacementString: and didChangeText, which also make it one change to undo.
    if (![textView shouldChangeTextInRange:oldRange replacementString:newString])
        return NO;
    [textView replaceCharactersInRange:oldRange withString:newString];
    [textView didChangeText];
    NSString *name = undoActionName;
    if (name != nil)
        [textView.undoManager setActionName:name];
    if (insertion.location != NSNotFound)
        textView.selectedRange = NSMakeRange(oldRange.location + insertion.location, 0);
    return YES;
}

// An excerpt from the appendix of the TeXShop manual by Richard Koch, modernized.
static NSString *const TSTestDocumentSample =
    @"\\section{Euclid's Formula}\n"
    @"\n"
    @"Earlier we proved that if $u > v > 0$ and we set $a = u^2 - v^2$, $b = 2uv$, and $c = u^2 + v^2$, then $a^2 + b^2 = c^2$. "
    @"Euclid also proved the converse: in an appropriate sense, all Pythagorean triangles have this form.\n"
    @"\n"
    @"If $a^2 + b^2 = c^2$, then $(x, y) = \\left(\\frac{a}{c}, \\frac{b}{c} \\right)$ is a point on the unit circle and both "
    @"coordinates of this point are rational. We can compute the equation of the straight line from $(-1, 0)$ to $(x, y)$ by "
    @"straightforward algebra; since all numbers are rational, the resulting equation has rational coefficients. This line "
    @"passes through the vertical axis, and the intersection coordinate $(0, t)$ must be rational.\n"
    @"\n"
    @"It is easy to find a formula for $(x, y)$ in terms of $t$; indeed $(x, y) = \\left(\\frac{1 - t^2}{1 + t^2}, "
    @"\\frac{2t}{1 + t^2}\\right)$. Since $t$ is rational, write $t = \\frac{v}{u}$ in lowest terms. Clearly $0 < t < 1$, so "
    @"$u > v > 0$. Easy substitution gives\n"
    @"\\[\n"
    @"  \\left( \\frac{a}{c}, \\frac{b}{c} \\right) = \\left( \\frac{u^2 - v^2}{u^2 + v^2}, \\frac{2uv}{u^2 + v^2} \\right).\n"
    @"\\]\n";

/// The text around what is selected at first: the first $a^2 + b^2 = c^2$.
static NSString *const TSTestDocumentSelectedMath = @"$a^2 + b^2 = c^2$";

static TSAdvancedFindFieldStyle *_Nullable (^TSTestDocumentStyleProvider)(BOOL dark);
static void *TSTestDocumentAppearanceContext = &TSTestDocumentAppearanceContext;

@interface TSTestDocumentView () <NSTextViewDelegate>
@property (nonatomic, readwrite) NSScrollView *scrollView;
@property (nonatomic, readwrite) NSTextView *textView;
@property (nonatomic, readwrite, nullable) TSAdvancedFindFieldStyle *style;
@property (nonatomic) NSUndoManager *textUndoManager;
@property (nonatomic, nullable) TSSyntaxHighlighter *highlighter;
@property (nonatomic) BOOL observesApplication;
/// The character for commands that the text has (texCharacter when it was last set or converted).
@property (nonatomic) unichar shownTeXCharacter;
/// Whether the text has been converted to another character for commands since it was last set.
@property (nonatomic) BOOL convertedTeXCharacter;
@end

@implementation TSTestDocumentView

+ (NSString *)sampleText
{
    return TSTestDocumentSample;
}

+ (NSRange)sampleSelectedRange
{
    NSRange math = [TSTestDocumentSample rangeOfString:TSTestDocumentSelectedMath];
    return NSMakeRange(math.location + 1, [@"a^2 + b^2" length]);
}

+ (nullable TSAdvancedFindFieldStyle *_Nullable (^)(BOOL))styleProvider
{
    return TSTestDocumentStyleProvider;
}

+ (void)setStyleProvider:(nullable TSAdvancedFindFieldStyle *_Nullable (^)(BOOL))styleProvider
{
    TSTestDocumentStyleProvider = [styleProvider copy];
}

- (instancetype)initWithFrame:(NSRect)frame
{
    if (!(self = [super initWithFrame:frame]))
        return nil;
    _textUndoManager = [NSUndoManager new];
    _shownTeXCharacter = '\\';
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    // TextKit 1, as the source: syntax coloring is temporary attributes of the layout manager. Plain text, so that
    // what is pasted keeps no colors or fonts of its own; the lines wrap at the width of the view.
    NSSize size = scroll.contentSize;
    NSTextStorage *storage = [NSTextStorage new];
    NSLayoutManager *layout = [NSLayoutManager new];
    [storage addLayoutManager:layout];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:NSMakeSize(size.width, CGFLOAT_MAX)];
    container.widthTracksTextView = YES;
    [layout addTextContainer:container];
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height) textContainer:container];
    text.minSize = NSMakeSize(0, size.height);
    text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    text.verticallyResizable = YES;
    text.horizontallyResizable = NO;
    text.autoresizingMask = NSViewWidthSizable;
    text.richText = NO;
    text.importsGraphics = NO;
    text.usesFontPanel = NO;
    text.allowsUndo = YES;
    text.textContainerInset = NSMakeSize(4, 4);
    // TeX is typed as it is: no quotes, dashes or text replaced, no links, no spelling corrected.
    text.continuousSpellCheckingEnabled = NO;
    text.automaticSpellingCorrectionEnabled = NO;
    text.smartInsertDeleteEnabled = NO;
    text.automaticDashSubstitutionEnabled = NO;
    text.automaticDataDetectionEnabled = NO;
    text.automaticLinkDetectionEnabled = NO;
    text.automaticQuoteSubstitutionEnabled = NO;
    text.automaticTextReplacementEnabled = NO;
    text.delegate = self;
    scroll.documentView = text;
    [self addSubview:scroll];
    _scrollView = scroll;
    _textView = text;
    [self updateStyle];
    [self resetText];
    // What undo and redo put back has the character of commands of the moment (see convertTeXCharacterInRange:).
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(textStorageWillProcessEditing:)
                                               name:NSTextStorageWillProcessEditingNotification object:storage];
    // The theme, the source font and the settings of syntax coloring (TSAppDelegate posts it for each of them).
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(styleDidChange:) name:TSAdvancedFindFieldStyleDidChangeNotification object:nil];
    // The application's appearance, which a window's can lag behind (TSAdvancedFindFieldStyle appearanceForWindow:).
    if (NSApp != nil) {
        [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:TSTestDocumentAppearanceContext];
        _observesApplication = YES;
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_observesApplication)
        [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:TSTestDocumentAppearanceContext];
    [_highlighter invalidate];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == TSTestDocumentAppearanceContext)
        [self updateStyle];
    else
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)styleDidChange:(NSNotification *)notification
{
    [self updateStyle];
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateStyle];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    [self updateStyle];
}

/// The character commands begin with in the source (a yen in the Japanese encodings).
- (unichar)texCharacter
{
    unichar character = self.style.texOptions.texCharacter;
    return character ? character : '\\';
}

/// Backslashes as the source's character for commands.
- (NSString *)withTeXCharacter:(NSString *)string
{
    unichar character = self.texCharacter;
    if (character == '\\')
        return string;
    return [string stringByReplacingOccurrencesOfString:@"\\" withString:[NSString stringWithCharacters:&character length:1]];
}

/// The other character for commands, a backslash or a yen, replaced by texCharacter in range of the text, which
/// keeps its length, selection and undo.
- (void)convertTeXCharacterInRange:(NSRange)range
{
    unichar character = self.texCharacter;
    unichar other = character == '\\' ? 0x00A5 : '\\';
    NSTextStorage *storage = self.textView.textStorage;
    NSString *replacement = [NSString stringWithCharacters:&character length:1];
    NSString *string = storage.string;
    NSRange found = [string rangeOfString:[NSString stringWithCharacters:&other length:1] options:NSLiteralSearch range:range];
    if (found.location == NSNotFound)
        return;
    [storage beginEditing];
    for (; found.location != NSNotFound;
         found = [string rangeOfString:[NSString stringWithCharacters:&other length:1] options:NSLiteralSearch
                                 range:NSMakeRange(NSMaxRange(found), NSMaxRange(range) - NSMaxRange(found))])
        [storage replaceCharactersInRange:found withString:replacement];
    [storage endEditing];
}

/// When the encoding changes from or to a Japanese one, the text takes the new character for commands at once, as the
/// contents of the macro editor do; what undo or redo puts back afterwards is converted as it comes back.
- (void)textStorageWillProcessEditing:(NSNotification *)notification
{
    NSTextStorage *storage = notification.object;
    NSUndoManager *undo = self.textUndoManager;
    if (!self.convertedTeXCharacter || !(storage.editedMask & NSTextStorageEditedCharacters) || !(undo.isUndoing || undo.isRedoing))
        return;
    NSRange edited = storage.editedRange;
    unichar character = self.texCharacter;
    unichar other = character == '\\' ? 0x00A5 : '\\';
    NSString *replacement = [NSString stringWithCharacters:&character length:1];
    for (NSUInteger index = edited.location; index < NSMaxRange(edited) && index < storage.length; index++)
        if ([storage.string characterAtIndex:index] == other)
            [storage replaceCharactersInRange:NSMakeRange(index, 1) withString:replacement];
}

- (void)resetText
{
    NSTextView *text = self.textView;
    self.shownTeXCharacter = self.texCharacter;
    self.convertedTeXCharacter = NO;
    text.string = [self withTeXCharacter:TSTestDocumentSample];
    text.selectedRange = TSTestDocumentView.sampleSelectedRange;
    [self.textUndoManager removeAllActions];
}

- (BOOL)insertSpecial:(NSString *)string undoActionName:(nullable NSString *)undoActionName
{
    NSTextView *text = self.textView;
    if (self.window != nil)
        [self.window makeFirstResponder:text];
    __weak TSTestDocumentView *weakSelf = self;
    BOOL inserted = TSInsertSpecialText(text, string, undoActionName, ^NSString *(NSString *changed) {
        TSTestDocumentView *view = weakSelf;
        return view ? [view withTeXCharacter:changed] : changed;
    });
    if (inserted)
        [text scrollRangeToVisible:text.selectedRange];
    return inserted;
}

- (void)scrollSelectionToVisible
{
    NSTextView *text = self.textView;
    [self layoutSubtreeIfNeeded];
    [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
    [text scrollRangeToVisible:text.selectedRange];
}

- (void)updateStyle
{
    NSTextView *text = self.textView;
    if (text == nil)
        return;
    NSAppearance *appearance = self.window != nil ? [TSAdvancedFindFieldStyle appearanceForWindow:self.window]
                                                  : (NSApp.effectiveAppearance ?: self.effectiveAppearance);
    BOOL dark = TSAdvancedFindAppearanceIsDark(appearance);
    TSAdvancedFindFieldStyle *style = TSTestDocumentStyleProvider ? TSTestDocumentStyleProvider(dark) : nil;
    style = style ?: [TSAdvancedFindFieldStyle styleForAppearance:appearance];
    self.style = style;
    // The character for commands of the encoding of the moment, in the text as it is.
    if (self.shownTeXCharacter != self.texCharacter) {
        NSArray<NSValue *> *selection = text.selectedRanges;
        self.shownTeXCharacter = self.texCharacter;
        self.convertedTeXCharacter = YES;
        [self convertTeXCharacterInRange:NSMakeRange(0, text.string.length)];
        text.selectedRanges = selection;
    }
    // The source's font and the theme's text, background, insertion point and selection colors.
    NSFont *font = style.font ?: [NSFont userFixedPitchFontOfSize:0] ?: [NSFont systemFontOfSize:0];
    NSColor *textColor = style.textColor ?: NSColor.textColor;
    [text setFontSafely:font];
    text.textColor = textColor;
    text.drawsBackground = YES;
    text.backgroundColor = style.backgroundColor ?: NSColor.textBackgroundColor;
    text.insertionPointColor = style.insertionPointColor ?: NSColor.textColor;
    TSThemeSetSelectionColor(text, style.selectionColor);
    NSMutableDictionary *typing = [text.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
    typing[NSFontAttributeName] = font;
    typing[NSForegroundColorAttributeName] = textColor;
    text.typingAttributes = typing;
    // The scrollers of a light or a dark background.
    self.scrollView.appearance = style.fieldAppearance;
    self.scrollView.backgroundColor = text.backgroundColor;
    self.scrollView.drawsBackground = YES;
    // Syntax coloring as the source does it, in the theme's colors; none when it is off.
    TSSyntaxColorScheme *scheme = style.scheme;
    if (scheme == nil) {
        [self.highlighter invalidate];
        self.highlighter = nil;
        return;
    }
    TSSyntaxTeXScanner *scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:style.texOptions];
    if (self.highlighter == nil) {
        self.highlighter = [[TSSyntaxHighlighter alloc] initWithTextView:text scanner:scanner scheme:scheme];
        [self.highlighter followEdits];
    } else {
        self.highlighter.scheme = scheme;
        self.highlighter.scanner = scanner;
    }
}

#pragma mark NSTextViewDelegate

// Its own: undoing here never undoes an edit elsewhere in the window, nor the other way round.
- (NSUndoManager *)undoManagerForTextView:(NSTextView *)view
{
    return self.textUndoManager;
}

@end
