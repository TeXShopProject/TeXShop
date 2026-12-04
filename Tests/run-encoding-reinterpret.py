#!/usr/bin/env python3
"""Choosing an encoding in the status bar (Issue #90), through production TSDocument methods on a real NSDocument.

Converting and reinterpreting, their sheets and alerts (CotEditor's wording), Undo of a conversion, the encoding a
reinterpreted document keeps when it is read again, the encoding magic comment rules A-E, and the bytes a save
writes afterwards. Read, revert and save come from TSDocument; the encoding table, names and the text written for
saving come from TSEncodingSupport. Alerts are recorded and answered by the test; no window is ordered.
Use --mutation to check that the test notices a broken rule.
"""
import argparse, re, subprocess, sys, tempfile
from pathlib import Path

MUTATIONS = {
    # Reinterpreting reads the file in the encoding chosen.
    'forced-read': ('_forcedReadEncoding = encoding;\n\t@try {', '@try {'),
    # Reading a reinterpreted document again keeps its encoding while the file allows it.
    'keep-reinterpreted': ('return TSEncodingChoiceAllowsReading(choice, _reinterpretedEncoding, NO) &&', 'return NO &&'),
    # Any other encoding ends a reinterpretation.
    'setter-clear': ('if (encoding != _reinterpretedEncoding)\n\t\t_reinterpretedEncoding = 0;\n', ''),
    # A magic comment in the file that decides another encoding stops a reinterpretation.
    'header-check': ('if (! TSEncodingChoiceAllowsReading(choice, encoding, YES)) {', 'if (NO) {'),
    # Unsaved changes are not discarded without asking.
    'unsaved-sheet': ('if (! ([self isDocumentEdited] || [self hasUnautosavedChanges])) {', 'if (YES) {'),
    # Return does not discard the changes.
    'discard-return': ('discard.keyEquivalent = @"";\n', ''),
    # The changes are lost: the sheet has the warning icon.
    'unsaved-style': ('alert.alertStyle = NSAlertStyleCritical;\n\t[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {\n\t\tif (response == NSAlertFirstButtonReturn)\n\t\t\t[self readFileInEncoding:', '[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {\n\t\tif (response == NSAlertFirstButtonReturn)\n\t\t\t[self readFileInEncoding:'),
    # A file read in a chosen encoding keeps the record of the encoding its comment could not read it in.
    'unreadable-keep': ('if (forcedEncoding == 0)\n\t\t\t_unreadableEncoding = 0;', '_unreadableEncoding = 0;'),
    # Undo of a conversion brings back the reinterpreted encoding.
    'undo-pair': ('setEncodingUndoably: _encoding reinterpreted: _reinterpretedEncoding];', 'setEncodingUndoably: _encoding reinterpreted: 0];'),
    # Characters the new encoding cannot hold are announced.
    'lossy': ('return [[[TSEncodingSupport sharedInstance] textForSaving: text encoding: encoding] canBeConvertedToEncoding: encoding];', 'return YES;'),
    # A document never saved is converted without the sheet.
    'untitled-sheet': ('if ([self fileURL] == nil || ! window) {', 'if (! window) {'),
    # The status bar follows the encoding.
    'bar-update': ('[bar setEncoding: choice.encoding', 'if (0) [bar setEncoding: choice.encoding'),
}
parser = argparse.ArgumentParser()
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
parser.add_argument('--all-mutations', action='store_true', help='check that every mutation fails')
args = parser.parse_args()
REPO = Path(__file__).resolve().parents[1]

def source(path):
    return (REPO / path).read_text(encoding='latin1')

def cut(s, start, end):
    a = s.index(start)
    return s[a:s.index(end, a)]

def document_methods(mutation):
    s = source('Sources/Document/TSDocument.m')
    if mutation:
        old, new = MUTATIONS[mutation]
        if s.count(old) != 1:
            raise SystemExit(f'{mutation}: replacement count {s.count(old)}')
        s = s.replace(old, new)
    read = cut(s, '- (BOOL)readFromURL: (NSURL *)absoluteURL', '- (BOOL)writeToURL:')
    revert = cut(s, '- (BOOL)revertToContentsOfURL:', '//ULRICH BAUER PATCH\n- (void)revertDocumentToSaved:')
    section = cut(s, '#pragma mark Encoding in the status bar (Issue #90)', '\n- (NSStringEncoding) encoding\n')
    saving = cut(s, '- (NSString *)encodingNameInMagicComment', '// the next routine looks at a line of text after tabRange')
    # The end of dataEncoding:, which reads the encoding magic comment; the rest reads other magic comments.
    tail = cut(s, '\t// FIXME: Unify this with the code in dataRepresentationOfType:\n\t// A file read', '//ULRICH BAUER PATCH')
    data_encoding = ('- (NSStringEncoding)dataEncoding:(NSData *)theData {\n'
                     ' NSString *firstBytes = [TSSourceMagicComments headerTextOfData: theData], *encodingString;\n'
                     ' NSStringEncoding theEncoding = _encoding;\n _encodingFromMagicComment = NO;\n' + tail)
    return '\n'.join([read, revert, section, saving, data_encoding])

def encoding_support():
    s = source('Sources/App/TSEncodingSupport.m')
    def method(signature):
        a = s.index(signature)
        return s[a:s.index('\n}', a) + 2]
    table = cut(s, 'typedef struct {', '+ (void)initialize')
    names = re.search(r'myArray = (\[NSMutableArray arrayWithObjects:.*?\]);', s, re.S)[1]
    texworks = re.search(r'texWorksArray = (\[NSMutableArray arrayWithObjects:.*?\]);', s, re.S)[1]
    methods = [method(m) for m in ('- (NSStringEncoding)stringEncodingForKey:', '- (NSStringEncoding)encodingForKey:',
                                    '- (BOOL)listsEncoding:', '- (NSString *)menuNameForStringEncoding:',
                                    '- (NSString *)keyForStringEncoding:', '- (NSString *)localizedNameForKey:',
                                    '- (NSString *)localizedNameForStringEncoding:', '+ (TSByteOrderMark)byteOrderMarkOfData:',
                                    '- (BOOL)ptexUtfOutputCheck:')]
    saving = cut(s, 'static BOOL TSReadsBackslashAsYen', '- (BOOL)ptexUtfOutputCheck:')
    return table + '''
@implementation TSEncodingSupport
+ (instancetype)sharedInstance {
 static TSEncodingSupport *shared;
 if (!shared) {
  shared = [self new];
  for (NSInteger i = 0; i < ARRAYSIZE(_availableEncodings); ++i)
   _availableEncodings[i].nsEnc = CFStringConvertEncodingToNSStringEncoding(_availableEncodings[i].cfEnc);
  for (NSInteger i = 0; i < ARRAYSIZE(_availableTexworksEncodings); ++i)
   _availableTexworksEncodings[i].nsEnc = CFStringConvertEncodingToNSStringEncoding(_availableTexworksEncodings[i].cfEnc);
  shared.availableEncodingsNames = ''' + names + ''';
  shared.availableTexworksEncodingNames = ''' + texworks + ''';
  for (NSInteger i = 0; i < ARRAYSIZE(_availableEncodings); ++i)
   if (_availableEncodings[i].cfEnc == kCFStringEncodingUTF8) shared.defaultEncodingNumber = i;
 }
 return shared;
}
- (NSStringEncoding)defaultEncoding { return NSUTF8StringEncoding; }
// The \\UTF output has its own test (run-ptex-utf-output.py); it is off here.
- (NSString *)ptexUtfOutputText:(NSTextView *)view { return view.string; }
''' + '\n'.join(methods) + '\n' + saving + '\n@end\n'

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import <sys/stat.h>
#import "TestAppKitIsolation.h"
#import "TSSourceMagicComments.h"
#import "TSFileChangeMonitor.h"
#define ARRAYSIZE(x) ((NSInteger)(sizeof(x) / sizeof(x[0])))
#define GetCurrentKeyModifiers() 0
#define optionKey 0x0800
NSStringEncoding NSISOLatin9StringEncoding;
enum { kNoFilterMode = 0, kMacJapaneseFilterMode = 1 };
static int g_shouldFilter = kNoFilterMode;
BOOL g_canRegisterCommandCompletion = YES;
static NSString *UseOldHeadingCommandsKey = @"UseOldHeadingCommands", *ConvertLFKey = @"ConvertLF",
 *AutomaticUTF8MACtoUTF8ConversionKey = @"AutomaticUTF8MACtoUTF8Conversion", *ptexUtfOutputEnabledKey = @"ptexUtfOutputEnabled";
static NSMutableDictionary *gPreferences;
@interface Preferences : NSObject
- (BOOL)boolForKey:(NSString *)key;
@end
@implementation Preferences
- (BOOL)boolForKey:(NSString *)key { return [gPreferences[key] boolValue]; }
@end
#define SUD ([Preferences new])
static int gFailures = 0, gChecks = 0;
static void Check(BOOL ok, NSString *what) {
 gChecks++;
 if (!ok) { gFailures++; fprintf(stderr, "FAIL: %s\n", what.UTF8String); }
}
// The alert of an unknown name is recorded, not shown.
static NSMutableArray *gPanels;
#define NSRunAlertPanel(title, message, ...) [gPanels addObject: message]

// Alerts are recorded and answered with the index of a button, in order.
static NSMutableArray *gAlerts, *gAnswers;
@interface TSFakeAlert : NSObject
@property (copy) NSString *messageText, *informativeText, *helpAnchor;
@property NSAlertStyle alertStyle;
@property (strong) NSImage *icon;
@property BOOL showsHelp, sheet;
@property (strong) NSMutableArray<NSButton *> *buttons;
+ (instancetype)alertWithError:(NSError *)error;
- (NSButton *)addButtonWithTitle:(NSString *)title;
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))handler;
- (NSModalResponse)runModal;
@end
@implementation TSFakeAlert
- (instancetype)init { if ((self = [super init])) { _buttons = [NSMutableArray array]; _alertStyle = NSAlertStyleWarning; } return self; }
+ (instancetype)alertWithError:(NSError *)error {
 TSFakeAlert *alert = [self new];
 alert.messageText = error.localizedDescription;
 [alert addButtonWithTitle:@"OK"];
 return alert;
}
// As NSAlert does: Return for the first button, Escape for one called Cancel.
- (NSButton *)addButtonWithTitle:(NSString *)title {
 NSButton *button = [NSButton buttonWithTitle:title target:nil action:nil];
 button.keyEquivalent = _buttons.count == 0 ? @"\r" : ([title isEqualToString:@"Cancel"] ? @"\e" : @"");
 [_buttons addObject:button];
 return button;
}
- (NSModalResponse)answer {
 [gAlerts addObject:self];
 NSInteger index = self.buttons.count - 1;
 if (gAnswers.count) { index = [gAnswers[0] integerValue]; [gAnswers removeObjectAtIndex:0]; }
 else Check(NO, [NSString stringWithFormat:@"unexpected alert: %@", self.messageText]);
 return NSAlertFirstButtonReturn + index;
}
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))handler {
 self.sheet = (window != nil);
 dispatch_async(dispatch_get_main_queue(), ^{ handler([self answer]); });
}
- (NSModalResponse)runModal { return [self answer]; }
@end
#define NSAlert TSFakeAlert

@interface TSSourceStatusBar : NSView
@property NSStringEncoding shownEncoding;
@property (copy) NSString *shownTitle;
@property BOOL shownListed, shownEnabled;
@property NSInteger updates;
- (void)setEncoding:(NSStringEncoding)encoding title:(NSString *)title listed:(BOOL)listed enabled:(BOOL)enabled;
@end
@implementation TSSourceStatusBar
- (void)setEncoding:(NSStringEncoding)encoding title:(NSString *)title listed:(BOOL)listed enabled:(BOOL)enabled {
 _shownEncoding = encoding; _shownTitle = title; _shownListed = listed; _shownEnabled = enabled; _updates++;
}
@end

typedef NS_ENUM(NSInteger, TSByteOrderMark) { TSNoByteOrderMark = 0, TSUTF8ByteOrderMark, TSUTF16BigEndianByteOrderMark, TSUTF16LittleEndianByteOrderMark };
@interface TSEncodingSupport : NSObject
@property (strong) NSArray *availableEncodingsNames, *availableTexworksEncodingNames;
@property NSInteger defaultEncodingNumber;
+ (instancetype)sharedInstance;
+ (TSByteOrderMark)byteOrderMarkOfData:(NSData *)data;
- (NSStringEncoding)defaultEncoding;
- (NSStringEncoding)stringEncodingForKey:(NSString *)key;
- (NSStringEncoding)encodingForKey:(NSString *)key known:(BOOL *)known;
- (BOOL)listsEncoding:(NSStringEncoding)encoding;
- (NSString *)menuNameForStringEncoding:(NSStringEncoding)encoding;
- (NSString *)keyForStringEncoding:(NSStringEncoding)encoding;
- (NSString *)localizedNameForKey:(NSString *)key;
- (NSString *)localizedNameForStringEncoding:(NSStringEncoding)encoding;
- (NSString *)textForEditing:(NSString *)text encoding:(NSStringEncoding)encoding;
- (NSString *)textForSaving:(NSString *)text encoding:(NSStringEncoding)encoding;
- (NSData *)dataForText:(NSString *)text encoding:(NSStringEncoding)encoding byteOrderMark:(TSByteOrderMark)mark;
- (BOOL)ptexUtfOutputCheck:(NSString *)text withEncoding:(NSStringEncoding)encoding;
- (NSString *)ptexUtfOutputText:(NSTextView *)view;
@end
ENCODING_SUPPORT

// These sources have no \UTF commands, and line endings are not converted.
@interface NSString (TSProbe)
- (NSString *)stringByDecodingUTFCommandsForReading;
- (NSString *)normalizedStringWithModifiedNFC;
@end
@implementation NSString (TSProbe)
- (NSString *)stringByDecodingUTFCommandsForReading { return self; }
- (NSString *)normalizedStringWithModifiedNFC { return self; }
@end
enum { OgreLfNewlineCharacter = 0 };
@interface OGRegularExpression : NSObject
+ (NSString *)replaceNewlineCharactersInString:(NSString *)s withCharacter:(int)c;
@end
@implementation OGRegularExpression
+ (NSString *)replaceNewlineCharactersInString:(NSString *)s withCharacter:(int)c { return s; }
@end
// No encoding is chosen in an Open dialog here.
@interface TSDocumentController : NSDocumentController
- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url;
@end
@implementation TSDocumentController
@end
@implementation NSDocumentController (TSProbeEncoding)
- (BOOL)takeEncoding:(NSStringEncoding *)encoding chosenForURL:(NSURL *)url { return NO; }
@end
// TeXShop's own text files have their own test (run-texshop-own-files.py); only their rule is used here.
typedef NS_ENUM(NSInteger, TSOwnTextFileKind) { TSOwnTextFileNone = 0, TSOwnTextFileSpellingRules, TSOwnTextFileCommandCompletion };
static TSOwnTextFileKind TSOwnTextFileForURL(NSURL *url) { return TSOwnTextFileNone; }
static TSOwnTextFileKind TSRecordedOwnTextFileKind(NSURL *url) { return TSOwnTextFileNone; }
static NSStringEncoding gUnmarked;

@interface TSDocument : NSDocument {
@public
 NSData *sourceAcceptedFingerprint, *sourceReloadData, *sourceReloadFingerprint;
 NSUInteger sourceIOGeneration;
 BOOL sourceExternalWriteFinished;
 NSTextView *textView, *textView1, *textView2;
 NSTextStorage *_textStorage;
 NSStringEncoding _encoding, _tempencoding, _badEncoding, _unreadableEncoding, _reinterpretedEncoding, _forcedReadEncoding,
  _sourceMarkEncoding, _savingOwnTextEncoding;
 BOOL _readsWithoutEncodingName;
 NSUInteger _encodingHeaderEnd;
 BOOL showBadEncodingDialog, isLoading, firstTime, _encodingFromMagicComment, _hasReadSource, useFullSplitWindow;
 NSInteger _ownTextFile, _savingOwnTextFile, _sourceByteOrderMark, _lineEndingNotice;
 NSWindow *textWindow, *fullSplitWindow;
}
@property (strong) TSSourceStatusBar *sourceStatusBar;
@end
@implementation TSDocument
+ (BOOL)autosavesInPlace { return NO; }
+ (NSArray *)readableTypes { return @[@"public.plain-text"]; }
+ (NSArray *)writableTypes { return @[@"public.plain-text"]; }
+ (BOOL)isNativeType:(NSString *)type { return YES; }
- (instancetype)init {
 if ((self = [super init])) {
  _textStorage = [NSTextStorage new];
  _encoding = _tempencoding = NSUTF8StringEncoding;
  textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 100)];
  [textView.layoutManager replaceTextStorage:_textStorage];
 }
 return self;
}
- (BOOL)doNotReadSource { return NO; }
- (void)watchFile:(NSString *)path {}
- (void)readPreviewArrangementFromData:(NSData *)data {}
- (NSInteger)lineEndingNoticeForText:(NSString *)text URL:(NSURL *)url { return 0; }
- (NSStringEncoding)encodingForUnmarkedData:(NSData *)data URL:(NSURL *)url { return gUnmarked; }
- (NSStringEncoding)ownTextEncodingForKind:(NSInteger)kind { return NSUTF8StringEncoding; }
- (void)setupTags {}
- (void)colorizeAll {}
METHODS
@end

static NSMutableArray *gKeep;
static NSStringEncoding U8 = NSUTF8StringEncoding, L1 = NSISOLatin1StringEncoding, MR = NSMacOSRomanStringEncoding;
static NSString *gFolder;
static void Pump(double seconds) {
 NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
 while (until.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
}
static void Attach(TSDocument *d) {
 NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 30)];
 d.sourceStatusBar = [[TSSourceStatusBar alloc] initWithFrame:NSMakeRect(0, 0, 400, 22)];
 [container addSubview:d.sourceStatusBar];
 d->textWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled
                                             backing:NSBackingStoreBuffered defer:YES];
 d->textWindow.releasedWhenClosed = NO;
 [gKeep addObject:container];
}
static NSString *PathFor(NSString *name) { return [gFolder stringByAppendingPathComponent:name]; }
static NSData *Latin1(const char *bytes) { return [NSData dataWithBytes:bytes length:strlen(bytes)]; }
static TSDocument *Open(NSString *name, NSData *data, NSStringEncoding unmarked) {
 [data writeToFile:PathFor(name) atomically:NO];
 gUnmarked = unmarked;
 NSError *error = nil;
 TSDocument *d = [[TSDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:PathFor(name)] ofType:@"public.plain-text" error:&error];
 if (!d) { fprintf(stderr, "cannot open %s: %s\n", name.UTF8String, error.description.UTF8String); exit(2); }
 Attach(d);
 [gKeep addObject:d];
 return d;
}
static TSDocument *Untitled(NSString *text, NSStringEncoding encoding) {
 TSDocument *d = [TSDocument new];
 [[d->_textStorage mutableString] setString:text];
 d->_encoding = d->_tempencoding = encoding;
 Attach(d);
 [gKeep addObject:d];
 return d;
}
// The chosen encoding, with the alerts answered in order; waits until the choice has ended.
static void Choose(TSDocument *d, NSStringEncoding encoding, NSArray *answers) {
 gAnswers = [answers mutableCopy];
 [gAlerts removeAllObjects];
 [d statusBarChoseEncoding:encoding];
 __block BOOL ended = NO;
 [d performActivityWithSynchronousWaiting:NO usingBlock:^(void (^done)(void)) { ended = YES; done(); }];
 for (int i = 0; i < 500 && !ended; i++) Pump(.01);
 Pump(.05);
 Check(ended, @"the choice ends its activity");
 Check(gAnswers.count == 0, [NSString stringWithFormat:@"every expected alert came (%lu left)", (unsigned long)gAnswers.count]);
}
static TSFakeAlert *AlertAt(NSUInteger i) { return i < gAlerts.count ? gAlerts[i] : nil; }
static NSArray *Titles(TSFakeAlert *a) { return [a.buttons valueForKey:@"title"]; }
static NSData *Saved(TSDocument *d) { return [d serializedSourceOfType:@"public.plain-text" error:NULL]; }
static NSString *Text(TSDocument *d) { return d->_textStorage.string; }

int main(int argc, char **argv) { @autoreleasepool {
 TSInstallAppKitIsolation();
 [NSApplication sharedApplication];
 NSISOLatin9StringEncoding = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISOLatin9);
 gPreferences = [NSMutableDictionary dictionary];
 gKeep = [NSMutableArray array]; gAlerts = [NSMutableArray array]; gPanels = [NSMutableArray array];
 gFolder = @(argv[1]);
 NSStringEncoding L9 = NSISOLatin9StringEncoding;

 // Rules A-E and the status bar.
 {
  TSDocument *a = Untitled(@"abc\n", L1); a->_ownTextFile = TSOwnTextFileSpellingRules;
  TSEncodingChoice c = [a encodingChoice];
  Check(c.rule == TSEncodingRuleOwnTextFile && c.encoding == U8 && c.fixed, @"A: TeXShop's own file is UTF-8 and fixed");
  TSDocument *b = Untitled(@"abc\n", L1);
  c = [b encodingChoice];
  Check(c.rule == TSEncodingRuleNoComment && c.encoding == L1 && !c.fixed, @"B: no comment, the document's encoding, can be chosen");
  TSDocument *k = Untitled(@"% !TEX encoding = IsoLatin\nabc\n", U8);
  c = [k encodingChoice];
  Check(c.rule == TSEncodingRuleComment && c.encoding == L1 && c.fixed, @"C: the comment decides and is fixed");
  TSDocument *dd = Untitled(@"% !TEX encoding = IsoLatin\nabc\n", L9); dd->_unreadableEncoding = L1;
  c = [dd encodingChoice];
  Check(c.rule == TSEncodingRuleUnreadableComment && c.encoding == L9 && !c.fixed, @"D: the comment that could not read the file leaves the encoding read in");
  TSDocument *e = Untitled(@"%!TEX encoding = Nonsense\nabc\n", L1);
  c = [e encodingChoice];
  Check(c.rule == TSEncodingRuleUnknownComment && c.encoding == U8 && c.fixed, @"E: an unknown name is UTF-8 and fixed");
  Check(gPanels.count == 0, @"finding the rule shows no alert for an unknown name");
  [k updateEncodingInStatusBar];
  Check(k.sourceStatusBar.shownEncoding == L1 && [k.sourceStatusBar.shownTitle isEqual:@"IsoLatin"] && k.sourceStatusBar.shownListed &&
        !k.sourceStatusBar.shownEnabled, @"the bar shows the comment's encoding, disabled");
  [b updateEncodingInStatusBar];
  Check(b.sourceStatusBar.shownEncoding == L1 && b.sourceStatusBar.shownEnabled, @"the bar of rule B can be chosen");
  [dd updateEncodingInStatusBar];
  Check(dd.sourceStatusBar.shownEncoding == L9 && dd.sourceStatusBar.shownEnabled, @"the bar of rule D can be chosen");
  // Rule C: choosing does nothing but show the encoding again.
  NSInteger before = k.sourceStatusBar.updates;
  Choose(k, MR, @[]);
  Check(gAlerts.count == 0 && k->_encoding == U8 && k.sourceStatusBar.updates > before, @"a fixed encoding is not changed");
  // The same encoding: nothing.
  Choose(b, L1, @[]);
  Check(gAlerts.count == 0 && !b.isDocumentEdited, @"choosing the shown encoding does nothing");
  // A hidden bar is not updated.
  [b.sourceStatusBar removeFromSuperview];
  before = b.sourceStatusBar.updates;
  [b updateEncodingInStatusBar];
  Check(b.sourceStatusBar.updates == before, @"a hidden bar is left alone");
  // Typing a magic comment in the first lines updates the bar a moment later.
  TSDocument *t = Untitled(@"abc\n", U8);
  [t updateEncodingInStatusBar];
  [[NSNotificationCenter defaultCenter] addObserver:t selector:@selector(sourceTextDidProcessEditingForEncoding:)
                                               name:NSTextStorageDidProcessEditingNotification object:t->_textStorage];
  [t->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"% !TEX encoding = IsoLatin\n"];
  Pump(.5);
  Check(t.sourceStatusBar.shownEncoding == L1 && !t.sourceStatusBar.shownEnabled, @"typing a magic comment updates the bar");
  [[NSNotificationCenter defaultCenter] removeObserver:t];
 }

 // Converting a document never saved: no sheet, Undo and Redo.
 {
  TSDocument *d = Untitled(@"abc\n", U8);
  Choose(d, L1, @[]);
  Check(gAlerts.count == 0, @"untitled: no sheet");
  Check(d->_encoding == L1 && d->_tempencoding == L1, @"untitled: converted");
  Check(d.isDocumentEdited, @"untitled: a conversion is an edit");
  Check([d.undoManager.undoActionName isEqual:@"Undo: Change Encoding"], [NSString stringWithFormat:@"undo name %@", d.undoManager.undoActionName]);
  Check(d.sourceStatusBar.shownEncoding == L1, @"untitled: the bar follows");
  [d.undoManager undo]; Pump(.05);
  Check(d->_encoding == U8 && !d.isDocumentEdited && d.sourceStatusBar.shownEncoding == U8, @"untitled: Undo brings back UTF-8");
  [d.undoManager redo]; Pump(.05);
  Check(d->_encoding == L1 && d.isDocumentEdited, @"untitled: Redo converts again");
  Check([Text(d) isEqual:@"abc\n"], @"untitled: the text is unchanged");
 }

 // Converting to an encoding that cannot hold every character.
 {
  TSDocument *d = Untitled(@"\u3042\n", U8);
  Choose(d, L1, @[@1]);
  TSFakeAlert *a = AlertAt(0);
  Check(gAlerts.count == 1 && [a.messageText isEqual:@"The document contains characters incompatible with \u201CIsoLatin\u201D."] &&
        [a.informativeText isEqual:@"Incompatible characters are substituted or deleted when saving."] &&
        [Titles(a) isEqual:(@[@"Lossy Encoding: Change Encoding", @"Cancel"])] && [a.buttons[1].keyEquivalent isEqual:@"\e"],
        @"lossy: the alert");
  Check(d->_encoding == U8 && !d.isDocumentEdited, @"lossy: Cancel keeps the encoding");
  Choose(d, L1, @[@0]);
  Check(d->_encoding == L1 && d.isDocumentEdited, @"lossy: Change Encoding converts");
  // A backslash is written as 0x5C in Mac Japanese: no alert.
  TSDocument *j = Untitled(@"\\section{a}\n", U8);
  Choose(j, CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingMacJapanese), @[]);
  Check(gAlerts.count == 0, @"backslashes can be saved in Mac Japanese");
 }

 // The sheet of a saved document; Convert.
 {
  NSData *bytes = Latin1("abc\n");
  TSDocument *d = Open(@"convert.tex", bytes, U8);
  Choose(d, L1, @[@2]);
  TSFakeAlert *a = AlertAt(0);
  Check(a.sheet && [a.messageText isEqual:@"Change Text Encoding"] &&
        [a.informativeText isEqual:@"Do you want to convert or reinterpret this document using \u201CIsoLatin\u201D?"] &&
        [Titles(a) isEqual:(@[@"Encoding Change: Convert", @"Encoding Change: Reinterpret", @"Cancel"])] &&
        [a.buttons[2].keyEquivalent isEqual:@"\e"] && a.showsHelp && [a.helpAnchor isEqual:@"change_encoding"], @"saved: the sheet");
  Check(d->_encoding == U8 && !d.isDocumentEdited, @"saved: Cancel changes nothing");
  Choose(d, L1, @[@0]);
  Check(gAlerts.count == 1 && d->_encoding == L1 && d.isDocumentEdited, @"saved: Convert converts with no other alert");
  Check([[NSData dataWithContentsOfFile:PathFor(@"convert.tex")] isEqual:bytes], @"saved: Convert does not write the file");
 }

 // Reinterpreting, reading again and converting afterwards.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = Open(@"reinterpret.tex", bytes, L1);
  Check([Text(d) isEqual:@"caf\u00E9\n"] && d->_encoding == L1, @"opened in Latin 1");
  Choose(d, MR, @[@1]);
  NSString *roman = [[NSString alloc] initWithData:bytes encoding:MR];
  Check(gAlerts.count == 1, @"reinterpret: only the sheet");
  Check([Text(d) isEqual:roman] && d->_encoding == MR && d->_reinterpretedEncoding == MR, @"reinterpret: the file is read in Mac Roman");
  Check(!d.isDocumentEdited && d->_forcedReadEncoding == 0, @"reinterpret: no edit, nothing left over");
  Check(d.sourceStatusBar.shownEncoding == MR, @"reinterpret: the bar follows");
  Check([Saved(d) isEqual:bytes], @"reinterpret: saving writes the same bytes");
  // Read again after another program wrote it: Mac Roman is kept while the file has no comment.
  NSData *other = Latin1("na\xEFve\n");
  [other writeToFile:PathFor(@"reinterpret.tex") atomically:NO];
  Check([d revertToContentsOfURL:d.fileURL ofType:d.fileType error:NULL], @"reload");
  Check(d->_encoding == MR && d->_reinterpretedEncoding == MR && [Text(d) isEqual:[[NSString alloc] initWithData:other encoding:MR]],
        @"reload keeps the reinterpreted encoding");
  // Converting ends the reinterpretation; Undo brings it back.
  Choose(d, U8, @[@0]);
  Check(d->_encoding == U8 && d->_reinterpretedEncoding == 0, @"convert after reinterpret");
  [d.undoManager undo]; Pump(.05);
  Check(d->_encoding == MR && d->_reinterpretedEncoding == MR, @"Undo brings back the reinterpreted encoding");
  [d.undoManager redo]; Pump(.05);
  Check(d->_encoding == U8 && d->_reinterpretedEncoding == 0, @"Redo converts again");
  [d.undoManager undo]; Pump(.05);
  // The setter keeps the reinterpreted encoding only while it is the encoding.
  [d takeEncoding:MR];
  Check(d->_reinterpretedEncoding == MR, @"the same encoding keeps the reinterpretation");
  [d takeEncoding:L1];
  Check(d->_reinterpretedEncoding == 0 && d->_encoding == L1, @"another encoding ends the reinterpretation");
  // A comment that decides another encoding ends it when the file is read again.
  TSDocument *e = Open(@"reinterpret2.tex", bytes, L1);
  Choose(e, MR, @[@1]);
  [Latin1("% !TEX encoding = UTF-8\nabc\n") writeToFile:PathFor(@"reinterpret2.tex") atomically:NO];
  [e revertToContentsOfURL:e.fileURL ofType:e.fileType error:NULL];
  Check(e->_encoding == U8 && e->_reinterpretedEncoding == 0, @"a magic comment ends the reinterpretation on reload");
 }

 // Reinterpreting fails when the bytes do not read in the encoding.
 {
  TSDocument *d = Open(@"fail.tex", Latin1("caf\xE9\n"), L1);
  Choose(d, U8, @[@1, @0]);
  TSFakeAlert *a = AlertAt(1);
  Check(gAlerts.count == 2 && a.alertStyle == NSAlertStyleCritical &&
        [a.messageText isEqual:@"The document could not be reinterpreted using text encoding \u201CUTF-8 Unicode\u201D."] &&
        [a.informativeText isEqual:@"The document may have been saved using a different text encoding, or it may not be a text file."] &&
        [Titles(a) isEqual:@[@"OK"]] && a.sheet, @"failure: the alert");
  Check(d->_encoding == L1 && [Text(d) isEqual:@"caf\u00E9\n"] && d->_reinterpretedEncoding == 0, @"failure: nothing changes");
 }

 // A magic comment in the file that names another encoding.
 {
  TSDocument *d = Open(@"header.tex", Latin1("abc\n"), U8);
  [Latin1("% !TEX encoding = UTF-8\nabc\n") writeToFile:PathFor(@"header.tex") atomically:NO];
  Choose(d, L1, @[@1, @0]);
  TSFakeAlert *a = AlertAt(1);
  Check([a.informativeText isEqual:@"The encoding specified by \u201C% !TEX encoding = UTF-8\u201D in the file differs from the selected encoding."],
        [NSString stringWithFormat:@"header: the alert quotes the line (%@)", a.informativeText]);
  Check(a.alertStyle == NSAlertStyleCritical && d->_encoding == U8 && [Text(d) isEqual:@"abc\n"], @"header: nothing changes");
  // The comment that names the chosen encoding itself.
  TSDocument *s = Open(@"same.tex", Latin1("abc\n"), U8);
  [Latin1("% !TEX encoding = IsoLatin\ncaf\xE9\n") writeToFile:PathFor(@"same.tex") atomically:NO];
  Choose(s, L1, @[@1]);
  Check(gAlerts.count == 1 && s->_encoding == L1 && [Text(s) isEqual:@"% !TEX encoding = IsoLatin\ncaf\u00E9\n"], @"same comment: reinterpreted");
  Check([s encodingChoice].rule == TSEncodingRuleComment, @"same comment: the comment decides now");
 }

 // Unsaved changes.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = Open(@"edited.tex", bytes, L1);
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  Choose(d, MR, @[@1, @1]);
  TSFakeAlert *a = AlertAt(1);
  Check(gAlerts.count == 2 && [a.messageText isEqual:@"The document has unsaved changes."] &&
        [a.informativeText isEqual:@"Do you want to discard the changes and reopen the document using \u201CMacOSRoman\u201D?"] &&
        [Titles(a) isEqual:(@[@"Reinterpret: Discard Changes", @"Cancel"])], @"edited: the sheet");
  Check([a.buttons[0].keyEquivalent isEqual:@""] && a.buttons[0].hasDestructiveAction && [a.buttons[1].keyEquivalent isEqual:@"\e"],
        @"edited: Return does not discard; Discard is destructive; Escape cancels");
  Check(a.alertStyle == NSAlertStyleCritical && a.icon == nil && !a.showsHelp, @"edited: the warning icon, no help");
  Check([Text(d) hasPrefix:@"typed "] && d.isDocumentEdited && d->_encoding == L1, @"edited: Cancel keeps the changes");
  Choose(d, MR, @[@1, @0]);
  Check([Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]] && !d.isDocumentEdited && d->_encoding == MR,
        @"edited: Discard Changes reinterprets");
 }

 // Rule D: the comment names the encoding the file could not be read in.
 {
  NSData *bytes = Latin1("% !TEX encoding = UTF-8\ncaf\xE9\n");
  TSDocument *d = Open(@"unreadable.tex", bytes, U8);
  Check(d->_unreadableEncoding == U8 && d->_encoding == NSISOLatin9StringEncoding, @"D: read in Latin 9");
  Choose(d, L1, @[@1]);
  Check(gAlerts.count == 1 && d->_encoding == L1 && d->_reinterpretedEncoding == L1, @"D: reinterpreted in Latin 1");
  Check(d->_unreadableEncoding == U8 && !d->showBadEncodingDialog, @"D: the record of the unreadable encoding stays; no alert later");
  TSEncodingChoice c = [d encodingChoice];
  Check(c.rule == TSEncodingRuleUnreadableComment && c.encoding == L1, @"D: still rule D");
  Check([Saved(d) isEqual:bytes] && d->_encoding == L1, @"D: saved in Latin 1, the same bytes");
  Check(gPanels.count == 0, @"D: no alert for the name");
 }

 // The file is gone.
 {
  TSDocument *d = Open(@"missing.tex", Latin1("abc\n"), U8);
  [[NSFileManager defaultManager] removeItemAtPath:PathFor(@"missing.tex") error:NULL];
  Choose(d, L1, @[@1, @0]);
  Check(gAlerts.count == 2 && [AlertAt(1).messageText isEqual:@"The document doesn\u2019t have a file to reinterpret."], @"missing: the error");
  Check(d->_encoding == U8 && [Text(d) isEqual:@"abc\n"], @"missing: nothing changes");
 }

 printf("%d checks, %d failures\n", gChecks, gFailures);
 return gFailures ? 1 : 0;
}}
'''

def run(mutation):
    with tempfile.TemporaryDirectory(prefix='texshop-encoding-reinterpret-') as td:
        out = Path(td)
        program = PROGRAM.replace('ENCODING_SUPPORT', encoding_support()).replace('METHODS', document_methods(mutation))
        (out / 'test.m').write_text(program, encoding='latin1')
        (out / 'files').mkdir()
        compiled = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-objc-method-access', '-framework', 'Cocoa',
                                   '-I', str(REPO / 'Tests'), '-I', str(REPO / 'Sources/Document'),
                                   str(out / 'test.m'), str(REPO / 'Sources/Document/TSSourceMagicComments.m'),
                                   str(REPO / 'Sources/Document/TSFileChangeMonitor.m'), '-o', str(out / 'test')],
                                  capture_output=True, text=True)
        if compiled.returncode:
            print(compiled.stderr[-6000:])
            raise SystemExit('compile failed')
        result = subprocess.run([str(out / 'test'), str(out / 'files')], capture_output=True, text=True, timeout=120)
        return result

if args.all_mutations:
    survivors = []
    for name in sorted(MUTATIONS):
        r = run(name)
        status = 'caught' if r.returncode else 'SURVIVED'
        print(f'{name}: {status}')
        if not r.returncode:
            survivors.append(name)
    sys.exit(1 if survivors else 0)
r = run(args.mutation)
sys.stdout.write(r.stdout)
sys.stderr.write(r.stderr)
if r.returncode == 0:
    print('PASS: status bar encoding: rules A-E, convert (untitled, lossy, Undo), sheet, reinterpret (clean, failure, '
          'magic comment, unsaved changes, missing file), reload, rule D')
sys.exit(r.returncode)
