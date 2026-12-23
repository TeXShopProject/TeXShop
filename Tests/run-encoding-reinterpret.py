#!/usr/bin/env python3
"""Choosing an encoding in the status bar (Issue #90), through production TSDocument methods on a real NSDocument.

Converting and reinterpreting, their sheets and alerts, Undo of a conversion, the encoding a
reinterpreted document keeps when it is read again, the encoding magic comment rules A-E, and the bytes a save
writes afterwards. Read, revert and save come from TSDocument; the encoding table, names and the text written for
saving come from TSEncodingSupport. Alerts are recorded and answered by the test; no window is ordered.
The reinterpretation is also run against a coordinated writer in another process and an uncoordinated one, with
autosaving in place, and with the counts of activities and file accesses; the Change Encoding menu item and the Save
panel's encoding run through their production methods too. Use --mutation to check that the test notices a broken rule.
"""
import argparse, os, re, subprocess, sys, tempfile
from pathlib import Path

MUTATIONS = {
    # Reinterpreting reads the file in the encoding chosen.
    'forced-read': ('_forcedReadEncoding = encoding;\n\t@try {', '@try {'),
    # Reading a reinterpreted document again keeps its encoding while the file allows it.
    'keep-reinterpreted': ('return TSEncodingChoiceAllowsReading(choice, _reinterpretedEncoding, NO) &&', 'return NO &&'),
    # Any other encoding ends a reinterpretation.
    'setter-clear': ('if (encoding != _reinterpretedEncoding)\n\t\t_reinterpretedEncoding = 0;\n', ''),
    # A magic comment in the file that decides another encoding stops a reinterpretation.
    'header-check': ('if (! TSEncodingChoiceAllowsReading(choice, encoding, YES))\n\t\treturn', 'if (NO)\n\t\treturn'),
    # Unsaved changes are not discarded without asking.
    'unsaved-sheet': ('if (! ([self isDocumentEdited] || [self hasUnautosavedChanges])) {', 'if (YES) {'),
    # Return does not discard the changes.
    'discard-return': ('discard.keyEquivalent = @"";\n', ''),
    # The changes are lost: the sheet has the warning icon.
    'unsaved-style': ('alert.alertStyle = NSAlertStyleCritical;\n\talert.icon = TSCriticalAlertApplicationIcon();\n\t[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {\n\t\tif (response == NSAlertFirstButtonReturn)\n\t\t\t[self readFileInEncoding:', 'alert.icon = TSCriticalAlertApplicationIcon();\n\t[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {\n\t\tif (response == NSAlertFirstButtonReturn)\n\t\t\t[self readFileInEncoding:'),
    # AppKit leaves the application icon out of a critical alert shown as a sheet: both alerts that warn of losing text
    # set the warning triangle with the application icon themselves.
    'unsaved-icon': ('\talert.icon = TSCriticalAlertApplicationIcon();\n\t[alert beginSheetModalForWindow', '\t[alert beginSheetModalForWindow'),
    'failure-icon': ('\talert.icon = TSCriticalAlertApplicationIcon();\n\talert.messageText', '\talert.messageText'),
    # The application icon itself would be left out of a sheet again: the icon is a copy of it.
    'error-icon': ('\t\t\t\tif (alert.alertStyle == NSAlertStyleCritical)\n\t\t\t\t\talert.icon = TSCriticalAlertApplicationIcon();\n', ''),
    'error-icon-always-warning': ('\t\t\t\tif (alert.alertStyle == NSAlertStyleCritical)\n\t\t\t\t\talert.icon', '\t\t\t\tif (alert.alertStyle == NSAlertStyleWarning)\n\t\t\t\t\talert.icon'),
    'shared-icon': ('return [[NSImage imageNamed: NSImageNameApplicationIcon] copy];', 'return [NSImage imageNamed: NSImageNameApplicationIcon];'),
    # The icon is the application icon, which AppKit puts on the triangle, not the triangle itself.
    'caution-icon': ('return [[NSImage imageNamed: NSImageNameApplicationIcon] copy];', 'return [[NSImage imageNamed: NSImageNameCaution] copy];'),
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
    # The document keeps the modification date of the bytes it read, not of a later version.
    'no-snapshot-date': ('if (done && date)\n\t\t\t[self setFileModificationDate: date];', ''),
    # Reading and replacing the text happen under file coordination.
    'no-coordination': [('[coordinator coordinateReadingItemAtURL: url options: 0 error: &coordinationError byAccessor: ^(NSURL *readURL) {',
                         '((void (^)(void (^)(NSURL *)))^(void (^accessor)(NSURL *)) { accessor(url); })(^(NSURL *readURL) {'),
                        ('\t\t}];\n\t\tif (! accessed) {', '\t\t});\n\t\tif (! accessed) {')],
    # The text is replaced after the coordinated read has ended, as in the first version of #90.
    'replace-after-read': [('\t\t\tNSError *revertError = nil;\n\t\t\tdone = [self takeReinterpretedData: data fingerprint: TSSourceFingerprint(data) modificationDate: date\n\t\t\t\t\t\t\t\t\t  encoding: encoding error: &revertError];\n\t\t\tif (! done)\n\t\t\t\tfailure = revertError;\n',
                            '\t\t\tkeep = data; keepDate = date;\n'),
                           ('\t\t__block BOOL accessed = NO;\n', '\t\t__block BOOL accessed = NO;\n\t\t__block NSData *keep = nil; __block NSDate *keepDate = nil;\n'),
                           ('\t\tif (! accessed) {', '\t\tif (keep) { NSError *revertError = nil; done = [self takeReinterpretedData: keep fingerprint: TSSourceFingerprint(keep) modificationDate: keepDate encoding: encoding error: &revertError]; if (! done) failure = revertError; }\n\t\tif (! accessed) {')],
    # File access ends before an error is shown.
    'access-done': ('\t\t\tfileAccessDone();\n\t\t\tif (done)\n\t\t\t\tcompletion();', '\t\t\tif (done) {\n\t\t\t\tfileAccessDone();\n\t\t\t\tcompletion(); }'),
    # Autosaving waits while an encoding chosen in the status bar is converted or reinterpreted.
    'autosave-waits': ('waits = _choosingEncoding && _presenterSaves == 0;', 'waits = NO;'),
    # The menu item restores the encoding the sheet set while it was open.
    'menu-temp': [('            self->_tempencoding = self->_encoding;\n            void (^finish)(void) = ^{', '            void (^finish)(void) = ^{'),
                  ('                self->_tempencoding = self->_encoding;\n                [self updateEncodingInStatusBar];\n                activityDone();',
                   '                [self updateEncodingInStatusBar];\n                activityDone();')],
    # Saving with another encoding chosen in the Save panel ends a reinterpretation.
    # The check for characters an encoding cannot hold uses the text a save writes (modified NFC, \\UTF output).
    'raw-compatibility': ('NSString *text = [self sourceTextForSavingInEncoding: encoding ptexOutput: NULL];', 'NSString *text = [_textStorage string];'),
    # A save another process's coordination asks for is declined while an encoding is chosen.
    'presenter-decline': ('        declined = _choosingEncoding;\n', '        declined = NO;\n'),
    # A save request accepted outside the choice is counted until it ends; one left counted would let a later autosave
    # write the changes being discarded.
    # Outside the choice, a save request is accepted: a reader then reads the file.
    'always-decline': ('        declined = _choosingEncoding;\n', '        declined = YES;\n'),
    # A save request accepted before the choice began calls an autosave that does not wait for the choice.
    'no-bypass': ('waits = _choosingEncoding && _presenterSaves == 0;', 'waits = _choosingEncoding;'),
    # A save request accepted and then failing is no longer counted either.
    'skip-decrement-on-error': ('            self->_presenterSaves--;\n', '            if (!errorOrNil) self->_presenterSaves--;\n'),
    'no-decrement': ('            self->_presenterSaves--;\n', ''),
    # The choice is marked and read under one lock, from the main thread and the file presenter queue.
    'unlocked-flag': ('        declined = _choosingEncoding;\n        if (!declined)\n            _presenterSaves++;\n    }',
                      '        if (!_choosingEncoding)\n            _presenterSaves++;\n    }\n    declined = _choosingEncoding;'),
    # As in the second version of #90: the save asked for is not declined and waits for the choice, and so does the writer.
    'presenter-deferred': [('        declined = _choosingEncoding;\n', '        declined = NO;\n'),
                           ('waits = _choosingEncoding && _presenterSaves == 0;', 'waits = _choosingEncoding;')],
    'save-panel': ('\tif (absoluteURL != nil)\n\t\t[self takeEncoding: _tempencoding];', '\tif (absoluteURL != nil)\n\t\t_encoding = _tempencoding;'),
}
STRESS_MUTATIONS = {'unlocked-flag'}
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
        pairs = MUTATIONS[mutation]
        for old, new in (pairs if isinstance(pairs, list) else [pairs]):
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
    menu = cut(s, '- (void) changeEncoding: sender', '#pragma mark Templates')
    autosave = cut(s, '// Cancelled: AppKit tries again later.\n- (void)autosaveWithImplicitCancellability:', '+ (BOOL)autosavesInPlace')
    gate = '    [super savePresentedItemChangesWithCompletionHandler:^(NSError *errorOrNil) {'
    if autosave.count(gate) != 1:
        raise SystemExit(f'gate: replacement count {autosave.count(gate)}')
    autosave = autosave.replace(gate, '    TSPresenterGate();\n' + gate)
    save = cut(s, '- (void)saveToURL:(NSURL *)absoluteURL ofType: (NSString *)typeName forSaveOperation:(NSSaveOperationType)saveOperation delegate:',
               '// A magic comment decides the encoding the file is saved in')
    return '\n'.join([read, revert, section, saving, data_encoding, menu, save, autosave])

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
                                    '- (BOOL)ptexUtfOutputCheck:', '- (NSString *)ptexUtfOutputText:')]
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
''' + '\n'.join(methods) + '\n' + saving + '\n@end\n'

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "NSString-Extras.h"
#import "NSString-CharacterConversion.h"
NSInteger g_texChar = '\\';
#import <sys/stat.h>
#import <stdatomic.h>
#import <objc/message.h>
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
// Activities and file accesses the document starts and ends.
static _Atomic(NSInteger) gActivitiesStarted, gActivitiesEnded, gAccessesStarted, gAccessesEnded, gBeeps;
@class TSFakeAlert;
static void (^gOnAlert)(TSFakeAlert *);
static BOOL (^gReadyToAnswer)(TSFakeAlert *);
static _Atomic(BOOL) gGateArmed, gGateReached;
static dispatch_semaphore_t gGate;
static void TSPresenterGate(void) {
 if (!gGateArmed) return;
 gGateArmed = NO;
 gGateReached = YES;
 dispatch_semaphore_wait(gGate, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
}
// Called while the text is read (inside readFromURL:) and once it has been replaced (setupTags after the revert).
static void (^gDuringRead)(void), (^gAfterReplace)(void);
#define NSBeep() (gBeeps++)
static NSMutableArray *gPresentedErrors;
@interface TSFakeAlert : NSObject
@property (copy) NSString *messageText, *informativeText, *helpAnchor;
@property NSAlertStyle alertStyle;
@property (strong) NSImage *icon;
@property BOOL showsHelp, sheet;
@property NSInteger accessesEnded, activitiesEnded;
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
 // The style AppKit gives an alert made from the error (critical on recent systems).
 alert.alertStyle = [NSAlert alertWithError:error].alertStyle;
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
 _accessesEnded = gAccessesEnded; _activitiesEnded = gActivitiesEnded;
 void (^hook)(TSFakeAlert *) = gOnAlert;
 if (hook) hook(self);
 NSInteger index = self.buttons.count - 1;
 if (gAnswers.count) { index = [gAnswers[0] integerValue]; [gAnswers removeObjectAtIndex:0]; }
 else Check(NO, [NSString stringWithFormat:@"unexpected alert: %@", self.messageText]);
 return NSAlertFirstButtonReturn + index;
}
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))handler {
 self.sheet = (window != nil);
 // The sheet stays open, with the main queue free, until the test is ready to answer it.
 __block void (^attempt)(void);
 __block int tries = 0;
 attempt = ^{
  BOOL (^ready)(TSFakeAlert *) = gReadyToAnswer;
  if (ready && !ready(self) && ++tries < 500) {
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), dispatch_get_main_queue(), attempt);
   return;
  }
  handler([self answer]);
  attempt = nil;
 };
 dispatch_async(dispatch_get_main_queue(), attempt);
}
- (NSModalResponse)runModal { return [self answer]; }
@end
// The picture AppKit draws for a critical alert, laid out or begun as a sheet on a window that is never ordered (the
// test installs TSInstallAppKitIsolation). Real NSAlerts, before NSAlert stands for the fake.
static NSBitmapImageRep *TSCriticalAlertPicture(NSImage *icon, BOOL sheet, NSAppearance *appearance) {
 NSAlert *alert = [NSAlert new];
 alert.alertStyle = NSAlertStyleCritical;
 alert.messageText = @"Test";
 [alert addButtonWithTitle:@"OK"];
 alert.icon = icon;
 NSWindow *window = nil;
 if (sheet) {
  window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400) styleMask:NSWindowStyleMaskTitled
                                         backing:NSBackingStoreBuffered defer:YES];
  window.releasedWhenClosed = NO;
  [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {}];
  // Nothing of this process is on screen: the sheet is begun on a window that is never ordered.
  NSArray *onScreen = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  NSInteger own = 0;
  for (NSDictionary *info in onScreen)
   if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] == NSProcessInfo.processInfo.processIdentifier) own++;
  Check(own == 0, [NSString stringWithFormat:@"no window of the test is on screen (%ld)", (long)own]);
 } else
  [alert layout];
 alert.window.appearance = appearance;
 NSView *content = alert.window.contentView;
 [content layoutSubtreeIfNeeded];
 NSImageView *imageView = nil;
 NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:content];
 while (views.count && !imageView) {
  NSView *view = views.lastObject;
  [views removeLastObject];
  if ([view isKindOfClass:NSImageView.class] && ((NSImageView *)view).image) imageView = (NSImageView *)view;
  [views addObjectsFromArray:view.subviews];
 }
 NSBitmapImageRep *picture = nil;
 if (imageView) {
  picture = [imageView bitmapImageRepForCachingDisplayInRect:imageView.bounds];
  [imageView cacheDisplayInRect:imageView.bounds toBitmapImageRep:picture];
 }
 if (window) {
  [window endSheet:alert.window];
  [window close];
 }
 return picture;
}
static double TSMeanPictureDifference(NSBitmapImageRep *a, NSBitmapImageRep *b) {
 if (!a || !b || a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh) return INFINITY;
 double sum = 0;
 for (NSInteger y = 0; y < a.pixelsHigh; y++)
  for (NSInteger x = 0; x < a.pixelsWide; x++) {
   NSUInteger p[4] = {0}, q[4] = {0};
   [a getPixel:p atX:x y:y];
   [b getPixel:q atX:x y:y];
   for (int k = 0; k < 4; k++) sum += labs((long)p[k] - (long)q[k]);
  }
 return sum / (a.pixelsWide * a.pixelsHigh * 4.0);
}
// The alert's icon makes AppKit draw, also as a sheet, the picture of a critical alert laid out without an icon: the
// warning triangle with the application icon. In light and dark.
static void CheckCautionWithBadge(NSImage *icon, NSString *what) {
 Check(icon != nil, [NSString stringWithFormat:@"%@: the alert has an icon", what]);
 if (!icon) return;
 for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
  NSAppearance *appearance = [NSAppearance appearanceNamed:name];
  NSBitmapImageRep *standard = TSCriticalAlertPicture(nil, NO, appearance);
  double sheet = TSMeanPictureDifference(TSCriticalAlertPicture(icon, YES, appearance), standard);
  double alone = TSMeanPictureDifference(TSCriticalAlertPicture(icon, NO, appearance), standard);
  Check(sheet < 1 && alone < 1, [NSString stringWithFormat:@"%@: the triangle with the application icon in %@, as a sheet (%.2f) and alone (%.2f)",
        what, name, sheet, alone]);
 }
}
#define NSAlert TSFakeAlert
// TSHelpAnchor gives the recorded alert its help button as it does a real one; that the button opens TeXShop's
// help book is run-encoding-help-anchor.py.
@interface TSHelpAnchor : NSObject
+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor;
@end
@implementation TSHelpAnchor
+ (void)showHelpButtonInAlert:(NSAlert *)alert anchor:(NSString *)anchor { alert.showsHelp = YES; alert.helpAnchor = anchor; }
@end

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

// The Change Encoding sheet: the encoding chosen in it, and how it ends.
static NSStringEncoding gMenuChoice;
static NSModalResponse gMenuResponse;
@interface CustomModalWindowController : NSWindowController
- (void)initializeEncodingMatrix:(id)document;
@end
@interface TSSheetWindow : NSWindow
@property (weak) id document;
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

// Line endings are not converted.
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
typedef NS_ENUM(NSInteger, TSOwnTextFileKind) { TSOwnTextFileNone = 0, TSOwnTextFileSpellingRules, TSOwnTextFileCommandCompletion, TSOwnTextFileLaTeXPanel };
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
 BOOL _choosingEncoding;
 NSInteger _presenterSaves;
 NSStringEncoding _encoding, _tempencoding, _badEncoding, _unreadableEncoding, _reinterpretedEncoding, _forcedReadEncoding,
  _sourceMarkEncoding, _savingOwnTextEncoding;
 BOOL _readsWithoutEncodingName;
 NSUInteger _encodingHeaderEnd;
 BOOL showBadEncodingDialog, isLoading, firstTime, _encodingFromMagicComment, _hasReadSource, useFullSplitWindow;
 NSInteger _ownTextFile, _savingOwnTextFile, _sourceByteOrderMark, _lineEndingNotice;
 NSWindow *textWindow, *fullSplitWindow;
}
@property (strong) TSSourceStatusBar *sourceStatusBar;
@property (strong) CustomModalWindowController *encodingWindowController;
- (void)setTemporaryEncodingForTest:(NSStringEncoding)encoding;
- (void)readNumberingCorrectionFromData:(NSData *)data;
@end
@implementation TSDocument
#include "IllustratorPreviewStandIns.inc"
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
- (BOOL)isBeingReplacedIn { return NO; }
- (void)watchFile:(NSString *)path {}
- (void)readNumberingCorrectionFromData:(NSData *)data {}
- (void)readPreviewArrangementFromData:(NSData *)data { void (^hook)(void) = gDuringRead; if (hook) hook(); }
- (NSInteger)lineEndingNoticeForText:(NSString *)text URL:(NSURL *)url { return 0; }
- (NSStringEncoding)encodingForUnmarkedData:(NSData *)data URL:(NSURL *)url { return gUnmarked; }
- (NSStringEncoding)ownTextEncodingForKind:(NSInteger)kind { return NSUTF8StringEncoding; }
- (void)setupTags { void (^hook)(void) = gAfterReplace; if (hook) hook(); }
- (NSData *)dataOfType:(NSString *)type error:(NSError **)error { return [self serializedSourceOfType:type error:error]; }
- (void)setTemporaryEncodingForTest:(NSStringEncoding)encoding { _tempencoding = encoding; }
// Errors are recorded, not shown.
- (BOOL)presentError:(NSError *)error { [gPresentedErrors addObject:error]; return NO; }
- (void)presentError:(NSError *)error modalForWindow:(NSWindow *)window delegate:(id)delegate didPresentSelector:(SEL)selector contextInfo:(void *)info {
 [gPresentedErrors addObject:error];
 if (delegate && selector) ((void (*)(id, SEL, BOOL, void *))objc_msgSend)(delegate, selector, NO, info);
}
// Counted, and otherwise as NSDocument does them.
- (void)performActivityWithSynchronousWaiting:(BOOL)waiting usingBlock:(void (^)(void (^)(void)))block {
 gActivitiesStarted++;
 [super performActivityWithSynchronousWaiting:waiting usingBlock:^(void (^done)(void)) { block(^{ gActivitiesEnded++; done(); }); }];
}
- (void)performAsynchronousFileAccessUsingBlock:(void (^)(void (^)(void)))block {
 gAccessesStarted++;
 [super performAsynchronousFileAccessUsingBlock:^(void (^done)(void)) { block(^{ gAccessesEnded++; done(); }); }];
}
- (void)waitForActivitiesWithBlock:(void (^)(void (^)(void)))block {
 [super performActivityWithSynchronousWaiting:NO usingBlock:block];
}
- (void)colorizeAll {}
METHODS
@end
@implementation CustomModalWindowController
- (instancetype)initWithWindowNibName:(NSNibName)name { return [super initWithWindow:[[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
    styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]]; }
- (void)initializeEncodingMatrix:(TSDocument *)document { document->_tempencoding = document->_encoding; }
@end
// The sheet is not shown: it sets the encoding chosen in it, as its pop-up menu does, and ends.
@implementation TSSheetWindow
- (void)beginSheet:(NSWindow *)sheet completionHandler:(void (^)(NSModalResponse))handler {
 [(TSDocument *)self.document setTemporaryEncodingForTest:gMenuChoice];
 dispatch_async(dispatch_get_main_queue(), ^{ handler(gMenuResponse); });
}
@end
// A document saved in place as it is edited.
@interface TSAutosavingDocument : TSDocument
@end
static _Atomic(NSInteger) gPresenterSaveRequests, gPresenterSavesDeclined, gPresenterSavesDone, gPresenterSavesFailed;
@implementation TSAutosavingDocument
+ (BOOL)autosavesInPlace { return YES; }
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *))handler {
 gPresenterSaveRequests++;
 [super savePresentedItemChangesWithCompletionHandler:^(NSError *error) {
  if (!error) gPresenterSavesDone++;
  else if ([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSUserCancelledError) gPresenterSavesDeclined++;
  else gPresenterSavesFailed++;
  handler(error);
 }];
}
@end
@interface TSSaveWaiter : NSObject
@property BOOL ended, saved;
@end
@implementation TSSaveWaiter
- (void)document:(NSDocument *)document didSave:(BOOL)saved contextInfo:(void *)info { _ended = YES; _saved = saved; }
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
 TSSheetWindow *window = [[TSSheetWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200) styleMask:NSWindowStyleMaskTitled
                                                           backing:NSBackingStoreBuffered defer:YES];
 window.document = d;
 d->textWindow = window;
 d->textWindow.releasedWhenClosed = NO;
 [gKeep addObject:container];
}
static NSString *PathFor(NSString *name) { return [gFolder stringByAppendingPathComponent:name]; }
static NSData *Latin1(const char *bytes) { return [NSData dataWithBytes:bytes length:strlen(bytes)]; }
static NSDate *gOldDate;
static TSDocument *OpenAs(Class kind, NSString *name, NSData *data, NSStringEncoding unmarked) {
 [data writeToFile:PathFor(name) atomically:NO];
 // An old modification date, so that a later write has another.
 [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate: gOldDate} ofItemAtPath:PathFor(name) error:NULL];
 gUnmarked = unmarked;
 NSError *error = nil;
 TSDocument *d = [[kind alloc] initWithContentsOfURL:[NSURL fileURLWithPath:PathFor(name)] ofType:@"public.plain-text" error:&error];
 if (!d) { fprintf(stderr, "cannot open %s: %s\n", name.UTF8String, error.description.UTF8String); exit(2); }
 Attach(d);
 [gKeep addObject:d];
 return d;
}
static TSDocument *Open(NSString *name, NSData *data, NSStringEncoding unmarked) { return OpenAs(TSDocument.class, name, data, unmarked); }
static TSDocument *Untitled(NSString *text, NSStringEncoding encoding) {
 TSDocument *d = [TSDocument new];
 [[d->_textStorage mutableString] setString:text];
 d->_encoding = d->_tempencoding = encoding;
 Attach(d);
 [gKeep addObject:d];
 return d;
}
// The chosen encoding, with the alerts answered in order; waits until the choice has ended.
static void WaitForChoice(TSDocument *d) {
 __block BOOL ended = NO;
 [d waitForActivitiesWithBlock:^(void (^done)(void)) { ended = YES; done(); }];
 for (int i = 0; i < 500 && !ended; i++) Pump(.01);
 Pump(.05);
 Check(ended, @"the choice ends its activity");
 Check(gAnswers.count == 0, [NSString stringWithFormat:@"every expected alert came (%lu left)", (unsigned long)gAnswers.count]);
}
static void Begin(NSArray *answers) {
 gAnswers = [answers mutableCopy];
 [gAlerts removeAllObjects];
 gActivitiesStarted = gActivitiesEnded = gAccessesStarted = gAccessesEnded = 0;
}
static void Choose(TSDocument *d, NSStringEncoding encoding, NSArray *answers) {
 Begin(answers);
 [d statusBarChoseEncoding:encoding];
 WaitForChoice(d);
}
// Change Encoding in the Edit menu, with the encoding chosen in its sheet and the button that ends it.
static void MenuChoose(TSDocument *d, NSStringEncoding encoding, NSModalResponse response, NSArray *answers) {
 Begin(answers);
 gMenuChoice = encoding; gMenuResponse = response;
 [d changeEncoding:nil];
 WaitForChoice(d);
}
// Activities and file accesses started and ended, as the table of the specification counts them.
static void CheckCounts(NSInteger activities, NSInteger accesses, NSString *what) {
 Check(gActivitiesStarted == activities && gActivitiesEnded == activities && gAccessesStarted == accesses && gAccessesEnded == accesses,
       [NSString stringWithFormat:@"%@: activities %ld/%ld, file accesses %ld/%ld (expected %ld, %ld)", what, (long)gActivitiesStarted,
        (long)gActivitiesEnded, (long)gAccessesStarted, (long)gAccessesEnded, (long)activities, (long)accesses]);
}
static NSDate *DiskDate(NSString *name) {
 return [[NSFileManager defaultManager] attributesOfItemAtPath:PathFor(name) error:NULL][NSFileModificationDate];
}
static BOOL SameDate(NSDate *a, NSDate *b) { return a && b && fabs([a timeIntervalSinceDate:b]) < 0.001; }
static NSString *gTool;
// Child processes: each is checked to have started, and none is left running.
static NSMutableArray<NSTask *> *gTasks;
static NSTask *Launch(NSArray *arguments) {
 NSTask *task = [NSTask new];
 task.executableURL = [NSURL fileURLWithPath:gTool];
 task.arguments = arguments;
 NSError *error = nil;
 BOOL launched = [task launchAndReturnError:&error];
 Check(launched, [NSString stringWithFormat:@"a child process starts (%@)", error]);
 if (!launched) return nil;
 [gTasks addObject:task];
 return task;
}
// Its exit status once it has ended, waiting up to seconds; -1 when it had to be stopped, -2 when it never started.
static int Reap(NSTask *task, double seconds) {
 if (!task) return -2;
 for (int i = 0; i < seconds * 100 && task.running; i++) Pump(.01);
 if (!task.running) return task.terminationStatus;
 [task terminate];
 for (int i = 0; i < 200 && task.running; i++) usleep(10000);
 if (task.running) kill(task.processIdentifier, SIGKILL);
 [task waitUntilExit];
 return -1;
}
static void ReapAll(void) { for (NSTask *task in gTasks) if (task.running) Reap(task, 0); }
static TSFakeAlert *AlertAt(NSUInteger i) { return i < gAlerts.count ? gAlerts[i] : nil; }
static NSArray *Titles(TSFakeAlert *a) { return [a.buttons valueForKey:@"title"]; }
static NSData *Saved(TSDocument *d) { return [d serializedSourceOfType:@"public.plain-text" error:NULL]; }
static NSString *Text(TSDocument *d) { return d->_textStorage.string; }

int main(int argc, char **argv) { @autoreleasepool {
 // Another process that writes the file under file coordination.
 if (argc == 4 && !strcmp(argv[1], "write-coordinated")) {
  NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
  __block BOOL written = NO;
  NSError *error = nil;
  [coordinator coordinateWritingItemAtURL:[NSURL fileURLWithPath:@(argv[2])] options:0 error:&error byAccessor:^(NSURL *url) {
   written = [[NSData dataWithBytes:argv[3] length:strlen(argv[3])] writeToURL:url atomically:NO];
  }];
  return written ? 0 : 1;
 }
 // Another process that reads the file under file coordination, count times: the document is asked to save first.
 if (argc == 4 && !strcmp(argv[1], "read-coordinated")) {
  for (int n = 0; n < atoi(argv[3]); n++) { @autoreleasepool {
   NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
   NSError *error = nil;
   [coordinator coordinateReadingItemAtURL:[NSURL fileURLWithPath:@(argv[2])] options:0 error:&error byAccessor:^(NSURL *url) {
    [NSData dataWithContentsOfURL:url];
   }];
   usleep(1000);
  }}
  return 0;
 }
 // A reader that must read the file: its save request is accepted.
 if (argc == 3 && !strcmp(argv[1], "read-strict")) {
  NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
  __block int accessed = 0;
  __block NSData *data = nil;
  NSError *error = nil;
  [coordinator coordinateReadingItemAtURL:[NSURL fileURLWithPath:@(argv[2])] options:0 error:&error byAccessor:^(NSURL *url) {
   accessed++;
   data = [NSData dataWithContentsOfURL:url];
  }];
  if (accessed != 1 || error || data.length == 0) { fprintf(stderr, "reader: accessed %d, error %s\n", accessed, error.description.UTF8String); return 7; }
  return 0;
 }
 // Another process that writes for merging: the document is asked to save first.
 if (argc == 4 && !strcmp(argv[1], "write-merging")) {
  NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
  __block BOOL written = NO;
  NSError *error = nil;
  [coordinator coordinateWritingItemAtURL:[NSURL fileURLWithPath:@(argv[2])] options:NSFileCoordinatorWritingForMerging error:&error
                               byAccessor:^(NSURL *url) {
   written = [[NSData dataWithBytes:argv[3] length:strlen(argv[3])] writeToURL:url atomically:NO];
  }];
  return written ? 0 : 3;
 }
 TSInstallAppKitIsolation();
 [NSApplication sharedApplication];
 NSISOLatin9StringEncoding = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISOLatin9);
 gPreferences = [NSMutableDictionary dictionary];
 gKeep = [NSMutableArray array]; gAlerts = [NSMutableArray array]; gPresentedErrors = [NSMutableArray array]; gPanels = [NSMutableArray array];
 gFolder = @(argv[1]);
 gTool = @(argv[0]);
 gTasks = [NSMutableArray array];
 gOldDate = [NSDate dateWithTimeIntervalSince1970:1577836800];
 NSStringEncoding L9 = NSISOLatin9StringEncoding;

 // Under ThreadSanitizer: another process reads the file under coordination again and again, which asks the document to
 // save on the file presenter queue, and so do requests made here, while the main thread starts and cancels choices.
 if (argc > 2 && !strcmp(argv[2], "stress")) {
  TSDocument *d = OpenAs(TSAutosavingDocument.class, @"stress.tex", Latin1("cafe\n"), L1);
  [[NSDocumentController sharedDocumentController] addDocument:d];
  NSTask *reader = Launch(@[@"read-coordinated", PathFor(@"stress.tex"), @"3000"]);
  int choices = 0;
  // Requests one after another on the queue of the file presenter as well, each when the one before is answered: those of
  // the reader alone seldom come just as a choice begins or ends.
  __block _Atomic(BOOL) stop = NO;
  dispatch_group_t asking = dispatch_group_create();
  dispatch_group_async(asking, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
   while (!stop) { @autoreleasepool {
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    [d.presentedItemOperationQueue addOperationWithBlock:^{
     [d savePresentedItemChangesWithCompletionHandler:^(NSError *error) { dispatch_semaphore_signal(answered); }];
    }];
    dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
   }}
  });
  while (reader.running && choices < 600) { Choose(d, MR, @[@2]); choices++; }
  int status = Reap(reader, 30);
  stop = YES;
  for (int i = 0; i < 1000 && dispatch_group_wait(asking, DISPATCH_TIME_NOW); i++) Pump(.01);
  Check(dispatch_group_wait(asking, DISPATCH_TIME_NOW) == 0, @"stress: the last request is answered");
  Pump(.2);
  Check(status == 0, [NSString stringWithFormat:@"stress: the reader ends (%d)", status]);
  Check(gPresenterSavesDeclined > 0 && gPresenterSavesDone > 0 && gPresenterSavesDeclined + gPresenterSavesDone == gPresenterSaveRequests,
        [NSString stringWithFormat:@"stress: save requests come both during choices (declined %ld) and between them (done %ld)",
         (long)gPresenterSavesDeclined, (long)gPresenterSavesDone]);
  Check(d->_presenterSaves == 0 && !d->_choosingEncoding, @"stress: nothing is left counted or marked");
  [[NSDocumentController sharedDocumentController] removeDocument:d];
  ReapAll();
  printf("stress: %d choices, %ld save requests (%ld declined), %d checks, %d failures\n", choices, (long)gPresenterSaveRequests,
         (long)gPresenterSavesDeclined, gChecks, gFailures);
  return gFailures ? 1 : 0;
 }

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
  Check(gAlerts.count == 1 && [a.messageText isEqual:@"Some characters cannot be saved in \u201CIsoLatin\u201D."] &&
        [a.informativeText isEqual:@"If you convert, those characters are replaced or left out when the document is saved."] &&
        [Titles(a) isEqual:(@[@"Lossy Encoding: Change Encoding", @"Cancel"])] && [a.buttons[1].keyEquivalent isEqual:@"\e"],
        @"lossy: the alert");
  Check(d->_encoding == U8 && !d.isDocumentEdited && d->_tempencoding == U8, @"lossy: Cancel keeps the encoding");
  CheckCounts(1, 0, @"lossy: Cancel");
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
        [a.informativeText isEqual:@"Convert keeps the text and saves it in \u201CIsoLatin\u201D from now on. Reinterpret reads the file again in \u201CIsoLatin\u201D."] &&
        [Titles(a) isEqual:(@[@"Encoding Change: Convert", @"Encoding Change: Reinterpret", @"Cancel"])] &&
        [a.buttons[2].keyEquivalent isEqual:@"\e"] && a.showsHelp && [a.helpAnchor isEqual:@"change_encoding"], @"saved: the sheet");
  Check(d->_encoding == U8 && !d.isDocumentEdited, @"saved: Cancel changes nothing");
  CheckCounts(1, 0, @"saved: Cancel in the first sheet");
  Choose(d, L1, @[@0]);
  Check(gAlerts.count == 1 && d->_encoding == L1 && d.isDocumentEdited, @"saved: Convert converts with no other alert");
  CheckCounts(1, 0, @"saved: Convert");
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
  CheckCounts(1, 1, @"reinterpret: success");
  Check(SameDate(d.fileModificationDate, gOldDate), @"reinterpret: the document has the date of the file it read");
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
  CheckCautionWithBadge(a.icon, @"failure");
  Check(gAlerts.count == 2 && a.alertStyle == NSAlertStyleCritical &&
        [a.messageText isEqual:@"The file could not be read in \u201CUTF-8 Unicode\u201D."] &&
        [a.informativeText isEqual:@"It may have been saved in another encoding, or it may not be a text file."] &&
        [Titles(a) isEqual:@[@"OK"]] && a.sheet, @"failure: the alert");
  CheckCounts(1, 1, @"failure");
  Check(a.accessesEnded == 1 && a.activitiesEnded == 0, @"failure: file access ends before the alert, the activity after it");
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
  CheckCautionWithBadge(a.icon, @"header");
  CheckCounts(1, 1, @"header");
  Check(a.accessesEnded == 1 && a.activitiesEnded == 0, @"header: file access ends before the alert, the activity after it");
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
  Check(gAlerts.count == 2 && [a.messageText isEqual:@"Reading the file again loses the changes you have not saved."] &&
        [a.informativeText isEqual:@"Discard the changes and read the file in \u201CMacOSRoman\u201D?"] &&
        [Titles(a) isEqual:(@[@"Reinterpret: Discard Changes", @"Cancel"])], @"edited: the sheet");
  Check([a.buttons[0].keyEquivalent isEqual:@""] && a.buttons[0].hasDestructiveAction && [a.buttons[1].keyEquivalent isEqual:@"\e"],
        @"edited: Return does not discard; Discard is destructive; Escape cancels");
  Check(a.alertStyle == NSAlertStyleCritical && !a.showsHelp, @"edited: the warning icon, no help");
  CheckCautionWithBadge(a.icon, @"edited");
  Check([Text(d) hasPrefix:@"typed "] && d.isDocumentEdited && d->_encoding == L1, @"edited: Cancel keeps the changes");
  CheckCounts(1, 0, @"edited: Cancel");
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
  Check(gAlerts.count == 2 && [AlertAt(1).messageText isEqual:@"There is no file to read again."], @"missing: the error");
  // A critical error alert shows the triangle with the application icon too; any other keeps AppKit's own picture.
  if (AlertAt(1).alertStyle == NSAlertStyleCritical)
   CheckCautionWithBadge(AlertAt(1).icon, @"missing");
  else
   Check(AlertAt(1).icon == nil, @"missing: a warning keeps AppKit's picture");
  if (@available(macOS 26, *))
   Check(AlertAt(1).alertStyle == NSAlertStyleCritical, @"missing: AppKit makes the error alert critical");
  Check(d->_encoding == U8 && [Text(d) isEqual:@"abc\n"], @"missing: nothing changes");
  CheckCounts(1, 1, @"missing");
  Check(AlertAt(1).accessesEnded == 1 && AlertAt(1).activitiesEnded == 0, @"missing: file access ends before the alert");
 }

 // A coordinated writer in another process waits until the text read has replaced the document's text; its version is
 // then a change the document has not taken.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = Open(@"coordinated.tex", bytes, L1);
  __block NSTask *writer = nil;
  __block BOOL waited = NO;
  gAfterReplace = ^{
   gAfterReplace = nil;
   writer = Launch(@[@"write-coordinated", PathFor(@"coordinated.tex"), @"version B\n"]);
   usleep(1000000);
   waited = writer.running;
  };
  Choose(d, MR, @[@1]);
  gAfterReplace = nil;
  int status = Reap(writer, 10);
  Check(writer != nil && waited, @"coordinated writer: it waits while the text is read and replaced");
  Check(status == 0, [NSString stringWithFormat:@"coordinated writer: it writes afterwards (%d)", status]);
  Pump(.3);
  Check([Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]] && d->_encoding == MR, @"coordinated writer: the text read is kept");
  Check([[NSData dataWithContentsOfFile:PathFor(@"coordinated.tex")] isEqual:Latin1("version B\n")], @"coordinated writer: the file is version B");
  Check(SameDate(d.fileModificationDate, gOldDate) && !SameDate(DiskDate(@"coordinated.tex"), d.fileModificationDate),
        @"coordinated writer: the document has the date of the text read, so version B is a change not taken");
 }

 // A writer that does not coordinate writes while the file is read: the document keeps the date of what it read.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = Open(@"uncoordinated.tex", bytes, L1);
  gDuringRead = ^{
   gDuringRead = nil;
   [Latin1("version B\n") writeToFile:PathFor(@"uncoordinated.tex") atomically:NO];
  };
  Choose(d, MR, @[@1]);
  gDuringRead = nil;
  Check([Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]], @"uncoordinated writer: the text read is kept");
  Check(SameDate(d.fileModificationDate, gOldDate) && !SameDate(DiskDate(@"uncoordinated.tex"), gOldDate),
        [NSString stringWithFormat:@"uncoordinated writer: the document keeps the date of what it read (%@, file %@)",
         d.fileModificationDate, DiskDate(@"uncoordinated.tex")]);
 }

 // Autosaving in place: what was autosaved is on disk and is read; the reinterpretation itself does not write.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = OpenAs(TSAutosavingDocument.class, @"autosaved.tex", bytes, L1);
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  __block BOOL saved = NO;
  [d autosaveWithImplicitCancellability:NO completionHandler:^(NSError *error) { saved = (error == nil); }];
  for (int i = 0; i < 500 && !saved; i++) Pump(.01);
  Pump(.1);
  NSData *autosaved = [NSData dataWithContentsOfFile:PathFor(@"autosaved.tex")];
  Check(saved && [autosaved isEqual:Latin1("typed caf\xE9\n")], @"autosave: the edit is on disk");
  Choose(d, MR, d.isDocumentEdited || d.hasUnautosavedChanges ? @[@1, @0] : @[@1]);
  Check([Text(d) isEqual:[[NSString alloc] initWithData:autosaved encoding:MR]] && d->_encoding == MR && !d.hasUnautosavedChanges,
        @"autosave: the autosaved text is reinterpreted");
  Check([[NSData dataWithContentsOfFile:PathFor(@"autosaved.tex")] isEqual:autosaved], @"autosave: reinterpreting does not write");
  CheckCounts(1, 1, @"autosave");
  // An autosave asked for while the unsaved changes sheet is shown waits until the reinterpretation has ended, so the
  // changes discarded are not written; a timer's autosave is implicitly cancellable, one before closing is not.
  for (int cancellable = 0; cancellable < 2; cancellable++) {
  TSDocument *e = OpenAs(TSAutosavingDocument.class, cancellable ? @"autosave-timer.tex" : @"autosave-during.tex", bytes, L1);
  [e->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [e updateChangeCount:NSChangeDone];
  __block BOOL asked = NO, ended = NO;
  gOnAlert = ^(TSFakeAlert *alert) {
   if (![alert.messageText isEqual:@"Reading the file again loses the changes you have not saved."]) return;
   gOnAlert = nil;
   asked = YES;
   [e autosaveWithImplicitCancellability:cancellable completionHandler:^(NSError *error) { ended = YES; }];
  };
  Choose(e, MR, @[@1, @0]);
  gOnAlert = nil;
  for (int i = 0; i < 500 && !ended; i++) Pump(.01);
  Check(!e->_choosingEncoding, @"autosave during the sheet: the choice has ended");
  Check(asked && ended, @"autosave during the sheet: it ends");
  Check([[NSData dataWithContentsOfFile:PathFor(cancellable ? @"autosave-timer.tex" : @"autosave-during.tex")] isEqual:bytes] &&
        [Text(e) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]] && !e.isDocumentEdited,
        [NSString stringWithFormat:@"autosave during the sheet: the discarded edit is not written; the file is reinterpreted (disk %@, text %@, edited %d)",
         [NSData dataWithContentsOfFile:PathFor(cancellable ? @"autosave-timer.tex" : @"autosave-during.tex")], Text(e), e.isDocumentEdited]);
  }
  // When reinterpreting fails, the changes are kept, and the autosave asked for meanwhile writes them afterwards.
  TSDocument *g = OpenAs(TSAutosavingDocument.class, @"autosave-failed.tex", bytes, L1);
  [g->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [g updateChangeCount:NSChangeDone];
  __block BOOL gEnded = NO;
  gOnAlert = ^(TSFakeAlert *alert) {
   if (![alert.messageText isEqual:@"Reading the file again loses the changes you have not saved."]) return;
   gOnAlert = nil;
   [g autosaveWithImplicitCancellability:NO completionHandler:^(NSError *error) { gEnded = YES; }];
  };
  Choose(g, U8, @[@1, @0, @0]);
  gOnAlert = nil;
  for (int i = 0; i < 500 && !gEnded; i++) Pump(.01);
  Check(gEnded && gAlerts.count == 3 && [Text(g) hasPrefix:@"typed "] && g->_encoding == L1 &&
        [[NSData dataWithContentsOfFile:PathFor(@"autosave-failed.tex")] isEqual:Latin1("typed caf\xE9\n")],
        @"autosave after a failed reinterpretation: the changes are kept and written");
 }

 // Change Encoding in the Edit menu: it converts, with the same alerts; the sheet's encoding does not stay behind.
 {
  TSDocument *d = Open(@"menu.tex", Latin1("abc\n"), U8);
  MenuChoose(d, L1, NSModalResponseCancel, @[]);
  Check(d->_encoding == U8 && d->_tempencoding == U8 && !d.isDocumentEdited && gAlerts.count == 0, @"menu: Cancel changes nothing");
  CheckCounts(1, 0, @"menu: Cancel");
  MenuChoose(d, U8, NSModalResponseOK, @[]);
  Check(d->_encoding == U8 && !d.isDocumentEdited && gAlerts.count == 0, @"menu: the same encoding does nothing");
  MenuChoose(d, L1, NSModalResponseOK, @[]);
  Check(d->_encoding == L1 && d->_tempencoding == L1 && d.isDocumentEdited && gAlerts.count == 0 && d.sourceStatusBar.shownEncoding == L1,
        @"menu: converts, with no question about reinterpreting");
  CheckCounts(1, 0, @"menu: convert");
  [d.undoManager undo]; Pump(.05);
  Check(d->_encoding == U8 && !d.isDocumentEdited, @"menu: Undo");
  TSDocument *j = Untitled(@"\u3042\n", U8);
  MenuChoose(j, L1, NSModalResponseOK, @[@1]);
  Check(gAlerts.count == 1 && [AlertAt(0).messageText hasPrefix:@"Some characters cannot be saved in"] &&
        j->_encoding == U8 && j->_tempencoding == U8, @"menu: lossy, Cancel");
  TSDocument *k = Untitled(@"% !TEX encoding = IsoLatin\nabc\n", U8);
  NSInteger beeps = gBeeps;
  MenuChoose(k, MR, NSModalResponseOK, @[]);
  Check(gBeeps == beeps + 1 && k->_encoding == U8 && gActivitiesStarted == 0, @"menu: a fixed encoding beeps");
 }

 // The Save panel's encoding: another encoding ends a reinterpretation, also when saving fails; the same one keeps it.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  for (int same = 0; same < 2; same++) {
   NSString *name = same ? @"panel-same.tex" : @"panel-other.tex";
   TSDocument *d = Open(name, bytes, L1);
   Choose(d, MR, @[@1]);
   [d setTemporaryEncodingForTest:same ? MR : U8];
   TSSaveWaiter *waiter = [TSSaveWaiter new];
   NSURL *url = [NSURL fileURLWithPath:PathFor([@"saved-" stringByAppendingString:name])];
   [d saveToURL:url ofType:d.fileType forSaveOperation:NSSaveAsOperation delegate:waiter
        didSaveSelector:@selector(document:didSave:contextInfo:) contextInfo:NULL];
   for (int i = 0; i < 500 && !waiter.ended; i++) Pump(.01);
   NSString *roman = [[NSString alloc] initWithData:bytes encoding:MR];
   Check(waiter.saved && [[NSData dataWithContentsOfURL:url] isEqual:[roman dataUsingEncoding:same ? MR : U8]],
         [NSString stringWithFormat:@"Save panel (%@): saved in the encoding chosen", name]);
   Check(d->_encoding == (same ? MR : U8) && d->_reinterpretedEncoding == (same ? MR : 0),
         [NSString stringWithFormat:@"Save panel (%@): the reinterpretation %@", name, same ? @"stays" : @"ends"]);
   // Then another program writes the file.
   NSData *other = Latin1("na\xEFve\n");
   [other writeToURL:url atomically:NO];
   gUnmarked = L1;
   [d revertToContentsOfURL:url ofType:d.fileType error:NULL];
   Check(d->_encoding == (same ? MR : L1) && [Text(d) isEqual:[[NSString alloc] initWithData:other encoding:same ? MR : L1]],
         [NSString stringWithFormat:@"Save panel (%@): the next read %@", name, same ? @"keeps the reinterpreted encoding" : @"follows the usual rules"]);
  }
  TSDocument *f = Open(@"panel-fail.tex", bytes, L1);
  Choose(f, MR, @[@1]);
  [f setTemporaryEncodingForTest:U8];
  TSSaveWaiter *waiter = [TSSaveWaiter new];
  [f saveToURL:[NSURL fileURLWithPath:PathFor(@"no such folder/fail.tex")] ofType:f.fileType forSaveOperation:NSSaveAsOperation
      delegate:waiter didSaveSelector:@selector(document:didSave:contextInfo:) contextInfo:NULL];
  for (int i = 0; i < 500 && !waiter.ended; i++) Pump(.01);
  Check(gPresentedErrors.count == 1, @"Save panel: the failed save reports its error");
  Check(waiter.ended && !waiter.saved && f->_encoding == U8 && f->_reinterpretedEncoding == 0,
        @"Save panel: a failed save leaves the chosen encoding, with no reinterpretation");
 }

 // A save request accepted before the choice ends and leaves nothing counted: a later autosave during the unsaved
 // changes sheet still waits, and the changes discarded are not written.
 for (int cancellable = 0; cancellable < 2; cancellable++) {
  NSData *bytes = Latin1("caf\xE9\n");
  NSString *name = cancellable ? @"preflight-timer.tex" : @"preflight.tex";
  TSDocument *d = OpenAs(TSAutosavingDocument.class, name, bytes, L1);
  [[NSDocumentController sharedDocumentController] addDocument:d];
  gPresenterSaveRequests = gPresenterSavesDeclined = gPresenterSavesDone = 0;
  NSTask *reader = Launch(@[@"read-strict", PathFor(name)]);
  int status = Reap(reader, 5);
  Pump(.2);
  Check(status == 0 && gPresenterSaveRequests == 1 && gPresenterSavesDone == 1 &&
        gPresenterSavesDeclined == 0 && d->_presenterSaves == 0,
        [NSString stringWithFormat:@"preflight: the save asked for by a reader is accepted and ends, and the reader reads (status %d, "
         "requests %ld, done %ld, declined %ld, counted %ld)", status, (long)gPresenterSaveRequests,
         (long)gPresenterSavesDone, (long)gPresenterSavesDeclined, (long)d->_presenterSaves]);
  [[NSDocumentController sharedDocumentController] removeDocument:d];
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  __block BOOL ended = NO;
  gOnAlert = ^(TSFakeAlert *alert) {
   if (![alert.messageText isEqual:@"Reading the file again loses the changes you have not saved."]) return;
   gOnAlert = nil;
   [d autosaveWithImplicitCancellability:cancellable completionHandler:^(NSError *error) { ended = YES; }];
  };
  Choose(d, MR, @[@1, @0]);
  gOnAlert = nil;
  for (int i = 0; i < 500 && !ended; i++) Pump(.01);
  Check(ended && [[NSData dataWithContentsOfFile:PathFor(name)] isEqual:bytes] &&
        [Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]], @"preflight: the autosave during the sheet still waits");
 }

 // A save request accepted outside a choice that fails (the file is locked) leaves nothing counted either: a later
 // autosave during the unsaved changes sheet still waits, and the changes discarded are not written.
 for (int cancellable = 0; cancellable < 2; cancellable++) {
  NSData *bytes = Latin1("caf\xE9\n");
  NSString *name = cancellable ? @"locked-timer.tex" : @"locked.tex";
  TSDocument *d = OpenAs(TSAutosavingDocument.class, name, bytes, L1);
  [[NSDocumentController sharedDocumentController] addDocument:d];
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  gPresenterSaveRequests = gPresenterSavesDeclined = gPresenterSavesDone = gPresenterSavesFailed = 0;
  Check(chflags(PathFor(name).fileSystemRepresentation, UF_IMMUTABLE) == 0, @"locked: the file is locked");
  NSTask *reader = Launch(@[@"read-strict", PathFor(name)]);
  int status = Reap(reader, 5);
  for (int i = 0; i < 200 && gPresenterSavesFailed + gPresenterSavesDone + gPresenterSavesDeclined == 0; i++) Pump(.01);
  Pump(.2);
  chflags(PathFor(name).fileSystemRepresentation, 0);
  [[NSDocumentController sharedDocumentController] removeDocument:d];
  Check(gPresenterSaveRequests == 1 && gPresenterSavesFailed == 1 && gPresenterSavesDone == 0 && gPresenterSavesDeclined == 0 &&
        d->_presenterSaves == 0 && status == 7,
        [NSString stringWithFormat:@"locked: the save asked for is accepted and fails, and nothing is left counted (requests %ld, failed %ld, "
         "done %ld, declined %ld, counted %ld, reader %d)", (long)gPresenterSaveRequests, (long)gPresenterSavesFailed,
         (long)gPresenterSavesDone, (long)gPresenterSavesDeclined, (long)d->_presenterSaves, status]);
  Check([[NSData dataWithContentsOfFile:PathFor(name)] isEqual:bytes], @"locked: the file is unchanged");
  __block BOOL ended = NO;
  gOnAlert = ^(TSFakeAlert *alert) {
   if (![alert.messageText isEqual:@"Reading the file again loses the changes you have not saved."]) return;
   gOnAlert = nil;
   [d autosaveWithImplicitCancellability:cancellable completionHandler:^(NSError *error) { ended = YES; }];
  };
  Choose(d, MR, @[@1, @0]);
  gOnAlert = nil;
  for (int i = 0; i < 500 && !ended; i++) Pump(.01);
  Check(ended && [[NSData dataWithContentsOfFile:PathFor(name)] isEqual:bytes] &&
        [Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]],
        [NSString stringWithFormat:@"locked: afterwards, the autosave during the sheet still waits (%@)", Text(d)]);
 }

 // A save request accepted just before a choice begins: the autosave it calls runs during the choice without waiting
 // for it, so the reader that asked ends while the first sheet is still open.
 {
  NSData *bytes = Latin1("caf\xE9\n");
  TSDocument *d = OpenAs(TSAutosavingDocument.class, @"gate.tex", bytes, L1);
  [[NSDocumentController sharedDocumentController] addDocument:d];
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  gPresenterSaveRequests = gPresenterSavesDeclined = gPresenterSavesDone = 0;
  gGate = dispatch_semaphore_create(0);
  gGateReached = NO;
  gGateArmed = YES;
  NSTask *reader = Launch(@[@"read-strict", PathFor(@"gate.tex")]);
  for (int i = 0; i < 500 && !gGateReached; i++) Pump(.01);
  Check(gGateReached, @"gate: the save request is accepted and held before it saves");
  __block BOOL released = NO, readBeforeAnswer = NO;
  gReadyToAnswer = ^BOOL(TSFakeAlert *alert) {
   if (!released) { released = YES; dispatch_semaphore_signal(gGate); }
   readBeforeAnswer = !reader.running;
   return readBeforeAnswer;
  };
  Begin(@[@2]);
  [d statusBarChoseEncoding:MR];
  WaitForChoice(d);
  gReadyToAnswer = nil;
  if (!released) dispatch_semaphore_signal(gGate);
  gGateArmed = NO;
  int status = Reap(reader, 5);
  Pump(.2);
  Check(readBeforeAnswer, @"gate: the autosave of an accepted request does not wait for the choice; the reader ends while the sheet is open");
  Check(status == 0 && gPresenterSavesDone == 1 && d->_presenterSaves == 0 && !d->_choosingEncoding,
        [NSString stringWithFormat:@"gate: the reader reads; nothing is left counted (status %d, done %ld, counted %ld)",
         status, (long)gPresenterSavesDone, (long)d->_presenterSaves]);
  Check([[NSData dataWithContentsOfFile:PathFor(@"gate.tex")] isEqual:Latin1("typed caf\xE9\n")] && d->_encoding == L1,
        @"gate: the save asked for before the choice writes the changes; Cancel keeps the encoding");
  [[NSDocumentController sharedDocumentController] removeDocument:d];
 }

 // A writer in another process that merges asks the document to save first. While the encoding is chosen, the request
 // is declined: nothing waits for the other, and the changes being discarded are not written.
 for (int discard = 1; discard >= 0; discard--) {
  NSData *bytes = Latin1("caf\xE9\n");
  NSString *name = discard ? @"merging-discard.tex" : @"merging-cancel.tex";
  TSDocument *d = OpenAs(TSAutosavingDocument.class, name, bytes, L1);
  [[NSDocumentController sharedDocumentController] addDocument:d];
  Check([[NSFileCoordinator filePresenters] containsObject:d], @"merging writer: the document presents its file");
  [d->_textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"typed "];
  [d updateChangeCount:NSChangeDone];
  __block NSTask *writer = nil;
  __block BOOL asked = NO;
  gPresenterSaveRequests = 0;
  // While the unsaved changes sheet is open, the writer starts; the sheet is answered once the document was asked to save.
  gReadyToAnswer = ^BOOL(TSFakeAlert *alert) {
   if (![alert.messageText isEqual:@"Reading the file again loses the changes you have not saved."]) return YES;
   if (!writer) {
    writer = Launch(@[@"write-merging", PathFor(name), @"version B\n"]);
   }
   asked = gPresenterSaveRequests > 0;
   return asked;
  };
  Choose(d, MR, discard ? @[@1, @0] : @[@1, @1]);
  gReadyToAnswer = nil;
  int status = Reap(writer, 5);
  Pump(.2);
  NSString *what = discard ? @"merging writer, Discard Changes" : @"merging writer, Cancel";
  Check(asked, [what stringByAppendingString:@": the document is asked to save"]);
  Check(gActivitiesStarted == gActivitiesEnded && !d->_choosingEncoding, [what stringByAppendingString:@": the choice ends"]);
  Check(status >= 0, [NSString stringWithFormat:@"%@: the writer ends (%d)", what, status]);
  NSData *disk = [NSData dataWithContentsOfFile:PathFor(name)];
  Check(![disk isEqual:Latin1("typed caf\xE9\n")], [what stringByAppendingString:@": the changes are not saved for the writer"]);
  if (discard)
   Check([Text(d) isEqual:[[NSString alloc] initWithData:bytes encoding:MR]] && d->_encoding == MR && !d.isDocumentEdited,
         [NSString stringWithFormat:@"%@: the file is reinterpreted (%@)", what, Text(d)]);
  else
   Check([Text(d) hasPrefix:@"typed "] && d.isDocumentEdited && d->_encoding == L1, [what stringByAppendingString:@": the changes stay"]);
  [[NSDocumentController sharedDocumentController] removeDocument:d];
 }

 // The check for characters an encoding cannot hold uses the text a save writes.
 {
  NSStringEncoding sjis = NSShiftJISStringEncoding;
  gPreferences[ptexUtfOutputEnabledKey] = @NO;
  TSDocument *k = Untitled(@"\u30A6\u3099\n", U8);
  gPreferences[AutomaticUTF8MACtoUTF8ConversionKey] = @NO;
  Check(![k sourceCanBeSavedInEncoding:sjis], @"compatibility: a combining voiced mark without modified NFC is lost in Shift JIS");
  Choose(k, sjis, @[@1]);
  Check(gAlerts.count == 1 && k->_encoding == U8, @"compatibility: without modified NFC, converting warns");
  gPreferences[AutomaticUTF8MACtoUTF8ConversionKey] = @YES;
  Check([k sourceCanBeSavedInEncoding:sjis], @"compatibility: with modified NFC it becomes one character Shift JIS has");
  Choose(k, sjis, @[]);
  Check(gAlerts.count == 0 && k->_encoding == sjis, @"compatibility: with modified NFC, converting does not warn");
  gPreferences[AutomaticUTF8MACtoUTF8ConversionKey] = @NO;
  gPreferences[ptexUtfOutputEnabledKey] = @YES;
  TSDocument *p = Untitled(@"\u65E5\u672C\u00E9\n", U8);
  [p->textView setSelectedRange:NSMakeRange(1, 1)];
  Check(![p sourceCanBeSavedInEncoding:NSASCIIStringEncoding], @"compatibility: with \\UTF output, Japanese still cannot be ASCII");
  Check([p sourceCanBeSavedInEncoding:sjis], @"compatibility: with \\UTF output, e-acute becomes a command Shift JIS holds");
  Check([Text(p) isEqual:@"\u65E5\u672C\u00E9\n"] && p->_encoding == U8 && NSEqualRanges(p->textView.selectedRange, NSMakeRange(1, 1)) &&
        !p.undoManager.canUndo, @"compatibility: the check leaves the text, selection, encoding and Undo alone");
  Choose(p, sjis, @[]);
  Check(gAlerts.count == 0 && p->_encoding == sjis, @"compatibility: with \\UTF output, converting to Shift JIS does not warn");
  Check([Saved(p) isEqual:[@"\u65E5\u672C\\UTF{00E9}%\n" dataUsingEncoding:sjis]],
        [NSString stringWithFormat:@"compatibility: saved with \\UTF output (%@)", [[NSString alloc] initWithData:Saved(p) encoding:sjis]]);
  gPreferences[AutomaticUTF8MACtoUTF8ConversionKey] = @YES;
  TSDocument *c = Untitled(@"e\u0301x", U8);
  Check([Saved(c) isEqual:[@"\\CID{201}x" dataUsingEncoding:U8]],
        [NSString stringWithFormat:@"compatibility: saving rewrites before normalizing (%@)", [[NSString alloc] initWithData:Saved(c) encoding:U8]]);
  gPreferences[AutomaticUTF8MACtoUTF8ConversionKey] = @NO;
  gPreferences[ptexUtfOutputEnabledKey] = @NO;
 }

 ReapAll();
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
        utilities = REPO / 'Sources/Utilities'
        folders = [arg for folder in sorted((REPO / 'Sources').iterdir()) if folder.is_dir() for arg in ('-I', str(folder))]
        compiled = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wno-objc-method-access', '-framework', 'Cocoa', '-framework', 'CoreText',
                                   '-I', str(REPO / 'Tests'), *folders,
                                   str(out / 'test.m'), str(REPO / 'Sources/Document/TSSourceMagicComments.m'),
                                   str(REPO / 'Sources/Document/TSFileChangeMonitor.m'),
                                   *[str(utilities / f) for f in ('NSString-CharacterConversion.m', 'NSString-Extras.m', 'NSMutableString-Extras.m')],
                                   '-o', str(out / 'test')],
                                  capture_output=True, text=True)
        if compiled.returncode:
            print(compiled.stderr[-6000:])
            raise SystemExit('compile failed')
        result = subprocess.run([str(out / 'test'), str(out / 'files')], capture_output=True, text=True, timeout=180)
        if result.returncode or (mutation and mutation not in STRESS_MUTATIONS):
            return result
        # The same program under ThreadSanitizer, in its stress mode.
        command = compiled.args[:]
        command[command.index('-o') + 1] = str(out / 'test-tsan')
        command[2:2] = ['-g', '-fsanitize=thread']
        compiled = subprocess.run(command, capture_output=True, text=True)
        if compiled.returncode:
            print(compiled.stderr[-6000:])
            raise SystemExit('compile failed (ThreadSanitizer)')
        (out / 'stress').mkdir()
        stress = subprocess.run([str(out / 'test-tsan'), str(out / 'stress'), 'stress'], capture_output=True, text=True, timeout=600,
                                env=dict(os.environ, TSAN_OPTIONS='halt_on_error=1 abort_on_error=0 exitcode=66'))
        races = 'ThreadSanitizer' in stress.stderr
        if stress.returncode or races:
            report = stress.stderr[stress.stderr.find('WARNING: ThreadSanitizer'):][:3000] if races else stress.stderr[-3000:]
            return subprocess.CompletedProcess(result.args, 1, result.stdout + stress.stdout,
                                               result.stderr + 'FAIL: stress under ThreadSanitizer\n' + report)
        return subprocess.CompletedProcess(result.args, 0, result.stdout + stress.stdout, result.stderr)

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
          'magic comment, unsaved changes, missing file), reload, rule D, coordinated and uncoordinated writers, '
          'merging writer, autosave, activity and file access counts, Change Encoding menu, Save panel, compatibility with '
          'modified NFC and \\UTF output, save requests from file coordination under ThreadSanitizer')
sys.exit(r.returncode)
