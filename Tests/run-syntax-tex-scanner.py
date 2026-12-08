#!/usr/bin/env python3
"""The TeX scanner of syntax coloring works with Foundation only.

The scanners (layer 1 of Sources/Syntax) are compiled and linked with Foundation
alone, without AppKit, and give tokens in the order they are found: a range that
is only left out of spell checking has no role, a key of expl3 and its property
follow each other, and a yen sign starts commands when it is the TeX character,
also \\footnote, \\index and the commands of the spelling settings, which are
written with a backslash.
The options are a value: a mutable copy does not change the original. The ranges
to scan again are whole lines. (What the tokens look like in the source is
checked by run-syntax-coloring-golden.py.)
"""
from pathlib import Path
from mutation_outcome import replace_counted, require_failed_check
import subprocess, sys, tempfile

ROOT = Path(__file__).resolve().parents[1]
SYNTAX = ROOT / 'Sources/Syntax'
LAYER1 = ['TSSyntaxScanner.m', 'TSSyntaxTeXOptions.m', 'TSSyntaxTeXScanner.m', 'TSSyntaxXMLScanning.m']
mutation = sys.argv[1] if len(sys.argv) > 1 else ''
sources = {name: (SYNTAX / name).read_text(encoding='utf-8') for name in LAYER1}
if mutation == 'copy-shares-values':
    sources['TSSyntaxTeXOptions.m'] = replace_counted(sources['TSSyntaxTeXOptions.m'],
        '    TSMutableSyntaxTeXOptions *copy = [TSMutableSyntaxTeXOptions new];\n    [self copyValuesTo:copy];\n    return copy;',
        '    return (id)self;', mutation)
elif mutation == 'yen-ignored':
    sources['TSSyntaxTeXScanner.m'] = replace_counted(sources['TSSyntaxTeXScanner.m'], 'else if (c == texCharacter) {', "else if (c == '\\\\' && texCharacter) {", mutation)
elif mutation == 'yen-command-names':
    sources['TSSyntaxTeXScanner.m'] = replace_counted(sources['TSSyntaxTeXScanner.m'],
        'NSString *commandName = texCharacter == ', 'NSString *commandName = YES ? commandString : texCharacter == ', mutation)
elif mutation == 'unclosed-argument-swallows':
    old = '    if (notDone)\n        *location = start;\n'
    sources['TSSyntaxTeXScanner.m'] = replace_counted(sources['TSSyntaxTeXScanner.m'], old, '    (void)start;\n', mutation, 2)
elif mutation == 'stale-fourth-letter':
    sources['TSSyntaxTeXScanner.m'] = replace_counted(replace_counted(sources['TSSyntaxTeXScanner.m'],
        '                first = second = third = fourth = 0;\n', '', mutation),
        'if (command.length > 4)\n                    fourth', 'if (command.length > 5)\n                    fourth', mutation)
elif mutation == 'spelling-after-unclosed-argument':
    sources['TSSyntaxTeXScanner.m'] = replace_counted(sources['TSSyntaxTeXScanner.m'],
        'else if (argumentClosed && options.excludesParametersFromSpelling &&', 'else if ((argumentClosed || YES) && options.excludesParametersFromSpelling &&', mutation)
elif mutation == 'shares-commands':
    sources['TSSyntaxTeXOptions.m'] = replace_counted(sources['TSSyntaxTeXOptions.m'],
        '_commandsWithUncheckedParameters = [[NSArray alloc] initWithArray:commands copyItems:YES];',
        '_commandsWithUncheckedParameters = [commands copy];', mutation)
elif mutation:
    sys.exit('unknown mutation ' + mutation)

PROGRAM = r'''
#import <Foundation/Foundation.h>
#import "TSSyntaxTeXScanner.h"
static int failures;
static void Check(BOOL ok, const char *name) { if (!ok) { printf("FAIL: %s\n", name); failures++; } }
static NSString *Tokens(TSSyntaxTeXOptions *options, NSString *text)
{
    NSMutableArray *tokens = [NSMutableArray array];
    TSSyntaxTeXScanner *scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:options];
    NSRange lines = [scanner lineAlignedRangeForEditedRange:NSMakeRange(0, text.length) inString:text];
    [scanner enumerateTokensInString:text range:lines usingBlock:^(NSRange range, TSSyntaxRole role, TSSyntaxTokenFlags flags) {
        [tokens addObject:[NSString stringWithFormat:@"%@:%ld%@", [text substringWithRange:NSIntersectionRange(range, NSMakeRange(0, text.length))],
                           (long)role, (flags & TSSyntaxTokenFlagsNoSpellCheck) ? @"!" : @""]];
    }];
    return [tokens componentsJoinedByString:@" "];
}
int main(void) { @autoreleasepool {
    TSMutableSyntaxTeXOptions *options = [TSMutableSyntaxTeXOptions new];
    NSString *plain = Tokens(options, @"\\emph{a} % b\n");
    Check([plain isEqual:[NSString stringWithFormat:@"\\emph:%ld {:%ld }:%ld %% b:%ld", (long)TSSyntaxRoleCommand,
           (long)TSSyntaxRoleBracketCurly, (long)TSSyntaxRoleBracketCurly, (long)TSSyntaxRoleComment]], "a command, braces and a comment");
    options.excludesCommandsFromSpelling = YES;
    options.excludesCommentsFromSpelling = YES;
    NSString *unspelled = Tokens(options, @"\\emph % b\n");
    Check([unspelled isEqual:[NSString stringWithFormat:@"\\emph:%ld \\emph:%ld! %% b:%ld %% b:%ld!", (long)TSSyntaxRoleCommand,
           (long)TSSyntaxRoleNone, (long)TSSyntaxRoleComment, (long)TSSyntaxRoleNone]], "ranges left out of spell checking have no role");

    TSMutableSyntaxTeXOptions *expl = [TSMutableSyntaxTeXOptions new];
    expl.colorsExpl3 = YES;
    NSString *key = Tokens(expl, @"name .tl_set:N = \\l_my_tl\n");
    Check([key hasPrefix:[NSString stringWithFormat:@"name:%ld name:%ld! .tl_set:N:%ld .tl_set:N:%ld! \\l_my_tl:%ld \\l_my_tl:%ld!",
           (long)TSSyntaxRoleExplKey, (long)TSSyntaxRoleNone, (long)TSSyntaxRoleExplKeyArgument, (long)TSSyntaxRoleNone,
           (long)TSSyntaxRoleExplVariable, (long)TSSyntaxRoleNone]], "an expl3 key, its property and a variable");

    TSMutableSyntaxTeXOptions *yen = [TSMutableSyntaxTeXOptions new];
    yen.texCharacter = 0x00A5;
    Check([Tokens(yen, @"\u00a5section \\x\n") isEqual:[NSString stringWithFormat:@"\u00a5section:%ld", (long)TSSyntaxRoleCommand]],
          "a yen sign starts a command, and a backslash then does not");

    TSSyntaxTeXOptions *frozen = [options copy];
    TSMutableSyntaxTeXOptions *changed = [frozen mutableCopy];
    changed.excludesCommandsFromSpelling = NO;
    changed.texCharacter = 0x00A5;
    Check(frozen.excludesCommandsFromSpelling && frozen.texCharacter == '\\', "a mutable copy leaves the original alone");
    Check([frozen copy] == frozen, "an immutable copy is the same object");
    TSSyntaxTeXScanner *scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:changed];
    changed.texCharacter = '\\';
    Check(scanner.options.texCharacter == 0x00A5, "the scanner keeps its own copy of the options");

    // A mutable command name changed after the options are made changes nothing in them or in the scanner.
    NSMutableString *name = [@"\\foo" mutableCopy];
    TSMutableSyntaxTeXOptions *spelling = [TSMutableSyntaxTeXOptions new];
    spelling.excludesParametersFromSpelling = YES;
    spelling.commandsWithUncheckedParameters = @[name];
    TSSyntaxTeXScanner *spellingScanner = [[TSSyntaxTeXScanner alloc] initWithOptions:spelling];
    TSSyntaxTeXOptions *snapshot = [spelling copy];
    TSMutableSyntaxTeXOptions *edited = [spelling mutableCopy];
    [name setString:@"\\bar"];
    __block NSRange skipped = NSMakeRange(NSNotFound, 0);
    NSString *body = @"\\foo{body} \\bar{body}";
    [spellingScanner enumerateTokensInString:body range:NSMakeRange(0, body.length) usingBlock:^(NSRange range, TSSyntaxRole role, TSSyntaxTokenFlags flags) {
        if (role == TSSyntaxRoleNone && skipped.location == NSNotFound) skipped = range;
    }];
    Check(skipped.location == 0, "the scanner keeps the command it was given");
    for (TSSyntaxTeXOptions *o in @[spelling, snapshot, edited])
        Check([o.commandsWithUncheckedParameters isEqual:@[@"\\foo"]], "options and their copies keep the command they were given");
    Check(![spelling.commandsWithUncheckedParameters.firstObject isKindOfClass:NSMutableString.class] ||
          spelling.commandsWithUncheckedParameters.firstObject != name, "the options hold their own copy of the name");

    // An argument of \footnote or \index that is not closed does not keep the rest of the text from being colored.
    TSMutableSyntaxTeXOptions *notes = [TSMutableSyntaxTeXOptions new];
    notes.colorsFootnote = YES; notes.colorsIndex = YES;
    NSString *open = Tokens(notes, @"\\footnote{open \\emph{x}\n\\index[o \\ref{y} % c\n");
    Check([open containsString:[NSString stringWithFormat:@"\\emph:%ld", (long)TSSyntaxRoleCommand]] &&
          [open containsString:[NSString stringWithFormat:@"\\ref:%ld", (long)TSSyntaxRoleCommand]] &&
          [open containsString:[NSString stringWithFormat:@"%% c:%ld", (long)TSSyntaxRoleComment]],
          "what follows an unclosed argument of \\footnote or \\index is colored");
    Check(![open containsString:[NSString stringWithFormat:@":%ld", (long)TSSyntaxRoleFootnote]] &&
          ![open containsString:[NSString stringWithFormat:@":%ld", (long)TSSyntaxRoleIndex]], "an unclosed argument is not colored as one");
    Check([Tokens(notes, @"\\footnote{closed} x\n") containsString:[NSString stringWithFormat:@"closed:%ld", (long)TSSyntaxRoleFootnote]],
          "a closed argument is colored as before");
    // The command right after an unclosed argument is colored, with or without leaving parameters out of spell
    // checking (by the list of commands not to check, which has \cite, or by the exceptions, which leave \footnote out).
    NSArray *openings = @[@"{", @"[", @"[x]{", @"[x]["];
    for (NSString *commandName in @[@"\\cite", @"\\footnote"])
        for (NSString *opening in openings)
            for (int mode = 0; mode < 3; mode++) {
                TSMutableSyntaxTeXOptions *o = [TSMutableSyntaxTeXOptions new];
                o.colorsFootnote = YES;
                o.excludesParametersFromSpelling = mode > 0;
                o.excludesParametersOfUnlistedCommands = mode == 2;
                o.commandsWithUncheckedParameters = @[@"\\cite"];
                o.commandsWithCheckedParameters = @[@"\\emph"];
                NSString *source = [NSString stringWithFormat:@"%@%@\\ref{x} %% tail\n", commandName, opening];
                NSString *tokens = Tokens(o, source);
                if (![tokens containsString:[NSString stringWithFormat:@"\\ref:%ld", (long)TSSyntaxRoleCommand]])
                    printf("  %s (spelling mode %d): %s\n", source.UTF8String, mode, tokens.UTF8String);
                Check([tokens containsString:[NSString stringWithFormat:@"\\ref:%ld", (long)TSSyntaxRoleCommand]] &&
                      [tokens containsString:[NSString stringWithFormat:@"%% tail:%ld", (long)TSSyntaxRoleComment]],
                      "the command right after an unclosed argument is colored, whatever the spelling options");
            }
    // A closed argument still leaves its parameters out of spell checking as before.
    TSMutableSyntaxTeXOptions *closed = [TSMutableSyntaxTeXOptions new];
    closed.colorsFootnote = YES; closed.excludesParametersFromSpelling = YES; closed.commandsWithUncheckedParameters = @[@"\\cite"];
    Check([Tokens(closed, @"\\cite{key} x\n") containsString:[NSString stringWithFormat:@"key:%ld", (long)TSSyntaxRoleFootnote]] &&
          [Tokens(closed, @"\\cite{key} x\n") containsString:@"!"], "a closed argument is colored and its parameters are left out of spell checking");

    // With the yen sign, \footnote, \index and the commands of the spelling settings (written with a backslash) are
    // known as with the backslash.
    NSMutableArray<NSString *> *byCharacter = [NSMutableArray array];
    for (NSNumber *character in @[@'\\', @0x00A5]) {
        TSMutableSyntaxTeXOptions *o = [TSMutableSyntaxTeXOptions new];
        o.texCharacter = character.unsignedShortValue;
        o.colorsFootnote = YES; o.colorsIndex = YES; o.excludesParametersFromSpelling = YES;
        o.commandsWithUncheckedParameters = @[@"\\label"];
        NSString *c = [NSString stringWithFormat:@"%C", character.unsignedShortValue];
        NSString *tokens = Tokens(o, [NSString stringWithFormat:@"%@footnote{note} %@index{entry} %@label{key} %@emph{word}\n", c, c, c, c]);
        [byCharacter addObject:[tokens stringByReplacingOccurrencesOfString:c withString:@"\\"]];
    }
    Check([byCharacter[0] containsString:[NSString stringWithFormat:@"note:%ld", (long)TSSyntaxRoleFootnote]] &&
          [byCharacter[0] containsString:[NSString stringWithFormat:@"entry:%ld", (long)TSSyntaxRoleIndex]] &&
          [byCharacter[0] containsString:[NSString stringWithFormat:@"\\label{key} \\emp:%ld!", (long)TSSyntaxRoleNone]],
          "the arguments of \\footnote and \\index are colored, and those of \\label left out of spell checking");
    if (![byCharacter[1] isEqual:byCharacter[0]]) printf("  %s\n  %s\n", byCharacter[0].UTF8String, byCharacter[1].UTF8String);
    Check([byCharacter[1] isEqual:byCharacter[0]], "with the yen sign, \\footnote, \\index and \\label are known as with the backslash");

    // \msg_ (five characters) is a message name; \msgs is not, whatever command came before it.
    NSString *messages = Tokens(expl, @"\\msg_ \\msg_error:nnn \\msgs\n");
    Check([messages hasPrefix:[NSString stringWithFormat:@"\\msg_:%ld \\msg_:%ld! \\msg_error:nnn:%ld \\msg_error:nnn:%ld! \\msgs:%ld",
           (long)TSSyntaxRoleExplMessage, (long)TSSyntaxRoleNone, (long)TSSyntaxRoleExplMessage, (long)TSSyntaxRoleNone,
           (long)TSSyntaxRoleCommand]], "\\msg_ is a message name, and \\msgs after a longer one is not");

    NSString *text = @"first line\nsecond line\nthird";
    NSRange lines = [scanner lineAlignedRangeForEditedRange:NSMakeRange(14, 2) inString:text];
    Check(NSEqualRanges(lines, NSMakeRange(11, 12)), "an edit is scanned again as whole lines");
    if (failures) return 1;
    printf("PASS: the TeX scanner works with Foundation only, in order, with yen signs, expl3 and spelling ranges\n");
} return 0; }
'''

with tempfile.TemporaryDirectory(prefix='texshop-tex-scanner-') as tmp:
    tmp = Path(tmp)
    for name in ('TSSyntaxRole.h', 'TSSyntaxScanner.h', 'TSSyntaxTeXOptions.h', 'TSSyntaxTeXScanner.h', 'TSSyntaxXMLScanning.h'):
        (tmp / name).write_text((SYNTAX / name).read_text(encoding='utf-8'), encoding='utf-8')
    for name, source in sources.items():
        (tmp / name).write_text(source, encoding='utf-8')
    (tmp / 'probe.m').write_text(PROGRAM, encoding='utf-8')
    # Foundation only: AppKit is neither included nor linked.
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Werror', '-framework', 'Foundation', '-I', str(tmp),
                    str(tmp / 'probe.m'), *[str(tmp / name) for name in LAYER1], '-o', str(tmp / 'probe')], check=True)
    linked = subprocess.run(['otool', '-L', str(tmp / 'probe')], capture_output=True, text=True).stdout
    assert 'AppKit' not in linked, linked
    result = subprocess.run([str(tmp / 'probe')], capture_output=True, text=True)
print(result.stdout, end='')
if mutation:
    if not require_failed_check(mutation, result):
        sys.exit(f'FAIL: mutation {mutation} was not detected')
    print(f'PASS: detected mutation {mutation}')
elif result.returncode:
    sys.exit('FAIL')
