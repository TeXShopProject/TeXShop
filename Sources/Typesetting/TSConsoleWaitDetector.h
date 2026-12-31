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

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Settings › Console › Show Console (ConsoleBehavior).
typedef NS_ENUM(NSInteger, TSConsoleBehavior) {
    TSConsoleShowAlways = 0,
    TSConsoleShowOnError = 1,
    // Shown in front when typesetting begins, then put back; the keyboard stays where it is.
    TSConsoleShowKeepingFocus = 2,
};

// 0, 1 and 2 as they are; any other value is 0. The former false and true read as 0 and 1.
// Inline, so that the settings read it without the rest of this file.
static inline TSConsoleBehavior TSConsoleBehaviorFromValue(NSInteger value)
{
    return (value == TSConsoleShowOnError || value == TSConsoleShowKeepingFocus) ? (TSConsoleBehavior)value : TSConsoleShowAlways;
}

// How a run of TeX, or of another program writing to a console, waits for the user.
typedef NS_ENUM(NSInteger, TSConsoleWait) {
    TSConsoleNotWaiting = 0,
    // The last line is a prompt of TeX, nothing has been written for a while, and the processes
    // of the run have used almost no CPU time meanwhile.
    TSConsoleCertainWait = 1,
    // Nothing has been written for long, and the processes of the run have used almost no CPU time.
    TSConsolePresumedWait = 2,
};

typedef NS_ENUM(NSInteger, TSConsoleCPU) {
    // No window of CPU time can be used yet, or the last one is not valid.
    TSConsoleCPUPending = 0,
    // The CPU time of the run cannot be read: prompts are judged by their text alone.
    TSConsoleCPUUnavailable = 1,
    TSConsoleCPUValid = 2,
};

// What a console does when it is not key.
typedef NS_ENUM(NSInteger, TSConsoleShowing) {
    TSConsoleShowNothing = 0,
    // Ordered to the front; the keyboard stays where it is.
    TSConsoleShowInFront = 1,
    // Ordered to the front and made key.
    TSConsoleShowAsKey = 2,
};

extern const NSTimeInterval TSConsoleSampleInterval;    // between two samples of CPU time while nothing is written
extern const NSTimeInterval TSConsolePromptQuiet;       // without output after a prompt
extern const NSTimeInterval TSConsolePresumedQuiet;     // without output for a presumed wait
extern const NSTimeInterval TSConsolePromptWindow;      // CPU time measured over at least this, after a prompt
extern const NSTimeInterval TSConsolePresumedWindow;    // CPU time measured over at least this, for a presumed wait
extern const double TSConsolePromptCPULimit;            // CPU seconds below which a prompt is a wait
extern const double TSConsolePresumedCPULimit;          // CPU seconds below which a long quiet is a wait
extern const NSUInteger TSConsoleUnavailableFailures;   // failed reads of the first process, from the start of a run
extern const NSTimeInterval TSConsoleLowerDelay;        // Show Without Changing Focus puts the console back after this

// The last line of output, without the white space around it, is a prompt of TeX: "?", "*", "**",
// a line ending with "Enter file name:" or "Please type another input file name:", or the prompt
// of \read and \typein, a control sequence and "=", with one space before it in LuaTeX.
// A line that was too long to keep whole is only compared at its end.
BOOL TSConsoleLineIsPrompt(NSString *line, BOOL wholeLine);
// The unfinished last line is a prompt of TeX, or looks like a question of another program: it ends with "?" or ":".
BOOL TSConsoleLineMayAsk(NSString *line);

// The wait at a given time. quiet: seconds without output or input. The windows end at the last sample
// and measure the CPU seconds used by the processes of the run over at least TSConsolePromptWindow
// and TSConsolePresumedWindow.
TSConsoleWait TSConsoleJudgeWait(BOOL prompt, NSTimeInterval quiet, TSConsoleCPU cpu,
                                 BOOL hasPromptWindow, double promptWindowCPU,
                                 BOOL hasPresumedWindow, double presumedWindowCPU);

// What the console of a document (experiment NO) or the Experiment console does at a wait, and at a
// "file:line:" error line at which TeX goes on.
TSConsoleShowing TSConsoleShowingForWait(BOOL experiment, TSConsoleBehavior behavior, TSConsoleWait wait);
TSConsoleShowing TSConsoleShowingForFileLineError(BOOL experiment, TSConsoleBehavior behavior);

// The CPU time of a process and of all its descendants, read twice for the list of processes.
@interface TSProcessTreeSample : NSObject
// The same processes were found before and after their times were read, and every time was read.
@property (nonatomic, readonly, getter=isValid) BOOL valid;
// The first process was read.
@property (nonatomic, readonly) BOOL rootRead;
// The first process no longer exists.
@property (nonatomic, readonly) BOOL rootGone;
// Each process as "pid:start", its start in Mach absolute time.
@property (nonatomic, readonly, copy, nullable) NSSet<NSString *> *members;
// User and system time of the processes and of their children that have been waited for.
@property (nonatomic, readonly) double seconds;
+ (instancetype)sampleOfProcess:(pid_t)root;
+ (instancetype)sampleWithMembers:(NSSet<NSString *> *)members seconds:(double)seconds;
+ (instancetype)invalidSampleReadingRoot:(BOOL)rootRead;
+ (instancetype)rootGoneSample;
@end

// The state of one run without timers, for given times and samples.
@interface TSConsoleWaitTracker : NSObject
@property (nonatomic, readonly) TSConsoleWait state;
@property (nonatomic, readonly) TSConsoleCPU cpu;
// The part of the output after its last line break.
@property (nonatomic, readonly, copy) NSString *lastLine;
- (instancetype)initAt:(NSTimeInterval)now;
- (void)receiveOutput:(NSString *)text at:(NSTimeInterval)now;
// TeX goes on at the start of a line and is no longer waiting.
- (void)inputSentAt:(NSTimeInterval)now;
// Returns YES when the state has become a wait, or a presumed wait has become a certain one.
- (BOOL)addSample:(TSProcessTreeSample *)sample at:(NSTimeInterval)now;
@end

// Watches one run: its output, the input sent to it, and the CPU time of its processes. All methods and
// the handler run on the main thread. The handler is called once when the run begins to wait, and again
// when a presumed wait becomes a certain one; new output or input starts over.
@interface TSConsoleWaitDetector : NSObject
- (instancetype)initWithHandler:(void (^)(TSConsoleWaitDetector *detector, TSConsoleWait wait))handler;
@property (nonatomic, readonly) TSConsoleWait state;     // TSConsoleNotWaiting once stopped
@property (nonatomic, readonly) TSConsoleCPU cpu;
@property (nonatomic, readonly, copy) NSString *lastLine;
@property (nonatomic, readonly) pid_t process;
@property (nonatomic, readonly, getter=isStopped) BOOL stopped;
@property (nonatomic, copy) NSTimeInterval (^clock)(void);
@property (nonatomic, copy) TSProcessTreeSample *_Nonnull (^sampler)(pid_t process);
- (void)startWithProcess:(pid_t)process;
- (void)receiveOutput:(NSString *)text;
- (void)inputSent;
- (void)stop;
@end

// The windows a console may return to with Show Console, in the order they were last key: the source,
// Preview, combined window and log of any document, and the Experiment panels. Consoles, Settings and
// other panels are not kept.
@interface TSConsoleReturnTracker : NSObject
+ (TSConsoleReturnTracker *)sharedTracker;
// The window that was key last among them.
@property (nonatomic, weak, readonly, nullable) NSWindow *lastWindow;
@property (nonatomic, copy, nullable) BOOL (^isReturnWindow)(NSWindow *window);
- (void)windowResignedKey:(NSWindow *)window;
// The window that was key last among those test accepts; nil: none.
- (nullable NSWindow *)lastWindowPassingTest:(BOOL (NS_NOESCAPE ^)(NSWindow *window))test;
@end

// Where Show Console in a console returns: origin, the window the console was made key from, when
// accepts takes it, or else the window accepts takes that was key last. nil: none.
NSWindow *_Nullable TSConsoleReturnWindow(NSWindow *_Nullable origin, BOOL (NS_NOESCAPE ^accepts)(NSWindow *window));

// The window the console is put just below: the frontmost visible candidate, not minimized, on the
// active space and at the level of the console. nil: none.
NSWindow *_Nullable TSConsoleLowerTarget(NSWindow *console, NSArray<NSWindow *> *candidates);
// Puts the console just below that window, when it is in front of it.
void TSConsoleLower(NSWindow *console, NSArray<NSWindow *> *candidates);
// Whether the console comes in front of one of these windows wherever it is ordered: macOS keeps a window
// in full screen behind the other windows of its space.
BOOL TSConsoleCoversFullScreen(NSWindow *console, NSArray<NSWindow *> *candidates);

NS_ASSUME_NONNULL_END
