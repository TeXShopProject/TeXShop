// SPDX-License-Identifier: GPL-2.0-or-later
// What the alert says when the program of a typesetting command cannot be run.

// A standard command (pdflatex, latexmk, upmendex, …) is looked for in the TeX folder of
// Settings: TeX, or that program, is missing there, or the folder is out of date. The latest
// TeX Live or MacTeX, a profile and Detect Paths set all of this right. A command given with
// its path, or the program of a Personal Script, is the user's own: a profile does not change
// it, so the program looked for is shown, to be corrected in Settings.
static NSString *TSMissingProgramAdvice(NSString *command, NSString *program, NSArray<NSString *> *personalPrograms)
{
    BOOL usersOwn = [command hasPrefix:@"~"] || [command containsString:@"/"] || [personalPrograms containsObject:command];
    // No command at all: choosing a profile fills the commands in.
    if (command.length == 0 || !usersOwn)
        return NSLocalizedString(@"Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, choose a profile from Engine Profile, and then choose Detect Paths.", @"TeX was not found");
    return [NSString stringWithFormat:NSLocalizedString(@"%@ was not found. Correct the command in Settings > Typesetting.", @"A typesetting command was not found"), program];
}
