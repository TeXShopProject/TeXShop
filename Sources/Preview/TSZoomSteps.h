#pragma once
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

// The magnifications, in percent, that Zoom In and Zoom Out of a PDF go through. Neighbors differ
// by a factor of about 1.1 to 1.25, so each step changes the size by a similar ratio at any
// magnification, and every value is a round number. Zooming in and then out comes back to the
// same magnification.
static const NSInteger TSZoomSteps[] = {
    20, 25, 30, 35, 40, 50, 60, 70, 80, 90, 100, 110, 125, 150, 175, 200,
    250, 300, 350, 400, 500, 600, 700, 800, 1000, 1200, 1400, 1600, 2000 };
static const NSUInteger TSZoomStepCount = sizeof(TSZoomSteps) / sizeof(TSZoomSteps[0]);

// The magnification in percent that Zoom In (a positive direction) or Zoom Out (a negative one)
// goes to from `percent`: the nearest value of the list beyond it, also from a magnification
// between two of them, as pinching or Fit to Window leaves. A value within half a percent of
// `percent` counts as the same. Only values from `least` to `most` are used (a limit computed as
// 110.00000000000001 still allows 110); NSNotFound when none is left in that direction.
static inline NSInteger TSZoomStep(double percent, NSInteger direction, double least, double most)
{
    if (direction > 0) {
        for (NSUInteger i = 0; i < TSZoomStepCount; i++) {
            NSInteger step = TSZoomSteps[i];
            if (step > percent + 0.5 && step + 1e-6 >= least)
                return step <= most + 1e-6 ? step : NSNotFound;
        }
    } else if (direction < 0) {
        for (NSUInteger i = TSZoomStepCount; i > 0; i--) {
            NSInteger step = TSZoomSteps[i - 1];
            if (step < percent - 0.5 && step <= most + 1e-6)
                return step + 1e-6 >= least ? step : NSNotFound;
        }
    }
    return NSNotFound;
}

// The arrows beside a magnification only tell a direction: the stepper always rests at 1 between
// 0 and 2, so that the up arrow takes it to 2 and the down arrow to 0, whatever magnification is
// shown and whichever part of the window the arrows act on.
static inline void TSPrepareZoomStepper(id _Nullable stepper)
{
    if (![stepper isKindOfClass:[NSStepper class]])
        return;
    NSStepper *arrows = stepper;
    arrows.minValue = 0;
    arrows.maxValue = 2;
    arrows.increment = 1;
    arrows.valueWraps = NO;
    arrows.integerValue = 1;
}

// The direction of a click on arrows prepared by TSPrepareZoomStepper: 1 up, -1 down, 0 for none.
// The stepper rests at 1 again for the next click.
static inline NSInteger TSZoomStepperDirection(id _Nullable stepper)
{
    if (![stepper isKindOfClass:[NSStepper class]])
        return 0;
    NSStepper *arrows = stepper;
    NSInteger value = arrows.integerValue;
    arrows.integerValue = 1;
    return value > 1 ? 1 : value < 1 ? -1 : 0;
}

// The magnification field of the Preview and image window toolbars: a magnification typed in it
// is applied also when the field is left with Tab or a click elsewhere, as Return applies it, so
// that the field never shows a magnification that is not the one in use. Leaving the field
// without typing in it changes nothing. Defined in MyPDFKitView.m; a field is prepared once.
void TSApplyMagnificationFieldWhenLeft(NSTextField * _Nullable field);

// NO for the action that Return sends from such a field when nothing was typed in it: the
// magnification, fixed or fitted, then stays as it is. The field carries the mark from the end of
// that editing until the action has arrived (TSMagnificationFieldWatcher.h sets and clears it);
// YES for any other action, and for any other sender.
static inline const void * _Nonnull TSMagnificationFieldUntypedReturnKey(void)
{
    // A selector is the same in every file, unlike a static variable of this header.
    SEL key = sel_registerName("TSMagnificationFieldUntypedReturn");
    return (const void *)key;
}

static inline BOOL TSMagnificationFieldActionWasTyped(id _Nullable sender)
{
    if (sender == nil)
        return YES;
    return objc_getAssociatedObject((id _Nonnull)sender, TSMagnificationFieldUntypedReturnKey()) == nil;
}

NS_ASSUME_NONNULL_END
