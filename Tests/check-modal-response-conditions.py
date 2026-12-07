#!/usr/bin/env python3
"""Check that no condition tests a modal response constant by itself.

`if (NSModalResponseOK)` is always true, since the constant is not zero, so Cancel in a save panel still ran what
OK runs. 5.59 and earlier did so when a selection of the Preview was saved. A panel's answer is compared with the
constant: `if (result == NSModalResponseOK)`. The same holds for the answers of alerts (NSAlertFirstButtonReturn and
the others).

The Objective-C and C sources, the .inc files they include among them, are read as tokens, with comments, strings and
character constants left out. A constant counts as tested by itself when, once the parentheses around it alone are
taken away, it is the whole condition of `if` or `while`, an operand of `!`, `&&` or `||`, or the condition of `?:`,
and is not compared on either side. As a value it is fine: `return ok ? NSModalResponseOK : NSModalResponseCancel`,
`reply(NSModalResponseCancel)`, `case NSModalResponseOK:`. The rule is checked first on examples of both kinds.

--mutation puts the mistake back in one place of the sources and checks that it is found there.
"""
import argparse, re, sys
from pathlib import Path
from mutation_outcome import replace_counted

root = Path(__file__).resolve().parents[1]

CONSTANT = re.compile(r'(?:NSModalResponse[A-Za-z]+|NSAlert[A-Za-z]+Return|NS(?:OK|Cancel)Button|NSFileHandlingPanel[A-Za-z]+Button'
                      r'|NSRun(?:Stopped|Aborted|Continues)Response)$')
SKIPPED = re.compile(r'//[^\n]*|/\*.*?\*/|@?"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', re.S)
TOKEN = re.compile(r'[A-Za-z_][A-Za-z0-9_]*|\d[\w.]*|&&|\|\||==|!=|<=|>=|->|<<|>>|\S')
COMPARISON = {'==', '!=', '<', '>', '<=', '>='}
LOGICAL = {'&&', '||', '!'}

MUTATIONS = {
    'save-selection': ('MyPDFKitView.m', 'if (result == NSModalResponseOK) {', 'if (NSModalResponseOK) {'),
    'negated': ('MyPDFView.m', 'if (result == NSModalResponseOK) {', 'if (!NSModalResponseOK) {'),
    'alert-or': ('TSTeXRootSearchWindowController+Replace.m', 'response != NSAlertFirstButtonReturn ||', 'NSAlertFirstButtonReturn ||'),
    'ternary-in-inc': ('TSGhostscriptCheck.inc', '        if (folder.length == 0)\n',
                       '        if (folder.length == 0 || (NSModalResponseOK ? NO : YES))\n'),
}

# Examples: each line of FOUND must give one finding, each line of FINE none.
FOUND = [
    'if (NSModalResponseOK) { save(); }',
    'if ((NSModalResponseOK)) save();',
    'if (!NSModalResponseOK) return;',
    'while (\n  NSAlertFirstButtonReturn\n) step();',
    'BOOL approved = NSModalResponseOK ? YES : NO;',
    'BOOL ok = ready && NSModalResponseOK;',
    'BOOL ok = NSModalResponseOK || ready;',
    'return (NSModalResponseCancel) ? a : b;',
    "if (c == '\"') { if (NSModalResponseOK) NSLog(@\"saved\"); }",
    'if (x /* why */ && NSOKButton) go();',
]
FINE = [
    'if (result == NSModalResponseOK) save();',
    'if (NSModalResponseOK == result) save();',
    'if ((NSModalResponseOK) == result) save();',
    'if (result == /* a long comment that pushes the operator far away from the constant */ (NSModalResponseOK)) save();',
    'if (ready && result != NSAlertFirstButtonReturn) stop();',
    'BOOL ok = ready && NSModalResponseOK == result;',
    'reply(NSModalResponseCancel);',
    'return ok ? NSModalResponseOK : NSModalResponseCancel;',
    'switch (result) { case NSModalResponseOK: break; case (NSModalResponseCancel): break; }',
    '[NSApp stopModalWithCode:NSModalResponseOK];',
    '// if (NSModalResponseOK) in a comment',
    'NSLog(@"if (NSModalResponseOK)");',
    "char c = '\"'; if (result == NSModalResponseOK) save();",
]


def findings(text):
    """(line, description) of each constant tested by itself in the source `text`."""
    # A comment becomes spaces, a string or character constant a value, so that the lines stay as they were.
    blank = lambda m: re.sub(r'[^\n]', ' ', m.group(0))
    code = SKIPPED.sub(lambda m: blank(m) if m.group(0).startswith('/') else '_' + blank(m)[1:], text)
    tokens = [(m.group(0), code.count('\n', 0, m.start()) + 1) for m in TOKEN.finditer(code)]
    words = [t for t, _ in tokens]
    found = []
    for i, word in enumerate(words):
        if not CONSTANT.match(word):
            continue
        left, right = i - 1, i + 1
        # Parentheses around the constant alone, not those of a call, if, while or switch.
        while (left >= 0 and right < len(words) and words[left] == '(' and words[right] == ')'
               and not (left > 0 and re.match(r'[A-Za-z_]\w*$', words[left - 1]) and words[left - 1] not in ('return', 'case'))):
            left, right = left - 1, right + 1
        before = words[left] if left >= 0 else ''
        after = words[right] if right < len(words) else ''
        keyword = words[left - 1] if left > 0 else ''
        if before in COMPARISON or after in COMPARISON:
            continue
        alone = (before == '(' and keyword in ('if', 'while') and after == ')') or before in LOGICAL or after in ('&&', '||', '?')
        if alone:
            found.append((tokens[i][1], ' '.join(words[max(0, left - 1):right + 1])))
    return found


def source_files():
    return [p for p in sorted((root/'Sources').rglob('*')) if p.is_file() and p.suffix in ('.m', '.mm', '.h', '.c', '.inc')]


def scan(texts):
    return {(name, line, what) for name, text in texts.items() for line, what in findings(text)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mutation', choices=sorted(MUTATIONS))
    args = parser.parse_args()

    wrong = [f'not found: {example!r}' for example in FOUND if len(findings(example)) != 1]
    wrong += [f'found by mistake: {example!r}' for example in FINE if findings(example)]
    if wrong:
        print('\n'.join(wrong))
        sys.exit(f'FAIL: the rule misreads {len(wrong)} examples')

    files = source_files()
    texts = {str(p.relative_to(root)): p.read_text(encoding='utf-8', errors='surrogateescape') for p in files}
    problems = scan(texts)

    if args.mutation:
        target, old, new = MUTATIONS[args.mutation]
        names = [name for name in texts if Path(name).name == target]
        if len(names) != 1:
            sys.exit(f'FAIL: mutation {args.mutation!r} not made: {len(names)} files named {target}')
        mutated = dict(texts)
        mutated[names[0]] = replace_counted(texts[names[0]], old, new, args.mutation)
        added = sorted(p for p in scan(mutated) - problems if p[0] == names[0])
        if not added:
            sys.exit(f'FAIL: mutation {args.mutation!r} was not found in {names[0]}')
        name, line, what = added[0]
        print(f'PASS: mutation {args.mutation!r} found: {name}:{line}: {what}')
        return

    if problems:
        print('\n'.join(f'{name}:{line}: {what}' for name, line, what in sorted(problems)))
        sys.exit(f'FAIL: {len(problems)} conditions test a modal response constant by itself')
    print(f'PASS: no condition tests a modal response constant by itself ({len(files)} source files, '
          f'{len(FOUND)} + {len(FINE)} examples read as meant)')


if __name__ == '__main__':
    main()
