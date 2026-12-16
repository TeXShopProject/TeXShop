#!/usr/bin/env python3
"""What the LaTeX Panel, the TeX macros, the Matrix panel and a drop of a file insert: the template read once from
the left for #SEL#, #PASTE#, #INS# and the slots %F %f %n %e %r, code unit by code unit; the data (the selection, the
clipboard, the cells and brackets typed in the Matrix panel, the names of a file dropped, the source in a PDF dropped)
put in as it is; the first #INS# as the insertion point; the yen mode on all the text; one change to undo; success
told back (#100).

TSSpecialInsertion.m is compiled as it is, with TSTextView.m's insertionOfDroppedFile:relativePath: verified byte for
byte. The callers in TSDocument.m, TSTextView.m and TSMacroMenuController.m are checked in their source. The Matrix
panel's pieces and data are checked by run-matrix-latex-panels.py (CheckMatrixPieces), run here for the mutation of
the panel. No window is shown; the real clipboard and defaults are never used.

--mutations runs each mutation and expects the checks to fail.
"""
import argparse, subprocess, sys, tempfile
from pathlib import Path
from production_fragments import method, verify_embedded
from source_tree import include_args, source_file
from panel_sources import DEFINE, panel_controller_sources, panel_environment

root = Path(__file__).resolve().parents[1]
MUTATIONS = {
    'data read for marks': ('TSSpecialInsertion.m', 'return [[self alloc] initWithText:text isTemplate:NO];', 'return [[self alloc] initWithText:text isTemplate:YES];'),
    'a later #INS# removed': ('TSSpecialInsertion.m', 'replacement = pointFound ? mark : nil;', 'replacement = pointFound ? @"" : nil;'),
    'pieces not joined': ('TSSpecialInsertion.m', '		while (index < [pieces count] && pieces[index].isTemplate)\n			[run appendString:pieces[index++].text];',
                          '		[run appendString:pieces[index++].text];'),
    'clipboard asked each time': ('TSSpecialInsertion.m', '					if (pasted == nil)\n', ''),
    'slots not read': ('TSSpecialInsertion.m', '			} else if (c == \'%\') {', '			} else if (NO) {'),
    'case-blind marks': ('TSSpecialInsertion.m', 'options:NSLiteralSearch range:NSMakeRange(index, length)', 'options:NSCaseInsensitiveSearch range:NSMakeRange(index, length)'),
    'data not filtered': ('TSSpecialInsertion.m', 'filter != nil ? filter(before) : before', 'before'),
    'point before filtering': ('TSSpecialInsertion.m', 'pointFound ? [filteredBefore length] : [text length]', 'pointFound ? [before length] : [text length]'),
    'refusal inserts': ('TSSpecialInsertion.m', '	if (![textView shouldChangeTextInRange:oldRange replacementString:result.text]) {',
                        '	if (![textView shouldChangeTextInRange:oldRange replacementString:result.text] && NO) {'),
    'undo keeps the insertion point': ('TSSpecialInsertion.m', '		[textView setSelectedRange:oldRange];\n', ''),
    'refusal leaves an undo': ('TSSpecialInsertion.m', '		[undo removeAllActionsWithTarget:selectionToken];\n', ''),
    'empty is no success': ('TSSpecialInsertion.m', '	[textView didChangeText];\n', '	[textView didChangeText];\n	if ([result.text length] == 0)\n		return NO;\n'),
    'drop rows not read': ('TSTextView.m', '	if( insertString == nil )    insertString = TSDroppedFileInsertionForExtension(rows, fileExt);\n', ''),
    'drop macro for any file after the rows': ('TSTextView.m', '	if( insertString == nil )    insertString = [self getDragnDropMacroString: @"*"];\n	if( insertString == nil )    insertString = TSDroppedFileOtherInsertion(rows);',
                                                '	if( insertString == nil )    insertString = TSDroppedFileOtherInsertion(rows);\n	if( insertString == nil )    insertString = [self getDragnDropMacroString: @"*"];'),
    'drop slots filled first': ('TSTextView.m', '[TSSpecialInsertionPiece templatePiece:insertString]',
                                '[TSSpecialInsertionPiece templatePiece:[insertString stringByReplacingOccurrencesOfString:@"%n" withString:baseName]]'),
    'only the first file joined': ('TSSpecialInsertion.m', '	for (TSSpecialInsertionTemplate *insertion in insertions) {', '	for (TSSpecialInsertionTemplate *insertion in @[insertions[0]]) {'),
    'no line break between files': ('TSSpecialInsertion.m', '			[text appendString:@"\\n"];', '			;'),
    'insertion point at the last #INS#': ('TSSpecialInsertion.m', '		if (point == NSNotFound && result.hasInsertionMark)', '		if (result.hasInsertionMark)'),
    'an #INS# last taken as none': ('TSSpecialInsertion.m', '		if (point == NSNotFound && result.hasInsertionMark)', '		if (point == NSNotFound && result.insertionPoint < [result.text length])'),
    'files joined read again for marks': ('TSSpecialInsertion.m', '	if (point == NSNotFound)\n		return [TSSpecialInsertionTemplate templateWithData:text];', '	if (point == NSNotFound)\n		return [TSSpecialInsertionTemplate templateWithString:text];'),
    'clipboard asked for each file': ('TSSpecialInsertion.m', '		if (pasted == nil)\n			pasted = clipboard != nil ? clipboard() : @"";\n		return pasted;', '		pasted = clipboard != nil ? clipboard() : @"";\n		return pasted;'),
    'matrix cells read for marks': ('TSMatrixPanelController.m', '			data([self.myMatrix objectInRow:j', '			piece([self.myMatrix objectInRow:j'),
    'matrix bracket read for marks': ('TSMatrixPanelController.m', '				data([brtfop stringValue]);', '				piece([brtfop stringValue]);'),
}


def check_callers():
    document = source_file(root, 'TSDocument.m').read_text(encoding='utf-8')
    text_view = source_file(root, 'TSTextView.m').read_text(encoding='latin-1')
    macros = source_file(root, 'TSMacroMenuController.m').read_text(encoding='utf-8')
    special = method(document, '- (BOOL)insertSpecialTemplate:(TSSpecialInsertionTemplate *)insertion undoKey:(NSString *)key')
    assert 'TSInsertSpecialIntoTextView(textView, insertion, key,' in special and 'filterBackslashes:text' in special and 'return inserted;' in special
    assert 'return [self insertSpecialTemplate:[TSSpecialInsertionTemplate templateWithString:theString] undoKey:key];' in method(document, '- (BOOL)insertSpecial:(NSString *)theString undoKey:(NSString *)key')
    for name in ('doCompletion', 'doMatrix'):
        assert '[self insertFromNotification:notification undoKey:' in method(document, '- (void)%s:(NSNotification *)notification' % name), name
    notice = method(document, '- (void)insertFromNotification:(NSNotification *)notification undoKey:(NSString *)key')
    assert 'outcome.inserted = YES;' in notice and 'TSSpecialInsertionOutcomeKey' in notice
    conclude = text_view.split('- (void) concludeDragOperation')[1].split('\n}\n')[0]
    assert 'for (NSString *tempPath in ar) {' in conclude, 'every file dropped'
    assert '[insertions addObject:[TSSpecialInsertionTemplate templateWithData:insertString]];' in conclude, 'a PDF dropped: data'
    assert '[insertions addObject:[self insertionOfDroppedFile:filePath relativePath:relPath]];' in conclude, 'a file dropped: template and slots'
    assert '[self.document insertSpecialTemplate:TSJoinedSpecialInsertion(insertions, selection,' in conclude, 'all the files as one change'
    assert 'replaceOccurrencesOfString:@"%' not in text_view.split('- (void) concludeDragOperation')[1].split('\n}\n')[0], 'no slot filled before the template is read'
    do_macro = method(macros, '- (void)doMacro: (id)sender')
    assert do_macro.count('insertSpecial:') >= 2, 'macros go through insertSpecial:'
    print('PASS: the callers insert through the template and its data')


def run(mutation=None):
    texts = {name: source_file(root, name).read_text(encoding='latin-1' if name == 'TSTextView.m' else 'utf-8')
             for name in ('TSSpecialInsertion.m', 'TSTextView.m', 'TSMatrixPanelController.m')}
    if mutation:
        name, old, new = MUTATIONS[mutation]
        assert texts[name].count(old) == 1, mutation
        texts[name] = texts[name].replace(old, new)
    signature = '- (TSSpecialInsertionTemplate *)insertionOfDroppedFile:(NSString *)filePath relativePath:(NSString *)relPath'
    drop = method(texts['TSTextView.m'], signature)
    harness = (root / 'Tests/SpecialInsertion.m').read_text(encoding='utf-8').replace('@@DROP_SOURCE@@', drop)
    if not mutation:
        verify_embedded(harness, [('complete method: insertionOfDroppedFile:relativePath:', texts['TSTextView.m'], drop)])
    with tempfile.TemporaryDirectory(prefix='texshop-special-insertion-') as tmp:
        tmp = Path(tmp)
        (tmp / 'SpecialInsertion.m').write_text(harness, encoding='utf-8')
        (tmp / 'TSSpecialInsertion.m').write_text(texts['TSSpecialInsertion.m'], encoding='utf-8')
        binary = tmp / 'SpecialInsertion'
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-Wno-unused-function', '-framework', 'Cocoa',
                        '-I', str(source_file(root, 'TSSpecialInsertion.h').parent), *include_args(root),
                        '-I', str(root / 'Tests'),
                        str(tmp / 'SpecialInsertion.m'), str(tmp / 'TSSpecialInsertion.m'), str(source_file(root, 'TSDroppedFileInsertions.m')),
                        str(source_file(root, 'NSMutableString-Extras.m')), '-o', str(binary)], check=True)
        env = {'HOME': str(tmp), 'CFFIXED_USER_HOME': str(tmp), 'TMPDIR': str(tmp) + '/', 'PATH': '/usr/bin:/bin'}
        try:
            result = subprocess.run([str(binary), str(root / 'Resources/Defaults/FactoryDefaults.plist')], env=env, capture_output=True, text=True, timeout=60)
            print(result.stdout.strip() or result.stderr.strip())
            ok = result.returncode == 0
        except subprocess.TimeoutExpired:
            print('FAIL: no answer in 60 seconds')
            ok = False
        if mutation is None or MUTATIONS[mutation][0] == 'TSMatrixPanelController.m':
            ok = run_matrix(tmp, texts['TSMatrixPanelController.m'] if mutation else None) and ok
        return ok


def run_matrix(tmp, mutated):
    """The Matrix panel of the Base language, its pieces and data (CheckMatrixPieces of MatrixLaTeXPanels.m)."""
    sources = [str(s) for s in panel_controller_sources(root)]
    if mutated is not None:
        copy = tmp / 'TSMatrixPanelController.m'
        copy.write_text(mutated, encoding='utf-8')
        sources = [str(copy) if Path(s).name == 'TSMatrixPanelController.m' else s for s in sources]
    binary = tmp / 'MatrixLaTeXPanels'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', DEFINE, '-I', str(root / 'Tests'), *include_args(root),
                    str(root / 'Tests/MatrixLaTeXPanels.m'), *sources, '-o', str(binary)], check=True)
    base = root / 'Resources/Interfaces/Base.lproj'
    loaded = lambda folder: folder / 'keyedobjects-101300.nib' if (folder / 'keyedobjects-101300.nib').exists() else folder / 'keyedobjects.nib'
    home = tmp / 'home'
    home.mkdir()
    entry = f'Base|{loaded(base / "matrixpanel.nib")}|{loaded(base / "completionpanel1.2.nib")}'
    result = subprocess.run([str(binary), entry], env=dict(panel_environment(root, home), TS_BUNDLED_COMPLETION=str(root / 'Tests/Fixtures/LaTeXPanelBundledCompletion.plist'), TMPDIR=str(tmp) + '/'), capture_output=True, text=True, timeout=600)
    lines = [l for l in result.stdout.splitlines() if 'matrix panel' in l and l.startswith('FAIL')]
    print('\n'.join(lines) if lines else 'PASS: the Matrix panel posts its pieces as the template and its cells and brackets as data')
    return result.returncode == 0


parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument('--mutations', action='store_true', help='run each mutation and expect it to be detected')
parser.add_argument('--mutation', choices=sorted(MUTATIONS))
args = parser.parse_args()
if args.mutations:
    missed = []
    for name in MUTATIONS:
        detected = not run(name)
        print(('DETECTED' if detected else 'MISSED') + ': ' + name, flush=True)
        if not detected:
            missed.append(name)
    print(f'{len(MUTATIONS) - len(missed)} of {len(MUTATIONS)} mutations detected')
    sys.exit(1 if missed else 0)
if args.mutation:
    sys.exit(0 if not run(args.mutation) else 1)
check_callers()
sys.exit(0 if run() else 1)
