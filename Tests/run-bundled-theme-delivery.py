#!/usr/bin/env python3
"""Themes added to TeXShop reach the Themes folder of earlier users, and a theme of the user's own is never replaced.

1. TSDeliverBundledThemes, compiled unchanged with TSLibraryRepair and TSThemeFileStore, on folders in a temporary
   folder, with TeXShop's themes and three made-up themes standing for themes a new version adds:
   - a folder made with all of TeXShop's themes: every theme counts as copied, nothing is written, nothing is the user's;
   - a folder of an earlier version (the themes of 6.00, some changed by the user, one removed): the new themes are
     copied byte for byte, the old ones count as copied and the removed one is not brought back;
   - themes of the user's own named as new ones (in another case, too): kept as they are, and their names are the
     user's; the other new themes are copied;
   - a second run changes nothing; a copied theme the user removed is not brought back; when the user's theme with a
     name of TeXShop's is gone, TeXShop's theme is copied and the name is TeXShop's again;
   - a folder that cannot be written: nothing counts as copied, and the next run copies the themes; a folder that is
     not there is not made.
   The lists are kept in the folder itself (a hidden record), so they go with it: at launch the record is read and
   written there, and a folder copied elsewhere with its record keeps an edited copy of a new theme as TeXShop's.
2. The names of the user's own: TSBundledThemeNameIsUsersOwnInDirectory reads them from the record, in any case; the
   color updates of TeXShop's themes leave such a theme alone; the theme list (TSSettingsThemeList) lists it as the
   user's, and does not list the record.
3. The places that take a theme of TeXShop's by its name go through TSBundledThemePath, and the copy runs at launch
   before the repair of the settings files and before the color updates.
4. A theme of TeXShop's that was copied and then removed leaves its name free. A theme made in Settings under that
   name (imported through the theme list, added, or renamed to it; in another case, too) is the user's own: the record
   has the name as the user's (and as copied) as the theme is made, the list offers Rename and Move to Trash for it
   and no Restore, Restore does nothing to it, and launches after that leave it and the record as they are. The name
   stays the user's when the theme is removed elsewhere (TeXShop's theme is not brought back, also not for a default
   theme: the repair at launch takes the name as the user's), and becomes TeXShop's again once the theme is renamed
   (not in case only, also for a name the user had before TeXShop's came) or moved to the Trash in Settings; a rename
   or a move that fails changes nothing. A record that cannot be written stops the theme from being made, and so does
   one that is there but cannot be read or understood (a launch leaves it alone too); one that is missing is made with
   the name as the user's. A launch waits for Settings writing the record and the other way round
   (both coordinated), and the color updates leave a theme Settings made meanwhile alone. While the record is there but
   cannot be read, no name but LiteTheme's and DarkTheme's is TeXShop's (no Restore, no repair from TeXShop's theme) and
   the color updates wait; so also while it cannot even be looked at, or is a link to a record that is not there now,
   or is a link itself (never written), or the Themes folder is not a folder or is reached through a link whose target
   is away. A name in neither list of the record is not TeXShop's until a launch has sorted it. A launch keeps the
   default theme while the record cannot be read. A theme of TeXShop's is neither renamed nor moved
   to the Trash through the list (asked again as it is done); a theme of the user's own that cannot be read does not
   hold up the color updates of the others, and a folder that cannot be gone through leaves them for the next launch.
   A record written for a folder without one has the names such a folder has had as copied, and
   one that has LiteTheme or DarkTheme as the user's is written without them. A launch that cannot list the folder
   decides nothing. LiteTheme and DarkTheme stay TeXShop's, whatever the record says; a record without the list
   of copied names is read as a folder without a record. A name TeXShop never had changes no record. A
   file put into the folder elsewhere under a name that was copied is taken as TeXShop's theme: changed when its colors
   differ, Restore gives it TeXShop's colors, and the color updates of TeXShop's themes change it as they change
   TeXShop's.

No window is opened, and no setting is read or written.

  --mutations  break one rule at a time and check that the test notices
"""
from pathlib import Path
import argparse, json, os, plistlib, pwd, re, shutil, stat, subprocess, sys, tempfile, unicodedata
sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree import include_args, theme_preview_sources

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / 'Resources/TeXShop/Themes'
SUPPORT = 'Sources/Editor/TSColorSupport.m'
REPAIR = 'Sources/App/TSLibraryRepair.m'
LIST = 'Sources/Settings/TSSettingsThemeList.m'
STORE = 'Sources/Settings/TSThemeFileStore.m'
DELEGATE = 'Sources/App/TSAppDelegate.m'
WINDOWTHEME = 'Sources/Editor/TSWindowTheme.m'
PREFCOLOR = 'Sources/Settings/TSPreferences-Color.m'
SOURCES = (SUPPORT, REPAIR, LIST, DELEGATE, WINDOWTHEME, PREFCOLOR, STORE)
OLD = ['DarkTheme', 'Dracula', 'GLG-Lite', 'LiteTheme', 'Manteuffel', 'PreTeXt-Dark', 'SolarizedDark', 'SolarizedLite',
       'TransparentTheme']
# Themes that a new version adds, made up from the Lite and Dark themes.
NEW = {'Added': 'LiteTheme', 'Added (Dark)': 'DarkTheme', 'Extra': 'LiteTheme'}

MUTATIONS = {
    "a theme of the user's own counts as TeXShop's": (SUPPORT, '        if ([theirs isEqualToData:data] || ', '        if (YES || '),
    'the themes of earlier versions are looked at again': (SUPPORT, 'TSThemeNames(delivered ?: TSThemesBeforeDelivery())', 'TSThemeNames(delivered ?: @[])'),
    'names are compared in their case': (REPAIR, '    return [name.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;', '    return name.precomposedStringWithCanonicalMapping;'),
    "the color update changes a theme of the user's own": (SUPPORT, '        if (TSLibraryThemeNamesContain(usersOwn, theme))\n            continue;\n', ''),
    "the theme list takes the user's theme for TeXShop's": (LIST, '    if (title.length > 0 && (self.titleIsUsersOwn != nil ? self.titleIsUsersOwn(title) : TSSettingsThemeTitleIsUsersOwn(self.store.directory, title))) return NO;\n', ''),
    'a theme that was not written counts as copied': (SUPPORT, '            TSThemeNamesRemove(sent, copying[i]);\n', '            ;\n'),
    'the copy runs after the repair': (DELEGATE, '\tTSDeliverBundledThemesAtLaunch();\n\t// Each settings file TeXShop needs', '\t// Each settings file TeXShop needs'),
    'the repair of a theme in use takes its name for TeXShop\'s': (REPAIR, '        NSString *bundled = TSBundledThemePath(name);', '        NSString *bundled = TSLibraryBundledPath(relative);'),
    'the names of the user\'s own are not read from the record': (REPAIR, '    if (TSLibraryThemeNamesContain(lists[TSBundledThemesUsersOwnKey] ?: @[], title)) return YES;\n', ''),
    'the theme list lists the record': (LIST, '    NSURL *recordURL = [directory URLByAppendingPathComponent:@".BundledThemes.plist"];',
                                        '    NSURL *recordURL = [directory URLByAppendingPathComponent:@"BundledThemes.plist"];'),
    "a theme added under a name TeXShop's theme left stays TeXShop's": (STORE, 'recordAdding:candidate removing:nil', 'recordAdding:nil removing:nil'),
    "a theme renamed to a name TeXShop's theme left stays TeXShop's": (STORE, 'recordAdding:newTitle removing:title', 'recordAdding:nil removing:title'),
    "a name TeXShop's theme left is compared in its case": (STORE, 'static NSString *TSThemeNameKey(NSString *title)\n{\n    return [title.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;',
                                                           'static NSString *TSThemeNameKey(NSString *title)\n{\n    return title.precomposedStringWithCanonicalMapping;'),
    "a theme made under the name of the Lite theme is the user's": (STORE, '    if (added != nil && TSThemeRecordNamesContain(@[@"LiteTheme", @"DarkTheme"], added)) added = nil;\n', ''),
    "a name the user's theme left stays the user's when renamed": (STORE, 'recordAdding:newTitle removing:title', 'recordAdding:newTitle removing:nil'),
    "a name the user's theme left stays the user's when moved to the Trash": (STORE, 'recordAdding:nil removing:title', 'recordAdding:nil removing:nil'),
    'a theme is made though the record cannot be written': (STORE, '                recordError = writeError;\n                return;\n', '                recordError = writeError;\n'),
    'names are compared in lowercase, not as the folder does': (REPAIR, '    return [name.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;', '    return name.precomposedStringWithCanonicalMapping.lowercaseString;'),
    'Settings compares names in lowercase': (STORE, '    return [title.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping;', '    return title.precomposedStringWithCanonicalMapping.lowercaseString;'),
    'the list compares names in lowercase': (LIST, 'return [name.decomposedStringWithCanonicalMapping stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil].precomposedStringWithCanonicalMapping; };', 'return name.precomposedStringWithCanonicalMapping.lowercaseString; };'),
    'Settings writes over a record that cannot be understood': (STORE, '            if (lists == nil || TSThemeRecordKeyCount(bytes) != lists.count) {\n                recordError = TSThemeStoreError(NSFileReadCorruptFileError, added ?: removed ?: @"");\n                return;\n            }\n            record = read;',
                                                                '            record = [read isKindOfClass:NSDictionary.class] ? read : @{};'),
    'a record that cannot be understood is read as an empty one': (REPAIR, '        if (!TSLibraryRecordIsUnderstood(record))\n            return YES;', '        if (record == nil)\n            return NO;\n        if (!TSLibraryRecordIsUnderstood(record))\n            return NO;'),
    "a record not as TeXShop writes it is taken as one it understands": (REPAIR, '    return TSLibraryNamesAreList(lists[TSBundledThemesUsersOwnKey]) && (delivered == nil || TSLibraryNamesAreList(delivered));', '    return YES;'),
    "a Delivered list that is not a list of names is taken as one": (REPAIR, '    return TSLibraryNamesAreList(lists[TSBundledThemesUsersOwnKey]) && (delivered == nil || TSLibraryNamesAreList(delivered));', '    return TSLibraryNamesAreList(lists[TSBundledThemesUsersOwnKey]);'),
    "a list of the user's own names with other items is taken as one": (REPAIR, '        if (![item isKindOfClass:NSString.class])\n            return NO;', '        if (![item isKindOfClass:NSString.class])\n            continue;'),
    "a list of the user's own names with a name no theme's file can have is taken as one": (REPAIR, '        if (!TSLibraryThemeNameIsFileName(name))\n            return NO;\n', ''),
    "a list of the user's own names with a name too long for a file is taken as one": (REPAIR, '    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;\n}\n\nstatic BOOL TSLibraryNamesAreList', '    return filename != nil;\n}\n\nstatic BOOL TSLibraryNamesAreList'),
    "the common check counts the bytes of a name, not as APFS counts it": (REPAIR, '    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;\n}\n\nstatic BOOL TSLibraryNamesAreList', '    return filename != nil && [filename lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= NAME_MAX;\n}\n\nstatic BOOL TSLibraryNamesAreList'),
    "the common check counts only keys whose start tag ends at once": (REPAIR, "        if (after == '>' || after == '/' || after == ' ' || after == '\\t' || after == '\\r' || after == '\\n')\n            count++;", "        if (after == '>')\n            count++;"),
    "Settings counts only keys whose start tag ends at once": (STORE, "        if (after == '>' || after == '/' || after == ' ' || after == '\\t' || after == '\\r' || after == '\\n')\n            count++;", "        if (after == '>')\n            count++;"),
    "the list counts only keys whose start tag ends at once": (LIST, "        if (after == '>' || after == '/' || after == ' ' || after == '\\t' || after == '\\r' || after == '\\n')\n            keys++;", "        if (after == '>')\n            keys++;"),
    "a theme of TeXShop's under a name Settings cannot handle is copied": (SUPPORT, '        if (!TSLibraryThemeNameIsFileName(name) || TSLibraryThemeNamesContain(sent, name))', '        if (name.length == 0 || TSLibraryThemeNamesContain(sent, name))'),
    "the common check takes a record followed by more": (REPAIR, '        if (![[[NSXMLParser alloc] initWithData:bytes] parse])\n            return YES;\n', ''),
    "Settings takes a record followed by more": (STORE, ' && [[[NSXMLParser alloc] initWithData:bytes] parse] ? read : nil;', ' ? read : nil;'),
    "the list takes a record followed by more": (LIST, '    if (![[[NSXMLParser alloc] initWithData:bytes] parse]) return YES;\n', ''),
    "the common check takes a name with a noncharacter": (REPAIR, ' ||\n        [name rangeOfCharacterFromSet:TSLibraryNoncharacters()].location != NSNotFound)', ')'),
    "Settings takes a name with a noncharacter": (STORE, ' ||\n        [title rangeOfCharacterFromSet:TSThemeNoncharacters()].location != NSNotFound) return NO;', ') return NO;'),
    "the list takes a name with a noncharacter": (LIST, ' ||\n                [name rangeOfCharacterFromSet:noncharacters].location != NSNotFound) return NO;', ') return NO;'),
    "a record with a key given twice is taken as one TeXShop writes": (REPAIR, '        return TSLibraryRecordKeyCount(bytes) != lists.count;', '        return NO;'),
    "Settings writes over a record with a key given twice": (STORE, '            if (lists == nil || TSThemeRecordKeyCount(bytes) != lists.count) {', '            if (lists == nil) {'),
    "the list takes names of a record with a key given twice as TeXShop's": (LIST, '    if (keys != lists.count) return YES;\n', ''),
    "Settings counts the bytes of a name, not as APFS counts it": (STORE, '    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;\n}\nstatic BOOL TSThemeNamesAreList', '    return filename != nil && [filename lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= NAME_MAX;\n}\nstatic BOOL TSThemeNamesAreList'),
    "the list counts the bytes of a name, not as APFS counts it": (LIST, '            if (filename == nil || filename.precomposedStringWithCanonicalMapping.length > NAME_MAX) return NO;', '            if (filename == nil || [filename lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > NAME_MAX) return NO;'),
    "a record with another key is taken as one TeXShop writes": (REPAIR, '    for (id key in lists)\n        if (![key isEqual:TSBundledThemesDeliveredKey] && ![key isEqual:TSBundledThemesUsersOwnKey])\n            return NO;\n', ''),
    "Settings writes over a record with another key": (STORE, '    for (id key in lists)\n        if (![key isEqual:@"Delivered"] && ![key isEqual:@"UsersOwn"]) return NO;\n', ''),
    "Settings writes over a record with a name too long for a file": (STORE, '    return filename != nil && filename.precomposedStringWithCanonicalMapping.length <= NAME_MAX;\n}\nstatic BOOL TSThemeNamesAreList', '    return filename != nil;\n}\nstatic BOOL TSThemeNamesAreList'),
    "the list takes names of a record with another key as TeXShop's": (LIST, '    for (id other in lists)\n        if (![other isEqual:@"Delivered"] && ![other isEqual:@"UsersOwn"]) return YES;\n', ''),
    "the list takes names of a record with a name too long for a file as TeXShop's": (LIST, '            if (filename == nil || filename.precomposedStringWithCanonicalMapping.length > NAME_MAX) return NO;\n', ''),
    "Settings writes over a record with a name no theme's file can have": (STORE, '        if (!TSThemeTitleIsFileName(name)) return NO;\n', ''),
    "the list takes names of a record with a name no theme's file can have as TeXShop's": (LIST, "            if (name.length == 0 || [name hasPrefix:@\".\"] || [name rangeOfCharacterFromSet:separators].location != NSNotFound ||\n                [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||\n                [name rangeOfCharacterFromSet:noncharacters].location != NSNotFound) return NO;\n", ''),
    "Settings writes over a record not as TeXShop writes it": (STORE, '    return TSThemeNamesAreList(lists[@"UsersOwn"]) && (delivered == nil || TSThemeNamesAreList(delivered));', '    return YES;'),
    "the list takes names of a record not as TeXShop writes it as TeXShop's": (LIST, '    if (!namesAreList(lists[@"UsersOwn"]) || (delivered != nil && !namesAreList(delivered))) return YES;\n', ''),
    "the list takes names of a record that cannot be understood as TeXShop's": (LIST, '    if (record == nil || ![record isKindOfClass:NSDictionary.class]) return YES;', '    if (record == nil || ![record isKindOfClass:NSDictionary.class]) return NO;'),
    'a folder without a record leaves the name TeXShop\'s': (STORE, '        NSDictionary<NSString *, id> *record = @{};\n', '        NSDictionary<NSString *, id> *record = @{@"Delivered": @[]};\n'),
    'a record that cannot be read is replaced': (STORE, '        if (original == nil && !(TSThemeErrorIsMissingFile(readError) && TSThemeIsMissing(fileURL))) {\n            recordError = readError;\n            return;\n        }\n', ''),
    'a launch replaces a record that cannot be read': (SUPPORT, '        if (TSBundledThemesRecordIsUnreadable(directory))\n            return;\n        NSDictionary<NSString *, NSArray<NSString *> *> *record', '        NSDictionary<NSString *, NSArray<NSString *> *> *record'),
    'the list offers Restore while the record cannot be read': (LIST, '        return !(TSSettingsThemeErrorIsMissingFile(readError) && nothing);', '        return NO;'),
    'names are TeXShop\'s while the record cannot be read': (REPAIR, '    if (TSBundledThemesRecordIsUnreadable(directory)) return YES;\n', ''),
    'a theme is renamed though its old name cannot be given up': (STORE, ' || (removed != nil && TSThemeRecordNamesContain(names, removed))', ''),
    'a record written for a folder without one has no copied names': (STORE, '        if (![record[@"Delivered"] isKindOfClass:NSArray.class] && copied != nil) {', '        if (NO) {'),
    'the Lite theme as the user\'s stays in the record': (SUPPORT, 'BOOL unchanged = [lists isEqual:record] && !reserved;', 'BOOL unchanged = [lists isEqual:record];'),
    'the color updates at launch skip the names read before they start': (SUPPORT, '    NSInteger done = [self updateBundledThemeColorsInDirectory:directory after:update];',
                                                                          '    NSInteger done = [self updateBundledThemeColorsInDirectory:directory after:update skipping:TSBundledThemesRecord(TSLibraryThemesDirectory())[TSBundledThemesUsersOwnKey] ?: @[]];'),
    'the old name is given up before the theme is renamed': (STORE, '        NSMutableArray<NSString *> *updated = [names mutableCopy];\n', '        NSMutableArray<NSString *> *updated = [names mutableCopy];\n        if (removed != nil) [updated removeObject:(NSString *)removed];\n'),
    'a rename in case only gives up a name the user had before': (STORE, '    if (added != nil && removed != nil && [TSThemeNameKey(added) isEqualToString:TSThemeNameKey(removed)]) removed = nil;\n', ''),
    'the color updates change a theme Settings made meanwhile': (SUPPORT, '        if (TSBundledThemeNameIsUsersOwnInDirectory(theme, directory)) {', '        if (NO) {'),
    'the theme list takes the Lite theme in the record for the user\'s': (LIST, '    if ([key isEqualToString:@"litetheme"] || [key isEqualToString:@"darktheme"]) return NO;\n', ''),
    'the Lite theme in the record is the user\'s before a launch': (REPAIR, ' && !(own && TSLibraryThemeNamesContain(@[@"LiteTheme", @"DarkTheme"], name))', ''),
    'a failed action leaves the record changed': (STORE, '        if (!done) {\n            if (wrote', '        if (NO) {\n            if (wrote'),
    'Settings writes the record without waiting for a launch': (STORE, [
        ('    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:&coordinationError byAccessor:^(NSURL *fileURL) {\n        ran = YES;',
         '    (void)coordinator; ^(void (^accessor)(NSURL *)) { accessor(url); }(^(NSURL *fileURL) {\n        ran = YES;'),
        ('TSThemeWriteRecord(fileURL, record, kept, NULL);\n        }\n    }];\n    if (ran && recorded) {',
         'TSThemeWriteRecord(fileURL, record, kept, NULL);\n        }\n    });\n    if (ran && recorded) {')]),
    'the theme is made after the record is written': (STORE, [
        ('        recorded = YES;\n        NSError *failure = nil;\n        done = action(coordinator, &failure);\n        actionError = failure;\n        if (!done) {',
         '        recorded = YES;\n        if (NO) {'),
        ('    if (ran && recorded) {\n        if (!done', '    if (ran && recorded) {\n        NSError *failure = nil;\n        done = action(coordinator, &failure);\n        actionError = failure;\n        if (!done')]),
    'a launch writes the record without waiting for Settings': (SUPPORT, [
        ('    [coordinator coordinateWritingItemAtURL:recordURL options:NSFileCoordinatorWritingForReplacing error:NULL byAccessor:^(NSURL *url) {',
         '    (void)coordinator; ^(void (^accessor)(NSURL *)) { accessor(recordURL); }(^(NSURL *url) {'),
        ('        [data writeToURL:url options:NSDataWritingAtomic error:NULL];\n    }];', '        [data writeToURL:url options:NSDataWritingAtomic error:NULL];\n    });')]),
    'a launch that cannot list the folder decides': (SUPPORT, '    if (folder && [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory.path ?: @"" error:NULL] == nil)\n        return nil;\n', ''),
    'a changed Lite theme becomes the user\'s': (SUPPORT, ' || TSLibraryThemeNamesContain(TSReservedThemeNames(), name))', ')'),
    'a record that cannot even be looked at is taken as missing': (REPAIR, '    return !(TSLibraryErrorIsMissingFile(error) && TSLibraryPathIsMissing(url.path ?: @""));',
                                                                   '    return [NSFileManager.defaultManager attributesOfItemAtPath:url.path ?: @"" error:NULL] != nil;'),
    'Settings takes a record that cannot even be looked at as missing': (STORE, 'if (original == nil && !(TSThemeErrorIsMissingFile(readError) && TSThemeIsMissing(fileURL))) {',
                                                                        'if (original == nil && [NSFileManager.defaultManager attributesOfItemAtPath:fileURL.path ?: @"" error:NULL] != nil) {'),
    'the list takes a record that cannot even be looked at as missing': (LIST, [(' == nil && TSSettingsThemeErrorIsMissingFile(lookError) &&', ' == nil &&'),
                                                                               ('        return !(TSSettingsThemeErrorIsMissingFile(readError) && nothing);', '        return !nothing;')]),
    "Settings renames a theme of TeXShop's": (STORE, '            if (keeps(title)) {', '            if (NO) {'),
    "the theme list does not keep TeXShop's themes": (LIST, '        return list != nil && [list isBundledTitle:title];', '        return NO;'),
    "the color updates read a theme of the user's own first": (SUPPORT, [
        ('        if (TSBundledThemeNameIsUsersOwnInDirectory(theme, directory)) {\n            done = YES;\n            return;\n        }\n', ''),
        ('            if (![colors isKindOfClass:NSMutableDictionary.class])\n                return;\n            if (!TSApplyBundledThemeColorChanges(',
         '            if (![colors isKindOfClass:NSMutableDictionary.class])\n                return;\n            if (TSBundledThemeNameIsUsersOwnInDirectory(theme, directory)) {\n                done = YES;\n                return;\n            }\n            if (!TSApplyBundledThemeColorChanges(')]),
    'a theme that cannot be looked at counts as updated': (SUPPORT, '            if (!TSLibraryPathIsMissing(url.path ?: @"") && (TSBundledThemesRecordIsUnreadable(directory) || !TSBundledThemeNameIsUsersOwnInDirectory(theme, directory)))\n                written = NO;\n', ''),
    "a theme of the user's own that cannot be looked at holds up the color updates": (SUPPORT, ' && (TSBundledThemesRecordIsUnreadable(directory) || !TSBundledThemeNameIsUsersOwnInDirectory(theme, directory))', ''),
    'a link to a record that is not there is taken as missing': (REPAIR, '    return !(TSLibraryErrorIsMissingFile(error) && TSLibraryPathIsMissing(url.path ?: @""));', '    return !TSLibraryErrorIsMissingFile(error);'),
    'the list takes a link to a record that is not there as missing': (LIST, '        return !(TSSettingsThemeErrorIsMissingFile(readError) && nothing);', '        return !TSSettingsThemeErrorIsMissingFile(readError);'),
    "a name a launch has not sorted is TeXShop's": (REPAIR, '    return delivered != nil && !TSLibraryThemeNamesContain(delivered ?: @[], title);', '    return NO;'),
    "the list takes a name a launch has not sorted as TeXShop's": (LIST, '    return delivered != nil && !contains(delivered);', '    return NO;'),
    'the color updates are done in a folder that is not there': (SUPPORT, '    if (![NSFileManager.defaultManager fileExistsAtPath:directory.path ?: @"" isDirectory:&isDirectory] || !isDirectory || TSBundledThemesRecordIsUnreadable(directory))\n        return update;', '    if (TSBundledThemesRecordIsUnreadable(directory))\n        return update;'),
    'the color updates are done while the record cannot be read': (SUPPORT, ' || !isDirectory || TSBundledThemesRecordIsUnreadable(directory))\n        return update;', ' || !isDirectory)\n        return update;'),
    "a launch takes the name of the user's theme that cannot be looked at": (SUPPORT, ' || !TSLibraryPathIsMissing(target.path ?: @""))\n                continue;', ')\n                continue;'),
    'a folder reached through a link whose target is away has no files': (REPAIR, '    return TSLibraryFolderIsReached(path.stringByDeletingLastPathComponent);', '    return YES;'),
    'a folder that is a link whose target is away has no files': (REPAIR, '        if (lstat(current.fileSystemRepresentation, &info) == 0 || errno != ENOENT)\n            return NO;', ''),
    'a folder whose attributes cannot be read keeps its files': (REPAIR, '        if (errno == EACCES)\n            return YES;', ''),
    'a folder taken away keeps its files': (REPAIR, '        if ([up isEqualToString:current])\n            return NO;\n        current = up;', '        return NO;'),
    'the list takes a record in a folder that is away as missing': (LIST, ' &&\n            TSSettingsThemeFolderIsReached(directory.path ?: @"");', ';'),
    'the store keeps a record in a folder whose attributes cannot be read': (STORE, '        if (errno == EACCES) return YES;', ''),
    'Settings writes a record that is a link': (STORE, '            if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]]) {\n                recordError', '            if (NO) {\n                recordError'),
    'a record that is a link is read as one that can be': (REPAIR, '        if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]])\n            return YES;', ''),
    'the list reads a record that is a link': (LIST, '        if ([NSFileTypeSymbolicLink isEqual:found[NSFileType]]) return YES;', ''),
    'a missing default theme is replaced while the record cannot be read': (SUPPORT, 'BOOL known = !TSBundledThemesRecordIsUnreadable(TSLibraryThemesDirectory());', 'BOOL known = YES;'),
    'the launch leaves the names copied without a record unknown to Settings': (SUPPORT, '    TSThemeFileStore.namesCopiedWithoutRecord = TSThemesBeforeDelivery();\n', ''),
    'a launch does not write the record again when a copy failed and the lists are those before': (SUPPORT, '            unchanged = [lists isEqual:wroteBefore];', '            unchanged = unchanged || [lists isEqual:wroteBefore];'),
    "a launch copies a theme where the user's theme cannot be looked at": (SUPPORT, '            if (!TSLibraryPathIsMissing(target.path ?: @""))\n                continue;\n            [copying addObject:name];', '            [copying addObject:name];'),
    'a launch copies the themes while the record cannot be written': (SUPPORT, '            if (data == nil || ![data writeToURL:url options:NSDataWritingAtomic error:NULL])\n                return NO;', '            [data writeToURL:url options:NSDataWritingAtomic error:NULL];'),
    'the themes are copied before the record is written': (SUPPORT, ' && !beforeCopying(@{', ' && NO && !beforeCopying(@{'),
    'a record without the copied names is read as an empty list': (REPAIR, '        if (![value isKindOfClass:NSArray.class]) continue;\n', '        if (![value isKindOfClass:NSArray.class]) value = @[];\n'),
}

PROBE = r'''
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import "TSColorSupport.h"
#import "TSLibraryRepair.h"
#import "TSSettingsThemeList.h"
#import "TSThemeFileStore.h"
@interface Owner : NSObject <TSSettingsThemeListOwner>
@property (copy) NSString *editing;
@end
@implementation Owner
- (NSWindow *)themeListWindow { return nil; }
- (NSString *)editingThemeTitle { return self.editing; }
- (NSString *)lightThemeTitle { return nil; }
- (NSString *)darkThemeTitle { return nil; }
- (NSDictionary *)newThemeColors { return nil; }
- (void)themeListDidChooseTitle:(NSString *)title {}
- (void)themeListDidChangeTitle:(NSString *)oldTitle to:(NSString *)newTitle {}
- (void)themeListShowError:(NSString *)message {}
@end
static id list(const char *json) { return strcmp(json, "-") ? [NSJSONSerialization JSONObjectWithData:[@(json) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil; }
int main(int argc, const char **argv) {
    // Before anything is done: a run killed after this is not run again (run in the test).
    fputs("probe-started\n", stderr);
    @autoreleasepool {
        // As at launch (TSDeliverBundledThemesAtLaunch).
        TSThemeFileStore.namesCopiedWithoutRecord = TSThemesBeforeDelivery();
        NSString *command = @(argv[1]);
        if ([command isEqualToString:@"deliver"]) {
            NSDictionary *result = TSDeliverBundledThemes([NSURL fileURLWithPath:@(argv[2])], [NSURL fileURLWithPath:@(argv[3])], list(argv[4]), list(argv[5]), nil);
            printf("%s\n", result ? [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:NULL] encoding:NSUTF8StringEncoding].UTF8String : "null");
        } else if ([command isEqualToString:@"launch"]) {
            TSDeliverBundledThemesIntoDirectory([NSURL fileURLWithPath:@(argv[2])], [NSURL fileURLWithPath:@(argv[3])]);
        } else if ([command isEqualToString:@"launchfail"]) {
            // As a launch, with every copy of a theme failing ("copy"), or with the record written once only ("rewrite").
            BOOL copies = !strcmp(argv[4], "copy");
            Method write = class_getInstanceMethod(NSData.class, @selector(writeToURL:options:error:));
            BOOL (*original)(id, SEL, NSURL *, NSDataWritingOptions, NSError **) = (BOOL (*)(id, SEL, NSURL *, NSDataWritingOptions, NSError **))method_getImplementation(write);
            __block int recordWrites = 0;
            method_setImplementation(write, imp_implementationWithBlock(^BOOL(NSData *data, NSURL *url, NSDataWritingOptions options, NSError **error) {
                BOOL record = [url.lastPathComponent isEqualToString:@".BundledThemes.plist"];
                if (copies ? (options & NSDataWritingWithoutOverwriting) != 0 : (record && ++recordWrites > 1)) {
                    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
                    return NO;
                }
                return original(data, @selector(writeToURL:options:error:), url, options, error);
            }));
            TSDeliverBundledThemesIntoDirectory([NSURL fileURLWithPath:@(argv[2])], [NSURL fileURLWithPath:@(argv[3])]);
        } else if ([command isEqualToString:@"trash"]) {
            // Move to Trash in Settings, with the file removed instead of put in the Trash.
            method_setImplementation(class_getInstanceMethod(NSFileManager.class, @selector(trashItemAtURL:resultingItemURL:error:)),
                imp_implementationWithBlock(^BOOL(NSFileManager *manager, NSURL *url, NSURL **resulting, NSError **error) { return [manager removeItemAtURL:url error:error]; }));
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2])]];
            printf("%d\n", [store trashTitle:@(argv[3]) error:NULL]);
        } else if ([command isEqualToString:@"race"]) {
            // Another TeXShop writes the record for 0.6 seconds (adding "Held" to the names of the user's own) while this
            // one launches or adds a theme: how long that took, and the names of the user's own afterwards.
            NSURL *folder = [NSURL fileURLWithPath:@(argv[3])], *recordURL = [folder URLByAppendingPathComponent:@".BundledThemes.plist"];
            dispatch_semaphore_t holding = dispatch_semaphore_create(0);
            dispatch_group_t group = dispatch_group_create();
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:recordURL options:NSFileCoordinatorWritingForReplacing error:NULL byAccessor:^(NSURL *url) {
                    dispatch_semaphore_signal(holding);
                    [NSThread sleepForTimeInterval:0.6];
                    NSMutableDictionary *record = [[NSDictionary dictionaryWithContentsOfURL:url] mutableCopy];
                    record[@"UsersOwn"] = [record[@"UsersOwn"] arrayByAddingObject:@"Held"];
                    [record writeToURL:url atomically:YES];
                }];
            });
            dispatch_semaphore_wait(holding, DISPATCH_TIME_FOREVER);
            NSDate *start = [NSDate date];
            if (!strcmp(argv[4], "launch")) TSDeliverBundledThemesIntoDirectory([NSURL fileURLWithPath:@(argv[2])], folder);
            else [[[TSThemeFileStore alloc] initWithDirectory:folder] addColors:@{@"EditorText": @[@0.5, @0.25, @0.125, @1]} title:@(argv[4]) error:NULL];
            double took = -start.timeIntervalSinceNow;
            dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
            NSArray *own = [NSDictionary dictionaryWithContentsOfURL:recordURL][@"UsersOwn"];
            printf("%.2f %s\n", took, [own componentsJoinedByString:@"/"].UTF8String);
        } else if ([command isEqualToString:@"renamerace"]) {
            // A theme is renamed (argv[3] to argv[4]) while its file is written by another for 0.6 seconds, and a theme is
            // added under the new name meanwhile: whether the rename was done, the title added, and the names of the
            // user's own afterwards.
            NSURL *folder = [NSURL fileURLWithPath:@(argv[2])], *recordURL = [folder URLByAppendingPathComponent:@".BundledThemes.plist"];
            NSURL *themeURL = [[folder URLByAppendingPathComponent:@(argv[3])] URLByAppendingPathExtension:@"plist"];
            dispatch_semaphore_t holding = dispatch_semaphore_create(0);
            dispatch_group_t group = dispatch_group_create();
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:themeURL options:0 error:NULL byAccessor:^(NSURL *url) {
                    dispatch_semaphore_signal(holding);
                    [NSThread sleepForTimeInterval:0.6];
                }];
            });
            dispatch_semaphore_wait(holding, DISPATCH_TIME_FOREVER);
            __block BOOL renamed = NO;
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                renamed = [[[TSThemeFileStore alloc] initWithDirectory:folder] renameTitle:@(argv[3]) to:@(argv[4]) error:NULL];
            });
            [NSThread sleepForTimeInterval:0.2];
            NSString *added = [[[TSThemeFileStore alloc] initWithDirectory:folder] addColors:@{@"EditorText": @[@0.5, @0.25, @0.125, @1]} title:@(argv[4]) error:NULL];
            dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
            NSArray *own = [NSDictionary dictionaryWithContentsOfURL:recordURL][@"UsersOwn"];
            printf("%d %s %s\n", renamed, (added ?: @"-").UTF8String, [own componentsJoinedByString:@"/"].UTF8String);
        } else if ([command isEqualToString:@"renamewait"]) {
            // A theme is renamed (argv[3] to argv[4]) while the file under the new name is written by another for 0.6
            // seconds: whether each name is the user's while the rename waits, whether it was done, and the names of the
            // user's own afterwards.
            NSURL *folder = [NSURL fileURLWithPath:@(argv[2])], *recordURL = [folder URLByAppendingPathComponent:@".BundledThemes.plist"];
            NSURL *targetURL = [[folder URLByAppendingPathComponent:@(argv[4])] URLByAppendingPathExtension:@"plist"];
            dispatch_semaphore_t holding = dispatch_semaphore_create(0);
            dispatch_group_t group = dispatch_group_create();
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:targetURL options:0 error:NULL byAccessor:^(NSURL *url) {
                    dispatch_semaphore_signal(holding);
                    [NSThread sleepForTimeInterval:0.6];
                }];
            });
            dispatch_semaphore_wait(holding, DISPATCH_TIME_FOREVER);
            __block BOOL renamed = NO;
            dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                renamed = [[[TSThemeFileStore alloc] initWithDirectory:folder] renameTitle:@(argv[3]) to:@(argv[4]) error:NULL];
            });
            [NSThread sleepForTimeInterval:0.2];
            BOOL oldOwn = TSBundledThemeNameIsUsersOwnInDirectory(@(argv[3]), folder), newOwn = TSBundledThemeNameIsUsersOwnInDirectory(@(argv[4]), folder);
            dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
            NSArray *own = [NSDictionary dictionaryWithContentsOfURL:recordURL][@"UsersOwn"];
            printf("%d %d %d %s\n", oldOwn, newOwn, renamed, [own componentsJoinedByString:@"/"].UTF8String);
        } else if ([command isEqualToString:@"gone"]) {
            NSURL *folder = [NSURL fileURLWithPath:@(argv[2])];
            printf("%d\n", !TSBundledThemesRecordIsUnreadable(folder) && TSLibraryPathIsMissing([folder URLByAppendingPathComponent:[@(argv[3]) stringByAppendingPathExtension:@"plist"]].path));
        } else if ([command isEqualToString:@"owns"]) {
            printf("%d\n", TSBundledThemeNameIsUsersOwnInDirectory(@(argv[3]), [NSURL fileURLWithPath:@(argv[2])]));
        } else if ([command isEqualToString:@"update"]) {
            NSInteger done = [[TSColorSupport sharedInstance] updateBundledThemeColorsInDirectory:[NSURL fileURLWithPath:@(argv[2])] after:atol(argv[3]) skipping:list(argv[4])];
            printf("%ld\n", (long)done);
        } else if ([command isEqualToString:@"listed"]) {
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:[Owner new] text:^NSString *(NSString *key) { return key; }];
            printf("%d %d\n", [themes isBundledTitle:@(argv[4])], (int)store.titles.count);
        } else if ([command isEqualToString:@"import"]) {
            // As Settings › Themes imports a file: through the theme list.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:[Owner new] text:^NSString *(NSString *key) { return key; }];
            printf("%s\n", [[themes importURLs:@[[NSURL fileURLWithPath:@(argv[4])]]] componentsJoinedByString:@"/"].UTF8String);
        } else if ([command isEqualToString:@"add"]) {
            // As New Theme and Duplicate add a theme under a name.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2])]];
            printf("%s\n", ([store addColors:@{@"EditorText": @[@0.5, @0.25, @0.125, @1]} title:@(argv[3]) error:NULL] ?: @"").UTF8String);
        } else if ([command isEqualToString:@"rename"]) {
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2])]];
            printf("%d\n", [store renameTitle:@(argv[3]) to:@(argv[4]) error:NULL]);
        } else if ([command isEqualToString:@"kept"]) {
            // Through the theme list's store, a theme is renamed (argv[4] to argv[5]) and another moved to the Trash
            // (argv[6], removed instead): whether each was done. With "unreadable", the list is made while the record
            // cannot be read, and whether it took argv[4] for TeXShop's then is printed first.
            method_setImplementation(class_getInstanceMethod(NSFileManager.class, @selector(trashItemAtURL:resultingItemURL:error:)),
                imp_implementationWithBlock(^BOOL(NSFileManager *manager, NSURL *url, NSURL **resulting, NSError **error) { return [manager removeItemAtURL:url error:error]; }));
            NSURL *folder = [NSURL fileURLWithPath:@(argv[3])];
            const char *recordPath = [folder URLByAppendingPathComponent:@".BundledThemes.plist"].fileSystemRepresentation;
            BOOL unreadable = argc > 7 && !strcmp(argv[7], "unreadable");
            if (unreadable) chmod(recordPath, 0);
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:folder];
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:[Owner new] text:^NSString *(NSString *key) { return key; }];
            if (unreadable) {
                printf("%d ", [themes isBundledTitle:@(argv[4])]);
                chmod(recordPath, 0644);
            }
            BOOL renamed = [store renameTitle:@(argv[4]) to:@(argv[5]) error:NULL];
            printf("%d%d\n", renamed, [store trashTitle:@(argv[6]) error:NULL]);
        } else if ([command isEqualToString:@"actions"]) {
            // The selected theme in the list: TeXShop's, changed, what the actions menu offers (Rename, Move to
            // Trash, Restore) and the − button. With "restore", Restore is chosen first.
            TSThemeFileStore *store = [[TSThemeFileStore alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[3])]];
            Owner *owner = [Owner new];
            owner.editing = @(argv[4]);
            TSSettingsThemeList *themes = [[TSSettingsThemeList alloc] initWithStore:store bundledDirectory:[NSURL fileURLWithPath:@(argv[2])] owner:owner text:^NSString *(NSString *key) { return key; }];
            [themes reload];
            if (themes.tableView.selectedRow < 0 || ![themes.titles[(NSUInteger)themes.tableView.selectedRow] isEqualToString:@(argv[4])]) {
                printf("not listed\n");
                return 0;
            }
            if (argc > 5 && !strcmp(argv[5], "restore")) [themes restoreTheme:nil];
            BOOL (^offers)(SEL) = ^BOOL(SEL action) { return [(id<NSMenuItemValidation>)themes validateMenuItem:[[NSMenuItem alloc] initWithTitle:@"" action:action keyEquivalent:@""]]; };
            printf("%d %d %d %d %d %d\n", [themes isBundledTitle:@(argv[4])], [themes isChangedTitle:@(argv[4])], offers(@selector(renameTheme:)), offers(@selector(deleteTheme:)),
                   offers(@selector(restoreTheme:)), themes.removeButton.enabled);
        }
    }
    return 0;
}
'''

RECORD = '.BundledThemes.plist'


def build(text, tmp):
    src = tmp / 'src'
    for path, source in text.items():
        target = src / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source, encoding='utf-8')
    (tmp / 'probe.m').write_text(PROBE)
    files = [src / SUPPORT, src / REPAIR, src / LIST, ROOT / 'Sources/Settings/TSThemeFileStore.m',
             ROOT / 'Sources/Windows/TSListBottomBar.m', ROOT / 'Sources/App/globals.m',
             ROOT / 'Sources/Settings/TSSettingsThemePreview.m', *theme_preview_sources(ROOT)]
    files = [src / STORE if f == ROOT / STORE else f for f in files]
    includes = ['-I', str(src / 'Sources/Editor'), '-I', str(src / 'Sources/App'), '-I', str(src / 'Sources/Settings'), *include_args(ROOT)]
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', *includes, str(tmp / 'probe.m'), *map(str, files),
                    '-o', str(tmp / 'theme-delivery-probe')], check=True)
    return tmp / 'theme-delivery-probe'


class ProbeKilled(Exception):
    """The system ended a run of the probe with SIGKILL after it began (seen on this machine, with nothing in the log)."""


def run(probe, *args):
    """Runs the probe. A run the system ends with SIGKILL before the probe has begun is run again, twice at most: nothing
    was done. One killed after it began is never taken as a result: the whole check starts again (checked)."""
    for attempt in range(3):
        done = subprocess.run([str(probe), *map(str, args)], capture_output=True, text=True)
        if done.returncode != -9:
            break
        if 'probe-started' in done.stderr:
            raise ProbeKilled(args[0])
        print(f'note: the probe was killed, run again: {args[0]}', file=sys.stderr)
    return done


def call(probe, *args):
    done = run(probe, *args)
    done.check_returncode()
    return done.stdout.strip()


def record(folder, delivered, own):
    (folder / RECORD).write_bytes(plistlib.dumps({'Delivered': delivered, 'UsersOwn': own}))


def deliver(probe, bundled, folder, delivered, own):
    j = lambda v: '-' if v is None else json.dumps(v)
    result = json.loads(call(probe, 'deliver', bundled, folder, j(delivered), j(own)))
    return result['Delivered'], result['UsersOwn']


def files(folder):
    return {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in sorted(folder.glob('*'))}


def make_bundle(folder, names=None):
    """TeXShop's themes and the made-up new ones (or only the new ones named) in folder."""
    if names is None:
        shutil.copytree(THEMES, folder)
    else:
        folder.mkdir()
    for name, base in NEW.items():
        if names is None or name in names:
            theme = plistlib.loads((THEMES / f'{base}.plist').read_bytes()); theme['Title'] = name
            (folder / f'{name}.plist').write_bytes(plistlib.dumps(theme))
    return folder


def delivery_problems(probe, tmp):
    problems = []
    bundled = make_bundle(tmp / 'bundled')
    names = sorted(p.stem for p in bundled.glob('*.plist'))
    same = lambda a, b: sorted(a, key=str.lower) == sorted(b, key=str.lower)

    # A folder made with all of TeXShop's themes.
    folder = tmp / 'new'; shutil.copytree(bundled, folder); before = files(folder)
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(sent, names) or own or files(folder) != before:
        problems.append(f'a folder with all themes: {sent} {own}')

    # A folder of an earlier version: changed and removed themes stay so; the new ones are copied.
    folder = tmp / 'earlier'; folder.mkdir()
    for n in OLD:
        if n != 'Dracula':
            shutil.copy(THEMES / f'{n}.plist', folder)
    lite = plistlib.loads((folder / 'LiteTheme.plist').read_bytes()); lite['EditorText'] = [0.1, 0.2, 0.3, 1]
    (folder / 'LiteTheme.plist').write_bytes(plistlib.dumps(lite)); changed = (folder / 'LiteTheme.plist').read_bytes()
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(sent, names) or own:
        problems.append(f'an earlier folder: lists {sent} {own}')
    if (folder / 'Dracula.plist').exists():
        problems.append('an earlier folder: a removed theme is brought back')
    if (folder / 'LiteTheme.plist').read_bytes() != changed:
        problems.append('an earlier folder: a changed theme is replaced')
    for n in NEW:
        if not (folder / f'{n}.plist').exists() or (folder / f'{n}.plist').read_bytes() != (bundled / f'{n}.plist').read_bytes():
            problems.append(f'an earlier folder: {n} is not copied as it is')

    # Themes of the user's own with names of new ones.
    folder = tmp / 'own'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    mine = plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]})
    (folder / 'added.plist').write_bytes(mine); (folder / 'Extra.plist').write_bytes(mine)
    sent, own = deliver(probe, bundled, folder, None, None)
    if not same(own, ['Added', 'Extra']) or 'Added' in sent or 'Extra' in sent:
        problems.append(f"themes of the user's own: lists {sent} {own}")
    if (folder / 'added.plist').read_bytes() != mine or (folder / 'Extra.plist').read_bytes() != mine:
        problems.append("themes of the user's own are replaced")
    if len(list(folder.glob('*.plist'))) != len(names):
        problems.append(f"themes of the user's own: {len(list(folder.glob('*.plist')))} files for {len(names)} themes")

    # A second run changes nothing.
    before = files(folder)
    again = deliver(probe, bundled, folder, sent, own)
    if again != (sent, own) or files(folder) != before:
        problems.append(f'a second run changes something: {again}')
    # A copied theme the user removed stays removed; a name the user's theme left is TeXShop's again.
    (folder / 'Added (Dark).plist').unlink(); (folder / 'Extra.plist').unlink()
    sent2, own2 = deliver(probe, bundled, folder, sent, own)
    if (folder / 'Added (Dark).plist').exists():
        problems.append('a removed copy is brought back')
    if not (folder / 'Extra.plist').exists() or (folder / 'Extra.plist').read_bytes() != (bundled / 'Extra.plist').read_bytes():
        problems.append("TeXShop's theme is not copied when the user's theme of that name is gone")
    if not same(own2, ['Added']) or 'Extra' not in sent2:
        problems.append(f"a name the user's theme left: lists {sent2} {own2}")

    # A folder that cannot be written, then can.
    folder = tmp / 'locked'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    os.chmod(folder, 0o555)
    try:
        sent, own = deliver(probe, bundled, folder, None, None)
    finally:
        os.chmod(folder, 0o755)
    if any(n in sent for n in NEW) or own:
        problems.append(f'a folder that cannot be written: lists {sent} {own}')
    sent, own = deliver(probe, bundled, folder, sent, own)
    if not same(sent, names) or not all((folder / f'{n}.plist').exists() for n in NEW):
        problems.append('the themes are not copied once the folder can be written')

    # A folder that is not there is not made.
    deliver(probe, bundled, tmp / 'missing', None, None)
    if (tmp / 'missing').exists():
        problems.append('a missing folder is made')
    return problems


def names_problems(probe, tmp):
    problems = []
    folder = tmp / 'owns'; folder.mkdir()
    if call(probe, 'owns', folder, 'Added') != '0':
        problems.append("a folder without a record has names of the user's own")
    record(folder, ['Extra'], ['Added'])
    if call(probe, 'owns', folder, 'ADDED') != '1' or call(probe, 'owns', folder, 'Extra') != '0':
        problems.append("TSBundledThemeNameIsUsersOwnInDirectory does not read the names of the user's own from the record")
    # A name in neither list (not sorted by a launch yet) is not taken as TeXShop's; without a Delivered list it is.
    if call(probe, 'owns', folder, 'Other') != '1':
        problems.append("a name a launch has not sorted is taken as TeXShop's")
    (folder / RECORD).write_bytes(plistlib.dumps({'UsersOwn': ['Added']}))
    if call(probe, 'owns', folder, 'Other') != '0':
        problems.append("a name of a record without a Delivered list is taken as the user's")
    # The color updates leave a theme of the user's own alone.
    old = subprocess.run(['git', 'show', '8b9db011:Resources/TeXShop/Themes/LiteTheme.plist'], cwd=ROOT, capture_output=True, check=True).stdout
    for skip, expect in ((['litetheme'], True), ([], False)):
        folder = tmp / f'update-{len(skip)}'; folder.mkdir()
        (folder / 'LiteTheme.plist').write_bytes(old)
        call(probe, 'update', folder, 1, json.dumps(skip))
        if ((folder / 'LiteTheme.plist').read_bytes() == old) != expect:
            problems.append(f'the color update with {skip} skipped: kept {not expect}')
    # The theme list.
    bundled = make_bundle(tmp / 'list-bundled', ['Added'])
    folder = tmp / 'list'; folder.mkdir(); (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': [0, 0, 0, 1]}))
    if call(probe, 'listed', bundled, folder, 'Added') != '1 1':
        problems.append("the theme list does not take TeXShop's theme as TeXShop's")
    record(folder, [], ['added'])
    if call(probe, 'listed', bundled, folder, 'Added') != '0 1':
        problems.append("the theme list takes the user's theme for TeXShop's, or lists the record")
    return problems


def record_problems(probe, tmp):
    """The record goes with the folder: settings reset or a folder moved keep an edited copy of a new theme TeXShop's."""
    problems = []
    bundled = make_bundle(tmp / 'record-bundled')
    folder = tmp / 'record'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    sent, own = deliver(probe, bundled, folder, None, None)
    record(folder, sent, own)
    added = plistlib.loads((folder / 'Added.plist').read_bytes()); added['EditorBackground'] = [0.2, 0.2, 0.2, 1]
    (folder / 'Added.plist').write_bytes(plistlib.dumps(added))
    moved = tmp / 'record-moved'; shutil.copytree(folder, moved)
    saved = plistlib.loads((moved / RECORD).read_bytes())
    sent2, own2 = deliver(probe, bundled, moved, saved['Delivered'], saved['UsersOwn'])
    if own2 or 'Added' not in sent2:
        problems.append(f'an edited copy of a new theme in a moved folder with its record: {own2}')
    return problems


def launch(probe, bundled, folder):
    """As a launch (TSDeliverBundledThemesIntoDirectory): the themes copied, the record read and written. The lists."""
    call(probe, 'launch', bundled, folder)
    saved = plistlib.loads((folder / RECORD).read_bytes()) if (folder / RECORD).exists() else {}
    return saved.get('Delivered'), saved.get('UsersOwn')


def reuse_problems(probe, tmp):
    """A theme made in Settings under the name of one of TeXShop's themes that was removed is the user's own."""
    problems = []
    bundled = make_bundle(tmp / 'reuse-bundled')
    has = lambda names, n: n.lower() in [o.lower() for o in names or []]
    colors = [0.25, 0.5, 0.75, 1]
    incoming = tmp / 'reuse-incoming'; incoming.mkdir()
    for n in ('Added', 'DRACULA', 'Dracula', 'LiteTheme', 'Mine'):
        (incoming / f'{n}.plist').write_bytes(plistlib.dumps({'Title': 'elsewhere', 'EditorText': colors}))
    TEXSHOPS, CHANGED, USERS = '1 0 0 0 0 0', '1 1 0 0 1 0', '0 0 1 1 0 1'
    removed = ['Dracula', 'Added', 'Extra', 'Added (Dark)', 'LiteTheme', 'GLG-Lite', 'Manteuffel', 'SolarizedLite']

    def setup(name):
        """A folder of an earlier version after a launch, with some of TeXShop's themes removed and another launch."""
        folder = tmp / name; folder.mkdir()
        for n in OLD:
            shutil.copy(THEMES / f'{n}.plist', folder)
        launch(probe, bundled, folder)
        for n in removed:
            (folder / f'{n}.plist').unlink()
        launch(probe, bundled, folder)
        return folder

    folder = setup('reuse')
    def saved(f=folder):
        """The record of the folder; empty lists when it is missing or cannot be read (a mutation may leave it so)."""
        try:
            return {'Delivered': [], 'UsersOwn': [], **plistlib.loads((f / RECORD).read_bytes())}
        except (OSError, plistlib.InvalidFileException):
            return {'Delivered': [], 'UsersOwn': [], 'missing': True}
    if saved()['UsersOwn'] or any((folder / f'{n}.plist').exists() for n in removed) or not all(has(saved()['Delivered'], n) for n in removed):
        problems.append(f'removed copies: brought back, or record {saved()}')

    def state(name, *more, f=None):
        """What the list has for the theme, or 'not listed'."""
        return call(probe, 'actions', bundled, f or folder, name, *more)

    # Imported through the theme list, added (New Theme, Duplicate) and renamed, in another case too.
    made = {'Added': call(probe, 'import', bundled, folder, incoming / 'Added.plist'),
            'DRACULA': call(probe, 'import', bundled, folder, incoming / 'DRACULA.plist'),
            'Extra': call(probe, 'add', folder, 'Extra'),
            'Mine': call(probe, 'import', bundled, folder, incoming / 'Mine.plist')}
    if any(title != n for n, title in made.items()):
        problems.append(f'a free name is not given as it is: {made}')
    if call(probe, 'rename', folder, 'Mine', 'ADDED (dark)') != '1':
        problems.append("a theme is not renamed to a name TeXShop's theme left")
    mine = ['Added', 'DRACULA', 'Extra', 'ADDED (dark)']
    if plistlib.loads((folder / 'Added.plist').read_bytes()).get('EditorText') != colors:
        problems.append('an imported theme does not keep its colors')

    def users_problems(when, names=mine):
        found = []
        for n in names:
            if not has(saved()['UsersOwn'], n) or not has(saved()['Delivered'], n):
                found.append(f"{when}: the record has {n} not as the user's and as copied: {saved()['UsersOwn']}")
            if state(n) != USERS:
                found.append(f"{when}: {n} is not listed as the user's own (Rename and Move to Trash, no Restore): {state(n)}")
        return found
    problems += users_problems('made under a name left')
    if has(saved()['UsersOwn'], 'Mine'):
        problems.append("a renamed theme's old name, which TeXShop never had, is in the record")
    before = files(folder)
    if state('Added', 'restore') != USERS or files(folder) != before:
        problems.append("Restore changes a theme of the user's own")
    for when in ('at the next launch', 'at the launch after it'):
        launch(probe, bundled, folder)
        if files(folder) != before:
            problems.append(f"{when}: the themes or the record change")
        problems += users_problems(when)
    if state('SolarizedDark') != TEXSHOPS:
        problems.append(f"a theme of TeXShop's is not listed as TeXShop's: {state('SolarizedDark')}")
    # A name TeXShop never had changes no record; the Lite and Dark themes stay TeXShop's.
    if call(probe, 'import', bundled, folder, incoming / 'Mine.plist') != 'Mine' or (folder / RECORD).read_bytes() != before[RECORD][0] or state('Mine') != USERS:
        problems.append("a theme under a name of its own changes the record, or is not the user's")
    if call(probe, 'import', bundled, folder, incoming / 'LiteTheme.plist') != 'LiteTheme' or has(saved()['UsersOwn'], 'LiteTheme') or state('LiteTheme') != CHANGED:
        problems.append(f"a theme made under the name of the Lite theme is not TeXShop's: {state('LiteTheme')}")

    # Files put into the folder elsewhere under names that were copied are TeXShop's themes; the color updates of
    # TeXShop's themes change them, and not a theme of the user's own.
    old = lambda n: subprocess.run(['git', 'show', f'8b9db011:Resources/TeXShop/Themes/{n}.plist'], cwd=ROOT, capture_output=True, check=True).stdout
    (folder / 'GLG-Lite.plist').write_bytes(old('GLG-Lite'))
    shutil.copy(bundled / 'Manteuffel.plist', folder)
    launch(probe, bundled, folder)
    if has(saved()['UsersOwn'], 'GLG-Lite') or has(saved()['UsersOwn'], 'Manteuffel') or state('GLG-Lite') != CHANGED or state('Manteuffel') != TEXSHOPS:
        problems.append(f"a file put into the folder under a name that was copied: {state('GLG-Lite')}, {state('Manteuffel')}, {saved()['UsersOwn']}")
    (folder / 'DRACULA.plist').write_bytes(old('Dracula'))
    call(probe, 'update', folder, 0, json.dumps(saved()['UsersOwn']))
    if (folder / 'GLG-Lite.plist').read_bytes() == old('GLG-Lite') or (folder / 'DRACULA.plist').read_bytes() != old('Dracula'):
        problems.append("the color updates leave a file put into the folder as it is, or change a theme of the user's own")
    (folder / 'GLG-Lite.plist').write_bytes(old('GLG-Lite'))
    if state('GLG-Lite', 'restore') != TEXSHOPS:
        problems.append("Restore does not give a file put into the folder TeXShop's colors")

    # Removed elsewhere, the theme leaves its name the user's: TeXShop's is not brought back, also not by the repair of
    # a default theme (TSBundledThemePath takes the name as the user's).
    (folder / 'DRACULA.plist').unlink()
    launch(probe, bundled, folder)
    if not has(saved()['UsersOwn'], 'Dracula') or (folder / 'Dracula.plist').exists() or call(probe, 'owns', folder, 'Dracula') != '1':
        problems.append(f"the user's theme removed elsewhere gives its name to TeXShop's: {saved()['UsersOwn']}")
    # Renamed (not in case only) or moved to the Trash in Settings, the theme gives the name up; TeXShop's theme is not
    # brought back, and a file put there elsewhere afterwards is TeXShop's.
    if call(probe, 'rename', folder, 'Added', 'added') != '1' or not has(saved()['UsersOwn'], 'Added') or state('added') != USERS:
        problems.append("a rename in case only gives the name up")
    if call(probe, 'rename', folder, 'added', 'Renamed') != '1' or has(saved()['UsersOwn'], 'Added') or call(probe, 'trash', folder, 'Extra') != '1' or has(saved()['UsersOwn'], 'Extra'):
        problems.append(f"a theme renamed or moved to the Trash in Settings keeps its name the user's: {saved()['UsersOwn']}")
    launch(probe, bundled, folder)
    if (folder / 'Added.plist').exists() or (folder / 'Extra.plist').exists() or not has(saved()['Delivered'], 'Added'):
        problems.append("TeXShop's theme is brought back after the user's was renamed or moved to the Trash")
    shutil.copy(bundled / 'Extra.plist', folder)
    if state('Extra') != TEXSHOPS:
        problems.append(f"a file put where the user's theme was moved to the Trash is not TeXShop's: {state('Extra')}")

    # A record that cannot be written: the theme is not made.
    folder = setup('reuse-locked'); kept = (folder / RECORD).read_bytes()
    os.chflags(folder / RECORD, stat.UF_IMMUTABLE)
    try:
        imported = call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
        renamed = call(probe, 'add', folder, 'Mine') + call(probe, 'rename', folder, 'Mine', 'Dracula')
    finally:
        os.chflags(folder / RECORD, 0)
    if imported or (folder / 'Dracula.plist').exists() or renamed != 'Mine0' or (folder / RECORD).read_bytes() != kept:
        problems.append(f'a theme is made under a name TeXShop\'s theme left though the record cannot be written: {imported!r} {renamed!r}')
    # A record that cannot be understood is held as one that cannot be read: it is not written over (Settings makes no
    # theme, a launch leaves it), no name but the Lite and Dark themes is TeXShop's, and the color updates wait.
    good = (folder / RECORD).read_bytes()
    (folder / RECORD).write_bytes(b'<?xml version="1.0"?><plist version="1.0"><dict><key>Delivered</key><array>')
    broken = (folder / RECORD).read_bytes()
    made = call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
    call(probe, 'launch', bundled, folder)
    held = [call(probe, 'owns', folder, 'SolarizedDark'), call(probe, 'owns', folder, 'LiteTheme'), call(probe, 'listed', bundled, folder, 'SolarizedDark').split(' ')[0], call(probe, 'update', folder, '0', '[]')]
    if made or (folder / 'Dracula.plist').exists() or (folder / RECORD).read_bytes() != broken or held != ['1', '0', '0', '0']:
        problems.append(f"a record that cannot be understood is written over or read as empty: {made!r} {held}")
    (folder / RECORD).write_bytes(good)
    if call(probe, 'import', bundled, folder, incoming / 'Dracula.plist') != 'Dracula' or state('Dracula', f=folder) != USERS:
        problems.append(f"a theme made once the record can be understood again is not the user's: {state('Dracula', f=folder)}")
    # A record that cannot be written keeps a theme's old name from being given up: the rename or move does not happen.
    kept = (folder / RECORD).read_bytes()
    os.chflags(folder / RECORD, stat.UF_IMMUTABLE)
    try:
        given = call(probe, 'rename', folder, 'Dracula', 'Reading') + call(probe, 'trash', folder, 'Dracula')
    finally:
        os.chflags(folder / RECORD, 0)
    if given != '00' or not (folder / 'Dracula.plist').exists() or (folder / 'Reading.plist').exists() or (folder / RECORD).read_bytes() != kept:
        problems.append(f"a theme is renamed or moved to the Trash though its old name cannot be given up: {given}")
    launch(probe, bundled, folder)
    if state('Dracula', f=folder) != USERS:
        problems.append(f"after a launch, the theme made while the record could not be read is not the user's: {state('Dracula', f=folder)}")

    # Settings and a launch wait for each other's writing of the record.
    folder = setup('reuse-race')
    took, own = call(probe, 'race', bundled, folder, 'Dracula').split(' ', 1)
    if float(took) < 0.5 or not has(own.split('/'), 'Dracula') or not has(own.split('/'), 'Held'):
        problems.append(f'Settings does not wait for the record being written by a launch: {took} {own}')
    (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors}))
    record(folder, [n for n in saved(folder)['Delivered'] if n.lower() != 'added'], saved(folder)['UsersOwn'])
    took, own = call(probe, 'race', bundled, folder, 'launch').split(' ', 1)
    if float(took) < 0.5 or not has(own.split('/'), 'Held') or not has(own.split('/'), 'Added'):
        problems.append(f'a launch does not wait for the record being written by Settings: {took} {own}')

    # A rename or a move to the Trash that fails leaves the record as it was; a theme added meanwhile under the new name
    # (it waits for the rename) is the user's.
    folder = setup('reuse-failed')
    call(probe, 'add', folder, 'Mine'); kept = (folder / RECORD).read_bytes()
    os.chflags(folder / 'Mine.plist', stat.UF_IMMUTABLE)
    try:
        renamed = call(probe, 'rename', folder, 'Mine', 'Dracula')
        unchanged = (folder / RECORD).read_bytes() == kept
        raced = call(probe, 'renamerace', folder, 'Mine', 'Dracula')
    finally:
        os.chflags(folder / 'Mine.plist', 0)
    if renamed != '0' or not unchanged:
        problems.append(f"a rename that fails changes the record: {renamed} {saved(folder)}")
    done, added, own = (raced.split(' ', 2) + ['', ''])[:3]
    if done != '0' or added != 'Dracula' or not has(own.split('/'), 'Dracula') or state('Dracula', f=folder) != USERS:
        problems.append(f"a theme added while a rename to its name fails is not the user's: {raced} {state('Dracula', f=folder)}")
    os.chflags(folder / 'Dracula.plist', stat.UF_IMMUTABLE)
    try:
        trashed = call(probe, 'trash', folder, 'Dracula')
    finally:
        os.chflags(folder / 'Dracula.plist', 0)
    if trashed != '0' or not has(saved(folder)['UsersOwn'], 'Dracula'):
        problems.append(f"a move to the Trash that fails gives the name up: {trashed} {saved(folder)['UsersOwn']}")

    # While a rename waits, the old name stays the user's; it is given up once the theme is renamed.
    folder = setup('reuse-wait')
    call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
    during_old, during_new, done, *own = call(probe, 'renamewait', folder, 'Dracula', 'GLG-Lite').split(' ')
    if (during_old, during_new, done) != ('1', '1', '1') or has(own[0].split('/') if own else [], 'Dracula') or not has(own[0].split('/') if own else [], 'GLG-Lite') or state('Dracula', f=folder) != 'not listed':
        problems.append(f"the old name is given up before the theme is renamed: {during_old} {during_new} {done} {own}")

    # A theme Settings made under the name is left alone by the color updates, also when the names of the user's own
    # were read before it was made.
    folder = setup('reuse-update')
    older = tmp / 'reuse-update-incoming'; older.mkdir()
    (older / 'Dracula.plist').write_bytes(old('Dracula'))
    if call(probe, 'import', bundled, folder, older / 'Dracula.plist') != 'Dracula':
        problems.append('the Dracula of an earlier version cannot be imported')
    before = (folder / 'Dracula.plist').read_bytes()
    call(probe, 'update', folder, '0', '[]')
    if (folder / 'Dracula.plist').read_bytes() != before:
        problems.append("the color updates change a theme Settings made under a name TeXShop's theme left")

    # A record that is there but cannot be read: Settings makes nothing, and a launch leaves it alone.
    folder = setup('reuse-unreadable'); kept = (folder / RECORD).read_bytes()
    call(probe, 'import', bundled, folder, incoming / 'Mine.plist'); call(probe, 'rename', folder, 'Mine', 'Dracula')
    kept = (folder / RECORD).read_bytes()
    os.chmod(folder / RECORD, 0)
    try:
        imported = call(probe, 'import', bundled, folder, incoming / 'Added.plist')
        call(probe, 'launch', bundled, folder)
    finally:
        os.chmod(folder / RECORD, 0o644)
    if imported or (folder / 'Added.plist').exists() or (folder / RECORD).read_bytes() != kept or state('Dracula', f=folder) != USERS:
        problems.append(f"a record that cannot be read is replaced: {imported!r} {saved(folder)}")
    # Meanwhile no name but the Lite and Dark themes' is taken as TeXShop's: the list offers no Restore, the repair at
    # launch takes no theme of TeXShop's for it, and the color updates wait for the next launch.
    (folder / 'Dracula.plist').write_bytes(old('Dracula')); before = (folder / 'Dracula.plist').read_bytes()
    os.chmod(folder / RECORD, 0)
    try:
        listed, owns = state('Dracula', 'restore', f=folder), [call(probe, 'owns', folder, n) for n in ('Dracula', 'GLG-Lite', 'LiteTheme')]
        updated = call(probe, 'update', folder, '0', '[]')
    finally:
        os.chmod(folder / RECORD, 0o644)
    if listed != USERS or owns != ['1', '1', '0'] or updated != '0' or (folder / 'Dracula.plist').read_bytes() != before:
        problems.append(f"while the record cannot be read, a theme is taken as TeXShop's: {listed} {owns} {updated}")

    # So also while the record cannot even be looked at (its attributes cannot be read either).
    folder = setup('reuse-hidden')
    call(probe, 'import', bundled, folder, incoming / 'Mine.plist'); call(probe, 'rename', folder, 'Mine', 'Dracula')
    (folder / 'Dracula.plist').write_bytes(old('Dracula')); before = (folder / 'Dracula.plist').read_bytes(); kept = (folder / RECORD).read_bytes()
    subprocess.run(['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny read,readattr,readextattr,readsecurity', str(folder / RECORD)], check=True)
    try:
        hidden = subprocess.run(['stat', str(folder / RECORD)], capture_output=True).returncode != 0
        listed, owns = state('Dracula', 'restore', f=folder), [call(probe, 'owns', folder, n) for n in ('Dracula', 'GLG-Lite', 'LiteTheme')]
        updated = call(probe, 'update', folder, '0', '[]')
        # A name of TeXShop's theme (which needs the record written) and one that TeXShop never had (which does not).
        imported = call(probe, 'import', bundled, folder, incoming / 'Added.plist') + call(probe, 'import', bundled, folder, incoming / 'Mine.plist')
        call(probe, 'launch', bundled, folder)
    finally:
        subprocess.run(['chmod', '-N', str(folder / RECORD)], check=True)
    if not hidden or listed != USERS or owns != ['1', '1', '0'] or updated != '0' or imported or (folder / 'Dracula.plist').read_bytes() != before or (folder / RECORD).read_bytes() != kept:
        problems.append(f"while the record cannot even be looked at, it is taken as missing: {hidden} {listed} {owns} {updated} {imported!r}")

    # So also while the record is a link to a record that is not there now: nothing is decided, and the link is kept.
    folder = setup('reuse-link')
    call(probe, 'import', bundled, folder, incoming / 'Mine.plist'); call(probe, 'rename', folder, 'Mine', 'Dracula')
    (folder / 'Dracula.plist').write_bytes(old('Dracula')); before = (folder / 'Dracula.plist').read_bytes()
    target = tmp / 'reuse-link-record.plist'; (folder / RECORD).rename(target); (folder / RECORD).symlink_to(target)
    target.rename(tmp / 'reuse-link-away.plist')
    try:
        listed, owns = state('Dracula', 'restore', f=folder), [call(probe, 'owns', folder, n) for n in ('Dracula', 'GLG-Lite', 'LiteTheme')]
        updated = call(probe, 'update', folder, '0', '[]')
        imported = call(probe, 'import', bundled, folder, incoming / 'Added.plist')
        gone = call(probe, 'gone', folder, 'Added')
        call(probe, 'launch', bundled, folder)
        linked = (folder / RECORD).is_symlink()
    finally:
        (tmp / 'reuse-link-away.plist').rename(target)
    if listed != USERS or owns != ['1', '1', '0'] or updated != '0' or imported or gone != '0' or not linked or \
            (folder / 'Dracula.plist').read_bytes() != before or not has(saved(folder)['UsersOwn'], 'Dracula'):
        problems.append(f"while the record is a link to one that is not there, it is taken as missing: {listed} {owns} {updated} {imported!r} {gone} {linked}")

    # A record that is a link (to one that is there) is not written: Settings makes no theme that needs it changed, and a
    # launch leaves it.
    folder = setup('reuse-link-there')
    # (A launch would copy Added, which the record has not had yet.)
    record(folder, [n for n in saved(folder)['Delivered'] if n != 'Added'], saved(folder)['UsersOwn'])
    target = tmp / 'reuse-link-there-record.plist'; (folder / RECORD).rename(target); (folder / RECORD).symlink_to(target)
    kept = target.read_bytes()
    imported = call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
    call(probe, 'launch', bundled, folder)
    if imported or (folder / 'Dracula.plist').exists() or not (folder / RECORD).is_symlink() or target.read_bytes() != kept or (folder / 'Added.plist').exists():
        problems.append(f"a record that is a link is written over: {imported!r} {(folder / RECORD).is_symlink()}")

    # A theme the user had before TeXShop's came under its name stays the user's while the record is a link (that can be
    # read): no name is taken from it as TeXShop's, and the color updates wait.
    folder = tmp / 'reuse-link-before'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    record(folder, list(OLD), [])
    (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors})); before = (folder / 'Added.plist').read_bytes()
    target = tmp / 'reuse-link-before-record.plist'; (folder / RECORD).rename(target); (folder / RECORD).symlink_to(target)
    kept = target.read_bytes()
    call(probe, 'launch', bundled, folder)
    linked = [state('Added', 'restore', f=folder), call(probe, 'owns', folder, 'Added'), call(probe, 'owns', folder, 'LiteTheme'), call(probe, 'update', folder, '0', '[]'),
              call(probe, 'owns', folder, 'SolarizedDark'), call(probe, 'listed', bundled, folder, 'SolarizedDark').split(' ')[0]]
    if linked != [USERS, '1', '0', '0', '1', '0'] or (folder / 'Added.plist').read_bytes() != before or target.read_bytes() != kept or not (folder / RECORD).is_symlink():
        problems.append(f"a theme the user had before TeXShop's came is taken as TeXShop's while the record is a link: {linked}")
    # Nor once the record is a file again, before a launch has sorted the name (it is in neither list).
    (folder / RECORD).unlink(); target.rename(folder / RECORD)
    back = [state('Added', 'restore', f=folder), call(probe, 'owns', folder, 'Added'), call(probe, 'owns', folder, 'SolarizedDark')]
    unsorted = (folder / 'Added.plist').read_bytes() == before
    call(probe, 'launch', bundled, folder)
    if back != [USERS, '1', '0'] or not unsorted or (folder / 'Added.plist').read_bytes() != before or not has(saved(folder)['UsersOwn'], 'Added'):
        problems.append(f"a name not sorted yet is taken as TeXShop's once the record is a file again: {back} {unsorted}")
    # So too when the launch could not write the record down (it is locked).
    folder = tmp / 'reuse-locked-before'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    record(folder, list(OLD), [])
    (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors})); before = (folder / 'Added.plist').read_bytes()
    subprocess.run(['chflags', 'uchg', str(folder / RECORD)], check=True)
    try:
        call(probe, 'launch', bundled, folder)
        locked = [state('Added', 'restore', f=folder), call(probe, 'owns', folder, 'Added')]
    finally:
        subprocess.run(['chflags', 'nouchg', str(folder / RECORD)], check=True)
    if locked != [USERS, '1'] or (folder / 'Added.plist').read_bytes() != before or has(saved(folder)['UsersOwn'], 'Added'):
        problems.append(f"a name a launch could not write down is taken as TeXShop's: {locked}")

    # A name the folder takes as the same as a removed theme of TeXShop's, though it is not the same in lowercase (the
    # long s): it is the user's under both spellings, and the color updates and Restore leave its colors.
    folder = setup('reuse-long-s')
    (folder / 'SolarizedDark.plist').unlink()
    mine = plistlib.loads(old('SolarizedDark')); mine['EditorText'] = [0.17, 0.27, 0.37, 1]
    (incoming / '\u017FolarizedDark.plist').write_bytes(plistlib.dumps(mine))
    imported = call(probe, 'import', bundled, folder, incoming / '\u017FolarizedDark.plist')
    before = (folder / '\u017FolarizedDark.plist').read_bytes()
    folded = [call(probe, 'owns', folder, 'SolarizedDark'), call(probe, 'owns', folder, '\u017FolarizedDark'), call(probe, 'update', folder, '0', '[]'),
              state('\u017FolarizedDark', 'restore', f=folder)]
    if imported != '\u017FolarizedDark' or folded[:2] != ['1', '1'] or folded[3] != USERS or (folder / '\u017FolarizedDark.plist').read_bytes() != before:
        problems.append(f"a name the folder takes as one of TeXShop's removed themes is not the user's under both spellings: {imported!r} {folded}")
    # So also once the file has the other spelling (the record keeps the first).
    os.rename(folder / '\u017FolarizedDark.plist', folder / 'SolarizedDark.plist')
    if state('SolarizedDark', 'restore', f=folder) != USERS or (folder / 'SolarizedDark.plist').read_bytes() != before:
        problems.append(f"a theme of the user's given the other spelling of its name is TeXShop's: {state('SolarizedDark', f=folder)}")

    # A record that can be read but is not as TeXShop writes it (its list of the user's own names is missing or not a
    # list of names of themes' files, its Delivered list is not one, or it has another key) is held as one that cannot be read: the user's own theme under the
    # name of TeXShop's is not taken as TeXShop's (Restore, the color updates), Settings makes no theme, and a launch
    # leaves the record and the theme as they are. With the record put back, it is as before.
    folder = setup('reuse-not-as-written'); own = tmp / 'reuse-not-as-written-incoming'; own.mkdir()
    (folder / 'SolarizedDark.plist').unlink()
    mine = plistlib.loads(old('SolarizedDark')); mine['EditorText'] = [0.19, 0.29, 0.39, 1]
    (own / 'SolarizedDark.plist').write_bytes(plistlib.dumps(mine))
    imported = call(probe, 'import', bundled, folder, own / 'SolarizedDark.plist')
    theme, good = (folder / 'SolarizedDark.plist').read_bytes(), (folder / RECORD).read_bytes()
    if imported != 'SolarizedDark' or call(probe, 'owns', folder, 'SolarizedDark') != '1' or b'UsersOwn' not in good:
        problems.append(f"a theme imported under the name of TeXShop's removed theme is not the user's: {imported!r}")
    lists = plistlib.loads(good)
    shapes = {'a list of the user\'s own names under another key': good.replace(b'UsersOwn', b'UsersOwo'),
              'the user\'s own names as one name': plistlib.dumps({**lists, 'UsersOwn': 'SolarizedDark'}),
              'a number among the user\'s own names': plistlib.dumps({**lists, 'UsersOwn': [1]}),
              'a Delivered list that is one name': plistlib.dumps({'Delivered': 'SolarizedDark', 'UsersOwn': []}),
              'only white space': b' \n',
              'a name of the user\'s own with a slash': plistlib.dumps({**lists, 'UsersOwn': ['S/larizedDark']}),
              'an empty name of the user\'s own': plistlib.dumps({**lists, 'UsersOwn': ['']}),
              'a name of the user\'s own too long for a file': plistlib.dumps({**lists, 'UsersOwn': ['A' * 250]}),
              'a name of the user\'s own of other characters too long for a file': plistlib.dumps({**lists, 'UsersOwn': ['\u65e5' * 250]}),
              # (Read as Foundation reads it, the empty list given last would be the one.)
              'its list of the user\'s own names given twice': good.replace(b'</dict>\n</plist>', b'\t<key>UsersOwn</key>\n\t<array/>\n</dict>\n</plist>'),
              'its list of the user\'s own names given twice, the second key with a space': good.replace(b'</dict>\n</plist>', b'\t<key >UsersOwn</key>\n\t<array/>\n</dict>\n</plist>'),
              'its list of the user\'s own names given twice, the second key with a line break': good.replace(b'</dict>\n</plist>', b'\t<key\n>UsersOwn</key>\n\t<array/>\n</dict>\n</plist>'),
              'another format': plistlib.dumps(lists, fmt=plistlib.FMT_BINARY),
              # (An earlier record written over it without cutting it short: Foundation reads the first property list.)
              'the end of a longer record after it': (lambda at, line: (lambda shorter: shorter + good[len(shorter):])(good[:at] + good[at + len(line):]))(
                  good.rindex(b'\t\t<string>SolarizedDark</string>\n'), b'\t\t<string>SolarizedDark</string>\n'),
              # (As many "<key" in its names as it has keys.)
              'another format, with names like keys': plistlib.dumps({'Delivered': [*lists['Delivered'], 'XML <key> and <key >'], 'UsersOwn': []}, fmt=plistlib.FMT_BINARY),
              'a noncharacter in a name of the user\'s own': plistlib.dumps({**lists, 'UsersOwn': ['\u5de5\u623f\ufdd0']}),
              'a noncharacter of another plane in a name of the user\'s own': plistlib.dumps({**lists, 'UsersOwn': ['Solarized\U0001ffff']}),
              'its Delivered list under another key': good.replace(b'<key>Delivered</key>', b'<key>Deliverdd</key>'),
              # (Read without the key, it would leave the theme to its list of the user's own names alone.)
              'its Delivered list under another key and no names of the user\'s own': plistlib.dumps({'Deliverdd': lists['Delivered'], 'UsersOwn': []})}
    for shape, data in shapes.items():
        (folder / RECORD).write_bytes(data)
        made = call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
        call(probe, 'launch', bundled, folder)
        held = [call(probe, 'owns', folder, 'SolarizedDark'), call(probe, 'owns', folder, 'LiteTheme'), call(probe, 'listed', bundled, folder, 'SolarizedDark').split(' ')[0],
                call(probe, 'update', folder, '0', '[]'), state('SolarizedDark', 'restore', f=folder)]
        if made or (folder / 'Dracula.plist').exists() or held != ['1', '0', '0', '0', USERS] or (folder / RECORD).read_bytes() != data or (folder / 'SolarizedDark.plist').read_bytes() != theme:
            problems.append(f"a record with {shape} is not held as one that cannot be read: {made!r} {held}")
    # Names as long as a theme's file can have (APFS counts UTF-16 units of the name with the extension, up to 255) are
    # understood: PreTeXt-Dark is TeXShop's then, and Settings makes a theme.
    long = ['A' * 249, '\u65e5' * 249, unicodedata.normalize('NFD', '\u304c' * 42)]
    (folder / RECORD).write_bytes(plistlib.dumps({**lists, 'UsersOwn': [*lists['UsersOwn'], *long]}))
    longest = [call(probe, 'owns', folder, 'PreTeXt-Dark'), call(probe, 'listed', bundled, folder, 'PreTeXt-Dark').split(' ')[0],
               call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')]
    if longest != ['0', '1', 'Dracula'] or state('Dracula', f=folder) != USERS:
        problems.append(f"a record with names as long as a theme's file can have is not understood: {longest}")
    (folder / RECORD).write_bytes(good)
    if call(probe, 'import', bundled, folder, incoming / 'Added.plist') != 'Added' or call(probe, 'owns', folder, 'SolarizedDark') != '1' or state('Added', f=folder) != USERS:
        problems.append(f"with the record put back, a theme is not made as the user's: {state('Added', f=folder)}")

    # A theme of TeXShop's under a name Settings could not handle (with a backslash, or a joiner) is not copied, nor put
    # into the record, which Settings then still writes: the user's theme under another removed name is renamed.
    folder = setup('reuse-unusable-bundled'); own = tmp / 'reuse-unusable-incoming'; own.mkdir()
    (folder / 'SolarizedDark.plist').unlink()
    mine = plistlib.loads(old('SolarizedDark')); mine['EditorText'] = [0.21, 0.31, 0.41, 1]
    (own / 'SolarizedDark.plist').write_bytes(plistlib.dumps(mine))
    imported = call(probe, 'import', bundled, folder, own / 'SolarizedDark.plist')
    later = tmp / 'reuse-unusable-later'; shutil.copytree(bundled, later)
    unusable = ['TeX\\LaTeX', 'Lab\u200dTheme']
    for n in unusable:
        shutil.copy(THEMES / 'LiteTheme.plist', later / f'{n}.plist')
    launch(probe, later, folder); launch(probe, later, folder)
    copied = [n for n in unusable if (folder / f'{n}.plist').exists() or has(saved(folder)['Delivered'], n)]
    renamed = call(probe, 'rename', folder, 'SolarizedDark', 'My Solarized')
    if imported != 'SolarizedDark' or copied or renamed != '1' or not (folder / 'My Solarized.plist').exists():
        problems.append(f"a theme of TeXShop's under a name Settings cannot handle is copied, or keeps the user's themes from being renamed: {copied} {renamed!r}")

    # The color updates are not counted as done in a folder that is not there, nor while the record is a link (also when
    # every theme is one, so that none is looked at).
    folder = setup('reuse-links-only'); elsewhere = tmp / 'reuse-links-only-files'; elsewhere.mkdir()
    for f in [*folder.glob('*.plist'), folder / RECORD]:
        f.rename(elsewhere / f.name); f.symlink_to(elsewhere / f.name)
    if call(probe, 'update', folder, '0', '[]') != '0' or call(probe, 'update', tmp / 'reuse-not-there', '0', '[]') != '0':
        problems.append('the color updates are counted as done with no theme looked at')
    # Nor while a theme of TeXShop's cannot be looked at (the record can be read).
    folder = setup('reuse-texshops-hidden')
    subprocess.run(['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny read,readattr,readextattr,readsecurity', str(folder / 'SolarizedDark.plist')], check=True)
    try:
        hidden = call(probe, 'update', folder, '0', '[]')
    finally:
        subprocess.run(['chmod', '-N', str(folder / 'SolarizedDark.plist')], check=True)
    if hidden != '0':
        problems.append(f"the color updates are counted as done while a theme of TeXShop's cannot be looked at: {hidden}")

    # A Themes folder whose attributes cannot be read (its files can be looked up) tells which of them are gone, and
    # Settings writes a record for it; so does a Themes folder taken away.
    folder = setup('reuse-closed-attributes')
    call(probe, 'add', folder, 'Reading'); (folder / 'Reading.plist').unlink(); (folder / RECORD).unlink()
    (folder / 'Kept.plist').write_bytes(old('SolarizedDark'))
    subprocess.run(['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny readattr', str(folder)], check=True)
    try:
        closed = [call(probe, 'gone', folder, 'Reading'), call(probe, 'gone', folder, 'Kept')]
        imported = call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
    finally:
        subprocess.run(['chmod', '-N', str(folder)], check=True)
    if closed != ['1', '0'] or not imported or not (folder / 'Dracula.plist').exists():
        problems.append(f"a Themes folder whose attributes cannot be read is taken as away: {closed} {imported!r}")
    folder = setup('reuse-taken-away')
    call(probe, 'add', folder, 'Reading'); shutil.rmtree(folder)
    if call(probe, 'gone', folder, 'Reading') != '1':
        problems.append('a theme of a Themes folder taken away is not gone')
    # A Themes folder in a folder reached through a link whose target is away tells nothing.
    outer = tmp / 'reuse-away-outer'; outer.mkdir(); real = outer / 'Themes'; real.mkdir()
    shutil.copytree(setup('reuse-away-inner'), real, dirs_exist_ok=True); call(probe, 'add', real, 'Reading')
    link = tmp / 'reuse-away-outer-link'; link.symlink_to(outer); outer.rename(tmp / 'reuse-away-outer-moved')
    try:
        far = [call(probe, 'gone', link / 'Themes', 'Reading'), call(probe, 'owns', link / 'Themes', 'SolarizedDark'), call(probe, 'update', link / 'Themes', '0', '[]')]
    finally:
        (tmp / 'reuse-away-outer-moved').rename(outer)
    if far != ['0', '1', '0']:
        problems.append(f"a Themes folder in a folder whose link points nowhere now is taken as empty: {far}")

    # A Themes folder reached through a link whose target is away tells nothing: no theme of it is gone, none is
    # TeXShop's, and the color updates wait.
    real = setup('reuse-away'); link = tmp / 'reuse-away-link'; link.symlink_to(real)
    call(probe, 'add', link, 'Reading'); (real / 'SolarizedDark.plist').write_bytes(old('SolarizedDark'))
    real.rename(tmp / 'reuse-away-moved')
    try:
        away = [call(probe, 'gone', link, 'Reading'), call(probe, 'owns', link, 'SolarizedDark'), call(probe, 'listed', bundled, link, 'SolarizedDark').split(' ')[0], call(probe, 'update', link, '0', '[]')]
    finally:
        (tmp / 'reuse-away-moved').rename(real)
    if away != ['0', '1', '0', '0'] or (real / 'SolarizedDark.plist').read_bytes() != old('SolarizedDark') or call(probe, 'gone', link, 'Reading') != '0':
        problems.append(f"a Themes folder whose link points nowhere now is taken as empty: {away}")

    # A theme the user had before TeXShop's came under its name keeps the name while it cannot be looked at.
    folder = tmp / 'reuse-before-hidden'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    (folder / 'Added.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors})); before = (folder / 'Added.plist').read_bytes()
    launch(probe, bundled, folder)
    subprocess.run(['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny read,readattr,readextattr,readsecurity', str(folder / 'Added.plist')], check=True)
    try:
        call(probe, 'launch', bundled, folder)
    finally:
        subprocess.run(['chmod', '-N', str(folder / 'Added.plist')], check=True)
    if not has(saved(folder)['UsersOwn'], 'Added') or state('Added', 'restore', f=folder) != USERS or (folder / 'Added.plist').read_bytes() != before:
        problems.append(f"a theme the user had before TeXShop's came gives its name up while it cannot be looked at: {saved(folder)['UsersOwn']}")

    # A Themes folder that is not a folder leaves the color updates for the next launch.
    (tmp / 'reuse-not-folder').write_bytes(b'not a folder')
    if call(probe, 'update', tmp / 'reuse-not-folder', '0', '[]') != '0':
        problems.append('the color updates count a Themes folder that is not a folder as done')

    # A theme of TeXShop's is neither renamed nor moved to the Trash through the theme list's store, also when the list
    # took it for the user's while the record could not be read; a theme of the user's own is.
    folder = setup('reuse-kept')
    call(probe, 'import', bundled, folder, incoming / 'Dracula.plist')
    kept_texshops = call(probe, 'kept', bundled, folder, 'SolarizedDark', 'Reading', 'PreTeXt-Dark')
    kept_unreadable = call(probe, 'kept', bundled, folder, 'SolarizedDark', 'Reading', 'PreTeXt-Dark', 'unreadable')
    kept_own = call(probe, 'kept', bundled, folder, 'Dracula', 'Reading', 'Reading')
    if kept_texshops != '00' or kept_unreadable != '0 00' or kept_own != '11' or not (folder / 'SolarizedDark.plist').exists() or not (folder / 'PreTeXt-Dark.plist').exists():
        problems.append(f"a theme of TeXShop's is renamed or moved to the Trash in Settings: {kept_texshops} {kept_unreadable} {kept_own}")

    # A theme of the user's own that cannot be read (or is damaged) does not hold up the color updates of the others.
    folder = setup('reuse-own-unreadable')
    older = tmp / 'reuse-own-unreadable-incoming'; older.mkdir()
    (older / 'Dracula.plist').write_bytes(old('Dracula'))
    call(probe, 'import', bundled, folder, older / 'Dracula.plist')
    deny = ['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny read,readattr,readextattr,readsecurity']
    for damage in ('mode', 'hidden', 'contents'):
        (folder / 'SolarizedDark.plist').write_bytes(old('SolarizedDark'))
        if damage == 'contents':
            (folder / 'Dracula.plist').write_bytes(b'not a theme')
        os.chmod(folder / 'Dracula.plist', 0 if damage == 'mode' else 0o644)
        if damage == 'hidden':
            subprocess.run(deny + [str(folder / 'Dracula.plist')], check=True)
        try:
            updated = call(probe, 'update', folder, '0', '[]')
            # A theme that is there but cannot be looked at now is not gone; one that is not there is.
            gone = call(probe, 'gone', folder, 'Dracula') + call(probe, 'gone', folder, 'Reading')
        finally:
            subprocess.run(['chmod', '-N', str(folder / 'Dracula.plist')], check=True)
            os.chmod(folder / 'Dracula.plist', 0o644)
        if damage == 'hidden' and gone != '01':
            problems.append(f"a theme that cannot be looked at is gone, or one that is not there is not: {gone}")
        if updated == '0' or (folder / 'SolarizedDark.plist').read_bytes() == old('SolarizedDark'):
            problems.append(f"a theme of the user's own that cannot be read ({damage}) holds up the color updates: {updated}")

    # A folder that cannot be gone through leaves the color updates for the next launch.
    folder = setup('reuse-closed')
    (folder / 'SolarizedDark.plist').write_bytes(old('SolarizedDark'))
    os.chmod(folder, 0o600)
    try:
        updated = call(probe, 'update', folder, '0', '[]')
    finally:
        os.chmod(folder, 0o755)
    if updated != '0' or (folder / 'SolarizedDark.plist').read_bytes() != old('SolarizedDark') or call(probe, 'update', folder, '0', '[]') == '0' or (folder / 'SolarizedDark.plist').read_bytes() == old('SolarizedDark'):
        problems.append(f"the color updates count a folder that cannot be gone through as done: {updated}")

    # A theme the user had under a name before TeXShop's came (the name is the user's, but was never copied) keeps it
    # when renamed in case only.
    folder = setup('reuse-before')
    record(folder, [n for n in saved(folder)['Delivered'] if n.lower() != 'glg-lite'], ['GLG-Lite'])
    (folder / 'GLG-Lite.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors}))
    if call(probe, 'rename', folder, 'GLG-Lite', 'glg-lite') != '1' or not has(saved(folder)['UsersOwn'], 'GLG-Lite') or state('glg-lite', f=folder) != USERS:
        problems.append(f"a theme the user had before TeXShop's came gives its name up when renamed in case only: {saved(folder)['UsersOwn']}")

    # A launch that cannot list the folder decides nothing.
    folder = tmp / 'reuse-unlisted'; folder.mkdir()
    for n in OLD:
        shutil.copy(THEMES / f'{n}.plist', folder)
    (folder / 'Extra.plist').write_bytes(plistlib.dumps({'Title': 'mine', 'EditorText': colors}))
    launch(probe, bundled, folder)
    # A theme that has not been copied yet (in a case the folder cannot be asked about) is not copied either.
    (folder / 'Added.plist').unlink(); record(folder, [n for n in saved(folder)['Delivered'] if n != 'Added'], saved(folder)['UsersOwn'])
    kept = (folder / RECORD).read_bytes()
    os.chmod(folder, 0o300)
    try:
        launch(probe, bundled, folder)
    finally:
        os.chmod(folder, 0o755)
    if (folder / RECORD).read_bytes() != kept or state('Extra', f=folder) != USERS or (folder / 'Added.plist').exists():
        problems.append(f"a launch that cannot list the folder changes the record: {plistlib.loads((folder / RECORD).read_bytes())}")

    # LiteTheme and DarkTheme stay TeXShop's, whatever the record says; a record without the list of copied names is
    # read as a folder without a record.
    for name, lists in (('reuse-lite', {'UsersOwn': []}), ('reuse-dark', {'Delivered': [], 'UsersOwn': ['DarkTheme', 'litetheme']}),
                        ('reuse-full', {'Delivered': OLD + list(NEW), 'UsersOwn': ['DARKTHEME', 'litetheme']})):
        folder = tmp / name; folder.mkdir()
        for n in OLD:
            if n != 'Dracula':
                shutil.copy(THEMES / f'{n}.plist', folder)
        for n in ('LiteTheme', 'DarkTheme'):
            theme = plistlib.loads((folder / f'{n}.plist').read_bytes()); theme['EditorText'] = colors
            (folder / f'{n}.plist').write_bytes(plistlib.dumps(theme))
        (folder / RECORD).write_bytes(plistlib.dumps(lists))
        if call(probe, 'owns', folder, 'LiteTheme') != '0' or call(probe, 'owns', folder, 'DarkTheme') != '0' or state('LiteTheme', f=folder) != CHANGED or state('DarkTheme', f=folder) != CHANGED:
            problems.append(f"{lists}: before a launch, the Lite or Dark theme is the user's")
        launch(probe, bundled, folder)
        if has(saved(folder)['UsersOwn'], 'LiteTheme') or has(saved(folder)['UsersOwn'], 'DarkTheme') or state('LiteTheme', f=folder) != CHANGED or state('DarkTheme', f=folder) != CHANGED:
            problems.append(f"{lists}: the Lite or Dark theme is the user's: {saved(folder)}")
        if 'Delivered' not in lists and (folder / 'Dracula.plist').exists():
            problems.append('a record without the list of copied names brings a removed theme back')

    # A folder without a record (it was removed elsewhere) gets one with the name as the user's, and the names a folder
    # without a record has had as copied; a name that is not one of them makes none.
    folder = setup('reuse-no-record'); (folder / RECORD).unlink()
    if call(probe, 'add', folder, 'Reading') != 'Reading' or (folder / RECORD).exists():
        problems.append('a theme under a name of its own makes a record for a folder without one')
    if call(probe, 'import', bundled, folder, incoming / 'Dracula.plist') != 'Dracula' or state('Dracula', f=folder) != USERS or sorted(saved(folder).get('Delivered', [])) != sorted(OLD):
        problems.append(f"a theme made in a folder without a record is not the user's: {state('Dracula', f=folder)} {saved(folder) if (folder / RECORD).exists() else None}")
    launch(probe, bundled, folder)
    if state('Dracula', f=folder) != USERS or not has(saved(folder)['UsersOwn'], 'Dracula'):
        problems.append(f"after a launch, a theme made in a folder without a record is not the user's: {saved(folder)}")

    # A launch that cannot write the record (it is locked) copies no theme: a theme TeXShop copied always has its name in
    # the record. Once it can, the theme copied, removed and made again in Settings is the user's, also at the next
    # launches and with new colors of TeXShop's theme.
    new = '工房ブルー'
    # TeXShop's theme is a file as Settings writes it, so that the user's theme made from it is the same file.
    theme = plistlib.loads((THEMES / 'SolarizedDark.plist').read_bytes()); theme['Title'] = new; theme['EditorText'] = [0.19, 0.29, 0.39, 1]
    (incoming / f'{new}.plist').write_bytes(plistlib.dumps(theme))
    scratch = tmp / 'reuse-unrecorded-made'; scratch.mkdir()
    call(probe, 'import', bundled, scratch, incoming / f'{new}.plist')
    sent = (scratch / f'{new}.plist').read_bytes()
    (incoming / f'{new}.plist').write_bytes(sent)
    later, latest = tmp / 'reuse-later-bundled', tmp / 'reuse-latest-bundled'
    for folder, data in ((later, sent), (latest, plistlib.dumps({**plistlib.loads(sent), 'EditorText': [0.62, 0.72, 0.82, 1]}))):
        shutil.copytree(bundled, folder); (folder / f'{new}.plist').write_bytes(data)
    folder = setup('reuse-unrecorded'); kept = (folder / RECORD).read_bytes()
    os.chflags(folder / RECORD, stat.UF_IMMUTABLE)
    try:
        launch(probe, later, folder)
    finally:
        os.chflags(folder / RECORD, 0)
    if (folder / f'{new}.plist').exists() or (folder / RECORD).read_bytes() != kept:
        problems.append(f'a launch that cannot write the record copies a theme, or changes the record: {saved(folder)}')
    launch(probe, later, folder)
    if (folder / f'{new}.plist').read_bytes() != sent or not has(saved(folder)['Delivered'], new):
        problems.append(f'once the record can be written, the theme is not copied, or not recorded: {saved(folder)}')
    (folder / f'{new}.plist').unlink()
    made = call(probe, 'import', later, folder, incoming / f'{new}.plist')
    if made != new or (folder / f'{new}.plist').read_bytes() != sent or not has(saved(folder)['UsersOwn'], new) or call(probe, 'actions', later, folder, new) != USERS:
        problems.append(f"a theme made under the name of a theme TeXShop copied is not the user's: {made} {saved(folder)}")
    launch(probe, later, folder)
    if call(probe, 'owns', folder, new) != '1' or call(probe, 'actions', later, folder, new) != USERS:
        problems.append(f"after a launch, a theme made under the name of a theme TeXShop copied is not the user's: {saved(folder)}")
    launch(probe, latest, folder)
    updated = call(probe, 'update', folder, 0, json.dumps(saved(folder)['UsersOwn']))
    restored = call(probe, 'actions', latest, folder, new, 'restore')
    if restored != USERS or (folder / f'{new}.plist').read_bytes() != sent:
        problems.append(f"new colors of TeXShop's theme change a theme of the user's own made under the name of one TeXShop copied: {updated} {restored} {saved(folder)}")

    # A theme that could not be copied is taken out of the record written before (also when the lists are then those of
    # the record before the launch), and copied at the next launch.
    folder = setup('reuse-copy-fails')
    call(probe, 'launchfail', later, folder, 'copy')
    if (folder / f'{new}.plist').exists() or has(saved(folder)['Delivered'], new):
        problems.append(f'a theme that could not be copied is in the record as copied: {saved(folder)}')
    launch(probe, later, folder)
    if not (folder / f'{new}.plist').exists() or not has(saved(folder)['Delivered'], new):
        problems.append(f'a theme that could not be copied is not copied at the next launch: {saved(folder)}')

    # A theme of the user's own, made before TeXShop had the name, that cannot be looked at while a launch brings
    # TeXShop's theme of that name: no copy is tried (so none is recorded, even when the record could be written only
    # once), and the theme stays the user's with its colors.
    folder = setup('reuse-hidden-own')
    if call(probe, 'import', bundled, folder, incoming / f'{new}.plist') != new or has(saved(folder)['UsersOwn'], new):
        problems.append(f'a theme under a name TeXShop does not have: {saved(folder)}')
    mine = (folder / f'{new}.plist').read_bytes()
    subprocess.run(['chmod', '+a', f'user:{pwd.getpwuid(os.getuid()).pw_name} deny read,readattr,readextattr,readsecurity', str(folder / f'{new}.plist')], check=True)
    try:
        hidden = subprocess.run(['stat', str(folder / f'{new}.plist')], capture_output=True).returncode != 0
        call(probe, 'launchfail', latest, folder, 'rewrite')
    finally:
        subprocess.run(['chmod', '-N', str(folder / f'{new}.plist')], check=True)
    if not hidden or has(saved(folder)['Delivered'], new) or (folder / f'{new}.plist').read_bytes() != mine:
        problems.append(f"a theme of the user's that cannot be looked at is recorded as copied, or changed: {hidden} {saved(folder)}")
    launch(probe, latest, folder)
    restored = call(probe, 'actions', latest, folder, new, 'restore')
    if call(probe, 'owns', folder, new) != '1' or restored != USERS or (folder / f'{new}.plist').read_bytes() != mine:
        problems.append(f"a theme of the user's that could not be looked at at a launch is TeXShop's afterwards: {restored} {saved(folder)}")
    return problems


def source_problems(text):
    problems = []
    # Every theme of TeXShop's has a name Settings can handle (TSLibraryThemeNameIsFileName): one that has not is not copied.
    for f in sorted(THEMES.glob('*.plist')):
        n = unicodedata.normalize('NFC', f.stem)
        if not n or n.startswith('.') or any(c in '/\\:' or unicodedata.category(c) in ('Cc', 'Cf') or 0xFDD0 <= ord(c) <= 0xFDEF or ord(c) & 0xFFFE == 0xFFFE for c in n) or \
                len((n + '.plist').encode('utf-16-le')) // 2 > 255:
            problems.append(f"a theme of TeXShop's has a name Settings cannot handle: {f.name}")
    delegate = text[DELEGATE]
    deliver_at, repair_at, update_at = (delegate.find(s) for s in ('TSDeliverBundledThemesAtLaunch();', 'TSLibraryRepairAll();', 'updateBundledThemeColors];'))
    if deliver_at < 0 or repair_at < 0 or not deliver_at < repair_at < update_at:
        problems.append('the themes are not copied at launch before the repair and the color updates')
    update = text[SUPPORT][text[SUPPORT].find('- (void)updateBundledThemeColors\n'):]
    if 'updateBundledThemeColorsInDirectory:directory after:update];' not in update[:update.find('\n}\n')]:
        problems.append('the color updates at launch skip the names of the user\'s own read before they start')
    launch = text[SUPPORT][text[SUPPORT].find('void TSDeliverBundledThemesIntoDirectory('):]
    launch = launch[:launch.find('\n}\n')]
    at_launch = text[SUPPORT][text[SUPPORT].find('void TSDeliverBundledThemesAtLaunch(void)'):]
    if 'TSBundledThemesRecord(directory)' not in launch or 'TSBundledThemesRecordName' not in launch or 'NSUserDefaults' in launch or \
            'TSDeliverBundledThemesIntoDirectory(bundled, TSLibraryThemesDirectory());' not in at_launch[:at_launch.find('\n}\n')]:
        problems.append('the lists are not kept in the record of the Themes folder at launch')
    at_launch = at_launch[:at_launch.find('\n}\n')]
    if not 0 <= at_launch.find('TSThemeFileStore.namesCopiedWithoutRecord = TSThemesBeforeDelivery();') < at_launch.find('TSDeliverBundledThemesIntoDirectory('):
        problems.append('Settings does not know the names a folder without a record has had before the launch copies the themes')
    colors = text[SUPPORT][text[SUPPORT].find('- (void)initializeColors'):]
    colors = colors[:colors.find('\n}\n')]
    if 'BOOL known = !TSBundledThemesRecordIsUnreadable(TSLibraryThemesDirectory());' not in colors or \
            colors.count('if (known)\n                [SUD setObject: @"LiteTheme" forKey: DefaultLiteThemeKey];') != 1 or \
            colors.count('if (known)\n                [SUD setObject: @"DarkTheme" forKey: DefaultDarkThemeKey];') != 1:
        problems.append('a missing default theme is replaced by the Lite or Dark theme while the record cannot be read')
    for path, needle in ((REPAIR, 'NSString *bundled = TSBundledThemePath(name);'), (SUPPORT, 'NSString *bundledLite = TSBundledThemePath(lite);'),
                         (WINDOWTHEME, 'NSString *bundled = TSBundledThemePath(title);'), (PREFCOLOR, 'TSBundledThemePath(themeTitle)')):
        if needle not in text[path]:
            problems.append(f'{path} does not take the theme of TeXShop through TSBundledThemePath')
    # No other place looks a theme up by its name inside TeXShop, except the Lite and Dark themes (a new theme starts
    # with the colors of one of them: newThemeColors).
    lite_or_dark = 'NSString *name = [self settingsWindowIsDark] ? @"DarkTheme" : @"LiteTheme";\n    NSString *path = TSLibraryBundledPath('
    for path in SOURCES:
        for m in re.finditer(r'TSLibraryBundledPath\(([^;]*)\)', text[path]):
            if text[path].rfind(lite_or_dark, 0, m.start() + len('TSLibraryBundledPath(')) == m.start() + len('TSLibraryBundledPath(') - len(lite_or_dark):
                continue
            if 'Themes' in m.group(1) and 'LiteTheme' not in m.group(1) and 'DarkTheme' not in m.group(1) and path != REPAIR:
                problems.append(f'{path} looks up a theme by name: {m.group(0)}')
    return problems


def check(text, tmp):
    tmp.mkdir(parents=True)
    probe = build(text, tmp)
    return delivery_problems(probe, tmp) + names_problems(probe, tmp) + record_problems(probe, tmp) + reuse_problems(probe, tmp) + source_problems(text)


def checked(text, name):
    """check() in a new folder. When the system kills the probe after it began, the whole check starts again from the
    beginning in another new folder, twice at most (nothing is taken from the run that was killed)."""
    for attempt in range(3):
        with tempfile.TemporaryDirectory(prefix='texshop-theme-delivery-') as folder:
            try:
                return check(text, Path(folder) / name)
            except ProbeKilled as killed:
                print(f'note: the probe was killed after it began ({killed}), the check starts again', file=sys.stderr)
    sys.exit('FAIL: the probe was killed three times')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--mutations', action='store_true')
    args = parser.parse_args()
    text = {path: (ROOT / path).read_text(encoding='utf-8') for path in SOURCES}
    problems = checked(text, 'base')
    if problems:
        sys.exit('FAIL: ' + '\n      '.join(problems))
    print("PASS: themes added to TeXShop reach earlier users' folders, and themes of the user's own with their names are kept")
    if args.mutations:
        for label, (path, *change) in MUTATIONS.items():
            source = text[path]
            for old, new in (change[0] if len(change) == 1 else [change]):
                assert source.count(old) == 1, label
                source = source.replace(old, new)
            mutated = dict(text, **{path: source})
            if not checked(mutated, 'm'):
                sys.exit(f'FAIL: mutation not detected: {label}')
            print(f'PASS: mutation detected: {label}')


if __name__ == '__main__':
    main()
