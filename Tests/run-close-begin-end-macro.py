#!/usr/bin/env python3
"""Macros › Close Begin/End finds the environment to close with the Foundation framework, without Perl.

The handlers of the macro (from find_environment to the end) are taken out of Macros_Latex.plist and run by osascript
alone, with the use statements and properties of the macro; TeXShop is not started or driven. For each text and
insertion point the result must be the environment to close, whether it is already closed further down, where
\\end{...} goes and with which indentation and line breaks:

- \\begin/\\end pairs are matched by name, with case; an \\end closes the environments opened inside its own;
- the text is read once with a mark at the insertion point, so that a comment, \\verb|...| or verbatim text around the
  insertion point is one piece: comments are skipped, but \\% is not a comment and \\\\% is one; in a comment or in
  \\verb|...| the \\end goes after the line; \\verb|...| and the text of verbatim, lstlisting and the like are not
  read; inside one, its own \\end closes it; \\end{comment} counts only at the start of a line;
- below the insertion point, an \\end closes environments by name as above it does: the environment is already closed
  when its own \\end closes it, not when the \\end of one around it does;
- offsets count UTF-16 units, as TeXShop's offset of the selection does, so an emoji before the insertion point
  does not move it; the insertion point moves back to the start of its word; CR and CRLF break lines.

The macro must not run Perl or any shell command, and must use no character offsets of AppleScript text
(characters of the whole text). Each mutation (a copy of the macro with one change) must be caught.
--mutation NAME runs the test against it; --mutations runs them all.
"""
from pathlib import Path
import os
import plistlib
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
MACROS = ROOT / 'Resources/TeXShop/Macros/Macros_Latex.plist'
MUTATIONS = {
    'ignore-case': ('\tconsidering case\n\t\treturn my find_environment_considering_case', '\tignoring case\n\t\treturn my find_environment_considering_case'),
    'comments-kept': ('|(%)([^\\\\n\\\\r]*)', '|(%)(?!)([^\\\\n\\\\r]*)'),
    'verbatim-read': ('"$1$4$7$12$17$19" & field & "$8$13$18"', '"$1$4$7$17$19" & field & "$8$18"'),
    'end-pops-top': ('if item 1 of item i of the_store\'s open_environments is env_name then return i', 'return i'),
    'no-word-start': ('\t\t\t\t\tset cursor to cursor - 1\n', '\t\t\t\t\texit repeat\n'),
    'no-indent': ('\tset closing to indent_text & "\\\\end{"', '\tset closing to "\\\\end{"'),
    'comment-closer-indented': ('\tif environment_name is "comment" then set indent_text to ""\n', ''),
    'verbatim-header-kept': ("\t\t\tif cursor ≤ ((location of name_range) + (|length| of name_range)) as integer then return {begin_start, true}\n", ''),
    'verbatim-end-split': ("\t\t\t\tif cursor > end_start then return {end_start, true}\n", ''),
    'no-binary-search': ("\t\t\tset found to half_way\n", ''),
    'verb-cursor-kept': ('set {cursor, moved} to my outside_of_commands(the_matches, cursor, true)', 'set {cursor, moved} to {cursor, false}'),
    'command-cursor-kept': ('\t\tset cursor to item 1 of my outside_of_commands(the_matches, cursor, false)\n', ''),
    'outer-end-closes': ('\t\t\t\tset already_closed to (i = target_index)', '\t\t\t\tset already_closed to true'),
    'after-by-depth': ('\t\t\tif reached and i > 0 and i <= target_index then', '\t\t\tif reached and i > 0 and i = (count of stored\'s open_environments) then'),
    'comment-end-indented': ('\\\\x{1C}?\\\\\\\\end\\\\{comment\\\\}(?=[ \\\\x{1C}]*(?:[\\\\n\\\\r]|\\\\z))', '[ \\\\t]*\\\\x{1C}?\\\\\\\\end\\\\{comment\\\\}(?=[ \\\\x{1C}]*(?:[\\\\n\\\\r]|\\\\z))'),
    'comment-end-with-more': ('\\\\\\\\end\\\\{comment\\\\}(?=[ \\\\x{1C}]*(?:[\\\\n\\\\r]|\\\\z))|', '\\\\\\\\end\\\\{comment\\\\}|'),
    'control-characters-kept': ('withTemplate:" "\n', 'withTemplate:"$0"\n'),
    'verbatim-end-anywhere': ('\t\t\t\tset already_closed to (end_text is not "")', '\t\t\t\tset already_closed to false'),
    'mark-anywhere': ('else if not reached and mark contains (character id 28) then', 'else if not reached and mark is not "" then'),
}


def macro_text():
    def find(node):
        for child in node.get('submenu', []):
            if child.get('name') == 'Close Begin/End' and 'content' in child:
                return child['content']
            found = find(child) if 'submenu' in child else None
            if found:
                return found
    return find(plistlib.loads(MACROS.read_bytes()))


def driver(macro):
    """The use statements, properties and handlers of the macro, and a run handler that calls find_environment."""
    head = macro[:macro.index('\ntell application "TeXShop"')]
    handlers = macro[macro.index('-- Finds the environment to close'):]
    return head + '\n' + handlers + '''
on run argv
	set the_text to (current application's NSString's stringWithContentsOfFile:(item 1 of argv) encoding:4 |error|:(missing value)) as text
	set found to find_environment(the_text, (item 2 of argv) as integer)
	if status of found is not "found" then return status of found
	set closed_text to "open"
	if closed of found then set closed_text to "closed"
	return (environment of found) & tab & closed_text & tab & (insertion of found) & tab & (closing of found)
end run
'''


def u16(text):
    return len(text.encode('utf-16-le')) // 2


# (label, text before the insertion point, text after, expected): expected is "start", "none", or
# (environment, already closed, insertion point as text before it, closing).
CASES = [
    ('at the start', '', '\\begin{a}', 'start'),
    ('no environment', 'Hello\n', '', 'none'),
    ('all closed', '\\begin{a}\nx\n\\end{a}\n', '', 'none'),
    ('basic', '\\begin{itemize}\n\\item a\n', '', ('itemize', False, '\\begin{itemize}\n\\item a\n', '\\end{itemize}')),
    ('end of a line', '\\begin{a}\nword', '', ('a', False, '\\begin{a}\nword', '\n\\end{a}')),
    ('middle of a line', '\\begin{a}\none two', ' three\n', ('a', False, '\\begin{a}\none ', '\n\\end{a}\n')),
    ('word start', '\\begin{a}\none tw', 'o three\n', ('a', False, '\\begin{a}\none ', '\n\\end{a}\n')),
    ('indentation', '\\begin{a}\n  \\begin{b}\n    text\n', '', ('b', False, '\\begin{a}\n  \\begin{b}\n    text\n', '  \\end{b}')),
    ('tab indentation', '\t\\begin{b}\n\ttext', '', ('b', False, '\t\\begin{b}\n\ttext', '\n\t\\end{b}')),
    # Up to the first revision, a tab in the indentation emptied the closer found below, so it was added twice unasked.
    ('tab-indented quote, closed below', '\t\\begin{quote}\n\ttext\n', '\t\\end{quote}\n', ('quote', True, '\t\\begin{quote}\n\ttext\n', '\t\\end{quote}\n')),
    ('mixed indentation, closed below', ' \t \\begin{quote}\nx\n', '\\end{quote}\n', ('quote', True, ' \t \\begin{quote}\nx\n', ' \t \\end{quote}\n')),
    ('no indentation after text', 'x \\begin{b}\ntext\n', '', ('b', False, 'x \\begin{b}\ntext\n', '\\end{b}')),
    ('innermost', '\\begin{a}\n\\begin{b}\n\\end{b}\n\\begin{c}\n', '', ('c', False, '\\begin{a}\n\\begin{b}\n\\end{b}\n\\begin{c}\n', '\\end{c}')),
    ('end closes inner ones', '\\begin{a}\n\\begin{b}\n\\begin{c}\n\\end{b}\n', '', ('a', False, '\\begin{a}\n\\begin{b}\n\\begin{c}\n\\end{b}\n', '\\end{a}')),
    ('end of an unknown name', '\\begin{a}\n\\end{z}\n', '', ('a', False, '\\begin{a}\n\\end{z}\n', '\\end{a}')),
    ('starred name', '\\begin{align*}\nx\n', '', ('align*', False, '\\begin{align*}\nx\n', '\\end{align*}')),
    ('spaces before the brace', '\\begin {a}\n\\begin  {b}\n\\end {b}\n', '', ('a', False, '\\begin {a}\n\\begin  {b}\n\\end {b}\n', '\\end{a}')),
    ('case of names', '\\begin{A}\n\\end{a}\n', '', ('A', False, '\\begin{A}\n\\end{a}\n', '\\end{A}')),
    ('begingroup is not begin', '\\begin{a}\n\\begingroup\n\\endgroup\n', '', ('a', False, '\\begin{a}\n\\begingroup\n\\endgroup\n', '\\end{a}')),
    ('comment', '\\begin{a}\n% \\begin{b}\n', '', ('a', False, '\\begin{a}\n% \\begin{b}\n', '\\end{a}')),
    ('end in a comment', '\\begin{a}\n% \\end{a}\n', '', ('a', False, '\\begin{a}\n% \\end{a}\n', '\\end{a}')),
    ('escaped percent', '\\begin{a}\n50\\% \\begin{b}\n', '', ('b', False, '\\begin{a}\n50\\% \\begin{b}\n', '\\end{b}')),
    ('line break then percent', '\\begin{a}\nx\\\\% \\begin{b}\n', '', ('a', False, '\\begin{a}\nx\\\\% \\begin{b}\n', '\\end{a}')),
    ('double backslash then begin', '\\begin{a}\nx \\\\\\begin{b}\n', '', ('b', False, '\\begin{a}\nx \\\\\\begin{b}\n', '\\end{b}')),
    ('verbatim text', '\\begin{a}\n\\begin{verbatim}\n\\end{a} % x\n\\begin{b}\n\\end{verbatim}\n', '',
     ('a', False, '\\begin{a}\n\\begin{verbatim}\n\\end{a} % x\n\\begin{b}\n\\end{verbatim}\n', '\\end{a}')),
    ('lstlisting text', '\\begin{a}\n\\begin{lstlisting}\n\\end{a}\n\\end{lstlisting}\n', '',
     ('a', False, '\\begin{a}\n\\begin{lstlisting}\n\\end{a}\n\\end{lstlisting}\n', '\\end{a}')),
    ('percent in verbatim', '\\begin{a}\n\\begin{verbatim}\n50% \\end{verbatim}\n\\begin{b}\n', '',
     ('b', False, '\\begin{a}\n\\begin{verbatim}\n50% \\end{verbatim}\n\\begin{b}\n', '\\end{b}')),
    ('inside verbatim', '\\begin{a}\n\\begin{verbatim*}\n\\begin{b}\n', '',
     ('verbatim*', False, '\\begin{a}\n\\begin{verbatim*}\n\\begin{b}\n', '\\end{verbatim*}')),
    ('inside verbatim, closed', '\\begin{a}\n\\begin{verbatim}\n\\begin{b}\n', '\\end{b}\n\\end{verbatim}\n',
     ('verbatim', True, '\\begin{a}\n\\begin{verbatim}\n\\begin{b}\n', '\\end{verbatim}\n')),
    ('inside verbatim, other end', '\\begin{verbatim}\nx\n', '\\end{Verbatim}\n',
     ('verbatim', False, '\\begin{verbatim}\nx\n', '\\end{verbatim}\n')),
    ('verb', '\\begin{a}\n\\verb|\\end{a}| x\n', '', ('a', False, '\\begin{a}\n\\verb|\\end{a}| x\n', '\\end{a}')),
    ('verb star', '\\begin{a}\n\\verb*+\\begin{b}+ x\n', '', ('a', False, '\\begin{a}\n\\verb*+\\begin{b}+ x\n', '\\end{a}')),
    ('already closed', '\\begin{a}\nx\n', '\\end{a}\n', ('a', True, '\\begin{a}\nx\n', '\\end{a}\n')),
    ('closed after a nested one', '\\begin{a}\nx\n', '\\begin{b}\n\\end{b}\n\\end{a}\n', ('a', True, '\\begin{a}\nx\n', '\\end{a}\n')),
    ('closer is another', '\\begin{a}\n\\begin{b}\nx\n', '\\end{a}\n', ('b', False, '\\begin{a}\n\\begin{b}\nx\n', '\\end{b}\n')),
    ('closer in a comment', '\\begin{a}\nx\n', '% \\end{a}\n', ('a', False, '\\begin{a}\nx\n', '\\end{a}\n')),
    ('closer in verbatim', '\\begin{a}\nx\n', '\\begin{verbatim}\n\\end{a}\n\\end{verbatim}\n', ('a', False, '\\begin{a}\nx\n', '\\end{a}\n')),
    # In a comment, \\end goes after the line, so that the rest of the comment stays a comment.
    ('in a comment', '\\begin{a}\n% note ', '\\end{a}\nmore\n', ('a', False, '\\begin{a}\n% note \\end{a}', '\n\\end{a}')),
    ('in a comment, closed below', '\\begin{a}\n% note ', '\\end{b}\n\\end{a}\n', ('a', True, '\\begin{a}\n% note \\end{b}', '\n\\end{a}')),
    ('in a comment before a command', '\\begin{quote}\n% note ', '\\section{draft}\n',
     ('quote', False, '\\begin{quote}\n% note \\section{draft}', '\n\\end{quote}')),
    ('in a comment at the end', '\\begin{quote}\n% note ', 'more', ('quote', False, '\\begin{quote}\n% note more', '\n\\end{quote}')),
    ('percent in verb before the closer', '\\begin{quote}\n\\verb|50%| ', '\\end{quote}\n',
     ('quote', True, '\\begin{quote}\n\\verb|50%| ', '\n\\end{quote}\n')),
    # In \\verb|...|, \\end goes after it, before anything else on the line.
    ('in verb', '\\begin{quote}\n\\verb|sample ', '\\end{quote}| text\n',
     ('quote', False, '\\begin{quote}\n\\verb|sample \\end{quote}|', '\n\\end{quote}\n')),
    ('in verb without spaces', '\\begin{quote}\n\\verb|sam', 'ple| text\n', ('quote', False, '\\begin{quote}\n\\verb|sample|', '\n\\end{quote}\n')),
    ('just inside verb', '\\begin{quote}\n\\verb|', 'sample| text\n', ('quote', False, '\\begin{quote}\n\\verb|sample|', '\n\\end{quote}\n')),
    ('before the closing delimiter of verb', '\\begin{quote}\nx \\verb|sample', '| text\n', ('quote', False, '\\begin{quote}\nx \\verb|sample|', '\n\\end{quote}\n')),
    ('verb before an outer end', '\\begin{outer}\n\\begin{quote}\n\\verb|a ', 'b| \\end{outer}\n',
     ('quote', False, '\\begin{outer}\n\\begin{quote}\n\\verb|a b|', '\n\\end{quote}\n')),
    ('verb before an inner begin', '\\begin{quote}\n\\verb|a ', 'b| \\begin{inner}\n',
     ('quote', False, '\\begin{quote}\n\\verb|a b|', '\n\\end{quote}\n')),
    ('inside an end command', '\\begin{quote}\n\\end ', '{quote}\n', ('quote', True, '\\begin{quote}\n', '\\end{quote}\n')),
    ('inside a verbatim end', '\\begin{verbatim}\nx\n\\end ', '{verbatim}\n', ('verbatim', True, '\\begin{verbatim}\nx\n', '\\end{verbatim}\n')),
    ('word start inside a begin', '\\begin{a}\n\\begin{my env}foo', 'bar\n', ('a', False, '\\begin{a}\n', '\\end{a}\n')),
    ('right after verb', '\\begin{quote}\n\\verb|foo bar|', ' text\n', ('quote', False, '\\begin{quote}\n\\verb|foo bar|', '\n\\end{quote}\n')),
    ('right after verb, CRLF', '\\begin{quote}\r\n\\verb|foo bar|', ' text\r\n', ('quote', False, '\\begin{quote}\r\n\\verb|foo bar|', '\n\\end{quote}\n')),
    ('inside an end command over a line break', '\\begin{quote}\n\\end\n ', '{quote}\n', ('quote', True, '\\begin{quote}\n', '\\end{quote}\n')),
    ('end of a line inside an end command', '\\begin{quote}\n\\end', '\n{quote}\n', ('quote', True, '\\begin{quote}\n', '\\end{quote}\n')),
    ('indented comment text', '\\begin{quote}\n  \\begin{comment}\nx\n', '', ('comment', False, '\\begin{quote}\n  \\begin{comment}\nx\n', '\\end{comment}')),
    ('comment end with a tab after it', '\\begin{quote}\n\\begin{comment}\nx\n\\end{comment}\t\n', '\\end{quote}\n',
     ('comment', False, '\\begin{quote}\n\\begin{comment}\nx\n\\end{comment}\t\n', '\\end{comment}\n')),
    ('far inside an end command, left', '\\begin{t}\n\\end\n' + ' ' * 4095, '{t}\n', ('t', True, '\\begin{t}\n', '\\end{t}\n')),
    ('far inside an end command, right', '\\begin{t}\n\\end ', ' ' * 4099 + '\n{t}\n', ('t', True, '\\begin{t}\n', '\\end{t}\n')),
    ('end-like text in comment text', '\\begin{comment}\n\\end\n', '{}\n', ('comment', False, '\\begin{comment}\n\\end\n', '\\end{comment}\n')),
    ('inside the begin of verbatim text', '\\begin{a}\n\\begin{verb', 'atim}\nx\n\\end{verbatim}\n', ('a', False, '\\begin{a}\n', '\\end{a}\n')),
    ('inside the begin of verbatim text after a space', '\\begin{a}\n\\begin {verb', 'atim}\nx\n\\end{verbatim}\n', ('a', False, '\\begin{a}\n', '\\end{a}\n')),
    ('inside the end of verbatim text', '\\begin{a}\n\\begin{verbatim}\nx\n\\end{verb', 'atim}\n', ('verbatim', True, '\\begin{a}\n\\begin{verbatim}\nx\n', '\\end{verbatim}\n')),
    ('inside the end of comment text', '\\begin{a}\n\\begin{comment}\nx\n\\end{com', 'ment}\n', ('comment', True, '\\begin{a}\n\\begin{comment}\nx\n', '\\end{comment}\n')),
    ('verb with a line separator', '\\begin{quote}\n\\verb|ab', 'c\u2028def| x\n', ('quote', False, '\\begin{quote}\n\\verb|abc\u2028def|', '\n\\end{quote}\n')),
    ('comment end before a line separator', '\\begin{quote}\n\\begin{comment}\nx\n\\end{comment}\u2028\n', '\\end{quote}\n',
     ('comment', False, '\\begin{quote}\n\\begin{comment}\nx\n\\end{comment}\u2028\n', '\\end{comment}\n')),
    ('indentation after a line separator', '\\begin{a}\u2028  \\begin{b}\nx\n', '', ('b', False, '\\begin{a}\u2028  \\begin{b}\nx\n', '\\end{b}')),
    ('inside a begin name', '\\begin{a}\n\\begin{quo', 'te}\n', ('a', False, '\\begin{a}\n', '\\end{a}\n')),
    ('comment text, end only at line start', '\\begin{comment}\nexample: \\end{comment}\n\\begin{draft}\n', '\\end{comment}\n',
     ('comment', True, '\\begin{comment}\nexample: \\end{comment}\n\\begin{draft}\n', '\\end{comment}\n')),
    ('comment text skipped', '\\begin{a}\n\\begin{comment}\n\\begin{b}\n\\end{comment}\n', '',
     ('a', False, '\\begin{a}\n\\begin{comment}\n\\begin{b}\n\\end{comment}\n', '\\end{a}')),
    # As the comment package reads it: only a line that is \\end{comment} ends the comment text.
    ('comment end with more on its line', '\\begin{comment}\n\\end{comment} example\n\\begin{draft}\n', '\\end{comment}\n',
     ('comment', True, '\\begin{comment}\n\\end{comment} example\n\\begin{draft}\n', '\\end{comment}\n')),
    ('indented comment end', '\\begin{comment}\n  \\end{comment}\n\\begin{draft}\n', '\\end{comment}  \n',
     ('comment', True, '\\begin{comment}\n  \\end{comment}\n\\begin{draft}\n', '\\end{comment}\n')),
    ('long comment text', '\\begin{quote}\n\\begin{comment}\n' + 'x' * 100000 + '\n', '\\end{comment}\n\\end{quote}\n',
     ('comment', True, '\\begin{quote}\n\\begin{comment}\n' + 'x' * 100000 + '\n', '\\end{comment}\n')),
    ('after long comment text', '\\begin{quote}\n\\begin{comment}\n' + 'x' * 100000 + '\n\\end{comment}\n', '\\end{quote}\n',
     ('quote', True, '\\begin{quote}\n\\begin{comment}\n' + 'x' * 100000 + '\n\\end{comment}\n', '\\end{quote}\n')),
    ('long comment text of many lines', '\\begin{quote}\n\\begin{comment}\n' + 'x\n' * 30000, '\\end{comment}\n\\end{quote}\n',
     ('comment', True, '\\begin{quote}\n\\begin{comment}\n' + 'x\n' * 30000, '\\end{comment}\n')),
    ('after long verbatim text of many lines', '\\begin{quote}\n\\begin{verbatim}\n' + 'y\\z\n' * 30000 + '\\end{verbatim}\n', '\\end{quote}\n',
     ('quote', True, '\\begin{quote}\n\\begin{verbatim}\n' + 'y\\z\n' * 30000 + '\\end{verbatim}\n', '\\end{quote}\n')),
    ('long verbatim text', '\\begin{quote}\n\\begin{verbatim}\n' + ('y\\z ' * 50000) + '\n', '\\end{verbatim}\n\\end{quote}\n',
     ('verbatim', True, '\\begin{quote}\n\\begin{verbatim}\n' + ('y\\z ' * 50000) + '\n', '\\end{verbatim}\n')),
    ('after long verbatim text', '\\begin{quote}\n\\begin{verbatim}\n' + ('y\\z ' * 50000) + '\n\\end{verbatim}\n', '',
     ('quote', False, '\\begin{quote}\n\\begin{verbatim}\n' + ('y\\z ' * 50000) + '\n\\end{verbatim}\n', '\\end{quote}')),
    ('closer after an unknown end', '\\begin{quote}\nx\n', '\\end{other}\n\\end{quote}\n', ('quote', True, '\\begin{quote}\nx\n', '\\end{quote}\n')),
    ('closer after an unclosed begin', '\\begin{quote}\nx\n', '\\begin{itemize}\n\\end{quote}\n', ('quote', True, '\\begin{quote}\nx\n', '\\end{quote}\n')),
    ('closer of an outer one', '\\begin{a}\n\\begin{b}\nx\n', '\\end{a}\n\\end{b}\n', ('b', False, '\\begin{a}\n\\begin{b}\nx\n', '\\end{b}\n')),
    ('no indentation after verb', '\\verb|x|  \\begin{quote}\ntext\n', '', ('quote', False, '\\verb|x|  \\begin{quote}\ntext\n', '\\end{quote}')),
    ('control characters in the text', '\\begin{a}\nx\x1f\x1c\x1d\x1e y\n\\begin{b}\n', '', ('b', False, '\\begin{a}\nx\x1f\x1c\x1d\x1e y\n\\begin{b}\n', '\\end{b}')),
    ('after an escaped percent', '\\begin{a}\n50\\% ', '\\end{a}\n', ('a', True, '\\begin{a}\n50\\% ', '\n\\end{a}\n')),
    ('emoji', '\U0001F600\\begin{a}\n\U0001F600\U0001F600 wo', 'rd\n', ('a', False, '\U0001F600\\begin{a}\n\U0001F600\U0001F600 ', '\n\\end{a}\n')),
    ('Japanese', '\\begin{定理}\n本文　です', '', ('定理', False, '\\begin{定理}\n本文　です', '\n\\end{定理}')),
    ('combining marks', '\\begin{a}\ne\u0301e\u0301 wo', 'rd\n', ('a', False, '\\begin{a}\ne\u0301e\u0301 ', '\n\\end{a}\n')),
    ('CR line breaks', '\\begin{a}\r% \\begin{b}\rx\r', '', ('a', False, '\\begin{a}\r% \\begin{b}\rx\r', '\\end{a}')),
    ('CRLF line breaks', '\\begin{a}\r\n  \\begin{b}\r\nx\r\n', '\\end{b}\r\n', ('b', True, '\\begin{a}\r\n  \\begin{b}\r\nx\r\n', '  \\end{b}\n')),
]


def run_cases(script, tmp):
    failures = []
    for label, before, after, expected in CASES:
        text = tmp / 'text.tex'
        text.write_text(before + after, encoding='utf-8')
        result = subprocess.run(['osascript', str(script), str(text), str(u16(before))], capture_output=True, text=True)
        if result.returncode != 0:
            failures.append('%s: %s' % (label, result.stderr.strip()))
            continue
        got = result.stdout[:-1] if result.stdout.endswith('\n') else result.stdout
        if isinstance(expected, str):
            want = expected
        else:
            name, closed, insertion, closing = expected
            want = '\t'.join([name, 'closed' if closed else 'open', str(u16(insertion)), closing])
        # osascript writes line breaks of results as \n; CR in the closing never occurs (the macro writes linefeeds).
        if got != want:
            failures.append('%s: %r, expected %r' % (label, got, want))
    return failures


def check(macro, tmp, timing=False):
    failures = []
    for forbidden in ('perl', 'do shell script', 'characters of whole_text', 'character cursor of'):
        if forbidden in macro:
            failures.append('the macro still has %r' % forbidden)
    if not macro.startswith('--Applescript direct\n'):
        failures.append('the macro no longer runs in direct mode')
    script = tmp / 'close.applescript'
    script.write_text(driver(macro), encoding='utf-8')
    compiled = tmp / 'close.scpt'
    result = subprocess.run(['osacompile', '-o', str(compiled), str(script)], capture_output=True, text=True)
    if result.returncode != 0:
        return failures + ['the handlers do not compile: ' + result.stderr.strip()]
    failures += run_cases(compiled, tmp)
    if timing:
        # A long document: 2,000 nested and closed environments, comments and verbatim text.
        body = ''.join('\\begin{e%d}\n%% comment \\begin{x}\nText 50\\%%.\n\\begin{verbatim}\n\\end{e%d}\n\\end{verbatim}\n\\end{e%d}\n' % (i, i, i)
                       for i in range(2000))
        text = tmp / 'long.tex'
        before = '\\begin{document}\n' + body
        text.write_text(before + '\\end{document}\n', encoding='utf-8')
        start = time.monotonic()
        result = subprocess.run(['osascript', str(compiled), str(text), str(u16(before))], capture_output=True, text=True)
        seconds = time.monotonic() - start
        if result.stdout.strip().split('\t')[:2] != ['document', 'closed']:
            failures.append('long document: %r %s' % (result.stdout, result.stderr))
        print('long document (%d characters, 4,001 environments and 2,000 in comments): %.2f s' % (u16(before), seconds))
        if seconds > 10:
            failures.append('long document took %.1f s' % seconds)
    return failures


def mutated(macro, name):
    old, new = MUTATIONS[name]
    if macro.count(old) != 1:
        raise SystemExit('mutation %s: the text to change occurs %d times' % (name, macro.count(old)))
    return macro.replace(old, new)


def main():
    macro = macro_text()
    if macro is None:
        print('FAIL: Close Begin/End is missing from Macros_Latex.plist')
        return 1
    with tempfile.TemporaryDirectory(prefix='close-begin-end-') as folder:
        tmp = Path(folder)
        if '--mutation' in sys.argv:
            name = sys.argv[sys.argv.index('--mutation') + 1]
            failures = check(mutated(macro, name), tmp)
            print('mutation %s: %s' % (name, '; '.join(failures) if failures else 'not caught'))
            return 0 if failures else 1
        if '--mutations' in sys.argv:
            missed = [name for name in MUTATIONS if not check(mutated(macro, name), tmp)]
            for name in MUTATIONS:
                print('mutation %s: %s' % (name, 'not caught' if name in missed else 'caught'))
            return 1 if missed else 0
        failures = check(macro, tmp, timing=True)
    for failure in failures:
        print('FAIL: ' + failure)
    if not failures:
        print('PASS: Close Begin/End, %d cases' % len(CASES))
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
