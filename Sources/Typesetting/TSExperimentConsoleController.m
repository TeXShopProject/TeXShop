#import "TSConsoleOutput.h"
#import "TSExperimentConsoleController.h"
#import "TSExperimentJob.h"
#import "TSEncodingSupport.h"
#import "globals.h"
#import "TSColorSupport.h"
#import "TSExperimentTheme.h"
#import "TSAdvancedFindTextView.h"

@interface TSExperimentConsoleController (Colors)
- (void)updateConsoleColors:(NSNotification *)notification;
@end

@interface TSExperimentConsoleContentView : NSView
@property (nonatomic, weak) TSExperimentConsoleController *controller;
@end
@implementation TSExperimentConsoleContentView
- (void)drawRect:(NSRect)dirtyRect
{
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(dirtyRect);
}
- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
    [self.controller updateConsoleColors:nil];
}
@end

// A line that TeX writes for an error with -file-line-error, such as "./file.tex:12: Undefined control sequence."
// The file name has a dot or a slash, so that a time such as "12:34: " is not taken for one.
static NSRegularExpression *TSExperimentFileLineError(void)
{
    static NSRegularExpression *expression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        expression = [NSRegularExpression regularExpressionWithPattern:@"^[^\\s:][^\\n:]*[./][^\\n:]*:[0-9]+: "
            options:NSRegularExpressionAnchorsMatchLines error:NULL];
    });
    return expression;
}

// The line TeX has written when it waits for the user: "?" after an error, "*" or "**" for more input,
// or "Enter file name:" when a file is missing. It counts only when no output follows it.
static BOOL TSExperimentIsPrompt(NSString *line)
{
    return [line isEqualToString:@"?"] || [line isEqualToString:@"*"] || [line isEqualToString:@"**"] ||
        [line hasSuffix:@"Enter file name:"];
}

@interface TSExperimentConsoleWindow : NSPanel
@property (nonatomic, weak) TSExperimentConsoleController *controller;
@end
@implementation TSExperimentConsoleWindow
- (void)displayConsole:(id)sender { [self.controller toggleFromWindow:self]; }
- (void)associatedWindow:(id)sender { [self.controller toggleFromWindow:self]; }
- (void)doTypeset:(id)sender { if (self.controller.typesetHandler) self.controller.typesetHandler(); }
- (void)abort:(id)sender { [self.controller abort:sender]; }
- (void)resignKeyWindow { [super resignKeyWindow]; self.controller.returnWindow = nil; }
@end

@interface TSExperimentConsoleController ()
@property (nonatomic, strong) TSExperimentJob *job;
@property (nonatomic, strong) NSTextView *outputText;
@property (nonatomic, strong) NSTextField *commandField;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) TSConsoleOutputReturn *outputReturn;
@property (nonatomic, copy) NSString *sourceTitle;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSData *carry;
@property (nonatomic) NSStringEncoding encoding;
@property (nonatomic) NSUInteger generation;
@property (nonatomic, copy) NSString *engineLine;
@property (nonatomic) NSUInteger outputCount;
// RedConsoleAfterError, as in the console of a document: after a line is typed to answer TeX,
// the line and the rest of the output of that run are red.
@property (nonatomic) BOOL redOutput;
// The theme's text color. The text view's textColor answers the color of the first character,
// which is red when the output starts with a typed line.
@property (nonatomic, strong) NSColor *themeTextColor;
@end

@implementation TSExperimentConsoleController
- (instancetype)init
{
    self = [super initWithWindow:nil];
    if (self) {
        // initWithWindow:nil does not lazily invoke loadWindow.
        [self loadWindow];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateConsoleFont:)
            name:ConsoleFontChangedNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateConsoleColors:)
            name:SourceColorChangedNotification object:nil];
    }
    return self;
}

- (void)updateConsoleFont:(NSNotification *)notification
{
    NSString *name = [SUD stringForKey:ConsoleFontNameKey];
    CGFloat size = [SUD floatForKey:ConsoleFontSizeKey];
    NSFont *font = name.length ? [NSFont fontWithName:name size:size > 0 ? size : 12] : nil;
    self.outputText.font = font ?: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
}

- (void)updateConsoleColors:(NSNotification *)notification
{
    // The content view receives the appearance change before its child text view.
    BOOL dark = [[self.window.contentView.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    NSDictionary *theme = notification.userInfo ?: (self.themeColors ? self.themeColors(dark) : (dark ? darkColors : liteColors));
    self.outputText.backgroundColor = [colors opaqueColorForKey:@"ConsoleBackground" fromDictionary:theme isWindowDark:dark];
    self.themeTextColor = [colors opaqueColorForKey:@"ConsoleText" fromDictionary:theme isWindowDark:dark];
    self.outputText.textColor = self.themeTextColor;
    self.window.alphaValue = TSThemeWindowAlpha(theme, TSThemeConsoleAlphaKey);
}

- (void)loadWindow
{
    TSExperimentConsoleWindow *window = [[TSExperimentConsoleWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 504, 430)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.controller = self;
    window.releasedWhenClosed = NO;
    window.hidesOnDeactivate = YES;
    // The Experiment source and preview panels are utility panels, which float.
    // The console floats with them; otherwise they would always cover it.
    window.floatingPanel = YES;
    window.minSize = NSMakeSize(420, 220);
    TSExperimentConsoleContentView *content = [[TSExperimentConsoleContentView alloc] initWithFrame:window.contentView.bounds];
    window.contentView = content;
    // As in the console of a document: the input field is 5 points above the
    // bottom edge and 5 points below the output, and holds two lines of text.
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 46, 504, 352)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    // Routes the find menu to the Advanced Find panel and draws its highlights; it is read-only, so nothing is replaced.
    TSAdvancedFindTextView *text = [[TSAdvancedFindTextView alloc] initWithFrame:scroll.contentView.bounds];
    text.editable = NO;
    text.richText = NO;
    text.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    text.textColor = NSColor.textColor;
    text.backgroundColor = NSColor.textBackgroundColor;
    text.verticallyResizable = YES;
    text.autoresizingMask = NSViewWidthSizable;
    text.textContainer.widthTracksTextView = YES;
    text.textContainer.containerSize = NSMakeSize(scroll.contentSize.width, CGFLOAT_MAX);
    scroll.documentView = text;
    [content addSubview:scroll];
    self.outputText = text;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 5, 464, 36)];
    field.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.controlSize = NSControlSizeSmall;
    field.font = [NSFont systemFontOfSize:11];
    field.cell.wraps = YES;
    field.cell.scrollable = NO;
    field.lineBreakMode = NSLineBreakByWordWrapping;
    field.target = self;
    field.action = @selector(sendCommand:);
    field.placeholderString = NSLocalizedString(@"Experiment input", @"Experiment console input placeholder");
    field.accessibilityLabel = field.placeholderString;
    [content addSubview:field];
    TSConfigureConsoleInput(field);
    self.commandField = field;
    field.enabled = NO;
    __weak TSExperimentConsoleController *weakSelf = self;
    self.outputReturn = [[TSConsoleOutputReturn alloc] initWithInputField:field
        canSend:^BOOL{ return weakSelf.job.active; }
        sendEmptyLine:^BOOL{ return [weakSelf sendLine:@""]; }];
    text.delegate = self.outputReturn;
    NSButton *stop = [NSButton buttonWithTitle:NSLocalizedString(@"Stop Experiment", @"Stop Experiment job")
                                      target:self action:@selector(abort:)];
    stop.bezelStyle = NSBezelStyleShadowlessSquare;
    [stop sizeToFit];
    CGFloat width = MAX(100, stop.frame.size.width);
    stop.frame = NSMakeRect(504 - width, 398, width, 33);
    stop.autoresizingMask = NSViewMinXMargin | NSViewMinYMargin;
    [content addSubview:stop];
    self.stopButton = stop;
    stop.enabled = NO;
    self.window = window;
    content.controller = self;
    [window center];
    [window setFrameAutosaveName:@"ExperimentConsole"];
    [self updateConsoleFont:nil];
    [self updateConsoleColors:nil];
}

- (void)appendText:(NSString *)text
{
    if (!text.length) return;
    NSColor *color = self.redOutput ? NSColor.redColor : (self.themeTextColor ?: NSColor.textColor);
    NSAttributedString *addition = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName:self.outputText.font, NSForegroundColorAttributeName:color}];
    // Appending keeps any selection; follow the output only when nothing is selected.
    BOOL selecting = TSConsoleHasSelection(self.outputText);
    [self.outputText.textStorage appendAttributedString:addition];
    if (!selecting)
        [self.outputText scrollRangeToVisible:NSMakeRange(self.outputText.string.length, 0)];
}

- (void)showForError
{
    if (self.window.isKeyWindow) return;
    NSWindow *origin = NSApp.keyWindow;
    if (origin && origin != self.window) self.returnWindow = origin;
    [self.window makeKeyAndOrderFront:nil];
}

// Output of the running job. When the console is shown only for errors, an error line
// or a prompt at which TeX stops brings it to the front. Only the engine's output is read:
// engineLine is the line TeX is still writing, without the lines typed in the console.
- (void)appendOutput:(NSString *)text
{
    [self appendText:text];
    self.outputCount++;
    NSString *output = [(self.engineLine ?: @"") stringByAppendingString:text];
    BOOL error = NO;
    NSRange lastBreak = [output rangeOfString:@"\n" options:NSBackwardsSearch];
    if (lastBreak.location != NSNotFound) {
        error = [TSExperimentFileLineError() firstMatchInString:output options:0 range:NSMakeRange(0, NSMaxRange(lastBreak))] != nil;
        output = [output substringFromIndex:NSMaxRange(lastBreak)];
    }
    self.engineLine = output;
    if (!self.job || ![SUD boolForKey:ConsoleBehaviorKey]) return;
    if (error) {
        [self showForError];
        return;
    }
    if (!TSExperimentIsPrompt([output stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])) return;
    // Output arrives in pieces, so "*" or "?" may begin an ordinary line. Wait to see whether TeX stops.
    NSUInteger count = self.outputCount, generation = self.generation;
    __weak TSExperimentConsoleController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSExperimentConsoleController *controller = weakSelf;
        if (controller && controller.generation == generation && controller.outputCount == count && controller.job.active)
            [controller showForError];
    });
}

- (void)appendData:(NSData *)data atEnd:(BOOL)atEnd
{
    NSMutableData *joined = [NSMutableData dataWithData:self.carry ?: NSData.data];
    if (data) [joined appendData:data];
    NSUInteger incomplete = atEnd ? 0 : [TSEncodingSupport lengthOfIncompleteCharacterAtEndOfData:joined encoding:self.encoding];
    NSUInteger ready = joined.length - incomplete;
    self.carry = incomplete ? [joined subdataWithRange:NSMakeRange(ready, incomplete)] : nil;
    if (ready) [self appendOutput:[TSEncodingSupport displayStringForData:[joined subdataWithRange:NSMakeRange(0, ready)] encoding:self.encoding]];
    // Release complete ambiguous bytes at a paused prompt, but retain partial characters.
    if (incomplete) {
        NSUInteger generation = self.generation;
        NSData *carry = self.carry;
        __weak TSExperimentConsoleController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            TSExperimentConsoleController *controller = weakSelf;
            if (!controller || controller.generation != generation || controller.carry != carry) return;
            NSUInteger unfinished = [TSEncodingSupport lengthOfUnfinishedCharacterAtEndOfData:carry encoding:controller.encoding];
            if (carry.length > unfinished) {
                [controller appendOutput:[TSEncodingSupport displayStringForData:[carry subdataWithRange:NSMakeRange(0, carry.length - unfinished)] encoding:controller.encoding]];
                controller.carry = unfinished ? [carry subdataWithRange:NSMakeRange(carry.length - unfinished, unfinished)] : nil;
            }
        });
    }
}

- (void)removeDirectory
{
    if (self.directory) [[NSFileManager defaultManager] removeItemAtURL:self.directory error:NULL];
    self.directory = nil;
}

- (void)renameForSourceTitle:(NSString *)title
{
    if (self.sourceTitle == nil || !self.isWindowLoaded || title == nil)
        return;
    self.sourceTitle = title;
    self.window.title = [NSString stringWithFormat:NSLocalizedString(@"%@ — Experiment Console", @"Experiment console title"), title];
}

- (void)startExecutable:(NSString *)path arguments:(NSArray<NSString *> *)arguments
           environment:(NSDictionary<NSString *,NSString *> *)environment
             directory:(NSURL *)directory encoding:(NSStringEncoding)encoding title:(NSString *)title
            completion:(void (^)(NSURL *))completion
{
    [self abort:nil];
    self.directory = directory;
    self.encoding = encoding;
    self.carry = nil;
    self.redOutput = NO;
    self.sourceTitle = title;
    self.window.title = [NSString stringWithFormat:NSLocalizedString(@"%@ — Experiment Console", @"Experiment console title"), title];
    self.outputText.string = @"";
    self.engineLine = @"";
    self.commandField.stringValue = @"";
    self.commandField.enabled = YES;
    self.stopButton.enabled = YES;
    [self.window makeFirstResponder:self.commandField];
    // When the console is shown only for errors, it stays as it is until an error.
    // Ordering it back would still put it above the document's windows.
    if (![SUD boolForKey:ConsoleBehaviorKey]) {
        if ([SUD boolForKey:BringPdfFrontOnTypesetKey]) [self.window makeKeyAndOrderFront:nil];
        else [self.window orderFront:nil];
    }
    NSUInteger generation = self.generation;
    TSExperimentJob *job = [[TSExperimentJob alloc] init];
    self.job = job;
    __weak TSExperimentConsoleController *weakSelf = self;
    job.outputHandler = ^(NSData *data) {
        TSExperimentConsoleController *controller = weakSelf;
        if (controller.generation == generation) [controller appendData:data atEnd:NO];
    };
    job.completionHandler = ^(int status) {
        TSExperimentConsoleController *controller = weakSelf;
        if (!controller || controller.generation != generation) return;
        [controller appendData:nil atEnd:YES];
        controller.commandField.enabled = NO;
        controller.stopButton.enabled = NO;
        if ((status == 0 || status == 1) && completion)
            completion([directory URLByAppendingPathComponent:@"file.pdf"]);
        [controller removeDirectory];
    };
    NSError *error = nil;
    if (![job startExecutable:path arguments:arguments environment:environment directory:directory error:&error]) {
        [self appendText:[NSString stringWithFormat:@"%@\n", error.localizedDescription ?: NSLocalizedString(@"Typesetting engine cannot be found.", nil)]];
        self.commandField.enabled = NO;
        self.stopButton.enabled = NO;
        [self removeDirectory];
        [self.window makeKeyAndOrderFront:nil];
    }
}

- (void)sendCommand:(id)sender
{
    if ([self sendLine:self.commandField.stringValue])
        self.commandField.stringValue = @"";
}

// Sends a line to the running job and shows it in the output.
- (BOOL)sendLine:(NSString *)line
{
    NSString *command = [line stringByAppendingString:@"\n"];
    NSString *displayCommand = g_shouldFilter == kMacJapaneseFilterMode ? filterBackslashToYen(command) : command;
    if (g_shouldFilter == kMacJapaneseFilterMode) command = filterYenToBackslash(command);
    NSData *data = [[TSEncodingSupport sharedInstance] dataForText:command encoding:self.encoding byteOrderMark:TSNoByteOrderMark];
    NSError *error = nil;
    if ([self.job sendData:data error:&error]) {
        if ([SUD boolForKey:RedConsoleAfterErrorKey])
            self.redOutput = YES;
        [self appendText:displayCommand];
        // TeX continues at the start of a line, and is no longer waiting.
        self.engineLine = @"";
        self.outputCount++;
        return YES;
    }
    NSBeep();
    if (error) [self appendText:[error.localizedDescription stringByAppendingString:@"\n"]];
    return NO;
}

- (void)toggleFromWindow:(NSWindow *)origin
{
    if (self.window.isKeyWindow) {
        NSWindow *target = self.returnWindow;
        self.returnWindow = nil;
        if (target != self.window && (target.isVisible || target.isMiniaturized)) [target makeKeyAndOrderFront:nil];
        else if (self.returnHandler) self.returnHandler();
    } else {
        self.returnWindow = origin;
        [self.window makeKeyAndOrderFront:nil];
    }
}

- (void)abort:(id)sender
{
    self.generation++;
    BOOL active = self.job.active;
    [self.job cancel];
    self.job = nil;
    if (self.isWindowLoaded) {
        [self appendData:nil atEnd:YES];
        if (active && sender) {
            // As in the console of a document, the message is not TeX's output and keeps the text color.
            self.redOutput = NO;
            [self appendText:NSLocalizedString(@"Experiment stopped.\n", @"Experiment stopped message")];
        }
        self.commandField.enabled = NO;
        self.stopButton.enabled = NO;
    }
    [self removeDirectory];
}

- (void)invalidate
{
    [self abort:nil];
    self.typesetHandler = nil;
    self.returnHandler = nil;
    self.returnWindow = nil;
    [self close];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_job cancel];
    if (_directory) [[NSFileManager defaultManager] removeItemAtURL:_directory error:NULL];
}
@end
