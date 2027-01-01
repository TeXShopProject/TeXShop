#!/usr/bin/env python3
"""Open New Windows as Tabs and a PDF or an image opened by itself (#128): its window follows
Never and Always as the windows of other documents do, and is left to macOS otherwise. The start of the part for files that are not TeX
and -setTabBehavior: are taken from TSDocument.m. No window is shown and the settings stay in memory.
--mutation=NAME undoes one part, and the test must then fail."""
from pathlib import Path
import argparse, subprocess, sys, tempfile
from mutation_outcome import broken, probe_check_failed, replace_counted, require_failed_check

MUTATIONS = {
    'not-applied': ('[self setTabBehavior: self.pdfKitWindow];', ''),
    'never-only': ('[self setTabBehavior: self.pdfKitWindow];', 'if ([SUD integerForKey:OpenAsTabsKey] == 2) [self setTabBehavior: self.pdfKitWindow];'),
    'images-left-out': ('[self setTabBehavior: pdfWindow];', ''),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin-1')
start = source.index('- (void)setTabBehavior: (NSWindow *) theWindow')
method = source[start:source.index('\n}\n', start) + 3]
start = source.index('\tif (!fileIsTex) {\n')
end = source.index('\t\timageFound = NO;', start)
part = source[start:end] + '\t}\n'
if args.mutation:
    part = replace_counted(part, *MUTATIONS[args.mutation], args.mutation)

program = r'''
#import "TestAppKitIsolation.h"
#define SUD [NSUserDefaults standardUserDefaults]
static NSString *OpenAsTabsKey = @"OpenAsTabs";
@interface Probe : NSObject { @public NSWindow *pdfWindow; }
@property NSWindow *pdfKitWindow;
@end
@implementation Probe
METHOD
- (void)open:(BOOL)fileIsTex {
PART
}
@end
static NSWindow *W(void) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    int failures = 0;
    for (NSInteger value = 0; value <= 2; value++) {
        [SUD setInteger:value forKey:OpenAsTabsKey];
        Probe *p = [Probe new]; p.pdfKitWindow = W(); p->pdfWindow = W();
        p.pdfKitWindow.releasedWhenClosed = NO; p->pdfWindow.releasedWhenClosed = NO;
        [p open:NO];
        NSWindowTabbingMode mode = value == 2 ? NSWindowTabbingModeDisallowed : value == 1 ? NSWindowTabbingModePreferred : NSWindowTabbingModeAutomatic;
        if (p.pdfKitWindow.tabbingMode != mode) { fprintf(stderr, "FAIL: PDF with %ld\n", (long)value); failures++; }
        if (p->pdfWindow.tabbingMode != mode) { fprintf(stderr, "FAIL: image with %ld\n", (long)value); failures++; }
    }
    if (!failures) puts("PASS: a PDF or an image opened by itself follows Never and Always");
    return failures ? 1 : 0;
} }
'''.replace('METHOD', method).replace('PART', part)
with tempfile.TemporaryDirectory() as tmp:
    file, binary = Path(tmp) / 'probe.m', Path(tmp) / 'probe'
    file.write_text(program)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-I', str(root / 'Tests'), '-framework', 'Cocoa', str(file), '-o', str(binary)], check=True)
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
if args.mutation:
    if not require_failed_check(args.mutation, result):
        sys.exit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}')
elif result.returncode:
    if not probe_check_failed(result):
        broken(f'the probe stopped without a failed check (status {result.returncode}): {(result.stdout + result.stderr)[-500:]}')
    raise SystemExit(result.stdout + result.stderr)
else:
    print(result.stdout, end='')
