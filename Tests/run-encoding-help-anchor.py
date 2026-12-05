#!/usr/bin/env python3
"""The ? of the sheet that changes the encoding from the status bar opens the section
"change_encoding" of TeXShop's own help book, not the Mac User Guide (#90), and not the book of
another TeXShop with the same title: the book is named by helpd's identifier "<book name>*<version>"
after the books of the bundle are registered. The application registers them when it has finished
launching; a section asked for before that registers them and opens when helpd has had time for them,
counted from the registration, and of the sections asked for in that time only the last one opens;
a refused registration is tried again. The alert is
built by the production lines of -[TSDocument statusBarChoseEncoding:], verified byte for
byte, with the production TSHelpAnchor.m; its help button is clicked in a window that is
never shown. Every alert in Sources that shows a help button goes through TSHelpAnchor, every
help anchor (marks, texroot_search, …) is opened by TSHelpAnchor, and nothing opens a help anchor
in every book (inBook:nil). With --mutation NAME the test must fail.
"""
import argparse, os, plistlib, re, subprocess, tempfile
from pathlib import Path
from mutation_outcome import broken, probe_check_failed, replace_counted
from source_tree import include_args, source_file

MUTATIONS = ['no-delegate', 'nil-book', 'direct-alert', 'wrong-anchor', 'title-only', 'no-register', 'mark-direct', 'texroot-direct', 'no-wait', 'register-once', 'register-always', 'no-launch-register', 'open-every-wait', 'open-first-wait', 'wait-from-request', 'open-early', 'stale-after-wait', 'any-info-value']
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=MUTATIONS)
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
document = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
helper = source_file(root, 'TSHelpAnchor.m').read_text(encoding='utf-8')
mark_menu = source_file(root, 'TSMarkMenu.m').read_text(encoding='utf-8')
texroot = source_file(root, 'TSTeXRootSearchEntry.m').read_text(encoding='utf-8')
delegate = source_file(root, 'TSAppDelegate.m').read_text(encoding='utf-8')


def mutate(text, old, new):
    return replace_counted(text, old, new, args.mutation)


if args.mutation == 'no-delegate':
    helper = mutate(helper, '    alert.delegate = [self sharedInstance];\n', '')
elif args.mutation == 'nil-book':
    helper = mutate(helper, 'openHelpAnchor:anchor inBook:book]', 'openHelpAnchor:anchor inBook:nil]')
elif args.mutation == 'direct-alert':
    document = mutate(document, '\t\t[TSHelpAnchor showHelpButtonInAlert: alert anchor: @"change_encoding"];\n',
                      '\t\talert.showsHelp = YES;\n\t\talert.helpAnchor = @"change_encoding";\n')
elif args.mutation == 'wrong-anchor':
    document = mutate(document, 'anchor: @"change_encoding"];', 'anchor: @"encoding"];')
elif args.mutation == 'title-only':
    helper = mutate(helper, 'return [NSString stringWithFormat:@"%@*%@", name, version];', 'return name;')
elif args.mutation == 'no-register':
    helper = mutate(helper, '    [self registerHelpBooks];\n    NSDate *registered', '    NSDate *registered')
elif args.mutation == 'no-wait':
    helper = mutate(helper, '    if (wait <= 0) {', '    if (YES) {')
elif args.mutation == 'register-once':
    helper = mutate(helper, '    if (![NSHelpManager.sharedHelpManager registerBooksInBundle:NSBundle.mainBundle])\n        return;\n',
                    '    [NSHelpManager.sharedHelpManager registerBooksInBundle:NSBundle.mainBundle];\n')
elif args.mutation == 'register-always':
    helper = mutate(helper, '    if (TSHelpBooksRegistered != nil)\n        return;\n', '')
elif args.mutation == 'no-launch-register':
    delegate = mutate(delegate, '    dispatch_async(dispatch_get_main_queue(), ^{ [TSHelpAnchor registerHelpBooks]; });\n', '')
elif args.mutation == 'open-every-wait':
    # Every section asked for while waiting is opened, the earlier ones after the later ones.
    helper = mutate(helper, '    if (alreadyWaiting)\n        return;\n', '')
    helper = mutate(helper, '        NSString *waiting = TSWaitingHelpAnchor;\n', '        NSString *waiting = anchor;\n')
elif args.mutation == 'open-first-wait':
    helper = mutate(helper, '    TSWaitingHelpAnchor = [anchor copy];\n', '    if (!alreadyWaiting) TSWaitingHelpAnchor = [anchor copy];\n')
elif args.mutation == 'wait-from-request':
    helper = mutate(helper, '(int64_t)(wait * NSEC_PER_SEC)', '(int64_t)(TSHelpBookRegistrationTime * NSEC_PER_SEC)')
elif args.mutation == 'open-early':
    helper = mutate(helper, '    if (wait <= 0) {', '    if (wait <= 1) {')
elif args.mutation == 'stale-after-wait':
    helper = mutate(helper, '        TSWaitingHelpAnchor = nil;\n        TSOpenAnchorInBook(anchor);', '        TSOpenAnchorInBook(anchor);')
elif args.mutation == 'any-info-value':
    # An Info.plist value that is not a string, or an empty one, is taken as it is.
    helper = mutate(helper, '    if (![value isKindOfClass:NSString.class])\n        return nil;\n', '')
    helper = mutate(helper, '    if (string.length == 0)\n        return nil;\n', '')
elif args.mutation == 'mark-direct':
    mark_menu = mutate(mark_menu, '[TSHelpAnchor openAnchor:@"marks"];',
                       '[NSHelpManager.sharedHelpManager openHelpAnchor:@"marks" inBook:[bundle objectForInfoDictionaryKey:@"CFBundleHelpBookName"]];')
elif args.mutation == 'texroot-direct':
    texroot = mutate(texroot, '[TSHelpAnchor openAnchor:@"texroot_search"];',
                     '[NSHelpManager.sharedHelpManager openHelpAnchor:@"texroot_search" inBook:TSHelpAnchor.helpBookName];')

failures = []
# Every help button of an alert goes through TSHelpAnchor; no anchor is opened in every book.
sources = {p: p.read_text(encoding='utf-8', errors='replace') for p in (root / 'Sources').rglob('*') if p.suffix in ('.m', '.mm', '.swift')}
sources[source_file(root, 'TSDocument.m')] = document
sources[source_file(root, 'TSHelpAnchor.m')] = helper
sources[source_file(root, 'TSMarkMenu.m')] = mark_menu
sources[source_file(root, 'TSTeXRootSearchEntry.m')] = texroot
sources[source_file(root, 'TSAppDelegate.m')] = delegate
for path, text in sorted(sources.items()):
    if path.name == 'TSHelpAnchor.m':
        continue
    for pattern in (r'\.showsHelp\s*=\s*YES', r'setShowsHelp:\s*YES', r'\.helpAnchor\s*=', r'setHelpAnchor:', r'inBook:\s*nil', r'openHelpAnchor:'):
        for match in re.finditer(pattern, text):
            line = text.count('\n', 0, match.start()) + 1
            failures.append(f'{path.relative_to(root)}:{line}: {match.group(0)} outside TSHelpAnchor')
if re.search(r'inBook:\s*nil', helper):
    failures.append('TSHelpAnchor.m opens an anchor in every help book')
for name, text, anchor in (('TSMarkMenu.m', mark_menu, 'marks'), ('TSTeXRootSearchEntry.m', texroot, 'texroot_search')):
    if f'[TSHelpAnchor openAnchor:@"{anchor}"];' not in text:
        failures.append(f'{name} does not open {anchor} with TSHelpAnchor')
# The books are registered when the application has finished launching.
launch = delegate[delegate.index('- (void)applicationDidFinishLaunching:'):]
launch = launch[:launch.index('\n}\n')]
if '[TSHelpAnchor registerHelpBooks]' not in launch:
    failures.append('TSAppDelegate.m does not register the help books when the application has finished launching')

# The production lines that build the sheet, from NSAlert creation to the help button.
start = document.find('\t\tNSAlert *alert = [[NSAlert alloc] init];\n\t\talert.messageText = NSLocalizedString(@"Change Text Encoding"')
end = document.find('\t\t[alert beginSheetModalForWindow: window', start)
if start < 0 or end <= start:
    broken('the encoding sheet is not found in -[TSDocument statusBarChoseEncoding:]')
alert_lines = document[start:end]
info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
book, version = info['CFBundleHelpBookName'], info['CFBundleShortVersionString']
assert '*' not in book + version and '"' not in book + version, (book, version)
harness = (root / 'Tests/EncodingHelpAnchor.m').read_text(encoding='utf-8')
harness = harness.replace('@@PRODUCTION_ALERT@@', alert_lines).replace('@@BOOK@@', book).replace('@@VERSION@@', version)
assert alert_lines in harness

with tempfile.TemporaryDirectory(prefix='texshop-encoding-help-') as folder:
    temp = Path(folder)
    (temp / 'TSHelpAnchor.m').write_text(helper, encoding='utf-8')
    (temp / 'test.m').write_text(harness, encoding='utf-8')
    with open(temp / 'Info.plist', 'wb') as f:
        plistlib.dump({'CFBundleIdentifier': 'org.texshop.tests.encoding-help-anchor', 'CFBundleHelpBookName': book,
                       'CFBundleShortVersionString': version}, f)
    # Bundles without a version, without a book name, with a version that is not a string and with an empty book name.
    bundles = (('Plain.bundle', {'CFBundleHelpBookName': book}), ('NoBook.bundle', {'CFBundleShortVersionString': version}),
               ('Numeric.bundle', {'CFBundleHelpBookName': book, 'CFBundleShortVersionString': 600}),
               ('EmptyName.bundle', {'CFBundleHelpBookName': '', 'CFBundleShortVersionString': version}))
    for name, keys in bundles:
        (temp / name / 'Contents').mkdir(parents=True)
        with open(temp / name / 'Contents/Info.plist', 'wb') as f:
            plistlib.dump({'CFBundleIdentifier': 'org.texshop.tests.' + name.lower(), **keys}, f)
    built = subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-I', folder, *include_args(root), '-I', str(root / 'Tests'),
                            '-framework', 'Cocoa', '-sectcreate', '__TEXT', '__info_plist', str(temp / 'Info.plist'),
                            str(temp / 'test.m'), str(temp / 'TSHelpAnchor.m'), '-o', str(temp / 'test')], capture_output=True, text=True)
    if built.returncode:
        broken('the probe did not compile: ' + built.stderr[-1500:])
    home = temp / 'home'
    (home / 'Library/Preferences').mkdir(parents=True)
    # The four cases run at the same time, each in its own process (the registration is per process).
    cases = {mode: subprocess.Popen([str(temp / 'test'), mode, *(str(temp / name) for name, _ in bundles)],
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                    env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(temp) + '/'))
             for mode in ('sheet', 'launch', 'late', 'late-long')}
    output = ''
    for mode, process in cases.items():
        try:
            out, _ = process.communicate(timeout=120)
        except subprocess.TimeoutExpired:
            for other in cases.values():
                other.kill()
            broken(f'the probe ({mode}) did not end within 120 seconds')
        output += out
        # A probe that stops without a failed check (a signal, no FAIL line) has not run its checks.
        if process.returncode and not probe_check_failed(subprocess.CompletedProcess(process.args, process.returncode, out, '')):
            broken(f'the probe ({mode}) stopped without a failed check (status {process.returncode}): {out.strip()[-500:]}')
        if process.returncode:
            failures.append(f'probe ({mode}): ' + out.strip().replace('FAIL:', f'FAIL ({mode}):'))

# Every failed check is a FAIL line.
fail_lines = [line[line.index('FAIL'):].strip() if 'FAIL' in line else 'FAIL: ' + line.strip()
              for failure in failures for line in failure.splitlines()
              if 'FAIL' in line or not failure.startswith('probe')]
if args.mutation:
    if not failures:
        print(output, end='')
        raise SystemExit(f'FAIL: mutation {args.mutation} was not detected')
    print(f'PASS: detected mutation {args.mutation}: {fail_lines[0]}')
elif failures:
    print('\n'.join(fail_lines))
    raise SystemExit(1)
else:
    print(output, end='')
