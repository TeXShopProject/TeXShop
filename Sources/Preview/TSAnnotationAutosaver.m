// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationAutosaver.m
 *
 * See TSAnnotationAutosaver.h.
 */

#import "TSAnnotationAutosaver.h"
#import "TSAnnotationGuard.h"
#import "TSExternalPDFReload.h"

@implementation TSAnnotationAutosaver {
    NSTimeInterval _delay;
    // How long the last save took: a PDF that takes long is saved less often.
    NSTimeInterval _duration;
    NSString *_fileState;
    NSTimer *_timer;
}

- (instancetype)initWithModel:(PDFDocument *)model url:(NSURL *)url delay:(NSTimeInterval)delay
{
    if ((self = [super init])) {
        _model = model;
        _url = [url copy];
        _delay = delay;
        _fileState = TSExternalPDFSignature(url.path);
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
    if (_stopped || !TSAnnotationIsDirty(self.model))
        return;
    [self saveAfter:MAX(_delay, 10 * _duration)];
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
    if (!TSAnnotationIsDirty(model))
        return YES;
    BOOL (^mayReplace)(NSURL *) = self.mayReplace;
    __block BOOL changedByAnother = NO;
    NSString *state = _fileState;
    NSDate *start = [NSDate date];
    BOOL saved = TSAnnotationWriteAllPages(model, _url, ^BOOL(NSURL *place) {
        changedByAnother = state == nil || ![state isEqualToString:TSExternalPDFSignature(place.path)];
        return !changedByAnother && (mayReplace == nil || mayReplace(place));
    });
    // The file is no longer the one that was saved: it is left as it is.
    if (changedByAnother)
        [self stop];
    if (!saved)
        return NO;
    _duration = -start.timeIntervalSinceNow;
    _fileState = TSExternalPDFSignature(_url.path);
    if (self.didSave)
        self.didSave(_url);
    return !TSAnnotationIsDirty(model);
}

- (void)stop
{
    _stopped = YES;
    [_timer invalidate];
    _timer = nil;
}

@end
