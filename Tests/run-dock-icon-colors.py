#!/usr/bin/env python3
"""The colors of the app icon for the Dock: their sources, the build phase and the bundles it makes. No window is shown."""
from pathlib import Path
import argparse
import json
import plistlib
import re
import shutil
import subprocess
import tempfile

from pane_fixtures import forgotten_icons

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--app', type=Path, help='check the bundles of a built TeXShop too')
app = parser.parse_args().app
folder, script = root/'Artwork/DockIconColors', root/'Scripts/build-dock-icon-colors.sh'
header = (root/'Sources/App/TSDockIcon.h').read_text()
listed = re.findall(r'@"([^"]+)"', re.search(r'TSDockIconColors\(void\) \{(.*?)\}', header, re.S)[1])
colors = sorted(p.stem for p in folder.glob('*.icon'))
assert listed[0] == 'gray-green' and sorted(listed[1:]) == colors, (listed, colors)


def shape(value):
    """The document without the colors that may differ: gradients of the background and of the dark lettering."""
    if isinstance(value, dict):
        return {k: [c.split(',')[-1] for c in v] if k == 'linear-gradient' else shape(v) for k, v in value.items()}
    return [shape(v) for v in value] if isinstance(value, list) else value


standard = root/'Artwork/TeXShop.icon'
reference = json.loads((standard/'icon.json').read_text())
project = (root/'TeXShop.xcodeproj/project.pbxproj').read_text()
for color in colors:
    icon = folder/f'{color}.icon'
    document = json.loads((icon/'icon.json').read_text())
    assert document != reference and shape(document) == shape(reference), (color, 'only the colors differ from the app icon')
    names = sorted(p.name for p in (standard/'Assets').iterdir())
    assert sorted(p.name for p in (icon/'Assets').iterdir()) == names, color
    for name in names:
        assert (icon/'Assets'/name).read_bytes() == (standard/'Assets'/name).read_bytes(), (color, name)
        assert f'$(SRCROOT)/Artwork/DockIconColors/{color}.icon/Assets/{name}"' in project, (color, name, 'input of the build phase')
    assert f'$(SRCROOT)/Artwork/DockIconColors/{color}.icon/icon.json"' in project, (color, 'input of the build phase')
    for name in ['Info.plist', f'MacOS/{color}', 'Resources/Assets.car', f'Resources/{color}.icns']:
        assert f'/DockIconColors/{color}.app/Contents/{name}"' in project, (color, name, 'output of the build phase')


def check(bundles, identifier=None):
    assert sorted(p.name for p in bundles.iterdir()) == [c + '.app' for c in colors]
    identifiers = set()
    for color in colors:
        contents = bundles/f'{color}.app/Contents'
        info = plistlib.loads((contents/'Info.plist').read_bytes())
        assert info['CFBundleIconName'] == info['CFBundleIconFile'] == info['CFBundleExecutable'] == color, info
        assert (contents/'MacOS'/color).stat().st_mode & 0o111 == 0o111, color
        assert identifier is None or info['CFBundleIdentifier'] == f'{identifier}.DockIcon.{color}', info
        identifiers.add(info['CFBundleIdentifier'])
        assert (contents/f'Resources/{color}.icns').read_bytes()[:4] == b'icns' and (contents/'Resources/Assets.car').stat().st_size > 100000, color
    assert len(identifiers) == len(colors)


# The picture macOS gives for each file, as bytes. Two colors never share one.
PICTURES = '''
#import <AppKit/AppKit.h>
int main(int count, char **files) { @autoreleasepool {
    [NSApplication sharedApplication];
    for (int i = 1; i < count; i++) {
        NSBitmapImageRep *picture = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:128 pixelsHigh:128 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:512 bitsPerPixel:32];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:picture];
        [[NSWorkspace.sharedWorkspace iconForFile:@(files[i])] drawInRect:NSMakeRect(0, 0, 128, 128)];
        [NSGraphicsContext.currentContext flushGraphics];
        fwrite(picture.bitmapData, 1, 128 * 512, stdout);
    }
} }
'''


def difference(a, b):
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)


with tempfile.TemporaryDirectory(prefix='texshop-dock-colors-') as temporary, forgotten_icons(temporary):
    work = Path(temporary)
    # A relative source folder too: actool works in a process that does not know the current folder.
    (work/'made/retired.app/Contents').mkdir(parents=True)
    subprocess.run([str(script), 'Artwork/DockIconColors', str(work/'made'), '14.6', 'org.texshop.tests'], cwd=root, check=True)
    check(work/'made', 'org.texshop.tests')
    # macOS crosses out the icon of an application it cannot open: ours must look like that of a real application,
    # whatever the icon style, and unlike one without its program.
    real, crossed = work/'real', work/'crossed'
    for kind in (real, crossed):
        kind.mkdir()
        shutil.copytree(work/'made/gold.app', kind/'gold.app')
        info = plistlib.loads((kind/'gold.app/Contents/Info.plist').read_bytes())
        info['CFBundleIdentifier'] = 'org.texshop.tests.' + kind.name
        if kind == crossed:
            del info['CFBundleExecutable']
            (kind/'gold.app/Contents/MacOS/gold').unlink()
        (kind/'gold.app/Contents/Info.plist').write_bytes(plistlib.dumps(info))
    (work/'main.c').write_text('int main(void) { return 0; }')
    subprocess.run(['xcrun', 'clang', '-arch', 'arm64', '-arch', 'x86_64', str(work/'main.c'), '-o', str(real/'gold.app/Contents/MacOS/gold')], check=True)
    (work/'pictures.m').write_text(PICTURES)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'AppKit', str(work/'pictures.m'), '-o', str(work/'pictures')], check=True)
    files = [work/'made/gold.app', real/'gold.app', crossed/'gold.app', work/'made/plum.app']
    data = subprocess.run([str(work/'pictures'), *map(str, files)], check=True, capture_output=True).stdout
    size = 128*512
    ours, expected, bad, plum = [data[i*size:(i + 1)*size] for i in range(4)]
    assert any(ours) and difference(ours, expected) < 0.5 and difference(ours, bad) > 3, (difference(ours, expected), difference(ours, bad))
    print(f'icon against a real application {difference(ours, expected):.2f}, crossed out {difference(ours, bad):.2f}, plum {difference(ours, plum):.2f}')
    # An icon that cannot be compiled stops the build and leaves nothing half made.
    broken = work/'broken'
    shutil.copytree(folder, broken)
    (broken/'chalkboard.icon/icon.json').write_text('{')
    failed = subprocess.run([str(script), str(broken), str(work/'none'), '14.6', 'org.texshop.tests'], capture_output=True, text=True)
    assert failed.returncode != 0 and not list((work/'none').glob('*.app')) and 'No such file' not in failed.stderr, failed
if app:
    check(app/'Contents/Resources/DockIconColors')
print('PASS: colors of the Dock icon')
