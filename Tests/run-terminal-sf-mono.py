#!/usr/bin/env python3
"""SF Mono in the Font panel: the SF Mono fonts of Terminal are registered for TeXShop's process when it starts
(Sources/Utilities/TSTerminalSFMono.h, Sources/App/main.m).

Checked: which files of a folder are taken (SF-Mono-*.otf, not the SF Mono Terminal fonts or other files); nothing is
registered when SF Mono can already be used or the folder has no such fonts; a file that is not a font fails, and a
folder where only some files are fonts registers those; the entry main() calls registers the fonts of Terminal only
when this Mac has no SF Mono of its own; the
fonts of Terminal of this Mac, registered from a folder of links to them, are registered for this process before the
call returns (unregistering them succeeds), are then listed among the fonts of the Font panel, and a source font saved as SF Mono from the panel is
used as it is (TSUsableDocumentFont); main() registers them after the test launch guard and before NSApplicationMain.
It also checks that Terminal of this macOS still has its twelve SF-Mono-*.otf files: run it after each update of
macOS (Documentation/macOS-resources.md). Fonts are registered only for the test's own process. --mutations checks
that each rule is needed."""
from pathlib import Path
import argparse, subprocess, tempfile
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
HEADER = 'Sources/Utilities/TSTerminalSFMono.h'
MAIN = 'Sources/App/main.m'

MUTATIONS = {
    'no-skip': (HEADER, '    if ([families containsObject:TSTerminalSFMonoFamily]) return TSTerminalSFMonoAlreadyAvailable;\n', ''),
    'any-extension': (HEADER, ' && [name.pathExtension.lowercaseString isEqualToString:@"otf"]', ''),
    'any-name': (HEADER, '[name hasPrefix:@"SF-Mono-"] && ', ''),
    'failure-hidden': (HEADER, '    return failed < urls.count ? TSTerminalSFMonoRegistered : TSTerminalSFMonoFailed;',
                       '    return failed < urls.count ? TSTerminalSFMonoRegistered : TSTerminalSFMonoRegistered;'),
    'one-per-error': (HEADER, "            id failedURLs = error.userInfo[(__bridge NSString *)kCTFontManagerErrorFontURLsKey];\n"
                      "            failed += [failedURLs isKindOfClass:NSArray.class] ? MAX([(NSArray *)failedURLs count], 1u) : 1;",
                      "            failed += error != nil;"),
    'entry-ignores-families': (HEADER, '    return TSRegisterTerminalSFMonoFrom(TSTerminalFontsFolder, families);',
                               '    return TSRegisterTerminalSFMonoFrom(TSTerminalFontsFolder, families.count ? @[] : @[]);'),
    'any-failure-fails': (HEADER, '    return failed < urls.count ? TSTerminalSFMonoRegistered : TSTerminalSFMonoFailed;',
                          '    return failed == 0 ? TSTerminalSFMonoRegistered : TSTerminalSFMonoFailed;'),
    'not-in-main': (MAIN, '\t\tTSRegisterTerminalSFMono();\n', ''),
}

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#import "TSFontSupport.h"
#import "TSTerminalSFMono.h"
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static int failures;
static void Check(BOOL ok, NSString *name) { if (!ok) { printf("FAIL: %s\n", name.UTF8String); failures++; } }
static NSArray<NSString *> *Names(NSArray<NSURL *> *urls) { return [urls valueForKey:@"lastPathComponent"]; }
// How many of `urls` this process had registered: unregistering a font that was not registered fails. Checks by the
// files themselves, as SF Mono may also be installed on the Mac that runs the test.
static NSUInteger Unregistered(NSArray<NSURL *> *urls) {
    __block NSUInteger unregistered = 0;
    for (NSURL *url in urls)
        CTFontManagerUnregisterFontURLs((__bridge CFArrayRef)@[url], kCTFontManagerScopeProcess, ^bool(CFArrayRef errors, bool done) {
            if (done && CFArrayGetCount(errors) == 0) unregistered++;
            return true;
        });
    return unregistered;
}
static NSString *Folder(NSString *base, NSString *name, NSArray<NSString *> *files) {
    NSString *folder = [base stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *file in files) [@"not a font" writeToFile:[folder stringByAppendingPathComponent:file] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    return folder;
}
int main(int argc, const char *argv[]) { @autoreleasepool {
    NSString *base = @(argv[1]), *mainSource = @(argv[2]);
    NSFileManager *files = [NSFileManager defaultManager];

    NSString *mixed = Folder(base, @"mixed", @[@"SF-Mono-Regular.otf", @"SF-Mono-Bold.otf", @"SF-Mono-Light.OTF", @"SFMono-Terminal.ttf",
                                              @"SFMonoItalic-Terminal.ttf", @"SF-Mono-Regular.ttf", @"Menlo.otf", @"Read Me.txt"]);
    Check([Names(TSTerminalSFMonoFontURLs(mixed)) isEqualToArray:@[@"SF-Mono-Bold.otf", @"SF-Mono-Light.OTF", @"SF-Mono-Regular.otf"]],
          @"only the SF-Mono-*.otf files are taken, by name");
    Check(TSTerminalSFMonoFontURLs([base stringByAppendingPathComponent:@"missing"]).count == 0, @"a missing folder has no fonts");

    Check(TSRegisterTerminalSFMonoFrom(mixed, @[@"Menlo", @"SF Mono"]) == TSTerminalSFMonoAlreadyAvailable,
          @"nothing is registered when SF Mono can already be used");
    Check(TSRegisterTerminalSFMonoFrom(Folder(base, @"empty", @[@"SFMono-Terminal.ttf"]), @[]) == TSTerminalSFMonoNoFonts,
          @"a folder without SF Mono fonts registers nothing");
    Check(TSRegisterTerminalSFMonoFrom([base stringByAppendingPathComponent:@"missing"], @[]) == TSTerminalSFMonoNoFonts,
          @"a missing folder registers nothing");
    Check(Unregistered(TSTerminalSFMonoFontURLs(mixed)) == 0, @"nothing was registered so far");
    Check(TSRegisterTerminalSFMonoFrom(Folder(base, @"damaged", @[@"SF-Mono-Regular.otf"]), @[]) == TSTerminalSFMonoFailed,
          @"a file that is not a font fails");
    Check(TSRegisterTerminalSFMonoFrom(Folder(base, @"damaged2", @[@"SF-Mono-Bold.otf", @"SF-Mono-Regular.otf"]), @[]) == TSTerminalSFMonoFailed,
          @"two files that are not fonts fail, also when one error stands for both");

    // The entry that main() calls: it registers nothing when this Mac already has SF Mono, and the fonts of Terminal
    // otherwise.
    NSArray *familiesBefore = CFBridgingRelease(CTFontManagerCopyAvailableFontFamilyNames()) ?: @[];
    BOOL installed = [familiesBefore containsObject:@"SF Mono"];
    TSTerminalSFMonoRegistration entry = TSRegisterTerminalSFMono();
    Check(entry == (installed ? TSTerminalSFMonoAlreadyAvailable : TSTerminalSFMonoRegistered),
          installed ? @"the entry registers nothing on a Mac with SF Mono installed" : @"the entry registers the fonts of Terminal");
    NSUInteger fromTerminal = Unregistered(TSTerminalSFMonoFontURLs(TSTerminalFontsFolder));
    Check(installed ? fromTerminal == 0 : fromTerminal == 12, @"the entry registered the fonts of Terminal only when SF Mono was not installed");

    // The fonts of Terminal of this Mac, through links: SF Mono may also be installed here, so the folder of links
    // tells the fonts registered now from any others.
    NSArray<NSURL *> *terminal = TSTerminalSFMonoFontURLs(TSTerminalFontsFolder);
    Check(terminal.count == 12, [NSString stringWithFormat:@"Terminal of this macOS has the twelve SF-Mono-*.otf files (%lu)", (unsigned long)terminal.count]);
    NSString *links = [base stringByAppendingPathComponent:@"links"];
    [files createDirectoryAtPath:links withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSURL *url in terminal)
        [files createSymbolicLinkAtPath:[links stringByAppendingPathComponent:url.lastPathComponent] withDestinationPath:url.path error:NULL];
    if (terminal.count > 0) {
        // One font and two files that are not fonts: registered, as one font could be.
        NSString *partial = Folder(base, @"partial", @[@"SF-Mono-Bold.otf", @"SF-Mono-Heavy.otf"]);
        NSURL *regular = nil;
        for (NSURL *url in terminal) if ([url.lastPathComponent isEqualToString:@"SF-Mono-Regular.otf"]) regular = url;
        [files createSymbolicLinkAtPath:[partial stringByAppendingPathComponent:@"SF-Mono-Regular.otf"] withDestinationPath:regular.path error:NULL];
        Check(TSRegisterTerminalSFMonoFrom(partial, @[]) == TSTerminalSFMonoRegistered, @"some fonts registered and some not counts as registered");
        Check(Unregistered(TSTerminalSFMonoFontURLs(partial)) == 1, @"only the font was registered");
        Check(TSRegisterTerminalSFMonoFrom(links, @[@"Menlo"]) == TSTerminalSFMonoRegistered, @"the fonts of Terminal are registered");
        Check([[[NSFontManager sharedFontManager] availableFonts] containsObject:@"SFMono-Regular"], @"the Font panel lists SF Mono");
        NSFont *chosen = [NSFont fontWithName:@"SFMono-Regular" size:14];
        Check(chosen != nil && TSFontIsUsableForText(chosen), @"SF Mono of the panel can be given to the source");
        NSFont *read = TSUsableDocumentFont([NSArchiver archivedDataWithRootObject:chosen]);
        Check([read.fontName isEqualToString:@"SFMono-Regular"] && read.pointSize == 14, @"a source font saved as SF Mono from the panel is used as it is");
        Check(!TSIsSystemMonospacedFont(chosen), @"SF Mono of the panel is not taken for the default font");
        Check(Unregistered(TSTerminalSFMonoFontURLs(links)) == terminal.count, @"all of them had been registered for this process");
    }

    NSString *source = [NSString stringWithContentsOfFile:mainSource encoding:NSUTF8StringEncoding error:NULL];
    NSRange guard = [source rangeOfString:@"TSTestLaunchGuard();"], call = [source rangeOfString:@"TSRegisterTerminalSFMono();"],
            app = [source rangeOfString:@"NSApplicationMain(argc, argv)"];
    Check(call.location != NSNotFound && guard.location < call.location && call.location < app.location,
          @"main() registers the fonts after the test launch guard and before NSApplicationMain");

    if (!failures) puts("PASS: the SF Mono fonts of Terminal are registered for TeXShop's process, so that the Font panel lists SF Mono");
    return failures ? 1 : 0;
} }
'''


def run(header, main):
    with tempfile.TemporaryDirectory(prefix='texshop-terminal-sf-mono-') as temp:
        t = Path(temp)
        (t / 'TSTerminalSFMono.h').write_text(header)
        (t / 'main.m').write_text(main)
        (t / 'probe.m').write_text(PROGRAM)
        build = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-unused-function', '-mmacosx-version-min=14.6',
                                '-I', str(t), *include_args(root), '-framework', 'Cocoa', '-framework', 'CoreText',
                                str(t / 'probe.m'), '-o', str(t / 'probe')], capture_output=True, text=True)
        if build.returncode:
            return 2, build.stderr
        (t / 'fonts').mkdir()
        result = subprocess.run([str(t / 'probe'), str(t / 'fonts'), str(t / 'main.m')], capture_output=True, text=True, timeout=60)
        return result.returncode, result.stdout + result.stderr


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutations', action='store_true')
args = parser.parse_args()
sources = {name: (root / name).read_text() for name in (HEADER, MAIN)}
if args.mutations:
    for name, (path, old, new) in MUTATIONS.items():
        if old not in sources[path]:
            raise SystemExit(f'FAIL: mutation {name} does not apply')
        changed = dict(sources)
        changed[path] = sources[path].replace(old, new, 1)
        code, output = run(changed[HEADER], changed[MAIN])
        if code == 2:
            raise SystemExit(f'FAIL: mutation {name} does not build\n{output}')
        if code == 0:
            raise SystemExit(f'FAIL: mutation {name} was not detected')
        print('detected mutation', name)
code, output = run(sources[HEADER], sources[MAIN])
print(output.strip())
raise SystemExit(code)
