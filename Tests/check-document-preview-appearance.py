#!/usr/bin/env python3
"""The Appearance of a document reaches every place that draws or shows it (Issues #84 and #117).

Every document takes the Appearance of Settings once, when it opens, and its Appearance item changes it for that
document only; nothing but Settings writes the Appearance of Settings. This checks that the views use the document's
Appearance, not that of Settings:
- the Preview (both parts of a split Preview, and the Preview side of the single window, which is the same view):
  the inversion of the pages, the paper of pages shown light, and the drawer;
- Experiment's Preview: inversion, paper, and its own Appearance item, which chooses through the document;
- the Appearance item of the Preview: TSDocument checks the document's choice and chooses through the document;
- the Appearance of Settings is read only as the fallback of a view without a document, and by -init of the document;
- the Appearance of Settings is written by none of these files.

--mutation NAME puts the Appearance of Settings back in one place, and the checks must fail.
"""
import argparse, re, sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
FILES = {
    'pdf': 'Sources/Preview/MyPDFKitView.m',
    'scrap': 'Sources/Preview/ScrapPDFKitView.m',
    'scrapdoc': 'Sources/Document/TSDocument-Scrap.m',
    'doc': 'Sources/Document/TSDocument.m',
    'toolbar': 'Sources/Windows/TSToolbarController.m',
    'theme': 'Sources/Editor/TSDocument-WindowTheme.m',
}
SETTINGS = '[SUD integerForKey:TSPreviewAppearanceModeKey]'
MUTATIONS = {
    'pdf-invert': ('pdf', 'TSPreviewShouldInvert([self previewAppearanceMode], NSApp.effectiveAppearance)',
                   'TSPreviewShouldInvert(' + SETTINGS + ', NSApp.effectiveAppearance)'),
    'pdf-paper': ('pdf', 'TSPreviewPaperColor([self previewAppearanceMode], NSApp.effectiveAppearance, themeColor)',
                  'TSPreviewPaperColor(' + SETTINGS + ', NSApp.effectiveAppearance, themeColor)'),
    'pdf-drawer': ('pdf', '    NSInteger mode = [self previewAppearanceMode];', '    NSInteger mode = ' + SETTINGS + ';'),
    'pdf-no-document': ('pdf', 'return self.myDocument ? [self.myDocument previewAppearanceMode] : ', 'return '),
    'scrap-invert': ('scrap', 'TSPreviewShouldInvert([self experimentAppearanceMode], NSApp.effectiveAppearance)',
                     'TSPreviewShouldInvert(' + SETTINGS + ', NSApp.effectiveAppearance)'),
    'scrap-paper': ('scrap', 'TSPreviewPaperColor([self experimentAppearanceMode], NSApp.effectiveAppearance,',
                    'TSPreviewPaperColor(' + SETTINGS + ', NSApp.effectiveAppearance,'),
    'scrap-validate': ('scrap', 'TSValidatePreviewAppearanceChoice(item, [self experimentAppearanceMode])',
                       'TSValidatePreviewAppearanceChoice(item, ' + SETTINGS + ')'),
    'scrap-choose': ('scrap', '    if (self.chooseAppearanceMode) self.chooseAppearanceMode(sender.tag);\n',
                     '    [SUD setInteger:sender.tag forKey:TSPreviewAppearanceModeKey];\n'),
    'theme-mode-settings': ('theme', '    return self.previewAppearance;', '    return [SUD integerForKey: TSPreviewAppearanceModeKey];'),
    'theme-choose-writes': ('theme', '    self.previewAppearance = (TSPreviewAppearanceMode)mode;\n', '    self.previewAppearance = (TSPreviewAppearanceMode)mode;\n    [SUD setInteger: mode forKey: TSPreviewAppearanceModeKey];\n'),
    'doc-init-missing': ('doc', '    self.previewAppearance = TSPreviewAppearanceModeFromDefaults(SUD);\n', '    self.previewAppearance = TSPreviewAppearanceSystem;\n'),
    'scrap-no-document': ('scrap', 'return self.appearanceMode ? self.appearanceMode() : ', 'return '),
    'scrapdoc-mode': ('scrapdoc', '    scrapPDFKitView.appearanceMode = ', '    // scrapPDFKitView.appearanceMode = '),
    'scrapdoc-choose': ('scrapdoc', '    scrapPDFKitView.chooseAppearanceMode = ', '    // scrapPDFKitView.chooseAppearanceMode = '),
    'scrapdoc-not-applied': ('scrapdoc', '    [scrapPDFKitView updateExperimentAppearance: nil];\n', ''),
    'doc-validate': ('doc', 'TSValidatePreviewAppearanceChoice(anItem, [self previewAppearanceMode])',
                     'TSValidatePreviewAppearanceChoice(anItem, ' + SETTINGS + ')'),
    'toolbar-choose': ('toolbar', '    [self choosePreviewAppearance:sender.tag];',
                       '    [SUD setInteger:sender.tag forKey:TSPreviewAppearanceModeKey];'),
}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
texts = {k: (root / v).read_text(encoding='utf-8') for k, v in FILES.items()}
if args.mutation:
    which, old, new = MUTATIONS[args.mutation]
    assert texts[which].count(old) == 1, args.mutation
    texts[which] = texts[which].replace(old, new)

problems = []
# A view asks its document; Experiment is given its document's Appearance and chooses through it.
REQUIRED = [
    ('pdf', 'return self.myDocument ? [self.myDocument previewAppearanceMode] : '),
    ('scrap', 'return self.appearanceMode ? self.appearanceMode() : '),
    ('scrap', '    if (self.chooseAppearanceMode) self.chooseAppearanceMode(sender.tag);\n'),
    ('scrapdoc', '    scrapPDFKitView.appearanceMode = ^NSInteger { return themeOwner ? [themeOwner previewAppearanceMode] : '),
    ('scrapdoc', '    scrapPDFKitView.chooseAppearanceMode = ^(NSInteger mode) { [themeOwner choosePreviewAppearance:mode]; };'),
    # Given the blocks, Experiment is drawn with the document's Appearance at once, before any output is shown.
    ('scrapdoc', 'choosePreviewAppearance:mode]; };\n    [self updateExperimentThemeColors];\n    // The pages take the document\'s Appearance now, also when the output has no pages to show.\n    [scrapPDFKitView updateExperimentAppearance: nil];\n'),
    ('doc', 'TSValidatePreviewAppearanceChoice(anItem, [self previewAppearanceMode])'),
    ('scrap', 'TSValidatePreviewAppearanceChoice(item, [self experimentAppearanceMode])'),
    ('toolbar', '- (void)changePreviewAppearance:(NSMenuItem *)sender\n{\n    [self choosePreviewAppearance:sender.tag];\n}'),
    # The document takes the Appearance of Settings when it opens, and keeps its own from then on.
    ('doc', '    self.previewAppearance = TSPreviewAppearanceModeFromDefaults(SUD);\n'),
    ('theme', '- (TSPreviewAppearanceMode) previewAppearanceMode\n{\n    return self.previewAppearance;\n}'),
]
for which, snippet in REQUIRED:
    if snippet not in texts[which]:
        problems.append(f'{FILES[which]}: missing: {snippet.strip()}')
# Every use of the Appearance in the views is the document's.
for which, call in (('pdf', 'TSPreviewShouldInvert('), ('pdf', 'TSPreviewPaperColor('), ('scrap', 'TSPreviewShouldInvert('), ('scrap', 'TSPreviewPaperColor(')):
    for m in re.finditer(re.escape(call), texts[which]):
        arg = texts[which][m.end():m.end() + 40]
        if not arg.startswith('[self previewAppearanceMode]' if which == 'pdf' else '[self experimentAppearanceMode]'):
            problems.append(f'{FILES[which]}: {call} without the document\'s Appearance')

def method(text, signature):
    start = text.find(signature)
    if start < 0:
        return ''
    end = text.find('\n}\n', start)
    return text[start:end]

# Where the Appearance of Settings may still be read: the fallback of a view without a document, and -init of the
# document, which opens with it.
allowed = {
    'pdf': ['- (NSInteger)previewAppearanceMode'],
    'scrap': ['- (NSInteger)experimentAppearanceMode'],
    'scrapdoc': ['- (void) tryScrap:(id)sender'],
    'theme': [],
    'doc': ['- (id)init'], 'toolbar': [],
}
read = re.compile(r'\[SUD integerForKey: ?TSPreviewAppearanceModeKey\]')
for which, text in texts.items():
    spans = [method(text, sig) for sig in allowed[which]]
    for m in read.finditer(text):
        line = text[:m.start()].count('\n') + 1
        inside = any(span and text.find(span) <= m.start() < text.find(span) + len(span) for span in spans)
        if not inside:
            problems.append(f'{FILES[which]}:{line}: reads the Appearance of Settings instead of the document\'s')
for which in FILES:
    for m in re.finditer(r'\[SUD setInteger: ?[^\]]*TSPreviewAppearanceModeKey\]', texts[which]):
        line = texts[which][:m.start()].count('\n') + 1
        problems.append(f'{FILES[which]}:{line}: writes the Appearance of Settings past the document')

for p in problems:
    print('FAIL:', p)
if args.mutation:
    print(f'mutation {args.mutation}: ' + ('detected' if problems else 'NOT detected'))
    sys.exit(0 if problems else 1)
if problems:
    sys.exit(1)
print('PASS: the Preview, the drawer, Experiment and the Appearance items use the document\'s Appearance')
