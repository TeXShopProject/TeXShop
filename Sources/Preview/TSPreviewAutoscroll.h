#import <AppKit/AppKit.h>
#import <objc/runtime.h>

// PDFKit follows a text selection drag in a loop of its own until the mouse button goes
// up. Whenever the pointer is outside the view, that loop scrolls with -autoscroll: of the
// clip view, and the pages drawn for the scroll are autoreleased. Nothing in the loop
// empties the autorelease pool, so they all stay until the button goes up: a long drag
// past the top or bottom of a preview made the app gigabytes larger and slow.
//
// The clip view of a preview is marked, and -autoscroll: of NSClipView runs a marked clip
// view's scroll in an autorelease pool of its own. It answers only YES or NO, so nothing
// made in the pool is used after it. Scrolling and selecting stay PDFKit's own, and other
// clip views are left as they are. The clip view is marked rather than given a class of its
// own because PDFKit observes it, which already gives it a class key-value observing makes.

static inline const void *TSPreviewAutoscrollPoolKey(void) {
    return sel_getUid("tsPreviewAutoscrollPool");
}

static inline void TSPreviewInstallAutoscrollPool(void) {
    const void *key = TSPreviewAutoscrollPoolKey();
    @synchronized (NSClipView.class) {
        if (objc_getAssociatedObject(NSClipView.class, key)) return;
        SEL sel = @selector(autoscroll:);
        Method own = NULL;
        unsigned count = 0;
        Method *methods = class_copyMethodList(NSClipView.class, &count);
        for (unsigned i = 0; i < count; i++) if (method_getName(methods[i]) == sel) own = methods[i];
        free(methods);
        IMP original = own ? method_getImplementation(own)
                           : class_getMethodImplementation(class_getSuperclass(NSClipView.class), sel);
        IMP hook = imp_implementationWithBlock(^BOOL(__unsafe_unretained NSClipView *clip, NSEvent *event) {
            if (!objc_getAssociatedObject(clip, key))
                return ((BOOL (*)(__unsafe_unretained id, SEL, NSEvent *))original)(clip, sel, event);
            @autoreleasepool {
                return ((BOOL (*)(__unsafe_unretained id, SEL, NSEvent *))original)(clip, sel, event);
            }
        });
        if (own) method_setImplementation(own, hook);
        else class_addMethod(NSClipView.class, sel, hook,
                             method_getTypeEncoding(class_getInstanceMethod(NSView.class, sel)));
        objc_setAssociatedObject(NSClipView.class, key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

// Called before PDFKit gets a mouse down, so the clip view in use then is the one marked,
// also after PDFKit has put in a new one.
static inline void TSPreviewPoolAutoscroll(NSClipView *clip) {
    if (!clip) return;
    TSPreviewInstallAutoscrollPool();
    if (!objc_getAssociatedObject(clip, TSPreviewAutoscrollPoolKey()))
        objc_setAssociatedObject(clip, TSPreviewAutoscrollPoolKey(), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
