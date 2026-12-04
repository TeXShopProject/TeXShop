#!/usr/bin/env python3
"""The sheets and alerts of choosing an encoding in the status bar (Issue #90), laid out off screen in every language.

Each is a real NSAlert made with the translated strings, as TSDocument makes it, and laid out with -layout; no window
is ordered. Every button shows its whole title, the buttons do not overlap and stay inside the alert, and the text
fields hold their whole text. Pictures of the Base and Japanese alerts are written with --images.
"""
import argparse, json, subprocess, sys, tempfile
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--images', type=Path)
args = parser.parse_args()
REPO = Path(__file__).resolve().parents[1]
LANGUAGES = ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'pt', 'pt-PT', 'ro', 'zh_CN']
KEYS = ['Change Text Encoding', 'Do you want to convert or reinterpret this document using “%@”?',
        'Encoding Change: Convert', 'Encoding Change: Reinterpret', 'Cancel',
        'The document contains characters incompatible with “%@”.', 'Incompatible characters are substituted or deleted when saving.',
        'Lossy Encoding: Change Encoding',
        'The document could not be reinterpreted using text encoding “%@”.',
        'The document may have been saved using a different text encoding, or it may not be a text file.',
        'The encoding specified by “%@” in the file differs from the selected encoding.', 'OK',
        'The document has unsaved changes.', 'Do you want to discard the changes and reopen the document using “%@”?',
        'Reinterpret: Discard Changes',
        'The file could not be opened with %@ encoding because it was not saved with that encoding. To read it again in another encoding, choose the encoding in the status bar and click “Reinterpret”. You can show the status bar with Source > Show Status Bar.',
        'This file was opened with IsoLatin9 encoding.']

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
static int failures = 0;
static void Check(BOOL ok, NSString *what) { if (!ok) { failures++; printf("FAIL: %s\n", what.UTF8String); } }
static NSDictionary *S;
static NSString *T(NSString *key) { NSString *v = S[key]; if (!v) { failures++; printf("FAIL: no translation of %s\n", key.UTF8String); } return v ?: key; }
static NSString *F(NSString *key, NSString *arg) { return [T(key) stringByReplacingOccurrencesOfString:@"%@" withString:arg]; }
static void CheckAlert(NSAlert *alert, NSString *name, NSString *lang, NSString *images) {
    [alert layout];
    NSWindow *w = alert.window;
    NSView *content = w.contentView;
    [content layoutSubtreeIfNeeded];
    NSRect bounds = content.bounds;
    NSString *where = [NSString stringWithFormat:@"%@ (%@)", name, lang];
    NSArray<NSButton *> *buttons = alert.buttons;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        NSButton *b = buttons[i];
        NSRect f = [b convertRect:b.bounds toView:content];
        Check(ceil(b.intrinsicContentSize.width) <= ceil(NSWidth(b.frame)) + 0.5,
              [NSString stringWithFormat:@"%@: the button %@ shows its whole title (%.0f of %.0f)", where, b.title, NSWidth(b.frame), b.intrinsicContentSize.width]);
        Check(NSContainsRect(NSInsetRect(bounds, -0.5, -0.5), f), [NSString stringWithFormat:@"%@: the button %@ is inside the alert", where, b.title]);
        for (NSUInteger j = i + 1; j < buttons.count; j++) {
            NSRect g = [buttons[j] convertRect:buttons[j].bounds toView:content];
            Check(!NSIntersectsRect(NSInsetRect(f, 1, 1), NSInsetRect(g, 1, 1)), [NSString stringWithFormat:@"%@: %@ and %@ do not overlap", where, b.title, buttons[j].title]);
        }
    }
    // The message and the informative text are laid out whole: each text field is as tall as its text needs.
    NSMutableArray *fields = [NSMutableArray array];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:content];
    while (stack.count) { NSView *v = stack.lastObject; [stack removeLastObject]; [stack addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:NSTextField.class] && !v.hidden && [(NSTextField *)v stringValue].length) [fields addObject:v]; }
    for (NSTextField *f in fields) {
        NSSize need = [f.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(f.frame), CGFLOAT_MAX)];
        Check(ceil(need.height) <= ceil(NSHeight(f.frame)) + 1, [NSString stringWithFormat:@"%@: the text \"%@\" is shown whole (%.0f of %.0f)",
              where, [f.stringValue substringToIndex:MIN(30u, f.stringValue.length)], NSHeight(f.frame), need.height]);
    }
    Check(NSWidth(w.frame) <= 640, [NSString stringWithFormat:@"%@: the alert is not wider than usual (%.0f)", where, NSWidth(w.frame)]);
    printf("%s: %s %.0f x %.0f\n", lang.UTF8String, name.UTF8String, NSWidth(w.frame), NSHeight(w.frame));
    if (images) {
        NSView *frame = content.superview;
        NSBitmapImageRep *rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:
            [images stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.png", lang, name]] atomically:YES];
    }
}
int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    NSString *lang = @(argv[1]);
    S = [NSJSONSerialization JSONObjectWithData:[@(argv[2]) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSString *images = argc > 3 ? @(argv[3]) : nil;
    NSString *encoding = S[@"encoding"], *line = @"% !TEX encoding = UTF-8";
    // Convert or reinterpret, as statusBarChoseEncoding: makes it.
    NSAlert *a = [NSAlert new];
    a.messageText = T(@"Change Text Encoding");
    a.informativeText = F(@"Do you want to convert or reinterpret this document using “%@”?", encoding);
    [a addButtonWithTitle:T(@"Encoding Change: Convert")]; [a addButtonWithTitle:T(@"Encoding Change: Reinterpret")];
    [a addButtonWithTitle:T(@"Cancel")].keyEquivalent = @"\e";
    a.showsHelp = YES;
    CheckAlert(a, @"convert-or-reinterpret", lang, images);
    // Lossy conversion.
    a = [NSAlert new];
    a.messageText = F(@"The document contains characters incompatible with “%@”.", encoding);
    a.informativeText = T(@"Incompatible characters are substituted or deleted when saving.");
    [a addButtonWithTitle:T(@"Lossy Encoding: Change Encoding")]; [a addButtonWithTitle:T(@"Cancel")].keyEquivalent = @"\e";
    CheckAlert(a, @"lossy", lang, images);
    // Reinterpreting failed: the two kinds of second line.
    for (NSString *information in @[T(@"The document may have been saved using a different text encoding, or it may not be a text file."),
                                    F(@"The encoding specified by “%@” in the file differs from the selected encoding.", line)]) {
        a = [NSAlert new];
        a.alertStyle = NSAlertStyleCritical;
        a.messageText = F(@"The document could not be reinterpreted using text encoding “%@”.", encoding);
        a.informativeText = information;
        [a addButtonWithTitle:T(@"OK")];
        CheckAlert(a, [information containsString:line] ? @"reinterpret-failed-comment" : @"reinterpret-failed", lang, images);
    }
    // Unsaved changes: the warning icon, no default button.
    a = [NSAlert new];
    a.alertStyle = NSAlertStyleCritical;
    a.messageText = T(@"The document has unsaved changes.");
    a.informativeText = F(@"Do you want to discard the changes and reopen the document using “%@”?", encoding);
    NSButton *discard = [a addButtonWithTitle:T(@"Reinterpret: Discard Changes")];
    [a addButtonWithTitle:T(@"Cancel")].keyEquivalent = @"\e";
    discard.keyEquivalent = @""; discard.hasDestructiveAction = YES;
    CheckAlert(a, @"unsaved-changes", lang, images);
    // The notice after a file was read in Latin 9, with the longer text for a hidden status bar.
    a = [NSAlert new];
    a.messageText = T(@"This file was opened with IsoLatin9 encoding.");
    a.informativeText = F(@"The file could not be opened with %@ encoding because it was not saved with that encoding. To read it again in another encoding, choose the encoding in the status bar and click “Reinterpret”. You can show the status bar with Source > Show Status Bar.", encoding);
    [a addButtonWithTitle:T(@"OK")];
    CheckAlert(a, @"latin9-notice", lang, images);
    return failures ? 1 : 0;
}}
'''

def strings_table(lang, name):
    # .strings files are old-style property lists, which plutil reads.
    return json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(REPO / f'Resources/Interfaces/{lang}.lproj/{name}.strings')],
                                     check=True, capture_output=True).stdout)

def strings(lang):
    return strings_table(lang, 'Localizable')

def encoding_name(lang):
    return strings_table(lang, 'Encodings')['Mac Chinese Traditional']

failed = []
with tempfile.TemporaryDirectory(prefix='texshop-encoding-alerts-') as td:
    out = Path(td)
    (out / 'test.m').write_text(PROGRAM)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', '-I', str(REPO / 'Tests'), str(out / 'test.m'),
                    '-o', str(out / 'test')], check=True)
    if args.images:
        args.images.mkdir(parents=True, exist_ok=True)
    for lang in LANGUAGES:
        table = strings(lang)
        missing = [k for k in KEYS if k not in table]
        if missing:
            failed.append(lang)
            print(f'FAIL: {lang}: no translation of {missing}')
            continue
        values = {k: table[k] for k in KEYS}
        # A long encoding name, as the alerts quote it.
        values['encoding'] = encoding_name(lang)
        command = [str(out / 'test'), lang, json.dumps(values, ensure_ascii=False)]
        if args.images and lang in ('en', 'ja'):
            command.append(str(args.images.resolve()))
        command += ['-AppleLanguages', f'({lang})']
        r = subprocess.run(command, capture_output=True, text=True, timeout=120)
        sys.stdout.write(''.join(l + '\n' for l in r.stdout.splitlines() if l.startswith('FAIL')))
        if r.returncode:
            failed.append(lang)
            sys.stdout.write(r.stderr[-2000:])
if failed:
    sys.exit(f'FAIL: {failed}')
print('PASS: the encoding sheets and alerts lay out whole in 12 languages')
