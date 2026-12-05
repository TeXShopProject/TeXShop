// SPDX-License-Identifier: GPL-2.0-or-later
// What the alert says when the program of a typesetting command cannot be run.

// A command named without a folder is looked for in the TeX folder of Settings: TeX is
// missing there, or the folder is out of date. A command given with its path (a Personal
// Script, say) is the user's own: the path is shown, to be corrected in Settings.
static NSString *TSMissingProgramAdvice(NSString *command, NSString *program)
{
    BOOL givenWithPath = [command hasPrefix:@"/"] || [command hasPrefix:@"~"];
    if (!givenWithPath)
        return NSLocalizedString(@"Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, choose a profile from Engine Profile, and then choose Detect Paths.", @"TeX was not found");
    return [NSString stringWithFormat:NSLocalizedString(@"%@ was not found. Correct the command in Settings > Typesetting.", @"A command given with its path was not found"), program];
}
