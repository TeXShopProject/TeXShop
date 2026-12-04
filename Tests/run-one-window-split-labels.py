#!/usr/bin/env python3
"""Check the names of the split buttons of the single window.

The single window has a button that splits the source and one that splits the Preview.
There they are named after the side they split (in Japanese 「ソースを分割」 and
「プレビューを分割」); in the separate source and Preview windows they keep their own
names. Compiles the production TSSplitItemNamedForWindow with the real ToolbarItems.strings
of every localization next to the probe, and reads the item names for both buttons in the
single window and in another window. Nothing is shown on screen and no user settings are read.
"""
import argparse, re, shutil, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import verify_embedded

MUTATIONS = ['every-window', 'no-palette-label', 'same-names']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root/'Sources/Windows/TSToolbarController.m').read_text()

fragments = []
first = '// The single window has a button to split the source and one to split the Preview: there'
start = source.index(first)
end = source.index('\n}\n', start) + 3
function = source[start:end]
fragments.append(('statements:' + first, source, function))
# Both split buttons go through it.
for selector in ['splitWindow:', 'splitPreviewWindow:']:
    assert re.search(r'return TSSplitItemNamedForWindow\(\[self makeToolbarSymbolsItemWithItemIdentifier:itemIdent key:itemIdent[^\n]*@selector\('
                     + re.escape(selector) + r'\)\], toolbar\);', source), selector

interfaces = root/'Resources/Interfaces'
languages = sorted(p.name[:-len('.lproj')] for p in interfaces.iterdir() if (p/'ToolbarItems.strings').exists())
strings = {}

def mutate(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)
if args.mutation == 'every-window':
    function = mutate(function, 'if (item == nil || ! [toolbar.identifier isEqual: kFullWindowToolbarIdentifier])', 'if (item == nil)')
elif args.mutation == 'no-palette-label':
    function = mutate(function, '    item.paletteLabel = NSLocalizedStringFromTable([@"tiPaletteLabel" stringByAppendingString: key], @"ToolbarItems", item.label);\n', '')

program = r'''
#import <Cocoa/Cocoa.h>
static NSString *kFullWindowToolbarIdentifier = @"Full Window Toolbar Identifier";
FUNCTION
static NSToolbarItem *Item(NSString *identifier, NSString *key) {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    // As makeToolbarSymbolsItemWithItemIdentifier: does.
    item.label = NSLocalizedStringFromTable([@"tiLabel" stringByAppendingString:key], @"ToolbarItems", key);
    item.paletteLabel = NSLocalizedStringFromTable([@"tiPaletteLabel" stringByAppendingString:key], @"ToolbarItems", item.label);
    return item;
}
int main(int argc, char **argv) { @autoreleasepool {
    NSToolbar *single = [[NSToolbar alloc] initWithIdentifier:kFullWindowToolbarIdentifier];
    NSToolbar *preview = [[NSToolbar alloc] initWithIdentifier:@"PDFKit Toolbar Identifier"];
    for (NSString *identifier in @[@"Split", @"SplitKIT"]) {
        NSToolbarItem *one = TSSplitItemNamedForWindow(Item(identifier, identifier), single);
        NSToolbarItem *own = TSSplitItemNamedForWindow(Item(identifier, identifier), preview);
        printf("%s\t%s\t%s\t%s\t%s\n", identifier.UTF8String, one.label.UTF8String, one.paletteLabel.UTF8String, own.label.UTF8String, own.paletteLabel.UTF8String);
    }
    return 0;
}}
'''.replace('FUNCTION', function)
if not args.mutation:
    verify_embedded(program, fragments)

failures = []
def check(ok, message):
    if not ok:
        failures.append(message)

with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    for language in languages:
        target = temp/(language + '.lproj')
        target.mkdir()
        text = (interfaces/(language + '.lproj')/'ToolbarItems.strings').read_bytes()
        if args.mutation == 'same-names' and language == 'ja':
            text = text.replace('プレビューを分割'.encode(), 'ソースを分割'.encode())
        (target/'ToolbarItems.strings').write_bytes(text)
    (temp/'test.m').write_text(program)
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-framework', 'Cocoa', str(temp/'test.m'), '-o', str(temp/'test')], check=True)
    names = {}
    for language in languages:
        result = subprocess.run([str(temp/'test'), '-AppleLanguages', '(%s)' % language.replace('_', '-')], capture_output=True, text=True)
        check(result.returncode == 0, f'{language}: the probe ran ({result.stderr.strip()})')
        rows = {fields[0]: fields[1:] for fields in (line.split('\t') for line in result.stdout.splitlines())}
        names[language] = rows
        source_one, preview_one = rows['Split'], rows['SplitKIT']
        # In the single window the two buttons have different names, also in the palette.
        check(source_one[0] != preview_one[0], f'{language}: the single window tells the split buttons apart: {source_one[0]!r} / {preview_one[0]!r}')
        check(source_one[1] != preview_one[1], f'{language}: the palette of the single window tells them apart: {source_one[1]!r} / {preview_one[1]!r}')
        for row in (source_one, preview_one):
            check(row[0] == row[1], f'{language}: the palette names the button as the toolbar does: {row[0]!r} / {row[1]!r}')
            check(not row[0].startswith('tiLabel') and not row[1].startswith('tiPaletteLabel'), f'{language}: the names are translated: {row!r}')
    ja = names.get('ja', {})
    check(ja and ja['Split'][0] == 'ソースを分割' and ja['SplitKIT'][0] == 'プレビューを分割', f'ja: single window names {ja}')
    check(ja and ja['Split'][2] == 'ウインドウ分割' and ja['SplitKIT'][2] == 'ウインドウ分割', f'ja: the separate windows keep their names {ja}')
    en = names.get('en', {})
    check(en and en['Split'][0] == 'Split Source' and en['SplitKIT'][0] == 'Split Preview', f'en: single window names {en}')

if args.mutation:
    assert failures, 'mutation not detected: ' + args.mutation
    print('PASS: detected mutation ' + args.mutation + ': FAIL: ' + failures[0])
elif failures:
    for failure in failures:
        print('FAIL: ' + failure)
    sys.exit(1)
else:
    print('PASS: %d localizations' % len(languages))
