#!/usr/bin/env python3
"""TeX output reaches the console whole, however the pipe divides it.

The production -writeTexOutput:, -showConsoleOutputData: and -doTexCommand: of TSDocument
run with the output helpers of TSEncodingSupport, on a real pipe and on pieces of output of
every width from 1 to 7 bytes. They check that the console keeps waiting for output when a
whole piece is kept for the next one, that a kept piece is shown when nothing more comes,
that a UTF-8 line in a Shift JIS or EUC-JP document reads the same however it is divided,
that line breaks TeX puts inside a character are mended for LF, CRLF and CR, that the start
of a character is kept across a pause longer than the console waits, until the rest of it or
the end of the output comes, and that a backslash and a tilde typed in the console reach TeX
as 0x5C and 0x7E in every encoding and filter mode, through the production backslash filter.
It also checks that a source file is read whole in its own encoding for Sync. Nothing is
shown on screen. --mutation=NAME undoes one of these (rearm, hold, hold-all, jis, flush, cr, input,
order, pause, yen, source) and the test must then fail (hold keeps only lines of other encodings
than UTF-8, as before). A line of ISO-2022-JP output, and a line of UTF-8 output with a byte that
is not UTF-8, also after valid UTF-8 characters, read the same at every place the pipe can divide
them, at the end of the output too, and through a real pipe with short gaps."""
from pathlib import Path
import subprocess, sys, tempfile
root = Path(__file__).resolve().parents[1]
mutation = next((a.split('=', 1)[1] for a in sys.argv[1:] if a.startswith('--mutation=')), None)

def cut(text, start, end):
    a = text.index(start); return text[a:text.index(end, a)]

enc = (root/'Sources/App/TSEncodingSupport.m').read_text(encoding='latin1')
helpers = cut(enc, '// UTF-8 in which each byte that does not start or continue a valid character is replaced',
              '// The byte order mark that starts data')
japanese = cut(enc, '// Japanese encodings read the byte 0x5C', '- (BOOL)ptexUtfOutputCheck:')
doc = (root/'Sources/Document/TSDocument.m').read_text(encoding='latin1')
output = cut(doc, '// Show a piece of TeX output in the console and look in it for errors.', '// Code by Nicolas Ojeda Bar')
jobs = (root/'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin1')
command = jobs[jobs.index('- (void) doTexCommand: sender'):]
command = command[:command.index('\n}\n', command.index('- (BOOL) sendConsoleLine:')) + 3]
filters = enc[enc.index('// replace backslashes by yens'):].rstrip() + '\n'
filter_method = cut(doc, '- (NSString *)filterBackslashes:', '// The code below to handle line break algorithms')
sync = (root/'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')

def mutate(text, old, new):
    assert old in text, old; return text.replace(old, new)
if mutation == 'rearm':
    output = mutate(output, '        if ([myData length])\n            [self showConsoleOutputData: myData];\n'
                    '        // Wait for more output even when all of this piece was kept for the next one.\n        if (! atEnd)\n',
                    '        if ([myData length])\n            [self showConsoleOutputData: myData];\n        if (! atEnd && [myData length])\n')
elif mutation == 'hold':
    helpers = mutate(helpers, '\t\tif (beyondASCII)\n', '\t\tif (beyondASCII && encoding != NSUTF8StringEncoding)\n')
elif mutation == 'hold-all':
    helpers = mutate(helpers, '\t\tif (beyondASCII)\n', '\t\tif (NO)\n')
elif mutation == 'jis':
    helpers = mutate(helpers, 'if (escape && encoding == CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISO_2022_JP))', 'if (NO)')
elif mutation == 'flush':
    output = mutate(output, '[self showConsoleOutputData: [kept subdataWithRange: NSMakeRange(0, kept.length - unfinished)]];', ';')
elif mutation == 'pause':
    output = mutate(output, 'NSUInteger unfinished = [TSEncodingSupport lengthOfUnfinishedCharacterAtEndOfData: kept encoding: self->_encoding];',
                    'NSUInteger unfinished = 0;')
elif mutation == 'yen':
    command = mutate(command, '(g_shouldFilter == kMacJapaneseFilterMode ? filterYenToBackslash(command) : command)', 'command')
elif mutation == 'source':
    helpers = mutate(helpers, '+ (NSString *)stringForSourceData:(NSData *)data encoding:(NSStringEncoding)encoding\n{\n',
                     '+ (NSString *)stringForSourceData:(NSData *)data encoding:(NSStringEncoding)encoding\n{\n\treturn [self displayStringForData:data encoding:encoding];\n')
elif mutation == 'cr':
    helpers = mutate(helpers, "if (b[i] == '\\r') {", "if (NO) {")
elif mutation == 'input':
    command = mutate(command, '[[TSEncodingSupport sharedInstance] dataForText: (g_shouldFilter == kMacJapaneseFilterMode ? filterYenToBackslash(command) : command)\n\t\tencoding: (_encoding == NSUnicodeStringEncoding ? NSUTF8StringEncoding : _encoding) byteOrderMark: TSNoByteOrderMark]',
                     '[filterYenToBackslash(command) dataUsingEncoding: (_encoding == NSUnicodeStringEncoding ? NSUTF8StringEncoding : _encoding) allowLossyConversion:YES]')
elif mutation == 'order':
    helpers = mutate(helpers, '\tif ((text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding]))\n\t\treturn text;\n',
                     '\tif ((text = [[NSString alloc] initWithBytes:bytes length:length encoding:encoding]))\n\t\treturn text;\n')
elif mutation:
    raise SystemExit('unknown mutation ' + mutation)

program = r'''
#import <Cocoa/Cocoa.h>
// The console helper of TSConsoleOutput.h, reduced to the probe's text calls.
#define TSAppendConsoleOutput(view, text, color) do { [(view) replaceCharactersInRange:[(view) selectedRange] withString:(text)]; if (color) [(view) setTextColor:(color) range:NSMakeRange(0, 0)]; } while (0)
#define NUMBEROFERRORS 20
// The wait detector (run-console-wait-detector.py) only hears the output here.
@interface TSConsoleWaitDetector : NSObject
@property NSMutableString *heard;
- (void)receiveOutput:(NSString *)text;
- (void)inputSent;
@end
@implementation TSConsoleWaitDetector
- (void)receiveOutput:(NSString *)text { if (!self.heard) self.heard = [NSMutableString string]; [self.heard appendString:text]; }
- (void)inputSent { }
@end
typedef enum { kNoFilterMode = 0, kMacJapaneseFilterMode = 1, kOtherJapaneseFilterMode = 2 } TSFilterMode;
static TSFilterMode g_shouldFilter = kNoFilterMode;
typedef enum { TSNoByteOrderMark = 0, TSUTF8ByteOrderMark, TSUTF16BigEndianByteOrderMark, TSUTF16LittleEndianByteOrderMark } TSByteOrderMark;
@interface FakeDefaults : NSObject
- (BOOL)boolForKey:(NSString *)key;
@end
@implementation FakeDefaults
- (BOOL)boolForKey:(NSString *)key { return NO; }
@end
#define SUD ((FakeDefaults *)[FakeDefaults new])
#define RedConsoleAfterErrorKey @"RedConsoleAfterError"
@interface TSEncodingSupport : NSObject
+ (instancetype)sharedInstance;
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (NSUInteger)lengthOfIncompleteCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (NSUInteger)lengthOfUnfinishedCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (NSString *)stringForSourceData:(NSData *)data encoding:(NSStringEncoding)encoding;
- (NSData *)dataForText:(NSString *)text encoding:(NSStringEncoding)encoding byteOrderMark:(TSByteOrderMark)mark;
@end
static NSString *yenString = @"\u00a5";
NSMutableString *filterBackslashToYen(NSString *aString);
NSMutableString *filterYenToBackslash(NSString *aString);
@implementation TSEncodingSupport
+ (instancetype)sharedInstance { static TSEncodingSupport *s; if (! s) s = [self new]; return s; }
HELPERS
JAPANESE
@end
FILTERS
@interface FakeHandle : NSObject
@property NSData *nextData;
@property NSUInteger arms;
@property NSMutableData *written;
@end
@implementation FakeHandle
- (void)waitForDataInBackgroundAndNotify { self.arms++; }
- (void)writeData:(NSData *)data { if (! self.written) self.written = [NSMutableData data]; [self.written appendData:data]; }
- (BOOL)writeData:(NSData *)data error:(NSError **)error { [self writeData:data]; return YES; }
@end
// The input writer of TSConsoleOutput.h, reduced to the fake handle.
static BOOL TSWriteConsoleInput(FakeHandle *handle, NSData *data, NSError **error) { return [handle writeData:data error:error]; }
@interface FakeHandle (Unused)
@end
@interface FakeText : NSObject
@property NSMutableString *text;
@property NSString *stringValue;
@end
@implementation FakeText
- (instancetype)init { if ((self = [super init])) _text = [NSMutableString new]; return self; }
- (NSRange)selectedRange { return NSMakeRange(_text.length, 0); }
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)s { [_text appendString:s]; }
- (void)scrollRangeToVisible:(NSRange)r {}
- (void)setTextColor:(NSColor *)c range:(NSRange)r {}
@end
@interface Probe : NSObject {
@public
    dispatch_queue_t process_queue;
    NSData *_consoleCarry;
    id _consoleCarryHandle;
    NSUInteger _consoleCarryGeneration;
    NSStringEncoding _encoding;
    BOOL makeError, typesetStart, consoleCleanStart;
    NSInteger errorNumber, errorLine[NUMBEROFERRORS];
    NSString *errorText[NUMBEROFERRORS], *errorLinePath[NUMBEROFERRORS];
    NSWindow *outputWindow;
    NSTextView *outputText;
    NSTextField *texCommand;
}
@property id readHandle, texloganalyserHandle, inputPipe;
@property FakeHandle *writeHandle;
@property TSConsoleWaitDetector *consoleWaitDetector;
@property NSTextView *logTextView;
@property BOOL automaticCorrection;
@property NSInteger numberingCorrection;
@end
@implementation Probe
- (NSData *)availableDataOrError:(id)h { return [h isKindOfClass:[FakeHandle class]] ? [(FakeHandle *)h nextData] : [(NSFileHandle *)h availableData]; }
FILTERMETHOD
OUTPUT
COMMAND
@end
static int failures = 0;
static void check(BOOL ok, NSString *what) { printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String); failures += ! ok; }
static NSData *B(const char *b) { return [NSData dataWithBytes:b length:strlen(b)]; }
static NSStringEncoding CF(CFStringEncoding e) { return CFStringConvertEncodingToNSStringEncoding(e); }
static Probe *P(NSStringEncoding e) {
    Probe *p = [Probe new]; p->_encoding = e; p->process_queue = dispatch_queue_create("console", DISPATCH_QUEUE_SERIAL);
    p->outputText = (id)[FakeText new]; p->consoleCleanStart = YES; return p;
}
static NSString *shown(Probe *p) { return [(FakeText *)(id)p->outputText text]; }
static void run(double seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (until.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static void drain(Probe *p) {
    __block BOOL done = NO;
    dispatch_async(p->process_queue, ^{ dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); });
    while (! done) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]];
}
static void feed(Probe *p, FakeHandle *h, NSData *d) {
    h.nextData = d; p.readHandle = h;
    [p writeTexOutput:[NSNotification notificationWithName:@"output" object:h]];
    drain(p);
}
// The console text for output given in pieces of width bytes, then the end of the output.
static NSString *pieces(NSStringEncoding e, NSData *whole, NSUInteger width) {
    Probe *p = P(e); FakeHandle *h = [FakeHandle new];
    for (NSUInteger i = 0; i < whole.length; i += width)
        feed(p, h, [whole subdataWithRange:NSMakeRange(i, MIN(width, whole.length - i))]);
    feed(p, h, [NSData data]);
    return shown(p);
}
// A real pipe: bytes written in steps, with pauses, read through the notifications TeXShop uses.
static Probe *throughPipe(NSStringEncoding e, NSArray<NSData *> *steps, double pause, BOOL close) {
    Probe *p = P(e); NSPipe *pipe = [NSPipe pipe]; p.readHandle = pipe.fileHandleForReading;
    [[NSNotificationCenter defaultCenter] addObserver:p selector:@selector(writeTexOutput:) name:NSFileHandleDataAvailableNotification object:p.readHandle];
    [p.readHandle waitForDataInBackgroundAndNotify];
    for (NSData *d in steps) { [pipe.fileHandleForWriting writeData:d]; run(pause); }
    if (close) { [pipe.fileHandleForWriting closeFile]; run(pause); }
    drain(p);
    [[NSNotificationCenter defaultCenter] removeObserver:p];
    return p;
}
int main(int argc, char **argv) { @autoreleasepool {
    NSStringEncoding utf8 = NSUTF8StringEncoding, sjis = CF(kCFStringEncodingDOSJapanese), euc = NSJapaneseEUCStringEncoding;
    // The console keeps waiting for output when all of a piece is kept for the next one.
    Probe *p = throughPipe(utf8, @[B("\xE3"), B("\x81\x82\n")], 0.1, YES);
    check([shown(p) isEqualToString:@"\u3042\n"] && p->_consoleCarry.length == 0, @"real pipe: E3, then 81 82 LF and the end, shows the character once");
    p = throughPipe(utf8, @[B("ok \xE3"), B("\x81"), B("\x82 done\n")], 0.1, YES);
    check([shown(p) isEqualToString:@"ok \u3042 done\n"], @"real pipe: a character in three pieces after ASCII");
    p = P(utf8); FakeHandle *h = [FakeHandle new]; feed(p, h, B("\xE3"));
    check(h.arms == 1 && p->_consoleCarry.length == 1, @"a piece kept whole still waits for more output");
    // What is kept is shown when nothing more comes, as when TeX waits for input.
    NSData *prompt = [@"\u65e5\u672c\u8a9e\u306e\u5165\u529b: " dataUsingEncoding:utf8];
    p = throughPipe(sjis, @[prompt], 0.6, NO);
    check([shown(p) isEqualToString:@"\u65e5\u672c\u8a9e\u306e\u5165\u529b: "] && p->_consoleCarry.length == 0, @"a Japanese line without a line break is shown after a pause");
    p = throughPipe(utf8, @[B("? ")], 0.1, NO);
    check([shown(p) isEqualToString:@"? "], @"TeX's prompt is shown at once");
    // A character divided by a pause longer than the console waits still reads whole.
    struct { NSStringEncoding doc; NSArray *steps; NSString *expected; const char *name; } slow[] = {
        {utf8, @[B("\xC3"), B("\xA9\n")], @"\u00e9\n", "a two-byte character"},
        {utf8, @[B("\xE3"), B("\x81\x82\n")], @"\u3042\n", "a three-byte character"},
        {utf8, @[B("\xE3\x81"), B("\x82\n")], @"\u3042\n", "a three-byte character after two bytes"},
        {utf8, @[B("\xF0\x9D"), B("\x91\xA5\n")], @"\U0001d465\n", "a four-byte character"},
        {utf8, @[B("ok \xE6\r\n"), B("\x97\xA5\n")], @"ok \r\n\u65e5\n", "a character TeX broke by CRLF"},
        {utf8, @[B("ok \xE6\n\x97"), B("\xA5\n")], @"ok \n\u65e5\n", "a character TeX broke by LF, divided after the break"},
        {sjis, @[B("\xE6"), B("\x97\xA5\n")], @"\u65e5\n", "UTF-8 in a Shift JIS document"},
    };
    for (size_t i = 0; i < sizeof(slow) / sizeof(slow[0]); i++) {
        p = throughPipe(slow[i].doc, slow[i].steps, 0.45, YES);
        check([shown(p) isEqualToString:slow[i].expected] && p->_consoleCarry.length == 0,
              [NSString stringWithFormat:@"%s survives a pause of 0.45 seconds", slow[i].name]);
    }
    p = throughPipe(sjis, @[[@"\u65e5\u672c\u8a9e\u306e\u5165\u529b" dataUsingEncoding:utf8], B("\xE3"), B("\x81\x82: ")], 0.45, NO);
    check([shown(p) isEqualToString:@"\u65e5\u672c\u8a9e\u306e\u5165\u529b\u3042: "], @"a Japanese prompt is shown while it waits, and a character divided by a pause in it reads whole");
    p = throughPipe(utf8, @[B("a\xE3")], 0.45, NO);
    check([shown(p) isEqualToString:@"a"] && p->_consoleCarry.length == 1, @"the start of a character is still kept after a pause");
    p = throughPipe(utf8, @[B("a\xE3")], 0.45, YES);
    check(shown(p).length == 2 && [shown(p) hasPrefix:@"a"] && p->_consoleCarry.length == 0, @"what is still kept is shown once when the output ends");
    p = P(utf8); h = [FakeHandle new]; feed(p, h, B("\xE3")); run(0.45);
    FakeHandle *next = [FakeHandle new]; feed(p, next, B("x\n"));
    check([shown(p) isEqualToString:@"x\n"], @"what is kept from one job is not shown with the next");
    // A source file is read whole in its own encoding for Sync, unlike output.
    NSString *source = @"\u65e5\u672c\u8a9e\\section{x}\n";
    NSMutableData *utf16 = [B("\xFF\xFE") mutableCopy]; [utf16 appendData:[source dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
    check([[TSEncodingSupport stringForSourceData:utf16 encoding:NSUnicodeStringEncoding] isEqualToString:source], @"a UTF-16 source is read in UTF-16");
    check([[TSEncodingSupport stringForSourceData:B("\xC2\xA2\n") encoding:euc] isEqualToString:@"\u8535\n"], @"an EUC-JP source that is also UTF-8 is read in EUC-JP");
    check([[TSEncodingSupport stringForSourceData:[@"\u9b31\n" dataUsingEncoding:sjis] encoding:sjis] isEqualToString:@"\u9b31\n"], @"a Shift JIS source that is also UTF-8 is read in Shift JIS");
    check([[TSEncodingSupport stringForSourceData:[source dataUsingEncoding:utf8] encoding:euc] isEqualToString:source], @"a UTF-8 source that is not EUC-JP is read in UTF-8");
    check(SYNCREADS, @"Sync reads source files with the source reader");
    // A line reads the same however the output is divided.
    NSString *mixed = @"\u65e5\u672c\u8a9e\n\u3042\u3044\u3046\nl.3 \u5b8c\u74a7\u306a\u725b\u4e3c\n? ";
    struct { NSStringEncoding doc; NSData *data; const char *name; } outputs[] = {
        {sjis, [mixed dataUsingEncoding:utf8], "UTF-8 output, Shift JIS document"},
        {euc, [mixed dataUsingEncoding:utf8], "UTF-8 output, EUC-JP document"},
        {sjis, [mixed dataUsingEncoding:sjis], "Shift JIS output, Shift JIS document"},
        {euc, [mixed dataUsingEncoding:euc], "EUC-JP output, EUC-JP document"},
        {utf8, [mixed dataUsingEncoding:utf8], "UTF-8 output, UTF-8 document"},
        {NSUnicodeStringEncoding, [mixed dataUsingEncoding:utf8], "UTF-8 output, UTF-16 document"},
    };
    for (size_t i = 0; i < sizeof(outputs) / sizeof(outputs[0]); i++) {
        NSString *once = pieces(outputs[i].doc, outputs[i].data, outputs[i].data.length);
        BOOL same = YES;
        for (NSUInteger w = 1; w <= 7; w++) same = same && [pieces(outputs[i].doc, outputs[i].data, w) isEqualToString:once];
        check(same && [once isEqualToString:mixed], [NSString stringWithFormat:@"%s: right, and the same in pieces of 1 to 7 bytes", outputs[i].name]);
    }
    // Output divided in two at every byte reads as the whole: ISO-2022-JP output, whose escape
    // sequences start the Japanese characters, and a UTF-8 line with a byte that is not UTF-8.
    NSStringEncoding jis = CF(kCFStringEncodingISO_2022_JP);
    NSMutableData *broken = [B("abc\xFF") mutableCopy]; [broken appendData:[@"def\u65e5\u672c\nnext\n" dataUsingEncoding:utf8]];
    struct { NSStringEncoding doc; NSData *data; const char *name; } divided[] = {
        {jis, [@"! \u672a\u5b9a\u7fa9\u306e\u30b3\u30de\u30f3\u30c9\nl.1 \u6f22\u5b57\n? " dataUsingEncoding:jis], "ISO-2022-JP output, ISO-2022-JP document"},
        {utf8, broken, "UTF-8 output with a byte that is not UTF-8, UTF-8 document"},
        {utf8, B("\xE6\x97\xA5\xFF\nnext\n"), "UTF-8 output, a character before a byte that is not UTF-8"},
        {utf8, B("ok\n\xE6\x97\xA5\xFF\xFE end\n\xE6\x97\xA5 \xC3\xA9\xFF"), "UTF-8 output, two bytes that are not UTF-8, and the end without a line break"},
        {sjis, B("\x93\xfa\x96\x7b\xFF\n? "), "Shift JIS output with a byte that is not Shift JIS"},
    };
    for (size_t i = 0; i < sizeof(divided) / sizeof(divided[0]); i++) {
        NSData *whole = divided[i].data;
        NSString *once = pieces(divided[i].doc, whole, whole.length);
        NSMutableArray *differ = [NSMutableArray array];
        for (NSUInteger cut = 1; cut < whole.length; cut++) {
            Probe *two = P(divided[i].doc); FakeHandle *pipe = [FakeHandle new];
            feed(two, pipe, [whole subdataWithRange:NSMakeRange(0, cut)]);
            feed(two, pipe, [whole subdataWithRange:NSMakeRange(cut, whole.length - cut)]);
            feed(two, pipe, [NSData data]);
            if (! [shown(two) isEqualToString:once]) [differ addObject:@(cut)];
        }
        for (NSUInteger w = 1; w <= 7; w++)
            if (! [pieces(divided[i].doc, whole, w) isEqualToString:once]) [differ addObject:[NSString stringWithFormat:@"width %lu", (unsigned long)w]];
        BOOL right = i == 0 ? [once isEqualToString:@"! \u672a\u5b9a\u7fa9\u306e\u30b3\u30de\u30f3\u30c9\nl.1 \u6f22\u5b57\n? "]
            : i == 1 ? [once isEqualToString:@"abc\ufffddef\u65e5\u672c\nnext\n"]
            : i == 2 ? [once isEqualToString:@"\u65e5\ufffd\nnext\n"]
            : i == 3 ? [once isEqualToString:[TSEncodingSupport displayStringForData:whole encoding:utf8]] && [once hasPrefix:@"ok\n"]
            : [once isEqualToString:[TSEncodingSupport displayStringForData:whole encoding:sjis]];
        check(right && differ.count == 0, [NSString stringWithFormat:@"%s: right, and the same divided at every byte (differs at %@)", divided[i].name, [differ componentsJoinedByString:@","]]);
    }
    // Through a real pipe, with gaps shorter than the console waits: a valid character, then a byte that is not
    // UTF-8, reads as when it all comes at once.
    p = throughPipe(utf8, @[B("\xE6\x97\xA5"), B("\xFF\n")], 0.02, YES);
    check([shown(p) isEqualToString:[TSEncodingSupport displayStringForData:B("\xE6\x97\xA5\xFF\n") encoding:utf8]] && [shown(p) isEqualToString:@"\u65e5\ufffd\n"],
          @"real pipe: a character, 20 ms, then a byte that is not UTF-8 reads as a whole");
    p = throughPipe(utf8, @[B("\xE6\x97\xA5"), B("\xFF\xFF\n")], 0.02, YES);
    check([shown(p) isEqualToString:[TSEncodingSupport displayStringForData:B("\xE6\x97\xA5\xFF\xFF\n") encoding:utf8]],
          @"real pipe: a character, 20 ms, then two bytes that are not UTF-8 read as a whole");
    // A Japanese prompt of a UTF-8 document waiting for input is still shown.
    p = throughPipe(utf8, @[[@"\u5165\u529b: " dataUsingEncoding:utf8]], 0.6, NO);
    check([shown(p) isEqualToString:@"\u5165\u529b: "] && p->_consoleCarry.length == 0, @"a Japanese prompt of a UTF-8 document is shown after a pause");
    // A Shift JIS line that also reads as UTF-8 keeps reading as Shift JIS in a Shift JIS document.
    NSData *both = [@"\u9b31" dataUsingEncoding:sjis];
    check([[TSEncodingSupport displayStringForData:both encoding:sjis] isEqualToString:@"\u9b31"], @"output all in the document's encoding is shown as before");
    // Line breaks TeX puts inside a character, for each kind of line break.
    NSArray *breaks = @[@"\n", @"\r\n", @"\r"], *breakNames = @[@"LF", @"CRLF", @"CR"];
    for (NSUInteger n = 0; n < breaks.count; n++) {
        NSString *br = breaks[n];
        NSMutableData *d = [B("x\xE6") mutableCopy]; [d appendData:[br dataUsingEncoding:utf8]]; [d appendData:B("\x97\xA5y")];
        NSString *expected = [NSString stringWithFormat:@"x%@\u65e5y", br];
        BOOL ok = [[TSEncodingSupport displayStringForData:d encoding:utf8] isEqualToString:expected];
        for (NSUInteger w = 1; w <= 7; w++) ok = ok && [pieces(utf8, d, w) isEqualToString:expected];
        check(ok, [NSString stringWithFormat:@"a character broken by %@ is mended, in any pieces", breakNames[n]]);
    }
    NSMutableData *crLines = [[@"\u65e5\u672c\r" dataUsingEncoding:utf8] mutableCopy];
    [crLines appendData:B("caf\xE9\r")]; [crLines appendData:[@"\u65e5\u672c" dataUsingEncoding:utf8]];
    check([[TSEncodingSupport displayStringForData:crLines encoding:utf8] isEqualToString:@"\u65e5\u672c\rcaf\u00e9\r\u65e5\u672c"], @"lines ended by CR are read one by one");
    // A backslash and a tilde typed in the console reach TeX as 0x5C and 0x7E.
    struct { NSStringEncoding doc; const char *name; } docs[] = {
        {CF(kCFStringEncodingMacJapanese), "Mac Japanese"}, {CF(kCFStringEncodingShiftJIS_X0213_00), "Shift JIS X0213"},
        {sjis, "Windows Shift JIS"}, {euc, "EUC-JP"}, {CF(kCFStringEncodingISO_2022_JP), "ISO-2022-JP"},
        {utf8, "UTF-8"}, {NSUnicodeStringEncoding, "UTF-16"},
    };
    for (size_t i = 0; i < sizeof(docs) / sizeof(docs[0]); i++)
        for (int filter = 0; filter <= 1; filter++)
            for (int yen = 0; yen <= 1; yen++) {
                // A yen sign typed in a Unicode document is a yen sign, except in yen mode.
                if (yen && ! filter && (docs[i].doc == utf8 || docs[i].doc == NSUnicodeStringEncoding))
                    continue;
                g_shouldFilter = filter ? kMacJapaneseFilterMode : kNoFilterMode;
                Probe *c = P(docs[i].doc); FakeHandle *w = [FakeHandle new]; FakeText *field = [FakeText new];
                field.stringValue = yen ? @"\u00a5relax~" : @"\\relax~";
                c->typesetStart = YES; c.inputPipe = w; c.writeHandle = w; c->texCommand = (id)field;
                [c doTexCommand:nil];
                BOOL ok = [w.written isEqualToData:B("\\relax~\n")];
                check(ok, [NSString stringWithFormat:@"console input in %s (%s, typed %s) is 5C ... 7E", docs[i].name,
                               filter ? "yen mode" : "backslash mode", yen ? "yen" : "backslash"]);
            }
    // The wait detector hears all of TeX's output, however it is divided, and the errors of
    // a run are still counted up to NUMBEROFERRORS: the 20th and 21st prompts reach it too.
    g_shouldFilter = kNoFilterMode;
    NSData *errorPrompt = B("! Undefined control sequence.\nl.7 \\foo\n? ");
    for (NSUInteger width = 1; width <= 7; width++) {
        Probe *e = P(utf8); FakeHandle *eh = [FakeHandle new];
        e.consoleWaitDetector = [TSConsoleWaitDetector new];
        e->makeError = YES; e->errorNumber = 19;
        for (NSUInteger i = 0; i < errorPrompt.length; i += width)
            feed(e, eh, [errorPrompt subdataWithRange:NSMakeRange(i, MIN(width, errorPrompt.length - i))]);
        run(0.4); drain(e);
        check([e.consoleWaitDetector.heard isEqualToString:shown(e)] && [e.consoleWaitDetector.heard hasSuffix:@"\n? "],
              [NSString stringWithFormat:@"the detector hears the output in pieces of %lu bytes", (unsigned long)width]);
    }
    Probe *e = P(utf8); FakeHandle *eh = [FakeHandle new];
    e.consoleWaitDetector = [TSConsoleWaitDetector new];
    e->makeError = YES; e->errorNumber = 19;
    feed(e, eh, errorPrompt);
    check(e->errorNumber == 20 && e->errorLine[19] == 7 && [e->errorText[19] hasPrefix:@"\\foo"], @"the 20th error is recorded");
    feed(e, eh, B("! Undefined control sequence.\nl.9 \\bar\n? "));
    check(e->errorNumber == 20 && e->errorLine[19] == 7, @"the 21st error is not recorded");
    check([e.consoleWaitDetector.heard hasSuffix:@"l.9 \\bar\n? "], @"the 21st prompt reaches the detector");
    return failures ? 1 : 0;
}}
'''
program = program.replace('HELPERS', helpers).replace('JAPANESE', japanese).replace('OUTPUT', output).replace('COMMAND', command).replace('FILTERMETHOD', filter_method).replace('SYNCREADS', 'YES' if 'stringForSourceData:myData encoding:theEncoding' in sync else 'NO').replace('FILTERS', filters)
with tempfile.TemporaryDirectory(prefix='texshop-console-output-') as folder:
    p = Path(folder); (p/'test.m').write_text(program, encoding='latin1')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', str(p/'test.m'), '-o', str(p/'test')], check=True)
    r = subprocess.run([str(p/'test')], timeout=120)
    if r.returncode:
        raise SystemExit('FAIL: TeX output or console input is divided or converted wrongly')
    print('PASS: TeX output reaches the console whole however it is divided, and console input keeps 0x5C and 0x7E, and sources are read in their encoding')
