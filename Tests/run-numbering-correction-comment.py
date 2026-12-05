#!/usr/bin/env python3
"""The page numbering correction of the Preview from "% !TEX numberingCorrection = n", with the
production code and no window.

The comment in the first 20 lines of the source gives the correction, and the log
("Start of main material:") is then not used. Reading a file and Rescan Magic Comments read it
the same way:
- Reading a file took the comment only when it was the last of the first 20 lines: any later
  line turned the log back on, so a document opened again with an older log used the log.
- A comment that did not start its line ("  % !TEX numberingCorrection = 3") read past the end
  of the line and raised an exception, which stopped typesetting.
- Inserting a template read the template's comments, and set the correction of the document
  from the template; the correction is now read only when the document itself is read.

Stand-ins, and what they hide:
- TestDocument has only the two properties, the file URL and the encoding. Reading a file is
  readNumberingCorrectionFromData:, with the statement of readFromURL:ofType:error: that calls
  it checked as text; that dataEncoding: (also used for templates) and doTemplate: leave the
  correction alone is checked as text too.
- TSEncodingSupport reads the log as UTF-8 and finds the byte order mark as the app does."""
from pathlib import Path
import argparse
import subprocess
import sys
import tempfile
from mutation_outcome import broken, not_made, probe_check_failed, require_failed_check
from production_fragments import method, verify_embedded

MUTATIONS = {
    # The comment does not turn the log off.
    'log-not-turned-off': ('    self.automaticCorrection = ! found;\n', ''),
    # The first comment counts.
    'first-counts': ('        found = YES;\n', '        found = YES;\n        break;\n'),
    # The number is read from a fixed place on the line.
    'fixed-offset': ('[line substringFromIndex: NSMaxRange(parserRange)]',
                     '[line substringWithRange: NSMakeRange(parserRange.location + 29, line.length - parserRange.length)]'),
    # A comment without a number counts.
    'empty-counts': ('length] == 0)\n            continue;\n', 'length] == 0 && NO)\n            continue;\n'),
    # Spaces and tabs alone are taken as 0.
    'whitespace-only-counts': ('[NSCharacterSet whitespaceAndNewlineCharacterSet]', '[NSCharacterSet newlineCharacterSet]'),
    # A UTF-16 file is read byte by byte.
    'no-utf16': ('    if (mark == TSUTF16BigEndianByteOrderMark || mark == TSUTF16LittleEndianByteOrderMark)\n        source =',
                 '    if (NO)\n        source ='),
    # Only the first 3 lines are read.
    'three-lines': ('(linesTested < 20)', '(linesTested < 3)'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='utf-8')

signatures = ('- (void)readNumberingCorrectionFromText: (NSString *)text', '- (void)RescanMagicComments:sender',
              '- (void)checkLogFile\n')
methods = [method(source, s) for s in signatures]
fragments = [('complete method: ' + s.strip(), source, m) for s, m in zip(signatures, methods)]
signatures += ('- (void)readNumberingCorrectionFromData:(NSData *)data',)
methods.append(method(source, signatures[-1]))
fragments.append(('complete method: ' + signatures[-1], source, methods[-1]))
# Reading the document calls the reader; checking the encoding of a template does not.
read_method = method(source, '- (BOOL)readFromURL: (NSURL *)absoluteURL ofType: (NSString *)typeName error: (NSError **)outError {')
assert read_method.count('    [self readNumberingCorrectionFromData:myData];\n') == 1, 'reading the document reads the correction'
for name, text in (('dataEncoding:', method(source, '- (NSStringEncoding)dataEncoding:(NSData *)theData {')),
                   ('doTemplate:', method(source, '- (void) doTemplate: sender'))):
    assert 'umberingCorrection' not in text and 'automaticCorrection' not in text, name + ' leaves the correction alone'
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    if sum(m.count(old) for m in methods) != 1:
        not_made(args.mutation, f'{sum(m.count(old) for m in methods)} places, not 1, in the methods')
    methods[:] = [m.replace(old, new) for m in methods]

program = r'''
#import <Foundation/Foundation.h>
// As TeXShop sets it at launch (TSAppDelegate).
static NSStringEncoding NSISOLatin9StringEncoding;
static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
typedef NS_ENUM(NSInteger, TSByteOrderMark) {
    TSNoByteOrderMark = 0, TSUTF8ByteOrderMark, TSUTF16BigEndianByteOrderMark, TSUTF16LittleEndianByteOrderMark
};
@interface TSEncodingSupport : NSObject
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (TSByteOrderMark)byteOrderMarkOfData:(NSData *)data;
@end
@implementation TSEncodingSupport
+ (TSByteOrderMark)byteOrderMarkOfData:(NSData *)data
{
    const unsigned char *bytes = data.bytes;
    if (data.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) return TSUTF16BigEndianByteOrderMark;
    if (data.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) return TSUTF16LittleEndianByteOrderMark;
    return TSNoByteOrderMark;
}
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding
{ return [[NSString alloc] initWithData: data encoding: NSUTF8StringEncoding]; }
@end
@interface TestTextView : NSObject
@property (copy) NSString *string;
@end
@implementation TestTextView
@end
@interface TestDocument : NSObject {
    NSStringEncoding _encoding;
}
@property NSInteger numberingCorrection;
@property BOOL automaticCorrection;
@property (strong) NSURL *fileURL;
@property (strong) TestTextView *textView;
- (void)readNumberingCorrectionFromText: (NSString *)text;
- (void)readNumberingCorrectionFromData:(NSData *)data;
@end
@implementation TestDocument
METHODS
@end

static NSString *folder;
// Reading a file, then the log as on opening.
static TestDocument *openedData(NSString *text, NSData *data, NSString *log) {
    TestDocument *document = [TestDocument new];
    NSString *path = [folder stringByAppendingPathComponent: @"doc.tex"];
    [data writeToFile: path atomically: YES];
    NSString *logPath = [folder stringByAppendingPathComponent: @"doc.log"];
    [[NSFileManager defaultManager] removeItemAtPath: logPath error: nil];
    if (log)
        [log writeToFile: logPath atomically: YES encoding: NSUTF8StringEncoding error: nil];
    document.fileURL = [NSURL fileURLWithPath: path];
    document.textView = [TestTextView new];
    document.textView.string = text;
    [document readNumberingCorrectionFromData: [NSData dataWithContentsOfFile: path]];
    [document checkLogFile];
    return document;
}
static TestDocument *opened(NSString *text, NSString *log) {
    return openedData(text, [text dataUsingEncoding: NSUTF8StringEncoding], log);
}
static void expect(NSString *what, NSString *text, NSString *log, NSInteger correction, BOOL automatic) {
    TestDocument *document = opened(text, log);
    check(document.numberingCorrection == correction && document.automaticCorrection == automatic,
          [NSString stringWithFormat: @"%@ on opening: correction %ld, log %@ (not %ld, %@)", what, (long)correction,
           automatic ? @"used" : @"not used", (long)document.numberingCorrection, document.automaticCorrection ? @"used" : @"not used"]);
    document.numberingCorrection = 99;
    document.automaticCorrection = !automatic;
    [document RescanMagicComments: nil];
    if (automatic)
        [document checkLogFile];
    check(document.numberingCorrection == correction && document.automaticCorrection == automatic,
          [NSString stringWithFormat: @"%@ after Rescan Magic Comments: correction %ld (not %ld)", what, (long)correction, (long)document.numberingCorrection]);
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    NSSetUncaughtExceptionHandler(FailOnException);
    NSISOLatin9StringEncoding = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISOLatin9);
    folder = [NSString stringWithUTF8String: argv[1]];
    NSString *log = @"This is pdfTeX\nStart of main material: 5.\n";
    NSString *body = @"\\documentclass{book}\n\\begin{document}Hello\\end{document}\n";
    expect(@"no comment", body, log, 4, YES);
    expect(@"no comment, no log", body, nil, 0, YES);
    expect(@"comment on the first line", [@"% !TEX numberingCorrection = 3\n" stringByAppendingString: body], log, 3, NO);
    expect(@"comment on the last line", [body stringByAppendingString: @"% !TEX numberingCorrection = 3"], log, 3, NO);
    expect(@"comment of 0", [@"% !TEX numberingCorrection = 0\n" stringByAppendingString: body], log, 0, NO);
    expect(@"indented comment", [@"  % !TEX numberingCorrection = 3\n" stringByAppendingString: body], log, 3, NO);
    expect(@"comment after a tab", [@"\t% !TEX numberingCorrection = 3\n" stringByAppendingString: body], log, 3, NO);
    expect(@"comment with spaces before the number", [@"% !TEX numberingCorrection =    3  \n" stringByAppendingString: body], log, 3, NO);
    expect(@"comment without a number", [@"% !TEX numberingCorrection = \n" stringByAppendingString: body], log, 4, YES);
    expect(@"comment without a number at the end", [body stringByAppendingString: @"% !TEX numberingCorrection = "], log, 4, YES);
    expect(@"two comments: the last counts", [NSString stringWithFormat: @"%@%@%@",
           @"% !TEX numberingCorrection = 2\n", @"% !TEX numberingCorrection = 3\n", body], log, 3, NO);
    NSMutableString *long20 = [NSMutableString string];
    for (int i = 0; i < 19; i++) [long20 appendString: @"%\n"];
    expect(@"comment on line 20", [long20 stringByAppendingString: @"% !TEX numberingCorrection = 3\n"], log, 3, NO);
    expect(@"comment on line 21", [long20 stringByAppendingString: @"%\n% !TEX numberingCorrection = 3\n"], log, 4, YES);
    expect(@"Windows line ends", @"% !TEX numberingCorrection = 3\r\n\\documentclass{book}\r\n", log, 3, NO);
    expect(@"comment with only spaces and a tab", [@"% !TEX numberingCorrection =  \t \n" stringByAppendingString: body], log, 4, YES);
    expect(@"comment with only spaces after a comment of 3", [NSString stringWithFormat: @"%@%@%@",
           @"% !TEX numberingCorrection = 3\n", @"% !TEX numberingCorrection =  \t \n", body], log, 3, NO);
    // UTF-16 files are read in UTF-16, as for the other magic comments.
    NSString *text16 = [@"  % !TEX numberingCorrection = 3\n" stringByAppendingString: body];
    for (NSNumber *encoding in @[@(NSUTF16LittleEndianStringEncoding), @(NSUTF16BigEndianStringEncoding)]) {
        BOOL little = encoding.unsignedIntegerValue == NSUTF16LittleEndianStringEncoding;
        NSMutableData *data = [NSMutableData dataWithBytes: (little ? "\xFF\xFE" : "\xFE\xFF") length: 2];
        [data appendData: [text16 dataUsingEncoding: encoding.unsignedIntegerValue]];
        TestDocument *document = openedData(text16, data, log);
        check(document.numberingCorrection == 3 && !document.automaticCorrection,
              little ? @"UTF-16 little endian file: correction 3" : @"UTF-16 big endian file: correction 3");
    }
    printf("PASS: %lu checks\n", (unsigned long)checks);
    return 0;
}}
'''
program = program.replace('METHODS', '\n\n'.join(methods))
if not args.mutation:
    verify_embedded(program, fragments)
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Foundation', str(temp / 'test.m'),
                            '-o', str(temp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    result = subprocess.run([str(temp / 'test'), str(temp)], capture_output=True, text=True)
    output = result.stdout + result.stderr
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    else:
        print(output.strip())
        if result.returncode and not probe_check_failed(result):
            broken(f'the probe stopped without a failed check (status {result.returncode})')
        sys.exit(result.returncode)
