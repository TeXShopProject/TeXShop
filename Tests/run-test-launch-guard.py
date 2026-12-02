#!/usr/bin/env python3
"""A copy of TeXShop that keeps the bundle identifier TeXShop stops at once when it is started for a test
(a temporary home, CFFIXED_USER_HOME, or a library inserted with DYLD_INSERT_LIBRARIES), so that it cannot
write over the settings of the TeXShop people use. Copies with an identifier of their own, and libraries
Xcode inserts while debugging, are not stopped.

The end-to-end part starts a small application with the identifier TeXShop that never reads or writes a
setting: it only calls the guard and then writes a marker file."""
from pathlib import Path
import os, pwd, shutil, subprocess, sys, tempfile
root = Path(__file__).resolve().parents[1]
header = root / 'Sources/App/TSTestLaunchGuard.h'
main_m = (root / 'Sources/App/main.m').read_text(encoding='latin-1')
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
source = header.read_text()
def mutate(a, b):
    global source
    assert source.count(a) == 1, a
    source = source.replace(a, b)
if mutation == 'any-identifier':
    mutate('if (![bundleIdentifier isEqualToString:@"TeXShop"])\n        return nil;', 'if (bundleIdentifier == nil)\n        return nil;')
elif mutation == 'no-fixed-home':
    mutate('if (fixedHome.length)', 'if (NO)')
elif mutation == 'no-home':
    mutate('if (home.length && realHome.length', 'if (NO && home.length && realHome.length')
elif mutation == 'xcode-blocked':
    mutate('if ([path hasPrefix:@"/usr/lib/"] || [path hasPrefix:@"/Library/Developer/"])', 'if (path == nil)')
elif mutation == 'no-exit':
    mutate('exit(78);', ';')
failures = []
if 'TSTestLaunchGuard();' not in main_m.split('NSApplicationMain')[0]:
    failures.append('main.m does not call TSTestLaunchGuard() before NSApplicationMain')
real = pwd.getpwuid(os.getuid()).pw_dir
unit = r'''
#import "GUARD"
static int failures;
static void Expect(NSString *what, NSString *identifier, NSDictionary *env, NSString *home, BOOL stopped) {
    NSString *reason = TSTestLaunchGuardReason(identifier, env, home);
    if ((reason != nil) != stopped) { printf("FAIL: %s (reason %s)\n", what.UTF8String, reason.UTF8String ?: "nil"); failures++; }
}
int main(void) { @autoreleasepool {
    NSString *h = @"REAL";
    Expect(@"everyday launch", @"TeXShop", @{@"HOME": h}, h, NO);
    Expect(@"everyday launch, HOME with a trailing slash", @"TeXShop", @{@"HOME": [h stringByAppendingString:@"/"]}, h, NO);
    Expect(@"CFFIXED_USER_HOME", @"TeXShop", @{@"HOME": h, @"CFFIXED_USER_HOME": @"/private/tmp/x"}, h, YES);
    Expect(@"temporary HOME", @"TeXShop", @{@"HOME": @"/private/tmp/x"}, h, YES);
    Expect(@"inserted library", @"TeXShop", @{@"HOME": h, @"DYLD_INSERT_LIBRARIES": @"/private/tmp/probe.dylib"}, h, YES);
    Expect(@"Xcode's libraries", @"TeXShop", @{@"HOME": h, @"DYLD_INSERT_LIBRARIES": @"/Applications/Xcode.app/Contents/Developer/usr/lib/libMainThreadChecker.dylib:/usr/lib/libgmalloc.dylib"}, h, NO);
    Expect(@"Xcode-beta's library", @"TeXShop", @{@"HOME": h, @"DYLD_INSERT_LIBRARIES": @"/Applications/Xcode-beta.app/Contents/Developer/usr/lib/libX.dylib"}, h, NO);
    Expect(@"Xcode's and a probe", @"TeXShop", @{@"HOME": h, @"DYLD_INSERT_LIBRARIES": @"/usr/lib/libgmalloc.dylib:/tmp/p.dylib"}, h, YES);
    Expect(@"copy with its own identifier, test environment", @"TeXShop.SwapProbe", @{@"HOME": @"/private/tmp/x", @"CFFIXED_USER_HOME": @"/private/tmp/x", @"DYLD_INSERT_LIBRARIES": @"/tmp/p.dylib"}, h, NO);
    Expect(@"no identifier", nil, @{@"CFFIXED_USER_HOME": @"/private/tmp/x"}, h, NO);
    return failures ? 1 : 0;
} }
'''
app_main = r'''
#import "GUARD"
int main(int argc, const char *argv[]) { @autoreleasepool {
    TSTestLaunchGuard();
    [@"started" writeToFile:@(argv[1]) atomically:NO encoding:NSUTF8StringEncoding error:nil];
    return 0;
} }
'''
with tempfile.TemporaryDirectory(prefix='texshop-launch-guard-') as tmp:
    tmp = Path(tmp)
    (tmp / 'TSTestLaunchGuard.h').write_text(source)
    def build(code, out):
        src = out.with_suffix('.m'); src.write_text(code.replace('GUARD', str(tmp / 'TSTestLaunchGuard.h')))
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-framework', 'Foundation', str(src), '-o', str(out)], check=True)
    build(unit.replace('REAL', real), tmp / 'unit')
    r = subprocess.run([str(tmp / 'unit')], capture_output=True, text=True)
    if r.returncode: failures.append(r.stdout.strip() or 'unit checks failed')
    # A small application with the identifier TeXShop.
    app = tmp / 'Guard.app'; (app / 'Contents/MacOS').mkdir(parents=True)
    (app / 'Contents/Info.plist').write_text('<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'
        '<key>CFBundleIdentifier</key><string>TeXShop</string><key>CFBundleExecutable</key><string>Guard</string></dict></plist>\n')
    build(app_main, app / 'Contents/MacOS/Guard')
    fake = tmp / 'home'; fake.mkdir()
    def run(env_extra, marker):
        env = {k: v for k, v in os.environ.items() if k not in ('CFFIXED_USER_HOME', 'DYLD_INSERT_LIBRARIES')}
        env['HOME'] = real; env.update(env_extra)
        return subprocess.run([str(app / 'Contents/MacOS/Guard'), str(marker)], env=env, capture_output=True, text=True, timeout=30)
    for name, extra in [('CFFIXED_USER_HOME', {'CFFIXED_USER_HOME': str(fake)}), ('temporary HOME', {'HOME': str(fake)})]:
        marker = tmp / f'marker-{len(name)}'
        r = run(extra, marker)
        if r.returncode != 78 or marker.exists() or 'not started' not in r.stderr:
            failures.append(f'{name}: exit {r.returncode}, started {marker.exists()}, stderr {r.stderr.strip()[:120]!r}')
    marker = tmp / 'marker-normal'
    r = run({}, marker)
    if r.returncode != 0 or not marker.exists():
        failures.append(f'everyday launch: exit {r.returncode}, started {marker.exists()}')
if mutation:
    if not failures: raise SystemExit(f'FAIL: mutation {mutation} was not detected')
    print('detected mutation', mutation)
elif failures:
    print('\n'.join(failures)); raise SystemExit(1)
else:
    print('PASS: a copy with the identifier TeXShop stops before any setting when started for a test; everyday launches, Xcode and copies with their own identifier start')
