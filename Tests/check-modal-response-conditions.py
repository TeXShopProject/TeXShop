#!/usr/bin/env python3
"""Check that no condition tests a modal response constant by itself.

`if (NSModalResponseOK)` is always true, since the constant is not zero, so Cancel in a save panel still ran what
OK runs. 5.59 and earlier did so when a selection of the Preview was saved. A panel's answer is compared with the
constant: `if (result == NSModalResponseOK)`. The same holds for the answers of alerts (NSAlertFirstButtonReturn and
the others), for `while`, for a negation, and for the operands of `&&`, `||` and `?:`.

--mutation puts the mistake back in one place and checks that it is found.
"""
import argparse, re, sys
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['save-selection', 'alert-and', 'negated'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]

CONSTANT = r'(?:NSModalResponse[A-Za-z]+|NSAlert[A-Za-z]+Return|NS(?:OK|Cancel)Button|NSFileHandlingPanel[A-Za-z]+Button|NSRunStoppedResponse|NSRunAbortedResponse|NSRunContinuesResponse)'
# The constant alone in the condition of if/while, or alone as an operand of a logical operator or of ?:.
ALONE = re.compile(r'\b(?:if|while)\s*\(\s*!?\s*\(?\s*' + CONSTANT + r'\s*\)?\s*\)'
                   r'|(?:&&|\|\||\(|!)\s*' + CONSTANT + r'\s*(?:&&|\|\||\?|\))')
COMPARED = re.compile(r'(?:==|!=|case)\s*$')


def text_of(path):
    text = path.read_text(encoding='utf-8', errors='surrogateescape')
    if args.mutation == 'save-selection' and path.name == 'MyPDFKitView.m':
        text = text.replace('if (result == NSModalResponseOK) {', 'if (NSModalResponseOK) {', 1)
    if args.mutation == 'alert-and' and path.name == 'TSTeXRootSearchWindowController+Replace.m':
        text = text.replace('response != NSAlertFirstButtonReturn ||', 'NSAlertFirstButtonReturn ||', 1)
    if args.mutation == 'negated' and path.name == 'MyPDFView.m':
        text = text.replace('if (result == NSModalResponseOK) {', 'if (!NSModalResponseOK) {', 1)
    return text


def code_only(text):
    # Comments and strings blanked, so that their words count for nothing, with the lines kept.
    pattern = re.compile(r'//[^\n]*|/\*.*?\*/|@?"(?:\\.|[^"\\\n])*"', re.S)
    return pattern.sub(lambda m: re.sub(r'[^\n]', ' ', m.group(0)), text)


problems = []
files = [p for p in sorted((root/'Sources').rglob('*')) if p.is_file() and p.suffix in ('.m', '.mm', '.h', '.c', '.swift')]
for path in files:
    code = code_only(text_of(path))
    for match in ALONE.finditer(code):
        before = code[max(0, match.start() - 40):match.start()]
        if COMPARED.search(before):
            continue
        line = code.count('\n', 0, match.start()) + 1
        problems.append(f'{path.relative_to(root)}:{line}: {match.group(0).strip()}')

if args.mutation:
    if not problems:
        sys.exit(f'FAIL: mutation {args.mutation!r} was not found')
    print(f'PASS: mutation {args.mutation!r} found: {problems[0]}')
    sys.exit(0)
if problems:
    print('\n'.join(problems))
    sys.exit(f'FAIL: {len(problems)} conditions test a modal response constant by itself')
print(f'PASS: no condition tests a modal response constant by itself ({len(files)} source files)')
