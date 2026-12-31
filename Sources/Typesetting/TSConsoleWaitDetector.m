/*
 * TeXShop - TeX editor for Mac OS
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 */

#import "TSConsoleWaitDetector.h"
#include <libproc.h>
#include <errno.h>
#include <mach/mach_time.h>
#include <sys/resource.h>

const NSTimeInterval TSConsoleSampleInterval = 0.25;
const NSTimeInterval TSConsolePromptQuiet = 0.5;
const NSTimeInterval TSConsolePresumedQuiet = 2.0;
const NSTimeInterval TSConsolePromptWindow = 0.5;
const NSTimeInterval TSConsolePresumedWindow = 1.0;
const double TSConsolePromptCPULimit = 0.03;
const double TSConsolePresumedCPULimit = 0.05;
const NSUInteger TSConsoleUnavailableFailures = 2;
const NSTimeInterval TSConsoleLowerDelay = 0.7;

// The last line is kept up to this length; a longer one keeps its end.
static const NSUInteger TSConsoleLineLimit = 4096;
// Larger process trees are not measured: their samples are not valid.
static const NSUInteger TSConsoleProcessLimit = 4096;

// "\x=" in pdfTeX, upTeX and XeTeX, "\x =" in LuaTeX. In Japanese encodings the backslash may be shown as a yen sign.
static NSRegularExpression *TSConsoleReadPrompt(void)
{
    static NSRegularExpression *expression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        expression = [NSRegularExpression regularExpressionWithPattern:@"^[\\\\\\u00a5][^\\s=]+ ?=$" options:0 error:NULL];
    });
    return expression;
}

BOOL TSConsoleLineIsPrompt(NSString *line, BOOL wholeLine)
{
    NSString *text = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasSuffix:@"Enter file name:"] || [text hasSuffix:@"Please type another input file name:"])
        return YES;
    if (!wholeLine)
        return NO;
    if ([text isEqualToString:@"?"] || [text isEqualToString:@"*"] || [text isEqualToString:@"**"])
        return YES;
    return [TSConsoleReadPrompt() firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

BOOL TSConsoleLineMayAsk(NSString *line)
{
    NSString *text = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [text hasSuffix:@"?"] || [text hasSuffix:@":"] || TSConsoleLineIsPrompt(line, YES);
}

TSConsoleWait TSConsoleJudgeWait(BOOL prompt, NSTimeInterval quiet, TSConsoleCPU cpu,
                                 BOOL hasPromptWindow, double promptWindowCPU,
                                 BOOL hasPresumedWindow, double presumedWindowCPU)
{
    if (prompt && quiet >= TSConsolePromptQuiet) {
        if (cpu == TSConsoleCPUUnavailable)
            return TSConsoleCertainWait;
        if (cpu == TSConsoleCPUValid && hasPromptWindow && promptWindowCPU < TSConsolePromptCPULimit)
            return TSConsoleCertainWait;
    }
    if (quiet >= TSConsolePresumedQuiet && cpu == TSConsoleCPUValid && hasPresumedWindow && presumedWindowCPU < TSConsolePresumedCPULimit)
        return TSConsolePresumedWait;
    return TSConsoleNotWaiting;
}

TSConsoleShowing TSConsoleShowingForWait(BOOL experiment, TSConsoleBehavior behavior, TSConsoleWait wait)
{
    if (wait == TSConsoleNotWaiting)
        return TSConsoleShowNothing;
    switch (TSConsoleBehaviorFromValue(behavior)) {
        case TSConsoleShowKeepingFocus:
            return TSConsoleShowInFront;
        case TSConsoleShowOnError:
            return wait == TSConsoleCertainWait ? TSConsoleShowAsKey : TSConsoleShowInFront;
        case TSConsoleShowAlways:
        default:
            // The Experiment console came to the front when typesetting began.
            if (experiment)
                return TSConsoleShowNothing;
            return wait == TSConsoleCertainWait ? TSConsoleShowAsKey : TSConsoleShowInFront;
    }
}

TSConsoleShowing TSConsoleShowingForFileLineError(BOOL experiment, TSConsoleBehavior behavior)
{
    return (experiment && TSConsoleBehaviorFromValue(behavior) == TSConsoleShowOnError) ? TSConsoleShowAsKey : TSConsoleShowNothing;
}

#pragma mark - CPU time

static double TSSecondsOfAbsoluteTime(uint64_t time)
{
    static mach_timebase_info_data_t base;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mach_timebase_info(&base); });
    return (double)time * base.numer / base.denom / 1e9;
}

typedef struct {
    BOOL read;
    int error;
    uint64_t start;
    double seconds;
} TSProcessUsage;

static TSProcessUsage TSReadProcessUsage(pid_t pid)
{
    TSProcessUsage usage = {NO, 0, 0, 0};
    struct rusage_info_v2 info;
    errno = 0;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&info) != 0) {
        usage.error = errno ?: EINVAL;
        return usage;
    }
    usage.read = YES;
    usage.start = info.ri_proc_start_abstime;
    usage.seconds = TSSecondsOfAbsoluteTime(info.ri_user_time + info.ri_system_time + info.ri_child_user_time + info.ri_child_system_time);
    return usage;
}

// The process and its descendants, the process first; children that have ended and have not been
// waited for are listed too. nil when a list cannot be read whole.
static NSArray<NSNumber *> *TSProcessTree(pid_t root)
{
    NSMutableArray<NSNumber *> *tree = [NSMutableArray arrayWithObject:@(root)];
    NSMutableSet<NSNumber *> *seen = [NSMutableSet setWithObject:@(root)];
    for (NSUInteger i = 0; i < tree.count; i++) {
        pid_t parent = tree[i].intValue;
        int capacity = 64;
        NSMutableData *buffer = nil;
        int count;
        for (;;) {
            buffer = [NSMutableData dataWithLength:(NSUInteger)capacity * sizeof(pid_t)];
            errno = 0;
            count = proc_listchildpids(parent, buffer.mutableBytes, (int)buffer.length);
            if (count < 0)
                return nil;
            // A full buffer may have left some out.
            if (count < capacity)
                break;
            capacity *= 2;
            if ((NSUInteger)capacity > TSConsoleProcessLimit)
                return nil;
        }
        const pid_t *children = buffer.bytes;
        for (int j = 0; j < count; j++) {
            if (children[j] <= 0 || [seen containsObject:@(children[j])])
                continue;
            [seen addObject:@(children[j])];
            [tree addObject:@(children[j])];
        }
        if (tree.count > TSConsoleProcessLimit)
            return nil;
    }
    return tree;
}

@interface TSProcessTreeSample ()
@property (nonatomic, readwrite, getter=isValid) BOOL valid;
@property (nonatomic, readwrite) BOOL rootRead;
@property (nonatomic, readwrite) BOOL rootGone;
@property (nonatomic, readwrite, copy) NSSet<NSString *> *members;
@property (nonatomic, readwrite) double seconds;
@end

@implementation TSProcessTreeSample
+ (instancetype)sampleOfProcess:(pid_t)root
{
    TSProcessTreeSample *sample = [self new];
    if (root <= 0) {
        sample.rootGone = YES;
        return sample;
    }
    // The first list, and the times of its processes.
    NSArray<NSNumber *> *before = TSProcessTree(root);
    if (!before) {
        TSProcessUsage usage = TSReadProcessUsage(root);
        sample.rootRead = usage.read;
        sample.rootGone = !usage.read && usage.error == ESRCH;
        return sample;
    }
    NSMutableSet<NSString *> *members = [NSMutableSet set];
    double seconds = 0;
    for (NSNumber *pid in before) {
        TSProcessUsage usage = TSReadProcessUsage(pid.intValue);
        if (pid.intValue == root) {
            sample.rootRead = usage.read;
            sample.rootGone = !usage.read && usage.error == ESRCH;
        }
        if (!usage.read)
            return sample;
        [members addObject:[NSString stringWithFormat:@"%d:%llu", pid.intValue, usage.start]];
        seconds += usage.seconds;
    }
#ifdef TS_CONSOLE_WAIT_TEST
    // The tests wait for a child here, between the two lists.
    extern void TSConsoleWaitTestBetweenLists(void);
    TSConsoleWaitTestBetweenLists();
#endif
    // The second list, with the starts read again: a process that ended and was waited for meanwhile,
    // or a new one, makes the sample invalid.
    NSArray<NSNumber *> *after = TSProcessTree(root);
    if (!after)
        return sample;
    NSMutableSet<NSString *> *again = [NSMutableSet set];
    for (NSNumber *pid in after) {
        TSProcessUsage usage = TSReadProcessUsage(pid.intValue);
        if (!usage.read)
            return sample;
        [again addObject:[NSString stringWithFormat:@"%d:%llu", pid.intValue, usage.start]];
    }
    if (![members isEqualToSet:again])
        return sample;
    sample.valid = YES;
    sample.members = members;
    sample.seconds = seconds;
    return sample;
}

+ (instancetype)sampleWithMembers:(NSSet<NSString *> *)members seconds:(double)seconds
{
    TSProcessTreeSample *sample = [self new];
    sample.valid = YES;
    sample.rootRead = YES;
    sample.members = members;
    sample.seconds = seconds;
    return sample;
}

+ (instancetype)invalidSampleReadingRoot:(BOOL)rootRead
{
    TSProcessTreeSample *sample = [self new];
    sample.rootRead = rootRead;
    return sample;
}

+ (instancetype)rootGoneSample
{
    TSProcessTreeSample *sample = [self new];
    sample.rootGone = YES;
    return sample;
}
@end

#pragma mark - State of a run

@interface TSConsoleTimedSample : NSObject
@property (nonatomic) NSTimeInterval time;
@property (nonatomic, strong) TSProcessTreeSample *sample;
@end
@implementation TSConsoleTimedSample
@end

@interface TSConsoleWaitTracker ()
@property (nonatomic, readwrite) TSConsoleWait state;
@property (nonatomic, readwrite) TSConsoleCPU cpu;
@property (nonatomic, readwrite, copy) NSString *lastLine;
@property (nonatomic) BOOL lineCut;
@property (nonatomic) NSTimeInterval quietSince;
// The samples taken since the last output or input.
@property (nonatomic, strong) NSMutableArray<TSConsoleTimedSample *> *samples;
@property (nonatomic) BOOL rootEverRead;
@property (nonatomic) NSUInteger rootFailures;
@end

@implementation TSConsoleWaitTracker
- (instancetype)initAt:(NSTimeInterval)now
{
    self = [super init];
    if (self) {
        _lastLine = @"";
        _samples = [NSMutableArray array];
        _quietSince = now;
    }
    return self;
}

- (void)startOverAt:(NSTimeInterval)now
{
    self.state = TSConsoleNotWaiting;
    self.quietSince = now;
    [self.samples removeAllObjects];
    if (self.cpu != TSConsoleCPUUnavailable)
        self.cpu = TSConsoleCPUPending;
}

- (void)receiveOutput:(NSString *)text at:(NSTimeInterval)now
{
    if (text.length) {
        NSRange lineBreak = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\n\r"] options:NSBackwardsSearch];
        NSString *line;
        if (lineBreak.location != NSNotFound) {
            line = [text substringFromIndex:NSMaxRange(lineBreak)];
            self.lineCut = NO;
        } else
            line = [self.lastLine stringByAppendingString:text];
        if (line.length > TSConsoleLineLimit) {
            line = [line substringFromIndex:line.length - TSConsoleLineLimit];
            self.lineCut = YES;
        }
        self.lastLine = line;
    }
    [self startOverAt:now];
}

- (void)inputSentAt:(NSTimeInterval)now
{
    self.lastLine = @"";
    self.lineCut = NO;
    [self startOverAt:now];
}

- (BOOL)addSample:(TSProcessTreeSample *)sample at:(NSTimeInterval)now
{
    if (sample.rootRead)
        self.rootEverRead = YES;
    else if (!sample.rootGone && !self.rootEverRead && self.cpu != TSConsoleCPUUnavailable &&
             ++self.rootFailures >= TSConsoleUnavailableFailures)
        self.cpu = TSConsoleCPUUnavailable;
    TSConsoleTimedSample *timed = [TSConsoleTimedSample new];
    timed.time = now;
    timed.sample = sample;
    [self.samples addObject:timed];
    // The windows end at this sample: when it is not valid, no earlier window is used.
    BOOL hasPromptWindow = NO, hasPresumedWindow = NO;
    double promptWindowCPU = 0, presumedWindowCPU = 0;
    if (sample.valid) {
        for (NSInteger i = (NSInteger)self.samples.count - 2; i >= 0 && !hasPresumedWindow; i--) {
            TSProcessTreeSample *earlier = self.samples[(NSUInteger)i].sample;
            // A window ends at a sample that is not valid, or where the processes change.
            if (!earlier.valid || ![earlier.members isEqualToSet:sample.members])
                break;
            NSTimeInterval length = now - self.samples[(NSUInteger)i].time;
            double used = sample.seconds - earlier.seconds;
            if (used < 0)
                break;
            if (!hasPromptWindow && length >= TSConsolePromptWindow) {
                hasPromptWindow = YES;
                promptWindowCPU = used;
            }
            if (length >= TSConsolePresumedWindow) {
                hasPresumedWindow = YES;
                presumedWindowCPU = used;
            }
        }
    }
    if (self.cpu != TSConsoleCPUUnavailable)
        self.cpu = (hasPromptWindow || hasPresumedWindow) ? TSConsoleCPUValid : TSConsoleCPUPending;
    TSConsoleWait wait = TSConsoleJudgeWait(TSConsoleLineIsPrompt(self.lastLine, !self.lineCut), now - self.quietSince, self.cpu,
                                            hasPromptWindow, promptWindowCPU, hasPresumedWindow, presumedWindowCPU);
    if ((self.state == TSConsoleNotWaiting && wait != TSConsoleNotWaiting) ||
        (self.state == TSConsolePresumedWait && wait == TSConsoleCertainWait)) {
        self.state = wait;
        return YES;
    }
    return NO;
}
@end

#pragma mark - Detector

@interface TSConsoleWaitDetector ()
@property (nonatomic, copy) void (^handler)(TSConsoleWaitDetector *detector, TSConsoleWait wait);
@property (nonatomic, strong) TSConsoleWaitTracker *tracker;
@property (nonatomic, readwrite) pid_t process;
@property (nonatomic, readwrite, getter=isStopped) BOOL stopped;
@property (nonatomic) BOOL started;
@property (nonatomic) NSUInteger tick;
@end

@implementation TSConsoleWaitDetector
- (instancetype)initWithHandler:(void (^)(TSConsoleWaitDetector *, TSConsoleWait))handler
{
    self = [super init];
    if (self) {
        _handler = [handler copy];
        _clock = ^NSTimeInterval { return NSProcessInfo.processInfo.systemUptime; };
        _sampler = ^TSProcessTreeSample *(pid_t process) { return [TSProcessTreeSample sampleOfProcess:process]; };
        _tracker = [[TSConsoleWaitTracker alloc] initAt:_clock()];
    }
    return self;
}

- (TSConsoleWait)state { return self.stopped ? TSConsoleNotWaiting : self.tracker.state; }
- (TSConsoleCPU)cpu { return self.tracker.cpu; }
- (NSString *)lastLine { return self.tracker.lastLine; }

// The next sample comes a sample interval after the last one was taken, so that two intervals
// always make at least the shorter window.
- (void)scheduleSample
{
    NSUInteger tick = ++self.tick;
    __weak TSConsoleWaitDetector *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TSConsoleSampleInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TSConsoleWaitDetector *detector = weakSelf;
        if (detector && !detector.stopped && detector.tick == tick)
            [detector takeSample];
    });
}

- (void)takeSample
{
    TSProcessTreeSample *sample = self.sampler(self.process);
    NSTimeInterval now = self.clock();
    BOOL changed = [self.tracker addSample:sample at:now];
    // The run has ended; its end stops the detector.
    BOOL more = !sample.rootGone && self.tracker.state != TSConsoleCertainWait;
    if (more)
        [self scheduleSample];
    if (changed && self.handler)
        self.handler(self, self.tracker.state);
}

- (void)startWithProcess:(pid_t)process
{
    if (self.stopped || self.started)
        return;
    self.started = YES;
    self.process = process;
    [self.tracker receiveOutput:@"" at:self.clock()];
    [self scheduleSample];
}

- (void)receiveOutput:(NSString *)text
{
    if (self.stopped)
        return;
    [self.tracker receiveOutput:text at:self.clock()];
    if (self.started)
        [self scheduleSample];
}

- (void)inputSent
{
    if (self.stopped)
        return;
    [self.tracker inputSentAt:self.clock()];
    if (self.started)
        [self scheduleSample];
}

- (void)stop
{
    self.stopped = YES;
    self.tick++;
    self.handler = nil;
}
@end

#pragma mark - Where Show Console returns

@interface TSConsoleReturnTracker ()
// Weak, the window key last first.
@property (nonatomic, strong) NSPointerArray *windows;
@end

// Enough for the windows of the documents one works with.
static const NSUInteger TSConsoleReturnTrackerLimit = 64;

@implementation TSConsoleReturnTracker
+ (TSConsoleReturnTracker *)sharedTracker
{
    static TSConsoleReturnTracker *tracker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tracker = [TSConsoleReturnTracker new];
        // Synchronously, before the window that becomes key hears of it.
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResignKeyNotification object:nil queue:nil
            usingBlock:^(NSNotification *notification) { [tracker windowResignedKey:notification.object]; }];
    });
    return tracker;
}

- (instancetype)init
{
    self = [super init];
    if (self != nil)
        _windows = [NSPointerArray weakObjectsPointerArray];
    return self;
}

- (void)windowResignedKey:(NSWindow *)window
{
    if (![window isKindOfClass:[NSWindow class]] || self.isReturnWindow == nil || !self.isReturnWindow(window))
        return;
    // Rebuilt from the windows still there, so that windows that are gone leave no gaps.
    NSPointerArray *windows = [NSPointerArray weakObjectsPointerArray];
    [windows addPointer:(__bridge void *)window];
    for (NSWindow *earlier in self.windows.allObjects)
        if (earlier != window && windows.count < TSConsoleReturnTrackerLimit)
            [windows addPointer:(__bridge void *)earlier];
    self.windows = windows;
}

- (nullable NSWindow *)lastWindowPassingTest:(BOOL (NS_NOESCAPE ^)(NSWindow *window))test
{
    for (NSWindow *window in self.windows.allObjects)
        if (test(window))
            return window;
    return nil;
}

- (nullable NSWindow *)lastWindow
{
    return [self lastWindowPassingTest:^BOOL(NSWindow *window) { return YES; }];
}
@end

NSWindow *TSConsoleReturnWindow(NSWindow *origin, BOOL (NS_NOESCAPE ^accepts)(NSWindow *window))
{
    if (origin != nil && accepts(origin))
        return origin;
    return [[TSConsoleReturnTracker sharedTracker] lastWindowPassingTest:accepts];
}

#pragma mark - Putting the console back

NSWindow *TSConsoleLowerTarget(NSWindow *console, NSArray<NSWindow *> *candidates)
{
    NSWindow *target = nil;
    for (NSWindow *window in candidates) {
        if (window == console || !window.isVisible || window.isMiniaturized || !window.isOnActiveSpace || window.level != console.level)
            continue;
        if (target == nil || window.orderedIndex < target.orderedIndex)
            target = window;
    }
    return target;
}

void TSConsoleLower(NSWindow *console, NSArray<NSWindow *> *candidates)
{
    NSWindow *target = TSConsoleLowerTarget(console, candidates);
    // The console is only put back, never brought forward.
    if (target == nil || !console.isVisible || console.orderedIndex > target.orderedIndex)
        return;
    [console orderWindow:NSWindowBelow relativeTo:target.windowNumber];
}

BOOL TSConsoleCoversFullScreen(NSWindow *console, NSArray<NSWindow *> *candidates)
{
    for (NSWindow *window in candidates) {
        // On another display, the console is among ordinary windows.
        if (window != console && (window.styleMask & NSWindowStyleMaskFullScreen) && window.isVisible && window.isOnActiveSpace &&
            NSIntersectsRect(window.frame, console.frame))
            return YES;
    }
    return NO;
}
