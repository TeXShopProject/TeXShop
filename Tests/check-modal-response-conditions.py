#!/usr/bin/env python3
"""Check that no condition tests a modal response constant by itself.

`if (NSModalResponseOK)` is always true, since the constant is not zero, so Cancel in a save panel still ran what
OK runs. 5.59 and earlier did so when a selection of the Preview was saved. A panel's answer is compared with the
constant: `if (result == NSModalResponseOK)`. The same holds for the answers of alerts (NSAlertFirstButtonReturn and
the others).

The Objective-C and C sources, the .inc files they include among them, are read as tokens, with lines joined at a
backslash (spaces after it too), and comments, strings and character constants left out. A constant counts as tested by itself when, once
the parentheses around it alone are taken away, it is the operand of `!`, or, with no operator that binds more
tightly (comparison, arithmetic, bitwise) on either side, the whole condition of `if` or `while`, an operand of `&&` or
`||`, or the condition of `?:`. As a value it is fine: `return ok ? NSModalResponseOK : NSModalResponseCancel`,
`reply(NSModalResponseCancel)`, `(*accept)(NSModalResponseOK)`, `case NSModalResponseOK:`,
`NSAlertFirstButtonReturn + index == response`. The rule is checked first on examples of both kinds. It reads the
text as written: a condition split by #if is not followed into each branch.

--mutation puts the mistake back in one place of the sources and checks that it is found there.
"""
import argparse, bisect, re, sys
from pathlib import Path
from mutation_outcome import replace_counted

root = Path(__file__).resolve().parents[1]

CONSTANT = re.compile(r'(?:NSModalResponse[A-Za-z]+|NSAlert[A-Za-z]+Return|NS(?:OK|Cancel)Button|NSFileHandlingPanel[A-Za-z]+Button'
                      r'|NSRun(?:Stopped|Aborted|Continues)Response)$')
SKIPPED = re.compile(r'//[^\n]*|/\*.*?\*/|@?"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', re.S)
TOKEN = re.compile(r'[A-Za-z_][A-Za-z0-9_]*|\d[\w.]*|&&|\|\||==|!=|<=|>=|->|<<|>>|\S')
NAME = re.compile(r'[A-Za-z_]\w*$')
# Binary operators that bind more tightly than && and ||: the constant is then a part of a larger value.
TIGHTER = {'==', '!=', '<', '>', '<=', '>=', '+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>'}

MUTATIONS = {
    'save-selection': ('MyPDFKitView.m', 'if (result == NSModalResponseOK) {', 'if (NSModalResponseOK) {'),
    'negated': ('MyPDFView.m', 'if (result == NSModalResponseOK) {', 'if (!NSModalResponseOK == result) {'),
    'alert-or': ('TSTeXRootSearchWindowController+Replace.m', 'response != NSAlertFirstButtonReturn ||', 'NSAlertFirstButtonReturn ||'),
    'ternary-in-inc': ('TSGhostscriptCheck.inc', '        if (folder.length == 0)\n',
                       '        if (folder.length == 0 || (NSModalResponseOK ? NO : YES))\n'),
}

# Examples: each one of FOUND must give one finding, each one of FINE none.
FOUND = [
    r'if (NSModalResponseOK) { save(); }',
    r'if ((NSModalResponseOK)) save();',
    r'if (!NSModalResponseOK) return;',
    'while (\n  NSAlertFirstButtonReturn\n) step();',
    r'BOOL approved = NSModalResponseOK ? YES : NO;',
    r'BOOL ok = ready && NSModalResponseOK;',
    r'BOOL ok = NSModalResponseOK || ready;',
    r'return (NSModalResponseCancel) ? a : b;',
    r'''if (c == '"') { if (NSModalResponseOK) NSLog(@"saved"); }''',
    r'if (x /* why */ && NSOKButton) go();',
    r'if (!NSModalResponseOK == result) save();',
    'if (result != NSModalResponseAbort && \\\n    NSModalResponseOK) save();',
    'if (result != NSModalResponseAbort && \\ \t\n    NSModalResponseOK) save();',
    r'return (NSModalResponseOK) && ready;',
]
FINE = [
    r'if (result == NSModalResponseOK) save();',
    r'if (NSModalResponseOK == result) save();',
    r'if ((NSModalResponseOK) == result) save();',
    r'if (result == /* a long comment that pushes the operator far away from the constant */ (NSModalResponseOK)) save();',
    r'if (ready && result != NSAlertFirstButtonReturn) stop();',
    r'BOOL ok = ready && NSModalResponseOK == result;',
    r'BOOL ok = ready && NSAlertFirstButtonReturn + index == response;',
    r'reply(NSModalResponseCancel);',
    r'return (*accept)(NSModalResponseOK) && ready;',
    r'return handlers[0](NSModalResponseCancel) || ready;',
    r'return ok ? NSModalResponseOK : NSModalResponseCancel;',
    r'switch (result) { case NSModalResponseOK: break; case (NSModalResponseCancel): break; }',
    r'[NSApp stopModalWithCode:NSModalResponseOK];',
    r'// if (NSModalResponseOK) in a comment',
    r'NSLog(@"if (NSModalResponseOK)");',
    r'''char c = '"'; if (result == NSModalResponseOK) save();''',
    '// a comment carried on \\\nif (NSModalResponseOK) return YES;\nif (result == NSModalResponseOK) save();',
    '// a comment carried on \\ \nif (NSModalResponseOK) return YES;\nif (result == NSModalResponseOK) save();',
]


def findings(text):
    """(line, description) of each constant tested by itself in the source `text`."""
    # A backslash at the end of a line joins it to the next, also in a comment and, as Clang does, with spaces or
    # tabs after it; the offsets stay those of `text`.
    joined = re.sub(r'\\[ \t]*\n', lambda m: ' ' * (len(m.group(0)) - 1) + '\x01', text)
    # A comment becomes spaces, a string or character constant a value.
    blank = lambda m: re.sub(r'[^\n]', ' ', m.group(0))
    code = SKIPPED.sub(lambda m: blank(m) if m.group(0).startswith('/') else '_' + blank(m)[1:], joined).replace('\x01', ' ')
    breaks = [m.start() for m in re.finditer('\n', text)]
    tokens = [(m.group(0), m.start()) for m in TOKEN.finditer(code)]
    words = [t for t, _ in tokens]
    found = []
    for i, word in enumerate(words):
        if not CONSTANT.match(word):
            continue
        left, right = i - 1, i + 1
        # Parentheses around the constant alone; not those of if, while, switch or a call, also through a pointer.
        while left >= 0 and right < len(words) and words[left] == '(' and words[right] == ')':
            previous = words[left - 1] if left > 0 else ''
            if (NAME.match(previous) and previous not in ('return', 'case')) or previous in (')', ']'):
                break
            left, right = left - 1, right + 1
        before = words[left] if left >= 0 else ''
        after = words[right] if right < len(words) else ''
        keyword = words[left - 1] if left > 0 else ''
        if before == '!':
            alone = True
        elif before in TIGHTER or after in TIGHTER:
            continue
        else:
            alone = ((before == '(' and keyword in ('if', 'while') and after == ')')
                     or before in ('&&', '||') or after in ('&&', '||', '?'))
        if alone:
            line = bisect.bisect_left(breaks, tokens[i][1]) + 1
            found.append((line, ' '.join(words[max(0, left - 1):right + 1])))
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

    if args.mutation:
        target, old, new = MUTATIONS[args.mutation]
        names = [name for name in texts if Path(name).name == target]
        if len(names) != 1:
            sys.exit(f'FAIL: mutation {args.mutation!r} not made: {len(names)} files named {target}')
        name = names[0]
        before = scan({name: texts[name]})
        after = scan({name: replace_counted(texts[name], old, new, args.mutation)})
        added = sorted(after - before)
        if not added:
            sys.exit(f'FAIL: mutation {args.mutation!r} was not found in {name}')
        print(f'PASS: mutation {args.mutation!r} found: {added[0][0]}:{added[0][1]}: {added[0][2]}')
        return

    problems = scan(texts)
    if problems:
        print('\n'.join(f'{name}:{line}: {what}' for name, line, what in sorted(problems)))
        sys.exit(f'FAIL: {len(problems)} conditions test a modal response constant by itself')
    print(f'PASS: no condition tests a modal response constant by itself ({len(files)} source files, '
          f'{len(FOUND)} + {len(FINE)} examples read as meant)')


if __name__ == '__main__':
    main()
