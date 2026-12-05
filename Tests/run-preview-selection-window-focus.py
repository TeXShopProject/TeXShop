#!/usr/bin/env python3
"""A selection in the Preview is blue while its window is key and gray while it is not.

PDFKit follows the window with notifications it observes from -viewDidMoveToWindow, naming
the view's window. A view taken out of its window (the source and the Preview put in one
window, a part of a split hidden) then listens to every window, and a view moved straight to
another window still listens to the first. When a menu opened from the toolbar (Appearance)
closes, its window stops being key, and the selection turned gray in a window that was still
key. TSPreviewFollowOwnWindowFocus, called by the document Preview and the Experiment Preview
after each move, observes the view's own window only and gives the selection that window's
state. The check also runs on a light and a dark (inverted) Preview.

The windows are never ordered on screen. Defaults stay in memory.
"""
import argparse, os, re, subprocess, tempfile
from pathlib import Path
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['any-window', 'no-follow', 'keep-old'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
header = (root / 'Sources/Preview/TSPreviewWindowFocus.h').read_text()

# Both previews call the hook right after PDFKit's own -viewDidMoveToWindow.
def body(path, signature):
    source = path.read_text(encoding='utf-8')
    assert source.count(signature) == 1, signature
    start = source.index(signature)
    return source[start:source.index('\n}\n', start)]
for name in ('MyPDFKitView.m', 'ScrapPDFKitView.m'):
    path = root / 'Sources/Preview' / name
    text = body(path, '- (void)viewDidMoveToWindow\n{')
    assert '[super viewDidMoveToWindow];' in text and 'TSPreviewFollowOwnWindowFocus(self);' in text, name + ' -viewDidMoveToWindow follows its own window'
    assert text.index('[super viewDidMoveToWindow];') < text.index('TSPreviewFollowOwnWindowFocus(self);'), name + ': after PDFKit has observed'
    assert '#import "TSPreviewWindowFocus.h"' in path.read_text(encoding='utf-8'), name + ' imports the header'

if args.mutation == 'any-window':
    old = '            [center addObserver:view selector:selector name:names[i] object:window];\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '            [center addObserver:view selector:selector name:names[i] object:nil];\n')
elif args.mutation == 'no-follow':
    old = '    ((void (*)(id, SEL, NSNotification *))[view methodForSelector:follow])(view, follow, state);\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '    (void)state;\n')
elif args.mutation == 'keep-old':
    old = '        [center removeObserver:view name:names[i] object:nil];\n'
    assert header.count(old) == 1, args.mutation
    header = header.replace(old, '')

program = r'''
#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <objc/runtime.h>
#import "TSPreviewAppearance.h"
HEADER
static int checks = 0, failures = 0;
static void check(BOOL ok, NSString *what) {
    checks++;
    if (!ok) { failures++; fprintf(stderr, "FAIL: %s\n", what.UTF8String); }
}
static void Settle(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]]; }
// A window off screen lays its views out only when asked.
static void Lay(PDFView *pdf) {
    [pdf.window layoutIfNeeded];
    [pdf layoutDocumentView];
    [pdf.documentView layoutSubtreeIfNeeded];
    Settle();
}

// A window whose key state the test sets. It is never ordered on screen.
@interface TestWindow : NSWindow
@property BOOL keyNow;
@end
@implementation TestWindow
- (BOOL)isKeyWindow { return self.keyNow; }
@end
static TestWindow *Window(BOOL key) {
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 520, 480)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.keyNow = key;
    return window;
}
static void Post(NSNotificationName name, NSWindow *window) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:window];
    Settle();
}

// The Preview: PDFKit's view, which follows its own window after each move, as
// MyPDFKitView and ScrapPDFKitView do.
@interface TestPreview : PDFView
@end
@implementation TestPreview
- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    TSPreviewFollowOwnWindowFocus(self);
}
@end

static PDFDocument *TextPage(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef sink = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 410, 380);
    CGContextRef pdf = CGPDFContextCreate(sink, &box, NULL);
    CGPDFContextBeginPage(pdf, NULL);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO];
    for (int line = 0; line < 8; line++)
        [@"A selection is blue while its window is key." drawAtPoint:NSMakePoint(20, 330 - 30 * line)
            withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:14]}];
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    CGDataConsumerRelease(sink);
    return [[PDFDocument alloc] initWithData:data];
}

// The color PDFKit gives the rectangles of the selection: "blue" for a key window,
// "gray" otherwise, "none" without a selection drawn.
static NSString *SelectionColor(PDFView *pdf) {
    __block NSString *found = @"none";
    __block void (^walk)(CALayer *) = nil;
    walk = ^(CALayer *layer) {
        for (CALayer *sublayer in layer.sublayers) {
            NSString *name = NSStringFromClass(sublayer.class);
            if ([name containsString:@"Tile"]) continue;
            if ([name isEqualToString:@"PDFSelectionLayer"] && sublayer.backgroundColor) {
                NSColor *color = [[NSColor colorWithCGColor:sublayer.backgroundColor] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                found = color.blueComponent - color.redComponent > 0.1 ? @"blue" : @"gray";
                return;
            }
            walk(sublayer);
        }
    };
    for (NSView *child in pdf.documentView.subviews)
        if ([NSStringFromClass(child.class) containsString:@"Page"]) walk(child.layer);
    return found;
}
// PDFKit lets go of the selection when the view leaves its window: select again after a move.
static void MoveAndSelect(PDFView *pdf, NSWindow *window, BOOL dark) {
    if (window) [window.contentView addSubview:pdf];
    else [pdf removeFromSuperview];
    Settle();
    if (!window) return;
    TSApplyPreviewInversion(pdf.documentView.enclosingScrollView, dark);
    Lay(pdf);
    PDFPage *page = [pdf.document pageAtIndex:0];
    [pdf setCurrentSelection:[page selectionForRect:NSMakeRect(10, 250, 300, 90)] animate:NO];
    Settle();
}
static NSUInteger ScreenedEffects(PDFView *pdf) {
    __block NSUInteger screened = 0;
    __block void (^walk)(CALayer *) = nil;
    walk = ^(CALayer *layer) {
        for (CALayer *sublayer in layer.sublayers) {
            NSString *name = NSStringFromClass(sublayer.class);
            if ([name containsString:@"Tile"]) continue;
            if ([name containsString:@"SelectionEffect"] && [sublayer.compositingFilter isEqual:@"screenBlendMode"]) screened++;
            walk(sublayer);
        }
    };
    for (NSView *child in pdf.documentView.subviews)
        if ([NSStringFromClass(child.class) containsString:@"Page"]) walk(child.layer);
    return screened;
}

static void Run(BOOL dark) {
    NSString *mode = dark ? @"dark preview: " : @"light preview: ";
    TestWindow *one = Window(YES), *other = Window(NO), *second = Window(YES), *back = Window(NO);
    TestPreview *pdf = [[TestPreview alloc] initWithFrame:NSMakeRect(0, 0, 520, 480)];
    [one.contentView addSubview:pdf];
    pdf.document = TextPage();
    MoveAndSelect(pdf, one, dark);
    check(pdf.currentSelection.string.length > 0, [mode stringByAppendingString:@"the page has text to select"]);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"a selection in a key window is blue"]);

    // Taken out of its window and put back, as when the source and the Preview are put in one window.
    MoveAndSelect(pdf, nil, dark);
    MoveAndSelect(pdf, one, dark);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"put back in its key window, the selection is blue"]);
    // A menu opened from the toolbar closes: its window stops being key.
    Post(NSWindowDidResignKeyNotification, other);
    check([SelectionColor(pdf) isEqualToString:@"blue"],
          [mode stringByAppendingString:@"another window that stops being key leaves the selection blue"]);
    one.keyNow = NO;
    Post(NSWindowDidResignKeyNotification, one);
    check([SelectionColor(pdf) isEqualToString:@"gray"], [mode stringByAppendingString:@"its window behind another: gray"]);
    Post(NSWindowDidBecomeKeyNotification, other);
    check([SelectionColor(pdf) isEqualToString:@"gray"], [mode stringByAppendingString:@"another window that becomes key leaves it gray"]);
    one.keyNow = YES;
    Post(NSWindowDidBecomeKeyNotification, one);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"its window in front again: blue"]);

    // Moved straight to another window: the first one no longer counts.
    MoveAndSelect(pdf, second, dark);
    one.keyNow = NO;
    Post(NSWindowDidResignKeyNotification, one);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"the window it left no longer turns it gray"]);

    // Moved straight into a window that is not key, keeping its selection: gray at once;
    // back into a key window: blue at once.
    [back.contentView addSubview:pdf];
    Lay(pdf);
    check([SelectionColor(pdf) isEqualToString:@"gray"], [mode stringByAppendingString:@"moved into a window behind: gray at once"]);
    [second.contentView addSubview:pdf];
    Lay(pdf);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"moved into a key window: blue at once"]);

    // The dark preview still screens the selection over the page, and a light one gives it back.
    if (dark) {
        check(ScreenedEffects(pdf) > 0, @"dark preview: the selection is still screened over the page");
        TSApplyPreviewInversion(pdf.documentView.enclosingScrollView, NO);
        Settle();
        check(ScreenedEffects(pdf) == 0, @"back to light: the selection is no longer screened");
        Post(NSWindowDidResignKeyNotification, other);
        check([SelectionColor(pdf) isEqualToString:@"blue"], @"back to light: another window's menu leaves the selection blue");
    } else {
        check(ScreenedEffects(pdf) == 0, @"light preview: the selection is not screened");
    }
    // Out of any window the view listens to no window.
    MoveAndSelect(pdf, nil, dark);
    back.keyNow = YES;
    Post(NSWindowDidBecomeKeyNotification, back);
    back.keyNow = NO;
    Post(NSWindowDidResignKeyNotification, back);
    MoveAndSelect(pdf, second, dark);
    check([SelectionColor(pdf) isEqualToString:@"blue"], [mode stringByAppendingString:@"a window that changed while the view was out does not count"]);
    for (NSWindow *window in @[one, other, second, back]) [window close];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Run(NO);
        Run(YES);
        if (failures) return 1;
        printf("PASS: %d selection window focus checks\n", checks);
    }
    return 0;
}
'''
program = program.replace('HEADER', header)
with tempfile.TemporaryDirectory(prefix='texshop-selection-focus-') as temp:
    temp = Path(temp)
    (temp / 'test.m').write_text(program, encoding='utf-8')
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', *include_args(root),
                    '-framework', 'Cocoa', '-framework', 'Quartz', str(temp / 'test.m'),
                    str(root / 'Sources/Preview/TSPreviewScrollerKeeper.m'), '-o', str(temp / 'test')], check=True)
    (temp / 'home/Library/Preferences').mkdir(parents=True)
    (temp / 'tmp').mkdir()
    result = subprocess.run([str(temp / 'test')], capture_output=True, text=True, timeout=120,
                            env=dict(os.environ, HOME=str(temp / 'home'), CFFIXED_USER_HOME=str(temp / 'home'),
                                     TMPDIR=str(temp / 'tmp') + '/'))
    if args.mutation:
        assert result.returncode == 1 and 'FAIL:' in result.stderr, result.stdout + result.stderr
        print('PASS: detected', args.mutation)
    elif result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    else:
        print(result.stdout, end='')
