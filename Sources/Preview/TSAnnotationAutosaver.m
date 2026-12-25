// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationAutosaver.m
 *
 * See TSAnnotationAutosaver.h.
 */

#import "TSAnnotationAutosaver.h"
#import "TSAnnotationGuard.h"

// Changes that go on without a pause are saved after this long.
static const NSTimeInterval TSLongestWait = 30;

@implementation TSAnnotationAutosaver {
    NSTimeInterval _delay;
    // How long the last save took: a PDF that takes long is saved less often.
    NSTimeInterval _duration;
    TSAnnotationWrittenFile *_file;
    // How the pages were turned when the user saved. Those turned in the Preview since are not turned in the file.
    NSArray<NSNumber *> *_rotations;
    NSDate *_unsavedSince;
    NSTimer *_timer;
}

- (instancetype)initWithModel:(PDFDocument *)model url:(NSURL *)url delay:(NSTimeInterval)delay
{
    if ((self = [super init])) {
        _model = model;
        _url = [url copy];
        _delay = delay;
        _file = TSAnnotationSavedFile(model);
        _rotations = TSAnnotationRotations(model);
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(annotationsChanged:)
                                                   name:TSAnnotationsDidChangeNotification object:model];
        // Changed while the panel was up.
        [self annotationsChanged:nil];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_timer invalidate];
}

- (void)annotationsChanged:(nullable NSNotification *)notification
{
    PDFDocument *model = self.model;
    if (_stopped || !TSAnnotationIsDirty(model))
        return;
    if (_unsavedSince == nil)
        _unsavedSince = [NSDate date];
    NSTimeInterval pause = MAX(_delay, 10 * _duration);
    NSTimeInterval left = MAX(TSLongestWait, pause) + _unsavedSince.timeIntervalSinceNow;
    [self saveAfter:MAX(0, MIN(pause, left))];
}

- (void)saveAfter:(NSTimeInterval)delay
{
    [_timer invalidate];
    __weak TSAnnotationAutosaver *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        [weakSelf timeToSave];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSDefaultRunLoopMode];
}

- (void)timeToSave
{
    _timer = nil;
    if (TSAnnotationIsBusy(self.model) || (self.isEditing && self.isEditing())) {
        [self saveAfter:_delay];
        return;
    }
    [self saveNow];
}

- (BOOL)saveNow
{
    [_timer invalidate];
    _timer = nil;
    PDFDocument *model = self.model;
    if (_stopped || model == nil || TSAnnotationIsBusy(model))
        return NO;
    _unsavedSince = nil;
    if (!TSAnnotationIsDirty(model)) {
        [self checkFile];
        return !TSAnnotationIsDirty(model);
    }
    BOOL (^mayReplace)(NSURL *) = self.mayReplace;
    __block BOOL changedByAnother = NO;
    TSAnnotationWrittenFile *file = _file;
    NSDate *start = [NSDate date];
    BOOL saved = TSAnnotationWriteAllPagesTurned(model, _url, _rotations, ^BOOL(NSURL *place) {
        if (mayReplace && !mayReplace(place))
            return NO;
        changedByAnother = !file.unchanged;
        return !changedByAnother;
    });
    // The file is no longer the one that was saved: it is left as it is.
    if (changedByAnother) {
        [self stop];
        TSAnnotationForgetSave(model);
    }
    if (!saved)
        return NO;
    _duration = -start.timeIntervalSinceNow;
    _file = TSAnnotationSavedFile(model);
    if (self.didSave)
        self.didSave(_url);
    return !TSAnnotationIsDirty(model);
}

- (void)checkFile
{
    PDFDocument *model = self.model;
    if (_stopped || model == nil || TSAnnotationIsDirty(model) || _file.kept)
        return;
    [self stop];
    TSAnnotationForgetSave(model);
}

- (void)stop
{
    _stopped = YES;
    [_timer invalidate];
    _timer = nil;
}

@end
