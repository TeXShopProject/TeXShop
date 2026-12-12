#!/usr/bin/env python3
"""What a typesetting task prints last reaches the console, also when the task ends at once.

After an answer in the console, as s, x or an empty line at the ? of TeX, TeX writes the rest of its
output in one go and quits. The handler TeXShop gives every console task for its end used to read the
task's output to its end on its own thread, and so took that output away from the console: the console
stopped at "? s", as if Return had done nothing (5.58 to 6.00 RC6).

The production termination handler of startTask: and the production reading of the console output in
writeTexOutput: (with availableDataOrError:) run against real processes: shell scripts that answer a
line and then print 2000 lines and quit, on standard output and on standard error, with a status of 0
and of 3, with the logs of a failure off and on, three times each; a script whose background child keeps
the output open; and TeX (pdftex) stopped at an undefined control sequence and answered with s, x, an
empty line and i. For the scripts the main thread is kept busy until the task has quit, as the app's
main thread may be, so that the console reads all of the answer's output after the task has ended.
Checks: nothing after the prompt was read before the end; afterwards the console shows exactly what
the script printed; TeX's last lines are shown; the end of the task is reported at once also while a
background child keeps the output open. The text is ASCII (run-console-output.py covers characters
split between pieces). No window is made and no TeXShop setting is read. --mutation=NAME undoes one
part, and the test must then fail."""
from pathlib import Path
import argparse, os, subprocess, tempfile
from source_tree import include_args

MUTATIONS = ['read-at-exit', 'read-stderr-at-exit', 'no-rearm', 'read-at-exit-child-only']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]


def cut(text, start, end, include_end=False):
    a = text.index(start)
    b = text.index(end, a + len(start))
    return text[a:b + (len(end) if include_end else 0)]


def mutate(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new, 1)


jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='latin-1')
doc = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin-1')
start_task = cut(jobs, '- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args '
                       'inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine usersOwnCommand: (BOOL)usersOwnCommand environment:', '\n}\n')
handler = cut(start_task, '    task.terminationHandler = ^(NSTask *myTask){', '\n    };\n', include_end=True)
available = cut(doc, '-(NSData *) availableDataOrError: (NSFileHandle *)file {', '\n}\n', include_end=True)
write_output = cut(doc, '- (void) writeTexOutput: (NSNotification *)aNotification', '\n}\n')
branch = cut(write_output, '    if (myFileHandle == self.readHandle) {', '    else if (myFileHandle == self.texloganalyserHandle) {')
assert 'readDataToEndOfFile' not in handler

m = args.mutation
if m == 'read-at-exit':
    # The handler of 5.58 to 6.00 RC6.
    handler = mutate(handler, 'task.terminationHandler = ^(NSTask *myTask){\n',
                     'task.terminationHandler = ^(NSTask *myTask){\n'
                     '        id stdoutData = [[myTask.standardOutput fileHandleForReading] readDataToEndOfFile];\n'
                     '        id stderrData = [[myTask.standardError fileHandleForReading] readDataToEndOfFile];\n'
                     '        (void)stdoutData; (void)stderrData;\n')
elif m == 'read-stderr-at-exit':
    handler = mutate(handler, 'task.terminationHandler = ^(NSTask *myTask){\n',
                     'task.terminationHandler = ^(NSTask *myTask){\n'
                     '        (void)[[myTask.standardError fileHandleForReading] readDataToEndOfFile];\n')
elif m == 'read-at-exit-child-only':
    # The handler of 5.58 to 6.00 RC6, met only by the script whose background child keeps the output open.
    handler = mutate(handler, 'task.terminationHandler = ^(NSTask *myTask){\n',
                     'task.terminationHandler = ^(NSTask *myTask){\n'
                     '        if ([myTask.arguments.lastObject containsString:@"sleep 4 &"])\n'
                     '            (void)[[myTask.standardOutput fileHandleForReading] readDataToEndOfFile];\n')
elif m == 'no-rearm':
    branch = mutate(branch, '        if (! atEnd)\n            [self.readHandle waitForDataInBackgroundAndNotify];', '')

program = r'''
#import <Cocoa/Cocoa.h>
#import "TSConsoleOutput.h"

static BOOL DisplayLogs = NO;
static int failures;
static void check(BOOL ok, NSString *what) {
    if (!ok) {
        failures++;
        fprintf(stderr, "FAIL: %s\n", what.UTF8String);
        // A mutation is caught at its first failure; the waits after it would only time out.
        if (getenv("TS_STOP_AT_FAILURE")) exit(1);
    }
}

// UTF-8 output of ASCII text never ends inside a character.
@interface TSEncodingSupport : NSObject
+ (NSUInteger)lengthOfIncompleteCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (NSUInteger)lengthOfUnfinishedCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
@end
@implementation TSEncodingSupport
+ (NSUInteger)lengthOfIncompleteCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding { return 0; }
+ (NSUInteger)lengthOfUnfinishedCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding { return 0; }
@end

// The console side of TSDocument: the production end handler and output reading.
@interface Probe : NSObject {
@public
    BOOL doAbort;
    NSStringEncoding _encoding;
    NSData *_consoleCarry;
    NSFileHandle *_consoleCarryHandle;
    NSUInteger _consoleCarryGeneration;
}
@property (retain) NSPipe *outputPipe, *inputPipe;
@property (retain) NSFileHandle *readHandle, *writeHandle, *texloganalyserHandle;
@property (strong) NSTask *task;
@property (strong) NSMutableString *shown;
@property BOOL ended;
@end

@implementation Probe
AVAILABLE
- (void)showConsoleOutputData:(NSData *)myData
{
    [self.shown appendString:[[NSString alloc] initWithData:myData encoding:NSUTF8StringEncoding] ?: @"<undecodable>"];
}
- (void) writeTexOutput: (NSNotification *)aNotification
{
    NSFileHandle *myFileHandle = [aNotification object];
BRANCH
}
- (void)checkATaskStatusFromTerminationRoutine:(NSTask *)task
{
    self.ended = YES;
}
- (void)launch:(NSString *)path arguments:(NSArray *)arguments directory:(NSString *)directory
{
    _encoding = NSUTF8StringEncoding;
    self.shown = [NSMutableString string];
    self.outputPipe = [NSPipe pipe];
    self.readHandle = self.outputPipe.fileHandleForReading;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(writeTexOutput:)
                                                 name:NSFileHandleDataAvailableNotification object:nil];
    [self.readHandle waitForDataInBackgroundAndNotify];
    self.inputPipe = [NSPipe pipe];
    self.writeHandle = self.inputPipe.fileHandleForWriting;
    NSTask *task = [NSTask new];
    self.task = task;
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    task.currentDirectoryURL = [NSURL fileURLWithPath:directory];
    task.environment = @{@"PATH": [NSString stringWithFormat:@"%s:/usr/bin:/bin", TEXBIN],
                         @"HOME": NSProcessInfo.processInfo.environment[@"HOME"],
                         @"TMPDIR": NSTemporaryDirectory()};
    task.standardOutput = self.outputPipe;
    task.standardError = self.outputPipe;
    task.standardInput = self.inputPipe;
HANDLER
    NSError *error = nil;
    check([task launchAndReturnError:&error], @"task launched");
}
- (void)send:(NSString *)line
{
    NSError *error = nil;
    check(TSWriteConsoleInput(self.writeHandle, [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding], &error),
          @"line written to the task");
}
- (void)finish
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.task.isRunning) [self.task terminate];
    [self.writeHandle closeFile];
}
@end

static BOOL waitFor(NSTimeInterval seconds, BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    return done();
}

static NSString *directory(void) {
    NSString *d = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
    return d;
}

// A script waits at a prompt, reads the answer and prints a burst on its standard output or error, then quits.
static void burst(NSString *name, NSString *stream, int status, int round) {
    NSString *script = [NSString stringWithFormat:
        @"printf '? '; IFS= read -r l; { printf 'got:[%%s]\\n' \"$l\"; i=0; while [ $i -lt 2000 ]; do "
        @"echo \"line $i\"; i=$((i+1)); done; echo END-OF-OUTPUT; } %@; exit %d", stream, status];
    Probe *p = [Probe new];
    [p launch:@"/bin/sh" arguments:@[@"-c", script] directory:directory()];
    NSString *what = [NSString stringWithFormat:@"%@ (round %d)", name, round];
    check(waitFor(5, ^BOOL{ return [p.shown containsString:@"? "]; }), [what stringByAppendingString:@": prompt shown"]);
    [p send:@"s"];
    // The main thread is busy until the script has printed and quit, so that the console reads
    // all of the output after the task has ended.
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while (p.task.isRunning && limit.timeIntervalSinceNow > 0)
        [NSThread sleepForTimeInterval:0.01];
    check(!p.task.isRunning, [what stringByAppendingString:@": the task has ended before the console reads"]);
    check([p.shown isEqualToString:@"? "], [what stringByAppendingFormat:@": nothing after the prompt was shown before the task ended (%lu characters)", (unsigned long)p.shown.length]);
    check(waitFor(10, ^BOOL{ return p.ended && [p.shown containsString:@"END-OF-OUTPUT"]; }),
          [what stringByAppendingFormat:@": the output after the answer reaches the console (%lu characters shown)", (unsigned long)p.shown.length]);
    // Everything the script printed, each line once and in order.
    NSMutableString *expected = [NSMutableString stringWithString:@"? got:[s]\n"];
    for (int i = 0; i < 2000; i++)
        [expected appendFormat:@"line %d\n", i];
    [expected appendString:@"END-OF-OUTPUT\n"];
    check(waitFor(5, ^BOOL{ return [p.shown isEqualToString:expected]; }),
          [what stringByAppendingFormat:@": the console shows all of the output exactly (%lu of %lu characters)",
           (unsigned long)p.shown.length, (unsigned long)expected.length]);
    check(p.task.terminationStatus == status, [what stringByAppendingString:@": the status of the task"]);
    [p finish];
}

// pdftex stops at an undefined control sequence and is answered from the console.
static void tex(NSString *answer, NSArray<NSString *> *expected) {
    NSString *d = directory();
    [@"\\documentclass{article}\n\\begin{document}\nBefore.\n\\undefinedmacro\nAfter.\n\\end{document}\n"
        writeToFile:[d stringByAppendingPathComponent:@"doc.tex"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    Probe *p = [Probe new];
    [p launch:[NSString stringWithFormat:@"%s/pdftex", TEXBIN] arguments:@[@"-fmt=pdflatex", @"-file-line-error", @"doc.tex"] directory:d];
    NSString *what = [NSString stringWithFormat:@"TeX answered with \"%@\"", answer];
    check(waitFor(60, ^BOOL{ return [p.shown hasSuffix:@"\n? "]; }), [what stringByAppendingString:@": TeX waits at ?"]);
    [p send:answer];
    [NSThread sleepForTimeInterval:0.6];
    check(waitFor(60, ^BOOL{ return p.ended && !p.task.isRunning && [p.shown containsString:expected.lastObject]; }),
          [what stringByAppendingFormat:@": TeX ended and its last lines reach the console:\n%@", p.shown]);
    for (NSString *text in expected)
        check([p.shown containsString:text], [what stringByAppendingFormat:@": the console shows \"%@\"", text]);
    [p finish];
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    // Standard output and standard error, a status of 0 and of 3, and the logs of a failure off and on.
    for (int round = 1; round <= 3; round++)
        for (NSString *stream in @[@"", @">&2"])
            for (NSNumber *status in @[@0, @3])
                for (NSNumber *logs in @[@NO, @YES]) {
                    DisplayLogs = logs.boolValue;
                    burst([NSString stringWithFormat:@"burst on standard %@, status %@, logs %@", stream.length ? @"error" : @"output",
                           status, logs.boolValue ? @"on" : @"off"], stream, status.intValue, round);
                }
    DisplayLogs = NO;

    // A background child keeps the output open: the end of the task is reported all the same.
    Probe *p = [Probe new];
    [p launch:@"/bin/sh" arguments:@[@"-c", @"echo started; sleep 4 & echo leaving"] directory:directory()];
    NSDate *launched = [NSDate date];
    check(waitFor(10, ^BOOL{ return p.ended; }), @"background child: the end of the task is reported");
    check(-launched.timeIntervalSinceNow < 2.5, [NSString stringWithFormat:@"background child: reported at once, not after the child (%.1f s)", -launched.timeIntervalSinceNow]);
    check(waitFor(5, ^BOOL{ return [p.shown containsString:@"leaving"]; }), @"background child: the output is shown");
    [p finish];

    tex(@"s", @[@"OK, entering \\scrollmode...", @"Output written on doc.pdf", @"Transcript written on doc.log."]);
    tex(@"", @[@"Output written on doc.pdf", @"Transcript written on doc.log."]);
    tex(@"x", @[@"No pages of output.", @"Transcript written on doc.log."]);
    tex(@"i\\relax", @[@"Output written on doc.pdf", @"Transcript written on doc.log."]);

    if (failures) return 1;
    puts("PASS: the last output of a console task reaches the console after the task has ended");
} return 0; }
'''
program = program.replace('AVAILABLE', available).replace('BRANCH', branch).replace('HANDLER', handler)

texbin = next((d for d in ['/Applications/TeXLive/2026/bin/universal-darwin', '/Library/TeX/texbin', '/usr/local/teTeX/bin']
               if Path(d, 'pdftex').exists()), None)
if texbin is None:
    raise SystemExit('pdftex not found')
with tempfile.TemporaryDirectory(prefix='texshop-console-final-output-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    subprocess.run(['xcrun', 'clang', '-I', str(root / 'Tests'), '-w', '-fobjc-arc', '-framework', 'Cocoa',
                    f'-DTEXBIN="{texbin}"', *include_args(root), str(src), '-o', str(exe)], check=True)
    home = Path(tmp) / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    work = Path(tmp) / 'tmp'
    work.mkdir()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(work) + '/')
    if m:
        env['TS_STOP_AT_FAILURE'] = '1'
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=400)
    if m:
        assert result.returncode != 0 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', m, '-', [l for l in result.stderr.splitlines() if l.startswith('FAIL:')][0])
    else:
        if result.returncode:
            raise SystemExit(f"exit {result.returncode}\n" + result.stdout + result.stderr)
        print(result.stdout.strip().splitlines()[-1])
