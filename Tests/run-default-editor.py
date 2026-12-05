#!/usr/bin/env python3
"""Make Default Editor asks the system once, for the content type that .tex files get (issue #86:
one confirmation for each content type that lists .tex was too many)."""
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
import subprocess, sys, tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/App/TSAppDelegate.m').read_text(encoding='latin-1')
start = source.index('- (void)makeDefaultEditor:(id)sender;')
method = source[start:source.index('\n}\n', start) + 3]
if 'LSSetDefaultRoleHandlerForContentType' in source:
    raise SystemExit('FAIL: the deprecated LaunchServices call is still used')
# The probe answers for NSWorkspace and NSApp: each call is replaced once, or the probe would ask the system.
for old, new in (('[[NSWorkspace sharedWorkspace] setDefaultApplicationAtURL:', '[StubWorkspace() setDefaultApplicationAtURL:'),
                 ('[NSApp presentError: error];', 'Presented(error);')):
    assert method.count(old) == 1, old
    method = method.replace(old, new)
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
def mutate(a, b):
    global method
    method = replace_counted(method, a, b, mutation)
if mutation == 'fixed-type':
    mutate('[UTType typeWithFilenameExtension: @"tex"]', '[UTType typeWithIdentifier: @"edu.uo.texshop.tex"]')
elif mutation == 'every-type':
    # 6.00 RC5: one request (and one confirmation) for each type that lists .tex.
    mutate('    [StubWorkspace() setDefaultApplicationAtURL:', '    for (UTType *other in [UTType typesWithTag: @"tex" tagClass: UTTagClassFilenameExtension conformingToType: nil]) if (![other isEqual: type]) [StubWorkspace() setDefaultApplicationAtURL: application toOpenContentType: other completionHandler: ^(NSError *e) {}];\n    [StubWorkspace() setDefaultApplicationAtURL:')
elif mutation == 'silent':
    mutate('Presented(error);', ';')
program = r'''
#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
@interface Stub : NSObject
@property (strong) NSMutableArray *calls;
@property (strong) NSError *reply;
@end
@implementation Stub
- (void)setDefaultApplicationAtURL:(NSURL *)url toOpenContentType:(UTType *)type completionHandler:(void (^)(NSError *))done {
    [self.calls addObject:@[url, type]];
    NSError *reply = self.reply;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(reply); });
}
@end
static Stub *stub; static NSMutableArray *presented;
static Stub *StubWorkspace(void) { return stub; }
static void Presented(NSError *e) { [presented addObject:e]; }
@interface Delegate : NSObject @end
@implementation Delegate
METHOD
@end
static void Spin(void) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; }
int main(void) { @autoreleasepool {
    int failures = 0;
    UTType *tex = [UTType typeWithFilenameExtension:@"tex"];
    for (NSError *reply in @[[NSNull null], [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil], [NSError errorWithDomain:NSOSStatusErrorDomain code:-54 userInfo:nil]]) {
        stub = [Stub new]; stub.calls = [NSMutableArray array]; stub.reply = [reply isKindOfClass:NSError.class] ? reply : nil; presented = [NSMutableArray array];
        [[Delegate new] makeDefaultEditor:nil]; Spin();
        if (stub.calls.count != 1 || ![stub.calls[0][1] isEqual:tex]) { printf("FAIL: %lu requests; expected one, for the type .tex files resolve to (%s)\n", (unsigned long)stub.calls.count, tex.identifier.UTF8String); failures++; }
        for (NSArray *c in stub.calls) if (![c[0] isEqual:NSBundle.mainBundle.bundleURL]) { printf("FAIL: wrong application URL\n"); failures++; break; }
        NSUInteger expected = (stub.reply && stub.reply.code != NSUserCancelledError) ? 1 : 0;
        if (presented.count != expected) { printf("FAIL: presented %lu errors, expected %lu\n", (unsigned long)presented.count, (unsigned long)expected); failures++; }
    }
    printf(".tex resolves to %s\n", tex.identifier.UTF8String);
    return failures ? 1 : 0;
} }
'''.replace('METHOD', method)
with tempfile.TemporaryDirectory(prefix='texshop-default-') as tmp:
    src, exe = Path(tmp) / 'test.m', Path(tmp) / 'test'
    src.write_text(program)
    subprocess.run(['xcrun', 'clang', '-w', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'UniformTypeIdentifiers', str(src), '-o', str(exe)], check=True)
    r = subprocess.run([str(exe)], capture_output=True, text=True, timeout=60)
    print(r.stdout.strip())
    if mutation:
        if not require_failed_check(mutation, r): raise SystemExit('FAIL: mutation %s was not detected' % mutation)
        print('detected mutation', mutation)
    elif r.returncode: raise SystemExit(r.stderr or 'FAIL')
    else: print('PASS: one request, for the content type of .tex files, for this application; failures other than cancelling are reported')
