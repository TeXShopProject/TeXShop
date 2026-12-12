#!/usr/bin/env python3
"""Check what TeXShop relies on in the monospaced system font (SF Mono), the default source font.

  python3 Scripts/check-system-monospaced-font.py [--probe PROBE] [--fixture ARCHIVE]
  python3 Scripts/check-system-monospaced-font.py --build PROBE      (build the probe, to copy to another Mac)
  python3 Scripts/check-system-monospaced-font.py --write-fixture ARCHIVE [--probe PROBE]
  python3 Scripts/check-system-monospaced-font.py --output OUTPUT  (judge what the probe printed on a Mac without
                                                                    Python: PROBE FIXTURE > OUTPUT there)

AppKit gives the font by a public method (+[NSFont monospacedSystemFontOfSize:weight:]), but its names begin with
a dot, the Font panel does not list it, and its display name is not "SF Mono". TeXShop keeps it in the settings with
NSArchiver and gives it to the source as any other font. This checks, on the Mac it runs on:

  1. AppKit gives the font, in Regular and Semibold, with one family name for both, fixed-pitch;
  2. NSArchiver brings it back with its name and size, also at 288 points;
  3. the archive of it made on macOS 14 (Tests/Fixtures/SystemMonospacedFont-macOS14.archive) comes back as the
     Regular font of this Mac, at 12 points;
  4. +[NSFont fontWithName:size:] with its name, -[NSFontManager convertFont:toSize:] and +[NSFont
     fontWithDescriptor:size:] keep it Regular at the size asked for, and the bold trait of the Font panel gives
     another, heavier face of its family;
  5. its face name, which Settings shows after "SF Mono", is there;
  6. whether the Font panel lists it, and its weight and display name (reported only).

It exits with a status other than 0 when 1-5 fails. If the font cannot be had, TeXShop gives the source Menlo; a saved
font that does not come back, or cannot be used, gives the source the default font, at 13 points or at the size that
came back (Sources/Utilities/TSFontSupport.h). The Font panel itself is checked by hand: see
Documentation/macOS-resources.md.
"""
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / 'Tests/Fixtures/SystemMonospacedFont-macOS14.archive'
PROBE = r'''
#import <Cocoa/Cocoa.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSDictionary *Describe(NSFont *font) {
    if (font == nil) return @{};
    id face = [font.fontDescriptor objectForKey:NSFontFaceAttribute];
    NSNumber *weight = [[font.fontDescriptor objectForKey:NSFontTraitsAttribute] objectForKey:NSFontWeightTrait];
    return @{@"name": font.fontName ?: @"", @"family": font.familyName ?: @"", @"size": @(font.pointSize),
             @"face": [face isKindOfClass:NSString.class] ? face : @"", @"display": font.displayName ?: @"",
             @"fixedPitch": @(font.isFixedPitch), @"weight": weight ?: @0,
             @"bold": @((font.fontDescriptor.symbolicTraits & NSFontDescriptorTraitBold) != 0)};
}
int main(int argc, char **argv) { @autoreleasepool {
    NSFont *regular = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    NSFont *semibold = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold];
    if (argc > 2 && strcmp(argv[1], "--write") == 0) {
        return [[NSArchiver archivedDataWithRootObject:regular] writeToFile:@(argv[2]) atomically:YES] ? 0 : 1;
    }
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"system"] = NSProcessInfo.processInfo.operatingSystemVersionString;
    out[@"regular"] = Describe(regular);
    out[@"semibold"] = Describe(semibold);
    NSFont *big = [NSFont monospacedSystemFontOfSize:288 weight:NSFontWeightRegular];
    out[@"archived"] = Describe([NSUnarchiver unarchiveObjectWithData:[NSArchiver archivedDataWithRootObject:regular]]);
    out[@"archived288"] = Describe([NSUnarchiver unarchiveObjectWithData:[NSArchiver archivedDataWithRootObject:big]]);
    if (argc > 1) {
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        id old = nil;
        @try { old = data ? [NSUnarchiver unarchiveObjectWithData:data] : nil; } @catch (NSException *e) { old = nil; }
        out[@"fixture"] = [old isKindOfClass:NSFont.class] ? Describe(old) : @{};
    }
    out[@"byName"] = Describe([NSFont fontWithName:regular.fontName size:14]);
    out[@"toSize"] = Describe([NSFontManager.sharedFontManager convertFont:regular toSize:20]);
    out[@"descriptor"] = Describe([NSFont fontWithDescriptor:regular.fontDescriptor size:20]);
    out[@"bold"] = Describe([NSFontManager.sharedFontManager convertFont:regular toHaveTrait:NSBoldFontMask]);
    out[@"listed"] = @([NSFontManager.sharedFontManager.availableFonts containsObject:regular.fontName]);
    printf("%s\n", [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:out options:0 error:NULL] encoding:NSUTF8StringEncoding].UTF8String);
} return 0; }
'''


def build(output):
    with tempfile.TemporaryDirectory(prefix='check-system-monospaced-font-') as tmp:
        source = Path(tmp) / 'probe.m'
        source.write_text(PROBE)
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-arch', 'arm64', '-arch', 'x86_64', '-mmacosx-version-min=14.0',
                        '-framework', 'Cocoa', str(source), '-o', str(output)], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--probe', type=Path, help='a probe built with --build (for a Mac without Xcode)')
    parser.add_argument('--fixture', type=Path, default=FIXTURE)
    parser.add_argument('--build', type=Path, metavar='PROBE')
    parser.add_argument('--write-fixture', type=Path, metavar='ARCHIVE')
    parser.add_argument('--output', type=Path, help='what the probe printed on another Mac')
    args = parser.parse_args()
    if args.build:
        build(args.build)
        print(f'built {args.build}')
        return 0
    if args.output:
        return judge(json.loads(args.output.read_text()), args.fixture)
    with tempfile.TemporaryDirectory(prefix='check-system-monospaced-font-') as tmp:
        probe = args.probe
        if probe is None:
            probe = Path(tmp) / 'probe'
            build(probe)
        if args.write_fixture:
            if subprocess.run([str(probe), '--write', str(args.write_fixture)]).returncode or not args.write_fixture.is_file():
                print(f'could not write {args.write_fixture}', file=sys.stderr)
                return 1
            print(f'wrote {args.write_fixture}')
            return 0
        result = json.loads(subprocess.run([str(probe), str(args.fixture)], check=True, capture_output=True, text=True).stdout)
    return judge(result, args.fixture)


def judge(result, fixture):
    regular, family = result['regular'], result['regular'].get('family', '')
    same = lambda d, size: d.get('name') == regular['name'] and d.get('family') == family and d.get('size') == size
    bold = result['bold']
    heavier = bold.get('family') == family and bold.get('name') not in ('', regular['name']) \
        and (bold.get('bold') or bold.get('weight', 0) > regular.get('weight', 0))
    checks = [
        ('1. AppKit gives the font in Regular and Semibold, of one family',
         bool(family) and result['semibold'].get('family') == family and result['semibold'].get('name') != regular['name']
         and regular.get('size') == 12 and result['semibold'].get('size') == 12 and regular.get('fixedPitch') is True
         and result['semibold'].get('fixedPitch') is True and result['semibold'].get('weight', 0) > regular.get('weight', 0)),
        ('2. NSArchiver brings it back with its name and size',
         result['archived'].get('name') == regular['name'] and result['archived'].get('size') == 12
         and result['archived288'].get('name') == regular['name'] and result['archived288'].get('size') == 288),
        (f'3. the archive made on macOS 14 ({fixture.name}) comes back as this font', same(result.get('fixture', {}), 12)),
        ('4. by name, convertFont:toSize: and fontWithDescriptor:size: keep it; the bold trait gives a heavier face of it',
         same(result['byName'], 14) and same(result['toSize'], 20) and same(result['descriptor'], 20) and heavier),
        ('5. its face name is there (Settings shows "SF Mono " and it)', bool(regular.get('face'))),
    ]
    print(f"macOS {result['system']}")
    print(f"font: {regular['name']} (family {family}, face {regular.get('face') or 'none'}); "
          f"bold: {result['bold'].get('name')}; from macOS 14: {result.get('fixture', {}).get('name') or 'nothing'}")
    failed = 0
    for label, ok in checks:
        print(('PASS' if ok else 'FAIL') + ': ' + label)
        failed += not ok
    print(f"note: the Font panel {'lists' if result['listed'] else 'does not list'} it; weight {regular.get('weight')}, "
          f"bold weight {bold.get('weight')}, display name {regular.get('display')!r}")
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
