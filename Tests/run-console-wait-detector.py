#!/usr/bin/env python3
"""The wait detector of the consoles (Sources/Typesetting/TSConsoleWaitDetector.m), compiled as it ships.

Checks the prompts of TeX and lines that are not prompts; the last line across pieces of output, line
breaks and input; the judgment at the times and CPU limits and on both sides of them; pending, valid and
unavailable CPU time and windows that are not valid; the reports of the states; the CPU time of real
process trees read through the system (a process, a shell, grandchildren, children that end at once,
children that have ended and are not waited for yet, a child waited for between the two lists, units,
a process that is gone or cannot be read); the real schedule of samples with pdfTeX and LuaTeX
waiting, or computing after writing a prompt; the timers of the detector; the window Show Console
returns to; and the window the console is put back behind. No window is shown, nothing is read from
or written to the settings, and every file is made in a folder of its own.
--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
import argparse, os, shutil, subprocess, sys, tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

MUTATIONS = {
    'prompt-without-cpu': ('if (cpu == TSConsoleCPUValid && hasPromptWindow && promptWindowCPU < TSConsolePromptCPULimit)', 'if (YES)'),
    'pending-as-unavailable': ('if (cpu == TSConsoleCPUUnavailable)\n            return TSConsoleCertainWait;', 'if (cpu != TSConsoleCPUValid)\n            return TSConsoleCertainWait;'),
    'stale-window': ('    if (sample.valid) {\n        for (NSInteger i', '    for (NSInteger j = (NSInteger)self.samples.count - 1; j >= 0 && !self.samples[(NSUInteger)j].sample.valid; j--) sample = self.samples[(NSUInteger)j - 1].sample;\n    if (sample.valid) {\n        for (NSInteger i'),
    'no-second-list': ('    if (![members isEqualToSet:again])\n        return sample;', ''),
    'no-membership-window': ('if (!earlier.valid || ![earlier.members isEqualToSet:sample.members])', 'if (!earlier.valid)'),
    'no-rereport': ('        (self.state == TSConsolePresumedWait && wait == TSConsoleCertainWait)) {', '        NO) {'),
    'input-keeps-line': ('    self.lastLine = @"";\n    self.lineCut = NO;\n    [self startOverAt:now];', '    [self startOverAt:now];'),
    'lower-any-level': ('|| window.level != console.level)', ')'),
    'track-every-window': ('if (![window isKindOfClass:[NSWindow class]] || self.isReturnWindow == nil || !self.isReturnWindow(window))', 'if (![window isKindOfClass:[NSWindow class]])'),
    'return-origin-unchecked': ('if (origin != nil && accepts(origin))', 'if (origin != nil)'),
    'return-last-only': ('        if (test(window))\n            return window;\n    return nil;', '        return test(window) ? window : nil;\n    return nil;'),
    'no-return-limit': ('earlier != window && windows.count < TSConsoleReturnTrackerLimit', 'earlier != window'),
    'return-key-again-kept-twice': ('earlier != window && windows.count', 'windows.count'),
    'unavailable-after-read': ('    else if (!sample.rootGone && !self.rootEverRead && self.cpu', '    else if (!sample.rootGone && self.cpu'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
TEXBIN = Path(os.environ.get('TEXBIN', '/Applications/TeXLive/2026/bin/universal-darwin'))

detector = (root / 'Sources/Typesetting/TSConsoleWaitDetector.m').read_text()
if args.mutation:
    old, new = MUTATIONS[args.mutation]
    detector = replace_counted(detector, old, new, args.mutation)

HELPER = r'''
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>
#include <time.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static void spin(double s) { double end = now() + s; volatile unsigned long x = 0; while (now() < end) x++; }
static void pause_for(double s) { usleep((useconds_t)(s * 1e6)); }
int main(int argc, char **argv) {
    const char *mode = argv[1];
    if (!strcmp(mode, "spinsleep")) { spin(atof(argv[2])); pause_for(atof(argv[3])); return 0; }
    if (!strcmp(mode, "nest")) {
        int depth = atoi(argv[2]);
        if (depth == 0) { spin(atof(argv[3])); pause_for(atof(argv[4])); return 0; }
        pid_t child = fork();
        if (child == 0) { char d[16]; snprintf(d, sizeof d, "%d", depth - 1); execl(argv[0], argv[0], "nest", d, argv[3], argv[4], (char *)0); _exit(1); }
        waitpid(child, NULL, 0); return 0;
    }
    if (!strcmp(mode, "zombie")) {
        pid_t child = fork();
        if (child == 0) { spin(0.15); _exit(0); }
        pause_for(0.6); waitpid(child, NULL, 0); pause_for(1.0); return 0;
    }
    if (!strcmp(mode, "oneshot")) {
        pause_for(0.3);
        pid_t child = fork();
        if (child == 0) { spin(0.2); _exit(0); }
        waitpid(child, NULL, 0); pause_for(1.0); return 0;
    }
    if (!strcmp(mode, "shortlived")) {
        double end = now() + atof(argv[2]);
        while (now() < end) { pid_t child = fork(); if (child == 0) { spin(0.01); _exit(0); } waitpid(child, NULL, 0); pause_for(0.03); }
        return 0;
    }
    return 2;
}
'''

TEST = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSConsoleWaitDetector.h"
#include <sys/wait.h>
static int failures;
static void check(BOOL ok, NSString *label) { if (!ok) { fprintf(stderr, "FAIL: %s\n", label.UTF8String); failures++; } }
static pid_t reapBetweenLists;
void TSConsoleWaitTestBetweenLists(void) { if (reapBetweenLists > 0) { waitpid(reapBetweenLists, NULL, 0); reapBetweenLists = 0; } }
static NSString *helperPath;
static NSTimeInterval Now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void runFor(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
}
static NSTask *launch(NSString *path, NSArray *arguments, NSPipe *input, NSPipe *output, NSDictionary *environment) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    if (input) task.standardInput = input;
    if (output) { task.standardOutput = output; task.standardError = output; }
    if (environment) task.environment = environment;
    task.currentDirectoryURL = [NSURL fileURLWithPath:NSTemporaryDirectory()];
    NSError *error = nil;
    check([task launchAndReturnError:&error], [@"launch " stringByAppendingString:path]);
    return task;
}
static NSTask *helper(NSArray *arguments) { return launch(helperPath, arguments, nil, nil, nil); }
static TSProcessTreeSample *sampleAt(NSTimeInterval start, double offset, pid_t pid) {
    NSTimeInterval wait = start + offset - Now();
    if (wait > 0) usleep((useconds_t)(wait * 1e6));
    return [TSProcessTreeSample sampleOfProcess:pid];
}
static NSSet *M(NSArray *a) { return [NSSet setWithArray:a]; }
static TSProcessTreeSample *V(double s) { return [TSProcessTreeSample sampleWithMembers:M(@[@"1:1"]) seconds:s]; }

static void prompts(void) {
    NSArray *yes = @[@"?", @"? ", @"*", @"**", @"\nEnter file name: ", @"! LaTeX Error: File `x.sty' not found.\n\nType X to quit or <RETURN> to proceed,\nor enter new name. (Default extension: sty)\n\nEnter file name: ",
                     @"Please type another input file name: ", @"*** (job aborted, file error in nonstop mode)\nPlease type another input file name:",
                     @"\\x=", @"\\x =", @"\\answer=", @"\u00a5x=", @"  \\x=  "];
    for (NSString *line in yes) check(TSConsoleLineIsPrompt(line, YES), [@"prompt: " stringByAppendingString:line]);
    NSArray *no = @[@"\\x = 1", @"\\x=1", @"Why? x", @"is this a question? yes", @"[1", @"[1{/usr/local/texlive/pdftex.map}", @"***", @"*x", @"?x", @"x=", @"\\x  =", @"\\ =", @"\\x y=", @"", @"(./file.tex"];
    for (NSString *line in no) check(!TSConsoleLineIsPrompt(line, YES), [@"not a prompt: " stringByAppendingString:line]);
    check(TSConsoleLineIsPrompt(@"...Enter file name:", NO), @"cut line: suffix form");
    check(!TSConsoleLineIsPrompt(@"?", NO) && !TSConsoleLineIsPrompt(@"\\x=", NO), @"cut line: whole-line forms are not compared");
}

static void lastLine(void) {
    // Every split of the output, with CR LF and LF.
    NSArray *outputs = @[@"! Undefined control sequence.\r\nl.3 \\foo\r\n? ", @"(./a.tex\n! LaTeX Error: File `b.tex' not found.\n\nEnter file name: ", @"Ünïcödé 日本語\n\\x="];
    NSArray *lasts = @[@"? ", @"Enter file name: ", @"\\x="];
    for (NSUInteger k = 0; k < outputs.count; k++) {
        NSString *output = outputs[k];
        for (NSUInteger i = 0; i <= output.length; i++) for (NSUInteger j = i; j <= output.length; j++) {
            TSConsoleWaitTracker *t = [[TSConsoleWaitTracker alloc] initAt:0];
            [t receiveOutput:[output substringToIndex:i] at:0];
            [t receiveOutput:[output substringWithRange:NSMakeRange(i, j - i)] at:0];
            [t receiveOutput:[output substringFromIndex:j] at:0];
            if (![t.lastLine isEqualToString:lasts[k]]) { check(NO, [NSString stringWithFormat:@"last line across pieces %lu %lu %lu: %@", k, i, j, t.lastLine]); return; }
        }
    }
    TSConsoleWaitTracker *t = [[TSConsoleWaitTracker alloc] initAt:0];
    [t receiveOutput:@"? " at:0];
    [t inputSentAt:1];
    check(t.lastLine.length == 0, @"input: TeX goes on at the start of a line, the typed text is not in the line");
    [t receiveOutput:@"\\x=" at:2];
    check([t.lastLine isEqualToString:@"\\x="], @"output after input");
    NSMutableString *longLine = [NSMutableString string];
    for (int i = 0; i < 5000; i++) [longLine appendString:@"a"];
    [t receiveOutput:longLine at:3];
    [t receiveOutput:@"?" at:3];
    check(t.lastLine.length == 4096, @"a long line keeps its end");
    for (int i = 0; i <= 8; i++) [t addSample:V(0) at:3 + 0.25 * i];
    check(t.state == TSConsoleNotWaiting || t.state == TSConsolePresumedWait, @"a cut line ending with ? is not a prompt");
}

static void judge(void) {
    double e = 1e-6;
    TSConsoleCPU valid = TSConsoleCPUValid, pending = TSConsoleCPUPending, none = TSConsoleCPUUnavailable;
    check(TSConsoleJudgeWait(YES, 0.5 - e, valid, YES, 0, YES, 0) == TSConsoleNotWaiting, @"prompt just before 0.5 s");
    check(TSConsoleJudgeWait(YES, 0.5, valid, YES, 0, NO, 0) == TSConsoleCertainWait, @"prompt at 0.5 s");
    check(TSConsoleJudgeWait(YES, 0.5 + e, valid, YES, 0, NO, 0) == TSConsoleCertainWait, @"prompt after 0.5 s");
    check(TSConsoleJudgeWait(YES, 1, valid, YES, 0.03 - e, NO, 0) == TSConsoleCertainWait, @"CPU just below 0.03");
    check(TSConsoleJudgeWait(YES, 1, valid, YES, 0.03, NO, 0) == TSConsoleNotWaiting, @"CPU at 0.03");
    check(TSConsoleJudgeWait(YES, 1, valid, YES, 0.03 + e, NO, 0) == TSConsoleNotWaiting, @"CPU above 0.03");
    check(TSConsoleJudgeWait(YES, 1, valid, NO, 0, NO, 0) == TSConsoleNotWaiting, @"prompt without a 0.5 s window");
    check(TSConsoleJudgeWait(YES, 1, pending, NO, 0, NO, 0) == TSConsoleNotWaiting, @"prompt with CPU pending");
    check(TSConsoleJudgeWait(YES, 0.5, none, NO, 0, NO, 0) == TSConsoleCertainWait, @"prompt with CPU unavailable at 0.5 s");
    check(TSConsoleJudgeWait(YES, 0.5 - e, none, NO, 0, NO, 0) == TSConsoleNotWaiting, @"prompt with CPU unavailable before 0.5 s");
    check(TSConsoleJudgeWait(NO, 2 - e, valid, YES, 0, YES, 0) == TSConsoleNotWaiting, @"quiet just before 2 s");
    check(TSConsoleJudgeWait(NO, 2, valid, YES, 0, YES, 0.05 - e) == TSConsolePresumedWait, @"quiet at 2 s, CPU just below 0.05");
    check(TSConsoleJudgeWait(NO, 2 + e, valid, YES, 0, YES, 0) == TSConsolePresumedWait, @"quiet after 2 s");
    check(TSConsoleJudgeWait(NO, 3, valid, YES, 0, YES, 0.05) == TSConsoleNotWaiting, @"CPU at 0.05");
    check(TSConsoleJudgeWait(NO, 3, valid, YES, 0, NO, 0) == TSConsoleNotWaiting, @"no 1 s window");
    check(TSConsoleJudgeWait(NO, 3, none, NO, 0, NO, 0) == TSConsoleNotWaiting, @"no presumed wait when CPU is unavailable");
    check(TSConsoleJudgeWait(NO, 3, pending, NO, 0, NO, 0) == TSConsoleNotWaiting, @"no presumed wait when CPU is pending");
    check(TSConsoleJudgeWait(YES, 3, valid, YES, 0.04, YES, 0.04) == TSConsolePresumedWait, @"prompt with 0.04 s: presumed");
}

static void behavior(void) {
    check(TSConsoleBehaviorFromValue(0) == 0 && TSConsoleBehaviorFromValue(1) == 1 && TSConsoleBehaviorFromValue(2) == 2, @"0, 1, 2");
    check(TSConsoleBehaviorFromValue(3) == 0 && TSConsoleBehaviorFromValue(-1) == 0 && TSConsoleBehaviorFromValue(99) == 0, @"unknown values read as 0");
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"TeXShop.ConsoleWaitDetectorTest.unused"];
    [d removePersistentDomainForName:@"TeXShop.ConsoleWaitDetectorTest.unused"];
    NSDictionary *cases = @{@"false": @NO, @"true": @YES, @"0": @0, @"1": @1, @"2": @2, @"7": @7};
    NSDictionary *expected = @{@"false": @0, @"true": @1, @"0": @0, @"1": @1, @"2": @2, @"7": @0};
    for (NSString *name in cases) {
        [d registerDefaults:@{@"ConsoleBehavior": cases[name]}];
        check(TSConsoleBehaviorFromValue([d integerForKey:@"ConsoleBehavior"]) == [expected[name] integerValue], [@"defaults " stringByAppendingString:name]);
    }
    [d setVolatileDomain:@{} forName:NSRegistrationDomain];
    check(TSConsoleBehaviorFromValue([d integerForKey:@"ConsoleBehavior"]) == 0, @"not set");
    // The table of A.2.
    struct { BOOL x; NSInteger b; TSConsoleWait w; TSConsoleShowing s; } table[] = {
        {NO, 0, TSConsoleCertainWait, TSConsoleShowAsKey}, {NO, 0, TSConsolePresumedWait, TSConsoleShowInFront},
        {NO, 1, TSConsoleCertainWait, TSConsoleShowAsKey}, {NO, 1, TSConsolePresumedWait, TSConsoleShowInFront},
        {NO, 2, TSConsoleCertainWait, TSConsoleShowInFront}, {NO, 2, TSConsolePresumedWait, TSConsoleShowInFront},
        {YES, 0, TSConsoleCertainWait, TSConsoleShowNothing}, {YES, 0, TSConsolePresumedWait, TSConsoleShowNothing},
        {YES, 1, TSConsoleCertainWait, TSConsoleShowAsKey}, {YES, 1, TSConsolePresumedWait, TSConsoleShowInFront},
        {YES, 2, TSConsoleCertainWait, TSConsoleShowInFront}, {YES, 2, TSConsolePresumedWait, TSConsoleShowInFront},
    };
    for (size_t i = 0; i < sizeof table / sizeof table[0]; i++)
        check(TSConsoleShowingForWait(table[i].x, table[i].b, table[i].w) == table[i].s, [NSString stringWithFormat:@"table: %@ %ld %ld", table[i].x ? @"Experiment" : @"console", table[i].b, table[i].w]);
    for (NSInteger b = 0; b <= 2; b++) for (int x = 0; x <= 1; x++)
        check(TSConsoleShowingForWait(x, b, TSConsoleNotWaiting) == TSConsoleShowNothing, @"not waiting: nothing");
    check(TSConsoleShowingForFileLineError(NO, 0) == 0 && TSConsoleShowingForFileLineError(NO, 1) == 0 && TSConsoleShowingForFileLineError(NO, 2) == 0, @"file:line: console: nothing");
    check(TSConsoleShowingForFileLineError(YES, 0) == 0 && TSConsoleShowingForFileLineError(YES, 1) == TSConsoleShowAsKey && TSConsoleShowingForFileLineError(YES, 2) == 0, @"file:line: Experiment: key only with 1");
}

// Samples every 0.25 s from 0, the last output at 0.
static TSConsoleWaitTracker *trackPrompt(NSString *line, NSArray<TSProcessTreeSample *> *samples, NSMutableArray *states) {
    TSConsoleWaitTracker *t = [[TSConsoleWaitTracker alloc] initAt:0];
    [t receiveOutput:line at:0];
    for (NSUInteger i = 0; i < samples.count; i++) {
        BOOL report = [t addSample:samples[i] at:0.25 * (i + 1)];
        [states addObject:@[@(t.state), @(t.cpu), @(report)]];
    }
    return t;
}

static void tracker(void) {
    NSMutableArray *s = [NSMutableArray array];
    // \x= then nothing: pending at 0.25 and 0.5 s, certain at 0.75 s.
    trackPrompt(@"\\x=", @[V(1), V(1), V(1)], s);
    check([s[0][1] integerValue] == TSConsoleCPUPending && [s[1][0] integerValue] == TSConsoleNotWaiting && [s[1][1] integerValue] == TSConsoleCPUPending, @"pending until a 0.5 s window");
    check([s[2][0] integerValue] == TSConsoleCertainWait && [s[2][1] integerValue] == TSConsoleCPUValid && [s[2][2] boolValue], @"certain at 0.75 s, reported");
    // A prompt written while TeX computes on: valid windows with much CPU time.
    [s removeAllObjects];
    TSConsoleWaitTracker *t = trackPrompt(@"\\x=", @[V(0), V(0.25), V(0.5), V(0.75), V(1.0), V(1.25), V(1.5), V(1.75), V(2.0), V(2.25)], s);
    check(t.state == TSConsoleNotWaiting && t.cpu == TSConsoleCPUValid, @"computing after a prompt: no wait");
    // A window broken by a sample that is not valid, or by other processes.
    [s removeAllObjects];
    trackPrompt(@"?", @[V(0), [TSProcessTreeSample invalidSampleReadingRoot:YES], V(0), V(0)], s);
    check([s[2][0] integerValue] == TSConsoleNotWaiting && [s[2][1] integerValue] == TSConsoleCPUPending, @"no window across an invalid sample");
    check([s[3][0] integerValue] == TSConsoleNotWaiting, @"window after an invalid sample still too short");
    [s removeAllObjects];
    trackPrompt(@"?", @[V(0), V(0), V(0), [TSProcessTreeSample sampleWithMembers:M(@[@"1:1", @"2:2"]) seconds:0]], s);
    check([s[2][0] integerValue] == TSConsoleCertainWait, @"certain with the same processes");
    [s removeAllObjects];
    trackPrompt(@"?", @[V(0), V(0), [TSProcessTreeSample sampleWithMembers:M(@[@"1:1", @"2:2"]) seconds:0], [TSProcessTreeSample sampleWithMembers:M(@[@"1:1", @"2:2"]) seconds:0]], s);
    check([s[2][1] integerValue] == TSConsoleCPUPending && [s[3][0] integerValue] == TSConsoleNotWaiting, @"no window across other processes");
    [s removeAllObjects];
    trackPrompt(@"?", @[V(1), V(1), V(0.5)], s);
    check([s[2][0] integerValue] == TSConsoleNotWaiting && [s[2][1] integerValue] == TSConsoleCPUPending, @"a negative increase is not a window");
    // The last sample is not valid: no earlier window is used.
    [s removeAllObjects];
    trackPrompt(@"*", @[V(0), V(0), V(0.5), [TSProcessTreeSample invalidSampleReadingRoot:YES]], s);
    check([s[3][0] integerValue] == TSConsoleNotWaiting && [s[3][1] integerValue] == TSConsoleCPUPending, @"pending after an invalid last sample");
    // sleep, \read-1: no prompt, presumed after 2 s.
    [s removeAllObjects];
    NSMutableArray *quiet = [NSMutableArray array];
    for (int i = 0; i < 10; i++) [quiet addObject:V(0.001 * i)];
    t = trackPrompt(@"(./file.tex", quiet, s);
    check([s[6][0] integerValue] == TSConsoleNotWaiting && [s[7][0] integerValue] == TSConsolePresumedWait && [s[7][2] boolValue], @"presumed at 2 s, reported once");
    check(![s[8][2] boolValue] && ![s[9][2] boolValue], @"reported once");
    // A presumed wait becomes certain: reported again. Samples taken late make one window serve both
    // lengths: 0.04 s over [1.0, 2.0] is presumed, not certain; then 0 over [2.0, 2.6] is certain.
    t = [[TSConsoleWaitTracker alloc] initAt:0];
    [t receiveOutput:@"?" at:0];
    BOOL r1 = [t addSample:V(0) at:1.0];
    BOOL r2 = [t addSample:V(0.04) at:2.0];
    TSConsoleWait w2 = t.state;
    BOOL r3 = [t addSample:V(0.04) at:2.6];
    check(!r1 && r2 && w2 == TSConsolePresumedWait && r3 && t.state == TSConsoleCertainWait, @"presumed, then certain: two reports");
    check(![t addSample:V(0.04) at:2.9] && t.state == TSConsoleCertainWait, @"certain: no further report");
    // Input starts over; waiting without new output is found again.
    [t inputSentAt:3];
    check(t.state == TSConsoleNotWaiting, @"input: not waiting");
    BOOL again = NO;
    for (int i = 1; i <= 9; i++) again |= [t addSample:V(1) at:3 + 0.25 * i];
    check(again && t.state == TSConsolePresumedWait, @"input without output: found again");
    // Unavailable: the first process cannot be read from the start of the run.
    [s removeAllObjects];
    TSProcessTreeSample *unreadable = [TSProcessTreeSample invalidSampleReadingRoot:NO];
    t = trackPrompt(@"?", @[unreadable, unreadable, unreadable], s);
    check([s[0][1] integerValue] == TSConsoleCPUPending && [s[1][1] integerValue] == TSConsoleCPUUnavailable, @"unavailable after two failed reads");
    check([s[1][0] integerValue] == TSConsoleCertainWait, @"unavailable: the prompt alone at 0.5 s");
    [t receiveOutput:@"go on\n" at:5];
    for (int i = 1; i <= 12; i++) [t addSample:unreadable at:5 + 0.25 * i];
    check(t.state == TSConsoleNotWaiting && t.cpu == TSConsoleCPUUnavailable, @"unavailable: no presumed wait");
    // Read once: no longer unavailable.
    [s removeAllObjects];
    t = trackPrompt(@"?", @[V(0), unreadable, unreadable, unreadable], s);
    check(t.cpu == TSConsoleCPUPending && t.state == TSConsoleNotWaiting, @"read once, then failing: pending, not unavailable");
    // The first process gone: not a failure.
    [s removeAllObjects];
    t = trackPrompt(@"?", @[[TSProcessTreeSample rootGoneSample], [TSProcessTreeSample rootGoneSample], [TSProcessTreeSample rootGoneSample]], s);
    check(t.cpu == TSConsoleCPUPending && t.state == TSConsoleNotWaiting, @"a process that is gone does not make CPU unavailable");
}

static void sampler(void) {
    // A child that ended before the sample and is not waited for is listed and read.
    pid_t zombie = fork();
    if (zombie == 0) _exit(0);
    usleep(100000);
    TSProcessTreeSample *s = [TSProcessTreeSample sampleOfProcess:getpid()];
    check(s.valid && s.members.count == 2, @"zombie child seen first: listed and read");
    // Waited for between the two lists: not valid.
    reapBetweenLists = zombie;
    s = [TSProcessTreeSample sampleOfProcess:getpid()];
    check(!s.valid && s.rootRead, @"child waited for between the lists: not valid");
    s = [TSProcessTreeSample sampleOfProcess:getpid()];
    check(s.valid && s.members.count == 1, @"after it was waited for");
    // A process that is gone, and one that cannot be read.
    NSTask *gone = helper(@[@"spinsleep", @"0", @"0"]);
    [gone waitUntilExit];
    s = [TSProcessTreeSample sampleOfProcess:gone.processIdentifier];
    check(!s.valid && s.rootGone && !s.rootRead, @"process gone");
    s = [TSProcessTreeSample sampleOfProcess:1];
    check(!s.valid && !s.rootGone && !s.rootRead, @"process that cannot be read");
    s = [TSProcessTreeSample sampleOfProcess:0];
    check(!s.valid && s.rootGone, @"no process");
    // Units: 0.3 s of CPU time.
    NSTimeInterval start = Now();
    NSTask *task = helper(@[@"spinsleep", @"0.3", @"1.5"]);
    s = sampleAt(start, 0.7, task.processIdentifier);
    check(s.valid && s.members.count == 1 && s.seconds > 0.25 && s.seconds < 0.45, [NSString stringWithFormat:@"a process: %.3f s", s.seconds]);
    [task terminate]; [task waitUntilExit];
    // Through a shell, and grandchildren.
    start = Now();
    task = launch(@"/bin/sh", @[@"-c", [NSString stringWithFormat:@"'%@' spinsleep 0.3 1.5; true", helperPath]], nil, nil, nil);
    s = sampleAt(start, 0.7, task.processIdentifier);
    check(s.valid && s.members.count == 2 && s.seconds > 0.25 && s.seconds < 0.45, [NSString stringWithFormat:@"through a shell: %.3f s", s.seconds]);
    [task waitUntilExit];
    start = Now();
    task = helper(@[@"nest", @"2", @"0.3", @"1.5"]);
    s = sampleAt(start, 0.7, task.processIdentifier);
    check(s.valid && s.members.count == 3 && s.seconds > 0.25 && s.seconds < 0.45, [NSString stringWithFormat:@"grandchildren: %lu %.3f s", (unsigned long)s.members.count, s.seconds]);
    [task waitUntilExit];
    // A child that has ended and waits to be waited for, then is waited for.
    start = Now();
    task = helper(@[@"zombie"]);
    TSProcessTreeSample *a = sampleAt(start, 0.3, task.processIdentifier), *b = sampleAt(start, 0.5, task.processIdentifier), *c = sampleAt(start, 0.9, task.processIdentifier);
    check(a.valid && b.valid && a.members.count == 2 && [a.members isEqualToSet:b.members], @"zombie: listed while it waits");
    check(fabs(b.seconds - a.seconds) < 0.02, @"zombie: no CPU time while it waits");
    check(c.valid && c.members.count == 1 && fabs(c.seconds - b.seconds) < 0.02 && c.seconds > 0.12, [NSString stringWithFormat:@"zombie waited for: its time moves to the parent (%.3f, %.3f)", b.seconds, c.seconds]);
    TSConsoleWaitTracker *t = [[TSConsoleWaitTracker alloc] initAt:0];
    [t receiveOutput:@"?" at:0];
    [t addSample:a at:0.3]; [t addSample:b at:0.55]; [t addSample:c at:1.0];
    check(t.state == TSConsoleNotWaiting && t.cpu == TSConsoleCPUPending, @"zombie waited for: no window across it");
    [task waitUntilExit];
    // A child that lives and ends between two samples: its time is in the parent's.
    start = Now();
    task = helper(@[@"oneshot"]);
    a = sampleAt(start, 0.1, task.processIdentifier); b = sampleAt(start, 0.9, task.processIdentifier);
    check(a.valid && b.valid && [a.members isEqualToSet:b.members] && b.seconds - a.seconds > 0.15 && b.seconds - a.seconds < 0.3, [NSString stringWithFormat:@"short child between samples: %.3f s", b.seconds - a.seconds]);
    [task waitUntilExit];
    // Children that end at once, again and again: values never fall, no double counting.
    start = Now();
    task = helper(@[@"shortlived", @"1.2"]);
    double last = -1; NSUInteger valid = 0; BOOL falls = NO;
    for (int i = 1; i <= 10; i++) {
        s = sampleAt(start, 0.1 * i, task.processIdentifier);
        if (!s.valid) continue;
        valid++;
        if (s.seconds + 1e-6 < last) falls = YES;
        last = s.seconds;
    }
    check(valid >= 3 && !falls, [NSString stringWithFormat:@"short-lived children: %lu valid samples, never falling", (unsigned long)valid]);
    check(last < 0.5, @"short-lived children: no double counting");
    [task waitUntilExit];
}

// The schedule of the detector: a sample 0.25 s after the last one, from the last output.
typedef struct { NSTimeInterval at; TSConsoleWait state; TSConsoleCPU cpu; } Step;
static NSArray *followTeX(NSString *engine, NSString *tex, NSString *expectLine, double seconds, NSTask **out, NSPipe **inPipe) {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    [tex writeToFile:[dir stringByAppendingPathComponent:@"t.tex"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"TEXMFVAR"] = [dir stringByAppendingPathComponent:@"var"]; env[@"TEXMFCACHE"] = env[@"TEXMFVAR"];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/%@", getenv("TEXBIN"), engine]];
    task.arguments = @[@"-interaction=errorstopmode", @"t.tex"];
    task.currentDirectoryURL = [NSURL fileURLWithPath:dir];
    task.standardInput = input; task.standardOutput = output; task.standardError = output; task.environment = env;
    check([task launchAndReturnError:NULL], @"TeX starts");
    __block NSString *text = @"";
    __block NSTimeInterval lastOutput = Now();
    TSConsoleWaitTracker *t = [[TSConsoleWaitTracker alloc] initAt:Now()];
    output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData;
        if (!d.length) { h.readabilityHandler = nil; return; }
        NSString *piece = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{ text = [text stringByAppendingString:piece]; lastOutput = Now(); [t receiveOutput:piece at:lastOutput]; });
    };
    // Wait for the prompt, then sample on the detector's schedule.
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
    while (![[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] hasSuffix:expectLine] && deadline.timeIntervalSinceNow > 0) runFor(0.01);
    check([[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] hasSuffix:expectLine], [NSString stringWithFormat:@"%@ writes %@", engine, expectLine]);
    runFor(0.05);
    NSTimeInterval quiet = lastOutput, next = lastOutput + TSConsoleSampleInterval;
    NSMutableArray *steps = [NSMutableArray array];
    while (Now() - quiet < seconds) {
        NSTimeInterval wait = next - Now();
        if (wait > 0) runFor(wait);
        TSProcessTreeSample *sample = [TSProcessTreeSample sampleOfProcess:task.processIdentifier];
        NSTimeInterval at = Now();
        [t addSample:sample at:at];
        [steps addObject:@[@(at - quiet), @(t.state), @(t.cpu)]];
        next = at + TSConsoleSampleInterval;
    }
    *out = task; *inPipe = input;
    return steps;
}

static void schedule(void) {
    if (!getenv("TEXBIN")) return;
    NSTask *task; NSPipe *input;
    // pdfTeX writes \x= and computes on: never a wait, also when the windows are valid.
    NSArray *steps = followTeX(@"pdftex", @"\\message{^^J\\string\\x=}\\loop\\iftrue\\repeat\n", @"\\x=", 3.2, &task, &input);
    BOOL valid = NO, waited = NO;
    for (NSArray *step in steps) {
        if ([step[0] doubleValue] < 0.74) check([step[2] integerValue] == TSConsoleCPUPending, [NSString stringWithFormat:@"computing: pending at %.2f s", [step[0] doubleValue]]);
        valid |= [step[2] integerValue] == TSConsoleCPUValid;
        waited |= [step[1] integerValue] != TSConsoleNotWaiting;
    }
    check(valid && !waited, @"pdfTeX computing after \\x=: valid windows, no wait");
    [task terminate]; [task waitUntilExit];
    // pdfTeX at \read: certain from 0.75 s, pending before.
    steps = followTeX(@"pdftex", @"\\read16 to\\x \\bye\n", @"\\x=", 1.3, &task, &input);
    NSTimeInterval certain = -1;
    for (NSArray *step in steps) {
        if ([step[0] doubleValue] < 0.74) check([step[1] integerValue] == TSConsoleNotWaiting && [step[2] integerValue] == TSConsoleCPUPending, @"\\read: pending before 0.75 s");
        if (certain < 0 && [step[1] integerValue] == TSConsoleCertainWait) certain = [step[0] doubleValue];
    }
    check(certain >= 0.75 && certain < 1.3, [NSString stringWithFormat:@"pdfTeX \\read: certain at %.2f s", certain]);
    [input.fileHandleForWriting writeData:[@"1\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [task waitUntilExit];
    // LuaTeX writes "\x =".
    steps = followTeX(@"luatex", @"\\read16 to\\x \\bye\n", @"\\x =", 1.3, &task, &input);
    check([[steps.lastObject objectAtIndex:1] integerValue] == TSConsoleCertainWait, @"LuaTeX \\x =: certain");
    [input.fileHandleForWriting writeData:[@"1\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [task waitUntilExit];
    // \read-1 writes no prompt: presumed after 2 s.
    steps = followTeX(@"pdftex", @"\\immediate\\write16{reading}\\read-1 to\\x \\bye\n", @"reading", 2.6, &task, &input);
    NSTimeInterval presumed = -1;
    for (NSArray *step in steps) if (presumed < 0 && [step[1] integerValue] == TSConsolePresumedWait) presumed = [step[0] doubleValue];
    check(presumed >= 2.0 && presumed < 2.6, [NSString stringWithFormat:@"\\read-1: presumed at %.2f s", presumed]);
    [input.fileHandleForWriting writeData:[@"1\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [task waitUntilExit];
}

static void detectorTimers(void) {
    // The detector with its own timers on a shell that writes "Enter file name: " and reads.
    __block NSMutableArray *reports = [NSMutableArray array];
    __block NSTimeInterval reportedAt = 0;
    TSConsoleWaitDetector *d = [[TSConsoleWaitDetector alloc] initWithHandler:^(TSConsoleWaitDetector *detector, TSConsoleWait wait) { [reports addObject:@(wait)]; reportedAt = Now(); }];
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    NSTask *task = launch(@"/bin/sh", @[@"-c", @"printf 'Enter file name: '; read a; printf 'next\\n'; read b; printf '?'; read c"], input, output, nil);
    [d startWithProcess:task.processIdentifier];
    __block NSTimeInterval outputAt = 0;
    output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *data = h.availableData;
        if (!data.length) { h.readabilityHandler = nil; return; }
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        dispatch_async(dispatch_get_main_queue(), ^{ outputAt = Now(); [d receiveOutput:s]; });
    };
    runFor(1.3);
    check(reports.count == 1 && [reports[0] integerValue] == TSConsoleCertainWait && reportedAt - outputAt >= 0.74 && reportedAt - outputAt < 1.2, [NSString stringWithFormat:@"detector: Enter file name: certain after %.2f s", reportedAt - outputAt]);
    // Input: TeX reads it; the next line, then waiting without a prompt: presumed.
    [input.fileHandleForWriting writeData:[@"x\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [d inputSent];
    runFor(2.6);
    check(reports.count == 2 && [reports[1] integerValue] == TSConsolePresumedWait, @"detector: after input, a wait without a prompt is presumed");
    // Stopped: no more reports, not waiting.
    [input.fileHandleForWriting writeData:[@"x\n" dataUsingEncoding:NSUTF8StringEncoding]];
    [d inputSent];
    [d stop];
    runFor(1.2);
    check(reports.count == 2 && d.state == TSConsoleNotWaiting, @"detector: stopped");
    [task terminate]; [task waitUntilExit];
}

@interface TestWindow : NSWindow
@property BOOL testVisible, testMiniaturized, testOnSpace;
@property NSInteger testIndex;
@property NSInteger belowNumber;
@end
@implementation TestWindow
- (BOOL)isVisible { return self.testVisible; }
- (BOOL)isMiniaturized { return self.testMiniaturized; }
- (BOOL)isOnActiveSpace { return self.testOnSpace; }
- (NSInteger)orderedIndex { return self.testIndex; }
- (void)orderWindow:(NSWindowOrderingMode)mode relativeTo:(NSInteger)other { self.belowNumber = mode == NSWindowBelow ? other : -1; }
@end
@interface TestPanel : NSPanel
@property BOOL testVisible, testMiniaturized, testOnSpace;
@property NSInteger testIndex;
@property NSInteger belowNumber;
@end
@implementation TestPanel
- (BOOL)isVisible { return self.testVisible; }
- (BOOL)isMiniaturized { return self.testMiniaturized; }
- (BOOL)isOnActiveSpace { return self.testOnSpace; }
- (NSInteger)orderedIndex { return self.testIndex; }
- (void)orderWindow:(NSWindowOrderingMode)mode relativeTo:(NSInteger)other { self.belowNumber = mode == NSWindowBelow ? other : -1; }
@end
static id W(Class c, NSInteger index, NSWindowLevel level) {
    id w = [[c alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    [w setReleasedWhenClosed:NO]; [w setLevel:level]; [w setTestVisible:YES]; [w setTestOnSpace:YES]; [w setTestIndex:index];
    return w;
}

static void lowering(void) {
    // The Experiment console and panels: real NSPanels at the floating level.
    TestPanel *console = W(TestPanel.class, 0, NSFloatingWindowLevel);
    TestPanel *source = W(TestPanel.class, 2, NSFloatingWindowLevel), *preview = W(TestPanel.class, 1, NSFloatingWindowLevel);
    TestWindow *document = W(TestWindow.class, 3, NSNormalWindowLevel);
    check(TSConsoleLowerTarget(console, @[source, preview, document]) == preview, @"both panels: the frontmost");
    preview.testVisible = NO;
    check(TSConsoleLowerTarget(console, @[source, preview, document]) == source, @"only the source panel");
    TSConsoleLower(console, @[source, preview, document]);
    check(console.belowNumber == source.windowNumber, @"put just below the source panel");
    source.testOnSpace = NO;
    check(TSConsoleLowerTarget(console, @[source, preview, document]) == nil, @"other space: none");
    source.testOnSpace = YES; source.testMiniaturized = YES;
    check(TSConsoleLowerTarget(console, @[source, preview, document]) == nil, @"minimized: none");
    console.belowNumber = 0;
    TSConsoleLower(console, @[source, preview, document]);
    check(console.belowNumber == 0, @"no window: order unchanged");
    // The console of a document: document windows, not panels of another level.
    TestWindow *docConsole = W(TestWindow.class, 0, NSNormalWindowLevel), *text = W(TestWindow.class, 2, NSNormalWindowLevel), *pdf = W(TestWindow.class, 1, NSNormalWindowLevel);
    TestPanel *floating = W(TestPanel.class, 0, NSFloatingWindowLevel);
    check(TSConsoleLowerTarget(docConsole, @[floating, text, pdf]) == pdf, @"document windows: the frontmost of the level");
    check(TSConsoleLowerTarget(docConsole, @[floating]) == nil, @"a window of another level is not used");
    docConsole.testIndex = 5;
    TSConsoleLower(docConsole, @[text, pdf]);
    check(docConsole.belowNumber == 0, @"a console already behind is not brought forward");
    docConsole.testVisible = NO; docConsole.testIndex = 0;
    TSConsoleLower(docConsole, @[text, pdf]);
    check(docConsole.belowNumber == 0, @"a console that is not visible is not ordered");
}

static void returning(void) {
    TSConsoleReturnTracker *tracker = [TSConsoleReturnTracker sharedTracker];
    TestWindow *a = W(TestWindow.class, 0, 0), *b = W(TestWindow.class, 0, 0), *settings = W(TestWindow.class, 0, 0);
    TestPanel *panel = W(TestPanel.class, 0, NSFloatingWindowLevel), *findPanel = W(TestPanel.class, 0, NSFloatingWindowLevel);
    NSSet *returnable = [NSSet setWithObjects:a, b, panel, nil];
    tracker.isReturnWindow = ^BOOL(NSWindow *w) { return [returnable containsObject:w]; };
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:a];
    check(tracker.lastWindow == a, @"tracked: document window");
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:settings];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:findPanel];
    check(tracker.lastWindow == a, @"Settings and other panels leave it");
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:panel];
    check(tracker.lastWindow == panel, @"tracked: Experiment panel");
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:b];
    check(tracker.lastWindow == b, @"tracked: window of another document");
    // The windows are kept in the order they were last key, each once.
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w != b; }] == panel, @"history: the one before b");
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w == a; }] == a, @"history: the first window is still kept");
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w == settings; }] == nil, @"history: Settings was never kept");
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:a];
    check(tracker.lastWindow == a, @"key again: a is the last");
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w != a; }] == b, @"key again: a once, b before it");
    for (int i = 0; i < 70; i++)
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:a];
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w != a; }] == b, @"key many times: one place, b is kept");
    // Show Console: the window the console was made key from when accepted, else the last accepted one.
    BOOL (^ownA)(NSWindow *) = ^BOOL(NSWindow *w) { return w == a || w == panel; };
    check(TSConsoleReturnWindow(panel, ownA) == panel, @"return: an accepted origin");
    check(TSConsoleReturnWindow(b, ownA) == a, @"return: an origin of another document is not taken");
    check(TSConsoleReturnWindow(nil, ownA) == a, @"return: no origin, the last accepted");
    check(TSConsoleReturnWindow(settings, ^BOOL(NSWindow *w) { return w == panel; }) == panel, @"return: an earlier accepted window");
    check(TSConsoleReturnWindow(b, ^BOOL(NSWindow *w) { return NO; }) == nil, @"return: none accepted");
    @autoreleasepool {
        TestWindow *c = W(TestWindow.class, 0, 0);
        tracker.isReturnWindow = ^BOOL(NSWindow *w) { return YES; };
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:c];
        check(tracker.lastWindow == c, @"tracked: any window the predicate accepts");
        tracker.isReturnWindow = nil;
        c = nil;
    }
    check(tracker.lastWindow == a, @"weak: a window that is gone is skipped");
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:b];
    check(tracker.lastWindow == a, @"without a predicate nothing is tracked");
    // A long day of windows: the oldest are let go.
    tracker.isReturnWindow = ^BOOL(NSWindow *w) { return YES; };
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 70; i++) {
        TestWindow *w = W(TestWindow.class, 0, 0); [many addObject:w];
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidResignKeyNotification object:w];
    }
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w == a; }] == nil, @"limit: the oldest window is let go");
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w == many[6]; }] == many[6], @"limit: the last 64 are kept");
    check([tracker lastWindowPassingTest:^BOOL(NSWindow *w) { return w == many[5]; }] == nil, @"limit: no more than 64");
    tracker.isReturnWindow = nil;
}

// An exception raised by the code under test is a failed check, not a crash.
static void FailOnException(NSException *exception) {
    printf("FAIL: an exception was raised: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
    fflush(stdout);
    exit(1);
}

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    // After NSApplication, which installs a handler of its own.
    NSSetUncaughtExceptionHandler(FailOnException);
    helperPath = [NSString stringWithUTF8String:argv[1]];
    prompts(); lastLine(); judge(); behavior(); tracker(); sampler(); lowering(); returning(); detectorTimers(); schedule();
    if (failures) return 1;
    puts("PASS: prompts and other lines, last line across pieces and input, times and CPU limits, pending/valid/unavailable CPU, invalid windows, reports, real process trees, pdfTeX and LuaTeX on the detector's schedule, detector timers, Show Console return tracking (history, accepted origin, limit), putting the console back (no window shown)");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-console-wait-detector-') as tmp:
    tmp = Path(tmp)
    (tmp / 'helper.c').write_text(HELPER)
    (tmp / 'TSConsoleWaitDetector.m').write_text(detector)
    (tmp / 'test.m').write_text(TEST)
    for built in (subprocess.run(['xcrun', 'clang', '-w', '-O0', str(tmp / 'helper.c'), '-o', str(tmp / 'helper')], capture_output=True, text=True),
                  subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-DTS_CONSOLE_WAIT_TEST', '-I', str(root / 'Tests'),
                                  '-I', str(root / 'Sources/Typesetting'), '-framework', 'Cocoa',
                                  str(tmp / 'test.m'), str(tmp / 'TSConsoleWaitDetector.m'), '-o', str(tmp / 'test')], capture_output=True, text=True)):
        if built.returncode:
            broken('the probe did not compile: ' + built.stderr[-1500:])
    home = tmp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(tmp) + '/')
    if (TEXBIN / 'pdftex').exists():
        env['TEXBIN'] = str(TEXBIN)
    else:
        env.pop('TEXBIN', None)
        print('note: no TeX in', TEXBIN, '- the TeX schedule checks are skipped')
    result = subprocess.run([str(tmp / 'test'), str(tmp / 'helper')], env=env, capture_output=True, text=True, timeout=120)
    if args.mutation:
        if not require_failed_check(args.mutation, result):
            sys.exit(f'FAIL: mutation {args.mutation} was not detected')
        first = next(line.strip() for line in (result.stdout + result.stderr).splitlines() if line.lstrip().startswith('FAIL'))
        print(f'PASS: detected mutation {args.mutation}: {first}')
    else:
        if result.returncode:
            if not probe_check_failed(result):
                broken(f'the probe stopped without a failed check (status {result.returncode}): {(result.stdout + result.stderr)[-500:]}')
            raise SystemExit(result.stdout + result.stderr)
        print(result.stdout.strip())
