// SPDX-License-Identifier: GPL-2.0-or-later
// What the alert says when the program of a typesetting command cannot be run.

// A standard command (pdflatex, latexmk, upmendex, …) is looked for in the TeX folder of
// Settings: TeX, or that program, is missing there, or the folder is out of date. The latest
// TeX Live or MacTeX, a profile and Detect Paths set all of this right. The command of a
// Personal Script in use, or a command given with its path, is the user's own: a profile does
// not change it, and it may be a TeX program or not, so the program looked for is shown with
// both ways out.
static NSString *TSMissingProgramAdvice(NSString *command, NSString *program, BOOL usersOwnCommand)
{
    BOOL givenWithPath = [command hasPrefix:@"~"] || [command containsString:@"/"];
    // No command at all: choosing a profile fills the commands in.
    if (command.length == 0 || !(usersOwnCommand || givenWithPath))
        return NSLocalizedString(@"Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, choose a profile from Engine Profile, and then choose Detect Paths.", @"TeX was not found");
    return [NSString stringWithFormat:NSLocalizedString(@"%@ was not found. Correct the command in Settings > Typesetting, or install the latest TeX Live or MacTeX.", @"A typesetting command of the user's own was not found"), program];
}
