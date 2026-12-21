// The console and the small panels of each localized TSDocument.nib, loaded
// without ordering a window and laid out as the application lays them out
// (ProductionLayout.inc):
//   * the console's row: Goto Error, the Finder button (".log" and the Finder),
//     Abort and Trash Aux Files. On macOS 26 and later they are rounded Liquid
//     Glass buttons in the row of the nib's bars, 3 points inside its top and its
//     bottom and 2 points from the sides, 4 points apart, the left
//     group from the left edge and the right group from the right edge, at least 12 points apart, each as wide as its title (the
//     buttons at the edges 1 point less, so the smallest width is what it was with 1-point sides), the output under
//     them as tall as under the bars, as it opens and at its smallest; the
//     smallest width is the nib's unless the buttons need more. On earlier systems
//     they are the square bars of the nib that fill the top edge;
//   * the former Statistics panel is no longer in the nib;
//   * the label of each Magnification panel shows its whole word on one line;
//   * the labels of the page number panels stand at least PageLabelGap from the
//     fields beside them.
// run-console-and-small-panels.py compiles this file with ProductionLayout.inc.
// Usage: ConsoleAndSmallPanels <language>=<compiled TSDocument.nib> ...
#import "TestAppKitIsolation.h"
#include "ProductionLayout.inc"

@interface PanelOwner : SpacingOwner {
@public id stringWindow, statisticsPanel, magnificationPanel, magnificationKitPanel, pagenumberPanel, pagenumberKitPanel;
@public CGFloat nibConsoleMinimum, nibOutputTop, nibRowBottom;
}
@end
@implementation PanelOwner @end

static int failures, checks;
static const CGFloat PageLabelGap = 4;   // as the TOUCH check of the layout checks
// The console row as decided for #109, fixed here apart from the product's constants.
static const CGFloat RowInset = 2, RowTopInset = 3, RowBottomInset = 3, ButtonSpacing = 4, GroupGap = 12;
static void Check(BOOL ok, NSString *what) { checks++; if (!ok) { failures++; printf("FAIL %s\n", what.UTF8String); } }
static void All(NSView *v, NSMutableArray *out) { [out addObject:v]; for (NSView *s in v.subviews) All(s, out); }

// Ink of a view drawn alone at its own size, in points from its left edge.
static NSRect Ink(NSView *view) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSInteger minX = NSIntegerMax, maxX = -1, minY = NSIntegerMax, maxY = -1;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++) for (NSInteger x = 0; x < rep.pixelsWide; x++) {
        NSUInteger p[4]; [rep getPixel:p atX:x y:y];
        if (p[3] > 40) { minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y); }
    }
    if (maxX < 0) return NSZeroRect;
    CGFloat scale = rep.pixelsWide / MAX(1, NSWidth(view.bounds));
    return NSMakeRect(minX / scale, minY / scale, (maxX - minX + 1) / scale, (maxY - minY + 1) / scale);
}

static void CheckConsole(NSWindow *console, NSString *lang, NSString *size, CGFloat nibMinimum, CGFloat rowBottom) {
    NSView *host = console.contentView;
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    for (NSView *v in host.subviews) if ([v isKindOfClass:NSButton.class] && !v.hidden) [buttons addObject:(NSButton *)v];
    [buttons sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) { return NSMinX(a.frame) < NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
    NSString *where = [NSString stringWithFormat:@"%@ console (%@)", lang, size];
    Check(buttons.count == 4, [NSString stringWithFormat:@"%@: four buttons (%lu)", where, (unsigned long)buttons.count]);
    if (buttons.count != 4) return;
    NSButton *finder = buttons[1];
    Check([finder.title isEqual:@".log"] && finder.image != nil && finder.imagePosition == NSImageTrailing && finder.action == NSSelectorFromString(@"showLogFileInFinder:"),
          [NSString stringWithFormat:@"%@: the second button is \".log\" and then the Finder", where]);
    Check([finder.toolTip isEqual:@"Show Log File in Finder"] && [finder.accessibilityLabel isEqual:@"Show Log File in Finder"], [where stringByAppendingString:@": the Finder button's help tag and VoiceOver name"]);
    CGFloat width = NSWidth(host.bounds), height = NSHeight(host.bounds);
    for (NSButton *b in buttons) {
        // The buttons at the edges give up a point at the smallest width; the title keeps its margins in the button.
        CGFloat giveBack = (TSConsoleUsesGlassButtons() && (b == buttons.firstObject || b == buttons.lastObject)) ? 1 : 0;
        Check(ceil(b.fittingSize.width) - giveBack <= NSWidth(b.frame) + 0.5, [NSString stringWithFormat:@"%@: \"%@\" is as wide as its title (%.1f of %.1f)", where, b.title, NSWidth(b.frame), ceil(b.fittingSize.width)]);
        // The glass buttons keep 8 points beside the title; the square bars of earlier systems only fit it.
        CGFloat sides = TSConsoleUsesGlassButtons() ? 16 : 0;
        Check(ceil(b.attributedTitle.size.width) + (b.image ? b.image.size.width : 0) + sides <= NSWidth(b.frame) + 0.5,
              [NSString stringWithFormat:@"%@: the title of \"%@\" keeps %.0f points on each side (%.1f in %.1f)", where, b.title, sides / 2, ceil(b.attributedTitle.size.width), NSWidth(b.frame)]);
    }
    if (TSConsoleUsesGlassButtons()) {
        if (@available(macOS 26.0, *)) {
            for (NSButton *b in buttons)
                Check(b.bezelStyle == NSBezelStyleGlass && b.borderShape == NSControlBorderShapeRoundedRectangle && fabs(NSMaxY(b.frame) - (height - RowTopInset)) < 0.5
                      && fabs(NSMinY(b.frame) - (rowBottom + RowBottomInset)) < 0.5,
                      [NSString stringWithFormat:@"%@: \"%@\" is a rounded Liquid Glass button 3 points inside the top and the bottom of the row of the bars (%.1f–%.1f of %.1f–%.1f)", where, b.title, NSMinY(b.frame), NSMaxY(b.frame), rowBottom, height]);
        }
        Check(fabs(NSMinX(buttons[0].frame) - RowInset) < 0.5 && fabs(NSMaxX(buttons[3].frame) - (width - RowInset)) < 0.5,
              [NSString stringWithFormat:@"%@: the groups start 2 points from the edges (%.1f, %.1f)", where, NSMinX(buttons[0].frame), width - NSMaxX(buttons[3].frame)]);
        Check(fabs(NSMinX(buttons[1].frame) - NSMaxX(buttons[0].frame) - ButtonSpacing) < 0.5 && fabs(NSMinX(buttons[3].frame) - NSMaxX(buttons[2].frame) - ButtonSpacing) < 0.5,
              [where stringByAppendingString:@": the buttons of a group stand 4 points apart"]);
        CGFloat gap = NSMinX(buttons[2].frame) - NSMaxX(buttons[1].frame);
        Check(gap >= GroupGap - 0.5, [NSString stringWithFormat:@"%@: the groups stand %.1f points apart (need %.0f)", where, gap, GroupGap]);
        printf("%s %s: width %.0f, smallest %.0f (nib %.0f), gap %.0f, Abort %.0fx%.0f, Finder %.0f\n", lang.UTF8String, size.UTF8String, width, console.contentMinSize.width, nibMinimum,
               gap, NSWidth(buttons[2].frame), NSHeight(buttons[2].frame), NSWidth(finder.frame));
    } else {
        for (NSButton *b in buttons)
            Check(b.bezelStyle == NSBezelStyleShadowlessSquare && fabs(NSMaxY(b.frame) - height) < 1.5,
                  [NSString stringWithFormat:@"%@: \"%@\" is a square bar at the top edge", where, b.title]);
        Check(NSMinX(buttons[0].frame) <= 1.5 && NSMaxX(buttons[3].frame) >= width - 1.5,
              [NSString stringWithFormat:@"%@: the bars reach both edges", where]);
        for (NSUInteger i = 1; i < buttons.count; i++)
            Check(NSMinX(buttons[i].frame) <= NSMaxX(buttons[i - 1].frame) + 0.5 || i == 2, [NSString stringWithFormat:@"%@: \"%@\" meets the bar before it", where, buttons[i].title]);
    }
}

NSView *ConsoleRowLaidOutInAnotherFile(void);   // ConsoleRowOtherUnit.m

int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    // As when the Experiment console opens first: its row is laid out from another source file. That
    // row too is placed again when its view narrows.
    NSView *otherHost = ConsoleRowLaidOutInAnotherFile();
    if (otherHost) {
        NSButton *stop = otherHost.subviews.firstObject;
        // Without autoresizing, only the row's own observer can bring the button to the new right edge.
        stop.autoresizingMask = NSViewNotSizable;
        [otherHost setFrameSize:NSMakeSize(300, 100)];
        Check(fabs(NSMaxX(stop.frame) - (300 - RowInset)) < 0.5, @"a row laid out from another source file is placed again when its view narrows");
    }
    for (int i = 1; i < argc; i++) {
        NSString *arg = @(argv[i]); NSRange eq = [arg rangeOfString:@"="];
        NSString *lang = [arg substringToIndex:eq.location];
        PanelOwner *owner = [PanelOwner new];
        NSArray *objects = nil;
        NSData *nibData = [NSData dataWithContentsOfFile:[arg substringFromIndex:NSMaxRange(eq)]];
        if (![[[NSNib alloc] initWithNibData:nibData bundle:nil] instantiateWithOwner:owner topLevelObjects:&objects]) { printf("ERROR %s cannot load\n", lang.UTF8String); return 2; }
        // The console as the nib gives it: its smallest width and the top of the output under the bars.
        owner->nibConsoleMinimum = ((NSWindow *)owner->outputWindow).contentMinSize.width;
        owner->nibRowBottom = CGFLOAT_MAX;
        for (NSView *v in ((NSWindow *)owner->outputWindow).contentView.subviews) {
            if ([v isKindOfClass:NSScrollView.class]) owner->nibOutputTop = NSMaxY(v.frame);
            if ([v isKindOfClass:NSButton.class]) owner->nibRowBottom = MIN(owner->nibRowBottom, NSMinY(v.frame));
        }
        // Every language's nib puts the bars on one line, and the output right under them, as the Base nib does.
        CGFloat nibRowTop = -CGFLOAT_MAX;
        for (NSView *v in ((NSWindow *)owner->outputWindow).contentView.subviews)
            if ([v isKindOfClass:NSButton.class]) nibRowTop = MAX(nibRowTop, NSMinY(v.frame));
        Check(fabs(nibRowTop - owner->nibRowBottom) < 0.5 && fabs(owner->nibOutputTop - owner->nibRowBottom) < 0.5,
              [NSString stringWithFormat:@"%@ console: the nib's bars stand on one line (%.0f–%.0f) with the output right under them (%.0f)", lang, owner->nibRowBottom, nibRowTop, owner->nibOutputTop]);
        ApplyProductionLayout(@"TSDocument.nib", owner, objects);

        // The console, as it opens and at its smallest.
        NSWindow *console = owner->outputWindow;
        NSSize normal = console.contentView.frame.size;
        CGFloat nibMinimum = owner->nibConsoleMinimum, outputTop = owner->nibOutputTop, rowBottom = owner->nibRowBottom;
        CheckConsole(console, lang, @"as it opens", nibMinimum, rowBottom);
        if (TSConsoleUsesGlassButtons()) {
            // The smallest width is what it was with 1-point sides and buttons as wide as their titles.
            CGFloat before = 1 * 2 + ButtonSpacing * 2 + GroupGap;
            for (NSView *v in console.contentView.subviews) if ([v isKindOfClass:NSButton.class] && !v.hidden) before += ceil(((NSButton *)v).fittingSize.width);
            Check(fabs(console.contentMinSize.width - MAX(nibMinimum, before)) < 0.5,
                  [NSString stringWithFormat:@"%@ console: the smallest width %.0f is what it was (%.0f)", lang, console.contentMinSize.width, MAX(nibMinimum, before)]);
        }
        Check(console.contentMinSize.width <= normal.width, [NSString stringWithFormat:@"%@ console: opens at least as wide as its smallest", lang]);
        for (NSView *v in console.contentView.subviews)
            if ([v isKindOfClass:NSScrollView.class]) Check(fabs(NSMaxY(v.frame) - outputTop) < 0.5, [NSString stringWithFormat:@"%@ console: the output is as tall as under the bars", lang]);
        [console setContentSize:console.contentMinSize];
        CheckConsole(console, lang, @"smallest", nibMinimum, rowBottom - (normal.height - NSHeight(console.contentView.bounds)));
        if (TSConsoleUsesGlassButtons() && console.contentMinSize.width > nibMinimum + 0.5) {
            // Wider than the nib only as far as the buttons need: the groups then stand 12 points apart.
            NSMutableArray<NSButton *> *row = [NSMutableArray array];
            for (NSView *v in console.contentView.subviews) if ([v isKindOfClass:NSButton.class]) [row addObject:(NSButton *)v];
            [row sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) { return NSMinX(a.frame) < NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending; }];
            Check(row.count == 4 && fabs(NSMinX(row[2].frame) - NSMaxX(row[1].frame) - GroupGap) < 0.5,
                  [NSString stringWithFormat:@"%@ console: the smallest width (%.0f, nib %.0f) is what the buttons need", lang, console.contentMinSize.width, nibMinimum]);
        }
        [console setContentSize:normal];

        // Settings › Console › Trash aux files when aborting typesetting: Abort and Trash Aux Files become one
        // button at once, titled as the language says, and part again as they were.
        {
            NSString *lproj = [[[arg substringFromIndex:NSMaxRange(eq)] stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
            if ([lproj.lastPathComponent isEqual:@"Base.lproj"]) lproj = [[lproj stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"en.lproj"];
            NSString *title = [NSDictionary dictionaryWithContentsOfFile:[lproj stringByAppendingPathComponent:@"Localizable.strings"]][@"Abort & Trash Aux Files"];
            Check(title.length > 0, [NSString stringWithFormat:@"%@: Abort & Trash Aux Files is translated", lang]);
            SEL abortAction = NSSelectorFromString(@"abort:"), trashAction = NSSelectorFromString(@"trashAUXFiles:"), combinedAction = NSSelectorFromString(@"abortAndTrashAUXFiles:");
            NSMapTable<NSButton *, NSValue *> *frames = [NSMapTable strongToStrongObjectsMapTable];
            NSMapTable<NSButton *, NSString *> *titles = [NSMapTable strongToStrongObjectsMapTable];
            for (NSView *v in console.contentView.subviews) if ([v isKindOfClass:NSButton.class]) { [frames setObject:[NSValue valueWithRect:v.frame] forKey:(NSButton *)v]; [titles setObject:((NSButton *)v).title forKey:(NSButton *)v]; }
            CGFloat minimum = console.contentMinSize.width;
            for (NSValue *size in @[[NSValue valueWithSize:normal], [NSValue valueWithSize:NSZeroSize]]) {
                TSSetConsoleAbortTrashCombined(console, YES, title ?: @"", abortAction, trashAction, combinedAction);
                if (NSEqualSizes(size.sizeValue, NSZeroSize)) [console setContentSize:console.contentMinSize];
                NSString *where = [NSString stringWithFormat:@"%@ console with one Abort & Trash button (%@)", lang, NSEqualSizes(size.sizeValue, NSZeroSize) ? @"smallest" : @"as it opens"];
                NSMutableArray<NSButton *> *shown = [NSMutableArray array];
                NSButton *combined = nil, *trash = nil;
                for (NSView *v in console.contentView.subviews) {
                    if (![v isKindOfClass:NSButton.class]) continue;
                    NSButton *b = (NSButton *)v;
                    if (b.action == combinedAction) combined = b;
                    if (b.action == trashAction) trash = b;
                    if (!b.hidden) [shown addObject:b];
                }
                [shown sortUsingComparator:^NSComparisonResult(NSButton *x, NSButton *y) { return NSMinX(x.frame) < NSMinX(y.frame) ? NSOrderedAscending : NSOrderedDescending; }];
                Check(shown.count == 3 && combined != nil && shown.lastObject == combined && trash.hidden && [combined.title isEqual:title],
                      [NSString stringWithFormat:@"%@: three buttons, the last \"%@\" (%lu shown)", where, title, (unsigned long)shown.count]);
                if (shown.count != 3 || combined == nil) continue;
                CGFloat width = NSWidth(console.contentView.bounds), height = NSHeight(console.contentView.bounds);
                Check(ceil(combined.fittingSize.width) - (TSConsoleUsesGlassButtons() ? 1 : 0) <= NSWidth(combined.frame) + 0.5, [NSString stringWithFormat:@"%@: the button is as wide as its title (%.1f of %.1f)", where, NSWidth(combined.frame), ceil(combined.fittingSize.width)]);
                if (TSConsoleUsesGlassButtons()) {
                    Check(fabs(NSMaxX(combined.frame) - (width - RowInset)) < 0.5 && fabs(NSMaxY(combined.frame) - (height - RowTopInset)) < 0.5 && NSMinX(combined.frame) - NSMaxX(shown[1].frame) >= GroupGap - 0.5,
                          [NSString stringWithFormat:@"%@: the button stands at the right edge, in the row, apart from the left group (%.1f)", where, NSMinX(combined.frame) - NSMaxX(shown[1].frame)]);
                    if (NSEqualSizes(size.sizeValue, normal))
                        Check(NSWidth(combined.frame) >= MIN(78 + ButtonSpacing + 142, width - NSMaxX(shown[1].frame) - GroupGap - RowInset) - 0.5,
                              [NSString stringWithFormat:@"%@: the button is as wide as the two were (%.1f)", where, NSWidth(combined.frame)]);
                } else {
                    NSRect a = [[frames objectForKey:combined] rectValue], t = [[frames objectForKey:trash] rectValue];
                    if (NSEqualSizes(size.sizeValue, normal)) Check(NSEqualRects(combined.frame, NSUnionRect(a, t)), [where stringByAppendingString:@": the bar covers both bars"]);
                }
                if (NSEqualSizes(size.sizeValue, NSZeroSize)) [console setContentSize:normal];
                TSSetConsoleAbortTrashCombined(console, NO, title ?: @"", abortAction, trashAction, combinedAction);
                BOOL same = YES;
                for (NSButton *b in frames) same = same && !b.hidden && NSEqualRects(b.frame, [[frames objectForKey:b] rectValue]) && [b.title isEqual:[titles objectForKey:b]] && b.action != combinedAction;
                Check(same && fabs(console.contentMinSize.width - minimum) < 0.5, [NSString stringWithFormat:@"%@ console: Abort and Trash Aux Files part again as they were", lang]);
            }
        }

        // The text of a text annotation is edited in a popover of the annotation toolbar
        // (run-annotation-toolbar.py checks its labels); the Text panel is gone.
        Check(owner->stringWindow == nil, [NSString stringWithFormat:@"%@: no Text panel", lang]);

        // The former Statistics panel is gone; Text Statistics is a popover of the status bar.
        Check(owner->statisticsPanel == nil, [NSString stringWithFormat:@"%@: no Statistics panel", lang]);

        // Page number panels: each label stands apart from the fields beside it, as far as
        // the labels of the panel for the PDFKit preview do (the older panel's "ページ" and
        // "페이지" ran into the field before them).
        for (NSWindow *panel in @[owner->pagenumberKitPanel, owner->pagenumberPanel]) {
            NSMutableArray<NSView *> *all = [NSMutableArray array]; All(panel.contentView, all);
            NSMutableArray<NSTextField *> *labels = [NSMutableArray array], *fields = [NSMutableArray array];
            for (NSView *v in all) if ([v isKindOfClass:NSTextField.class]) [(((NSTextField *)v).isBezeled ? fields : labels) addObject:(NSTextField *)v];
            Check(labels.count >= 2 && fields.count == 2, [NSString stringWithFormat:@"%@ page number panel: labels and two fields", lang]);
            for (NSTextField *label in labels) for (NSTextField *field in fields) {
                NSRect l = [label convertRect:Ink(label) toView:nil], f = [field convertRect:Ink(field) toView:nil];
                if (NSIsEmptyRect(l) || NSMaxY(l) < NSMinY(f) || NSMaxY(f) < NSMinY(l)) continue;
                CGFloat gap = MAX(NSMinX(l) - NSMaxX(f), NSMinX(f) - NSMaxX(l));
                Check(gap >= PageLabelGap, [NSString stringWithFormat:@"%@ page number panel \"%@\": \"%@\" is %.1f points from a field (need %.0f)", lang, panel.title, label.stringValue, gap, PageLabelGap]);
            }
        }

        // Magnification: the label shows the whole word on one line.
        for (NSWindow *panel in @[owner->magnificationKitPanel, owner->magnificationPanel]) {
            NSMutableArray<NSView *> *all = [NSMutableArray array]; All(panel.contentView, all);
            for (NSView *v in all) {
                if (![v isKindOfClass:NSTextField.class] || ((NSTextField *)v).isEditable) continue;
                NSTextField *label = (NSTextField *)v;
                NSString *word = [label.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                NSTextField *alone = [NSTextField labelWithString:word]; alone.font = label.font;
                [alone sizeToFit];
                NSRect drawn = Ink(label), whole = Ink(alone);
                Check(NSWidth(drawn) >= NSWidth(whole) - 1 && NSHeight(drawn) <= NSHeight(whole) + 1,
                      [NSString stringWithFormat:@"%@ Magnification: \"%@\" is whole on one line (%.1f×%.1f of %.1f×%.1f)", lang, word, NSWidth(drawn), NSHeight(drawn), NSWidth(whole), NSHeight(whole)]);
            }
        }
    }
    // The row places itself again when its view changes size, and what does so goes with the view.
    if (TSConsoleUsesGlassButtons()) {
        if (@available(macOS 26.0, *)) {
            __weak id weakObserver = nil; __weak NSView *weakHost = nil;
            @autoreleasepool {
                NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 504, 100)];
                NSButton *left = [NSButton buttonWithTitle:@"Goto Error" target:nil action:NSSelectorFromString(@"doError:")];
                NSButton *right = [NSButton buttonWithTitle:@"Trash Aux Files" target:nil action:NSSelectorFromString(@"trashAUXFiles:")];
                [host addSubview:left]; [host addSubview:right];
                TSLayoutConsoleGlassButtons(host, @[left], @[right], 32);
                weakObserver = objc_getAssociatedObject(host, TSConsoleGlassObserverKey); weakHost = host;
                Check(weakObserver != nil, @"the console row keeps an observer on its view");
                CGFloat wide = NSWidth(right.frame);
                [host setFrameSize:NSMakeSize(250, 100)];
                Check(NSWidth(right.frame) < wide && NSMaxX(right.frame) <= 250 - RowInset + 0.5 && NSMinX(right.frame) >= NSMaxX(left.frame) + GroupGap - 0.5,
                      [NSString stringWithFormat:@"the console row is placed again when its view narrows (%.1f to %.1f)", wide, NSWidth(right.frame)]);
            }
            Check(weakHost == nil && weakObserver == nil, @"the observer of the console row is freed with its view");
            [NSNotificationCenter.defaultCenter postNotificationName:NSViewFrameDidChangeNotification object:nil];
        }
    }
    if (failures) { printf("FAIL: %d of %d checks\n", failures, checks); return 1; }
    printf("PASS: the console's row of buttons and the Magnification labels in %d languages, without the former Text and Statistics panels (%d checks)\n", argc - 1, checks);
} return 0; }
