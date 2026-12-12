#import "TSAlertQueue.h"

@interface TSQueuedAlert : NSObject
@property (nonatomic, strong) NSAlert *alert;
@property (nonatomic, copy, nullable) NSString *group;
@end

@implementation TSQueuedAlert
@end

@interface TSAlertQueue ()
@property (nonatomic, strong) NSMutableArray<TSQueuedAlert *> *waiting;
@property (nonatomic, strong, nullable) TSQueuedAlert *shown;
@property (nonatomic) BOOL scheduled;
@end

@implementation TSAlertQueue

+ (TSAlertQueue *)sharedQueue
{
    static TSAlertQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = [[TSAlertQueue alloc] init]; });
    return queue;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _waiting = [NSMutableArray array];
        _presenter = ^(NSAlert *alert) { [alert runModal]; };
        _otherModalIsShown = ^BOOL { return NSApp.modalWindow != nil; };
    }
    return self;
}

- (BOOL)hasAlertInGroup:(NSString *)group
{
    if ([self.shown.group isEqualToString:group])
        return YES;
    for (TSQueuedAlert *item in self.waiting)
        if ([item.group isEqualToString:group])
            return YES;
    return NO;
}

- (BOOL)showAlert:(NSAlert *)alert group:(nullable NSString *)group
{
    if ((group != nil) && [self hasAlertInGroup:group])
        return NO;
    TSQueuedAlert *item = [[TSQueuedAlert alloc] init];
    item.alert = alert;
    item.group = group;
    [self.waiting addObject:item];
    [self scheduleNext:0];
    return YES;
}

- (void)scheduleNext:(NSTimeInterval)delay
{
    if (self.scheduled)
        return;
    self.scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.scheduled = NO;
        [self showNext];
    });
}

- (void)showNext
{
    // The main queue also runs while an alert is up: the next one waits until it is closed.
    if ((self.shown != nil) || (self.waiting.count == 0))
        return;
    if (self.otherModalIsShown()) {
        [self scheduleNext:0.25];
        return;
    }
    TSQueuedAlert *item = self.waiting.firstObject;
    [self.waiting removeObjectAtIndex:0];
    self.shown = item;
    self.presenter(item.alert);
    self.shown = nil;
    [self scheduleNext:0];
}

@end
