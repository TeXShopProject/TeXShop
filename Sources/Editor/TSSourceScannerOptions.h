// SPDX-License-Identifier: GPL-2.0-or-later
// The options of the TeX scanner of a source, from the settings: the same for a source window, for Copy with Style
// and for the sample of a theme in Settings. The spelling settings are among them because they change how some
// tokens are split: with the arguments of commands left out of spell checking, the square brackets of such an
// argument are colored as its braces.
#pragma once
#import <Foundation/Foundation.h>
#import "TSSyntaxTeXOptions.h"
#import "TSSyntaxColorScheme.h"
#import "globals.h"

NS_ASSUME_NONNULL_BEGIN

/// `scheme`: the colors of the source (nil with syntax coloring off); the fullwidth characters are marked only when it
/// has colors for them. What a source keeps for itself is given: whether expl3 names and the arguments of \index are
/// colored (the settings, until its own menu commands change them), whether it is XML, and whether its spelling is
/// checked with the TeX-aware rules, which the older exclusions of commands, comments and arguments are the
/// alternative to.
static inline TSMutableSyntaxTeXOptions *TSSourceScannerOptions(TSSyntaxColorScheme *_Nullable scheme, BOOL colorsExpl3, BOOL colorsIndex,
                                                                BOOL isXML, BOOL texAwareSpelling)
{
    TSMutableSyntaxTeXOptions *options = [TSMutableSyntaxTeXOptions new];
    options.texCharacter = (unichar)g_texChar;
    options.colorsExpl3 = colorsExpl3;
    options.makesAtLetter = [SUD boolForKey:MakeatletterEnabledKey];
    options.colorsIndex = colorsIndex;
    options.colorsFootnote = [SUD boolForKey:SyntaxColorFootnoteKey];
    // With Highlight Fullwidth Letters and Symbols off, these characters are colored as other text.
    options.marksFullwidthSymbols = [SUD boolForKey:HighlightFullwidthSymbolsKey] && [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol].count > 0;
    options.isXML = isXML;
    // New rules and legacy exclusions are alternative spelling modes.
    BOOL turnOffParameterSpellChecking = !texAwareSpelling && [SUD boolForKey:TurnOffParameterSpellCheckKey];
    options.excludesCommandsFromSpelling = !texAwareSpelling && [SUD boolForKey:TurnOffCommandSpellCheckKey];
    options.excludesCommentsFromSpelling = !texAwareSpelling && [SUD boolForKey:TurnOffCommentSpellCheckKey];
    options.excludesParametersFromSpelling = turnOffParameterSpellChecking;
    options.excludesParametersOfUnlistedCommands = [SUD boolForKey:ExceptionListExcludesParametersKey];
    if (turnOffParameterSpellChecking) {
        options.commandsWithCheckedParameters = [(commandsToSpellCheck ?: @[]) arrayByAddingObjectsFromArray:userCommandsToSpellCheck ?: @[]];
        options.commandsWithUncheckedParameters = [(commandsNotToSpellCheck ?: @[]) arrayByAddingObjectsFromArray:userCommandsNotToSpellCheck ?: @[]];
    }
    return options;
}

NS_ASSUME_NONNULL_END
