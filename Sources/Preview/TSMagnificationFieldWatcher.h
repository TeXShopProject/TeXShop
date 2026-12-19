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

void TSApplyMagnificationFieldWhenLeft(NSTextField * _Nullable field)
{
    static char TSMagnificationFieldWatcherKey;
    if (field == nil || objc_getAssociatedObject(field, &TSMagnificationFieldWatcherKey) != nil)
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
        NSTextField *leftField = strongWatcher.field;
        if (strongWatcher == nil || leftField == nil || !strongWatcher.typed)
            return;
        strongWatcher.typed = NO;
        // Return has sent the action already.
        NSNumber *movement = note.userInfo[@"NSTextMovement"];
        if ([movement isKindOfClass:NSNumber.class] && movement.integerValue == NSReturnTextMovement)
            return;
        if (leftField.action != NULL)
            [NSApp sendAction:leftField.action to:leftField.target from:leftField];
    }];
    watcher.observers = @[begin, end];
    objc_setAssociatedObject(field, &TSMagnificationFieldWatcherKey, watcher, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

NS_ASSUME_NONNULL_END
