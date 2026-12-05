// SPDX-License-Identifier: GPL-2.0-or-later
// What the alert says when the program of a typesetting command cannot be run.

// A command named without a folder is looked for in the TeX folder of Settings. When that
// folder has no TeX (no kpsewhich), TeX is missing or the folder is out of date: the alert says
// how to install TeX and set the paths. Otherwise the command itself is wrong (a Personal
// Script that was moved, a misspelled name, a path that is gone): the program looked for is
// shown, to be corrected in Settings.
static NSString *TSMissingProgramAdvice(NSString *command, NSString *program, NSString *texFolder)
{
    BOOL givenWithPath = [command hasPrefix:@"~"] || [command containsString:@"/"];
    NSString *kpsewhich = [texFolder.stringByExpandingTildeInPath stringByAppendingPathComponent:@"kpsewhich"];
    BOOL texInFolder = texFolder.length > 0 && [[NSFileManager defaultManager] isExecutableFileAtPath:kpsewhich];
    // No command at all: choosing a profile fills the commands in.
    if (command.length == 0 || (!givenWithPath && !texInFolder))
        return NSLocalizedString(@"Install the latest TeX Live or MacTeX. Then, in Settings > Typesetting, choose a profile from Engine Profile, and then choose Detect Paths.", @"TeX was not found");
    return [NSString stringWithFormat:NSLocalizedString(@"%@ was not found. Correct the command in Settings > Typesetting.", @"A typesetting command was not found"), program];
}
