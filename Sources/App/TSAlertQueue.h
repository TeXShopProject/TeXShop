// Alerts that come while another alert is shown wait for it: one at a time, in the order they came,
// each as an application alert (runModal), not a sheet of a window that may close meanwhile.

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSAlertQueue : NSObject

@property (class, nonatomic, readonly) TSAlertQueue *sharedQueue;

// Shows the alert after the ones before it. With a group, an alert of the same group that is shown or
// waiting makes this one be dropped; the result says whether it was taken. Call on the main thread.
- (BOOL)showAlert:(NSAlert *)alert group:(nullable NSString *)group;

// Whether an alert of the group is shown or waiting.
- (BOOL)hasAlertInGroup:(NSString *)group;

// For tests: shows an alert instead of runModal, and says whether another modal window is up.
@property (nonatomic, copy) void (^presenter)(NSAlert *alert);
@property (nonatomic, copy) BOOL (^otherModalIsShown)(void);

@end

NS_ASSUME_NONNULL_END
