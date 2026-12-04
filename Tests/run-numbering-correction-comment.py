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

Stand-ins, and what they hide:
- TestDocument has only the two properties, the file URL and the encoding; reading a file is
  checked by the statement in dataEncoding: that hands the text to the shared reader, not by
  the whole method.
- TSEncodingSupport reads the log as UTF-8."""
from pathlib import Path
import argparse
import subprocess
import sys
import tempfile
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
# Reading a file hands its text to the same reader, and sets the correction nowhere else.
encoding_method = method(source, '- (NSStringEncoding)dataEncoding:(NSData *)theData {')
call = '    [self readNumberingCorrectionFromText: firstBytes];\n'
assert encoding_method.count(call) == 1, 'dataEncoding: reads the correction with the shared reader'
assert 'numberingCorrection' not in encoding_method.replace(call, '').replace('readNumberingCorrectionFromText', ''), \
    'dataEncoding: sets the correction only through the shared reader'
assert 'automaticCorrection' not in encoding_method, 'dataEncoding: sets the log switch only through the shared reader'
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    assert methods[0].count(old) == 1, args.mutation
    methods[0] = methods[0].replace(old, new)

program = r'''
#import <Foundation/Foundation.h>
static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
@interface TSEncodingSupport : NSObject
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding;
@end
@implementation TSEncodingSupport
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
@end
@implementation TestDocument
METHODS
@end

static NSString *folder;
// Reading a file (dataEncoding: hands its text to the reader), then the log as on opening.
static TestDocument *opened(NSString *text, NSString *log) {
    TestDocument *document = [TestDocument new];
    NSString *path = [folder stringByAppendingPathComponent: @"doc.tex"];
    [text writeToFile: path atomically: YES encoding: NSUTF8StringEncoding error: nil];
    NSString *logPath = [folder stringByAppendingPathComponent: @"doc.log"];
    [[NSFileManager defaultManager] removeItemAtPath: logPath error: nil];
    if (log)
        [log writeToFile: logPath atomically: YES encoding: NSUTF8StringEncoding error: nil];
    document.fileURL = [NSURL fileURLWithPath: path];
    document.textView = [TestTextView new];
    document.textView.string = text;
    [document readNumberingCorrectionFromText: text];
    [document checkLogFile];
    return document;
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

int main(int argc, char **argv) { @autoreleasepool {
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
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Foundation', str(temp / 'test.m'),
                    '-o', str(temp / 'test')], check=True)
    result = subprocess.run([str(temp / 'test'), str(temp)], capture_output=True, text=True)
    output = result.stdout + result.stderr
    if args.mutation:
        assert result.returncode != 0, 'mutation not detected: ' + args.mutation
        print('PASS: detected mutation ' + args.mutation + ': ' + output.strip().splitlines()[-1])
    else:
        print(output.strip())
        sys.exit(result.returncode)
