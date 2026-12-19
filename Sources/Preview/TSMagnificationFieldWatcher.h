#pragma once
// The definition of TSApplyMagnificationFieldWhenLeft (declared in TSZoomSteps.h). Imported by
// MyPDFKitView.m alone, and by its test (Tests/run-magnification-field-leaving.py).
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSZoomSteps.h"

NS_ASSUME_NONNULL_BEGIN

// TSApplyMagnificationFieldWhenLeft (TSZoomSteps.h): watches one field for the whole of its life.
@interface TSMagnificationFieldWatcher : NSObject
@property (nonatomic, weak, nullable) NSTextField *field;
@property (nonatomic) BOOL typed;
@property (nonatomic, copy) NSArray<id> *observers;
@end

@implementation TSMagnificationFieldWatcher
- (void)dealloc
{
    for (id observer in self.observers)
        [NSNotificationCenter.defaultCenter removeObserver:observer];
}
@end

static char TSMagnificationFieldWatcherKey;

void TSApplyMagnificationFieldWhenLeft(NSTextField * _Nullable maybeField)
{
    if (maybeField == nil)
        return;
    NSTextField *field = (NSTextField * _Nonnull)maybeField;
    if (objc_getAssociatedObject(field, &TSMagnificationFieldWatcherKey) != nil)
        return;
    TSMagnificationFieldWatcher *watcher = [[TSMagnificationFieldWatcher alloc] init];
    watcher.field = field;
    __weak TSMagnificationFieldWatcher *weakWatcher = watcher;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id begin = [center addObserverForName:NSControlTextDidBeginEditingNotification object:field queue:nil usingBlock:^(NSNotification *note) {
        weakWatcher.typed = YES;
    }];
    id end = [center addObserverForName:NSControlTextDidEndEditingNotification object:field queue:nil usingBlock:^(NSNotification *note) {
        TSMagnificationFieldWatcher *strongWatcher = weakWatcher;
        if (strongWatcher == nil)
            return;
        BOOL typed = strongWatcher.typed;
        strongWatcher.typed = NO;
        NSTextField *maybeLeft = strongWatcher.field;
        if (maybeLeft != nil)
            objc_setAssociatedObject((NSTextField * _Nonnull)maybeLeft, TSMagnificationFieldUntypedReturnKey(), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // Return sends the action itself, right after this. Without typing it is marked, so that
        // TSMagnificationFieldActionWasTyped (TSZoomSteps.h) lets it change nothing; the mark goes
        // once the action has arrived.
        NSNumber *movement = note.userInfo[@"NSTextMovement"];
        if ([movement isKindOfClass:NSNumber.class] && movement.integerValue == NSReturnTextMovement) {
            if (!typed && maybeLeft != nil) {
                NSTextField *marked = (NSTextField * _Nonnull)maybeLeft;
                objc_setAssociatedObject(marked, TSMagnificationFieldUntypedReturnKey(), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                __weak NSTextField *weakMarked = marked;
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSTextField *stillMarked = weakMarked;
                    if (stillMarked != nil)
                        objc_setAssociatedObject((NSTextField * _Nonnull)stillMarked, TSMagnificationFieldUntypedReturnKey(), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                });
            }
            return;
        }
        SEL action = maybeLeft.action;
        if (!typed || maybeLeft == nil || action == NULL)
            return;
        NSTextField *leftField = (NSTextField * _Nonnull)maybeLeft;
        [NSApp sendAction:action to:leftField.target from:leftField];
    }];
    watcher.observers = @[begin, end];
    objc_setAssociatedObject(field, &TSMagnificationFieldWatcherKey, watcher, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

NS_ASSUME_NONNULL_END
