#pragma once
#import <Foundation/Foundation.h>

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
// `percent` counts as the same. Only values from `least` to `most` are used; NSNotFound when none
// is left in that direction.
static inline NSInteger TSZoomStep(double percent, NSInteger direction, double least, double most)
{
    if (direction > 0) {
        for (NSUInteger i = 0; i < TSZoomStepCount; i++) {
            NSInteger step = TSZoomSteps[i];
            if (step > percent + 0.5 && step >= least)
                return step <= most ? step : NSNotFound;
        }
    } else if (direction < 0) {
        for (NSUInteger i = TSZoomStepCount; i > 0; i--) {
            NSInteger step = TSZoomSteps[i - 1];
            if (step < percent - 0.5 && step <= most)
                return step >= least ? step : NSNotFound;
        }
    }
    return NSNotFound;
}

NS_ASSUME_NONNULL_END
