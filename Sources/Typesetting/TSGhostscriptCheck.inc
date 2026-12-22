// SPDX-License-Identifier: GPL-2.0-or-later
// Ghostscript turns PostScript into PDF: when a .ps or .eps file is opened, and
// in the Via DVI commands that run dvips and then ps2pdf. Typesetting that makes
// PDF directly, or through dvipdfmx, does not need it.

// Whether gs is in one of the folders of a PATH value.
static BOOL TSGhostscriptFoundInPath(NSString *path)
{
    for (NSString *folder in [path componentsSeparatedByString:@":"]) {
        if (folder.length == 0)
            continue;
        NSString *program = [[folder stringByExpandingTildeInPath] stringByAppendingPathComponent:@"gs"];
        BOOL isFolder = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:program isDirectory:&isFolder] && !isFolder &&
            [[NSFileManager defaultManager] isExecutableFileAtPath:program])
            return YES;
    }
    return NO;
}

// simpdftex, and the altpdftex and altpdflatex scripts used for continuous
// typesetting, run dvips and then a distiller: ps2pdf unless --distiller or
// --distiller-filter names another program. Before that they put the folder of
// --distiller-path in front of the PATH: /usr/local/bin by default in simpdftex, nothing by default in the
// altpdftex and altpdflatex of TeXShop, which find it in the PATH TeXShop gives (#119). simpdftex
// can instead make the PDF with dvipdfm or dvipdfmx (--mode, --dpm, --dpx; the
// last one counts), and then no distiller runs.
// Returns nil when the command does not run Ghostscript, and otherwise the
// folders the command adds to the PATH before it runs the distiller.
static NSArray<NSString *> *TSGhostscriptFoldersForCommand(NSString *program, NSArray *arguments)
{
    if (![@[@"simpdftex", @"altpdftex", @"altpdflatex"] containsObject:program.lastPathComponent ?: @""])
        return nil;
    BOOL simpdftex = [program.lastPathComponent isEqualToString:@"simpdftex"];
    NSString *distiller = @"ps2pdf", *distillerPath = simpdftex ? @"/usr/local/bin" : @"", *dviProgram = @"dvips";
    NSArray<NSString *> *options = simpdftex ? @[@"--distiller", @"--distiller-filter", @"--distiller-path", @"--distilleropts", @"--mode"]
                                             : @[@"--distiller", @"--distiller-filter", @"--distiller-path", @"--distilleropts"];
    for (NSUInteger index = 0; index < arguments.count; index++) {
        if (![arguments[index] isKindOfClass:NSString.class])
            continue;
        NSString *argument = arguments[index], *name = argument, *value = nil;
        if (simpdftex && [argument isEqualToString:@"--dpx"])
            dviProgram = @"dvipdfmx";
        if (simpdftex && [argument isEqualToString:@"--dpm"])
            dviProgram = @"dvipdfm";
        NSRange equals = [argument rangeOfString:@"="];
        if ([argument hasPrefix:@"--"] && equals.location != NSNotFound) {
            name = [argument substringToIndex:equals.location];
            value = [argument substringFromIndex:NSMaxRange(equals)];
        }
        if (![options containsObject:name])
            continue;
        if (value == nil) {
            value = (index + 1 < arguments.count && [arguments[index + 1] isKindOfClass:NSString.class]) ? arguments[index + 1] : @"";
            index++;
        }
        value = [value stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"' "]];
        if ([name isEqualToString:@"--mode"]) {
            if ([@[@"dvips", @"dvipdfm", @"dvipdfmx"] containsObject:value])
                dviProgram = value;
        } else if ([name isEqualToString:@"--distiller-path"])
            distillerPath = value;
        else if (![name isEqualToString:@"--distilleropts"])
            distiller = value;
    }
    if (![dviProgram isEqualToString:@"dvips"])
        return nil;
    NSString *converter = [[distiller componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] firstObject] ?: @"";
    NSString *converterName = converter.lastPathComponent;
    if (!([converterName hasPrefix:@"ps2pdf"] || [@[@"gs", @"gsc", @"gsx"] containsObject:converterName]))
        return nil;
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    if (distillerPath.length > 0)
        [folders addObject:distillerPath];
    if (converter.isAbsolutePath)
        [folders addObject:converter.stringByDeletingLastPathComponent];
    return folders;
}
