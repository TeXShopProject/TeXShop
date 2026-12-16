// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSDroppedFileInsertions.h"

NSString *const TSDroppedFileInsertionsKey = @"DroppedFileInsertions";
static NSString *const TSDroppedFileExtensionsField = @"Extensions";
static NSString *const TSDroppedFileInsertionField = @"Insertion";
static NSString *const TSDroppedFileOtherExtensions = @"*";
NSString *const TSDragAndDropMacrosMovedKey = @"DragAndDropMacrosMoved";

@implementation TSDroppedFileInsertion

- (instancetype)initWithExtensions:(NSArray<NSString *> *)extensions insertion:(NSString *)insertion
{
    self = [super init];
    if (self == nil) return nil;
    _extensions = [extensions copy];
    _insertion = [insertion copy];
    return self;
}

+ (instancetype)otherWithInsertion:(NSString *)insertion
{
    TSDroppedFileInsertion *row = [[self alloc] initWithExtensions:@[] insertion:insertion];
    row->_other = YES;
    return row;
}

- (NSString *)extensionsText { return [self.extensions componentsJoinedByString:@" "]; }

- (BOOL)isEqual:(id)object
{
    if (object == self) return YES;
    if (![object isKindOfClass:TSDroppedFileInsertion.class]) return NO;
    TSDroppedFileInsertion *other = object;
    return other.isOther == self.isOther && [other.extensions isEqualToArray:self.extensions] && [other.insertion isEqualToString:self.insertion];
}

- (NSUInteger)hash { return self.insertion.hash ^ self.extensions.hash ^ (NSUInteger)self.isOther; }

- (NSString *)description { return [NSString stringWithFormat:@"<%@ %@: %@>", self.class, self.isOther ? @"*" : self.extensionsText, self.insertion]; }

@end

NSArray<NSString *> *TSDroppedFileExtensionsFromText(NSString *text)
{
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableCharacterSet *separators = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [separators addCharactersInString:@",、，"];
    for (NSString *part in [text componentsSeparatedByCharactersInSet:separators]) {
        NSString *extension = part;
        while ([extension hasPrefix:@"."]) extension = [extension substringFromIndex:1];
        extension = extension.lowercaseString;
        // "*" names the row of other files and is never an extension of its own.
        if (extension.length == 0 || [extension isEqualToString:TSDroppedFileOtherExtensions] || [result containsObject:extension]) continue;
        [result addObject:extension];
    }
    return result;
}

static NSString *TSDroppedFileFallbackOtherInsertion(void) { return @"\\input{%r}\n"; }

// The rows of a value, or nil when it gives neither a row with an extension nor the row of other files; otherInsertion is for a value without the row of
// other files.
static NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsReadFrom(id propertyList, NSString *otherInsertion)
{
    NSMutableArray<TSDroppedFileInsertion *> *rows = [NSMutableArray array];
    BOOL readable = NO;
    NSMutableSet<NSString *> *named = [NSMutableSet set];
    TSDroppedFileInsertion *other = nil;
    for (id item in [propertyList isKindOfClass:NSArray.class] ? propertyList : @[]) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        id extensions = item[TSDroppedFileExtensionsField], insertion = item[TSDroppedFileInsertionField];
        if (![extensions isKindOfClass:NSString.class] || ![insertion isKindOfClass:NSString.class]) continue;
        if ([[extensions stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqualToString:TSDroppedFileOtherExtensions]) {
            if (other == nil) other = [TSDroppedFileInsertion otherWithInsertion:insertion];
            readable = YES;
            continue;
        }
        NSMutableArray<NSString *> *own = [NSMutableArray array];
        for (NSString *extension in TSDroppedFileExtensionsFromText(extensions))
            if (![named containsObject:extension]) { [own addObject:extension]; [named addObject:extension]; }
        if (own.count) { [rows addObject:[[TSDroppedFileInsertion alloc] initWithExtensions:own insertion:insertion]]; readable = YES; }
    }
    if (!readable) return nil;
    [rows addObject:other ?: [TSDroppedFileInsertion otherWithInsertion:otherInsertion]];
    return rows;
}

NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsFromPropertyList(id propertyList)
{
    return TSDroppedFileInsertionsReadFrom(propertyList, TSDroppedFileFallbackOtherInsertion()) ?: @[[TSDroppedFileInsertion otherWithInsertion:TSDroppedFileFallbackOtherInsertion()]];
}

NSArray<NSDictionary<NSString *, NSString *> *> *TSDroppedFileInsertionsPropertyList(NSArray<TSDroppedFileInsertion *> *rows)
{
    NSMutableArray *result = [NSMutableArray array];
    for (TSDroppedFileInsertion *row in rows)
        [result addObject:@{TSDroppedFileExtensionsField: row.isOther ? TSDroppedFileOtherExtensions : row.extensionsText,
                            TSDroppedFileInsertionField: row.insertion}];
    return result;
}

NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsInDefaults(NSUserDefaults *defaults)
{
    // A value that cannot be read gives the registered rows (the defaults of this TeXShop); a value without the row of
    // other files takes the registered one.
    NSArray<TSDroppedFileInsertion *> *registered = TSDroppedFileInsertionsFromPropertyList([defaults volatileDomainForName:NSRegistrationDomain][TSDroppedFileInsertionsKey]);
    return TSDroppedFileInsertionsReadFrom([defaults objectForKey:TSDroppedFileInsertionsKey], TSDroppedFileOtherInsertion(registered)) ?: registered;
}

void TSSaveDroppedFileInsertions(NSArray<TSDroppedFileInsertion *> *rows, NSUserDefaults *defaults)
{
    id registered = [defaults volatileDomainForName:NSRegistrationDomain][TSDroppedFileInsertionsKey];
    if (registered != nil && [TSDroppedFileInsertionsFromPropertyList(registered) isEqualToArray:TSDroppedFileInsertionsFromPropertyList(TSDroppedFileInsertionsPropertyList(rows))])
        [defaults removeObjectForKey:TSDroppedFileInsertionsKey];
    else
        [defaults setObject:TSDroppedFileInsertionsPropertyList(rows) forKey:TSDroppedFileInsertionsKey];
}

NSString *TSDroppedFileInsertionForExtension(NSArray<TSDroppedFileInsertion *> *rows, NSString *extension)
{
    NSString *wanted = extension.lowercaseString;
    if (wanted.length == 0) return nil;
    for (TSDroppedFileInsertion *row in rows)
        if (!row.isOther && [row.extensions containsObject:wanted]) return row.insertion;
    return nil;
}

NSString *TSDroppedFileOtherInsertion(NSArray<TSDroppedFileInsertion *> *rows)
{
    for (TSDroppedFileInsertion *row in rows) if (row.isOther) return row.insertion;
    return TSDroppedFileFallbackOtherInsertion();
}

NSArray<TSDroppedFileInsertion *> *TSDroppedFileInsertionsTakingMacros(NSArray<TSDroppedFileInsertion *> *rows, NSDictionary<NSString *, id> *macros)
{
    // The keys of the Macros menu (NAME_KEY, CONTENT_KEY and SUBMENU_KEY of TSMacroMenuController.h).
    NSArray *menus = [macros[@"submenu"] isKindOfClass:NSArray.class] ? macros[@"submenu"] : @[];
    NSMutableArray<NSString *> *extensions = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *insertions = [NSMutableDictionary dictionary];
    NSString *otherInsertion = nil;
    for (id menu in menus) {
        if (![menu isKindOfClass:NSDictionary.class] || ![menu[@"name"] isEqual:@"Drag & Drop"] || ![menu[@"submenu"] isKindOfClass:NSArray.class])
            continue;
        for (id item in menu[@"submenu"]) {
            NSString *name = [item isKindOfClass:NSDictionary.class] ? item[@"name"] : nil;
            NSString *content = [item isKindOfClass:NSDictionary.class] ? item[@"content"] : nil;
            if (![name isKindOfClass:NSString.class] || ![content isKindOfClass:NSString.class] || ![name hasPrefix:@"."])
                continue;
            NSString *extension = [name substringFromIndex:1];
            if ([extension isEqualToString:TSDroppedFileOtherExtensions]) {
                if (otherInsertion == nil) otherInsertion = content;
                continue;
            }
            // A drop looked for "." and the extension in lowercase. A name the rows would read as another extension, or as
            // several, is left out with those no file's extension matched.
            if ([extension containsString:@"."] || ![TSDroppedFileExtensionsFromText(extension) isEqualToArray:@[extension]]
                || insertions[extension] != nil)
                continue;
            insertions[extension] = content;
            [extensions addObject:extension];
        }
    }
    if (extensions.count == 0 && otherInsertion == nil)
        return rows;
    NSMutableArray<TSDroppedFileInsertion *> *result = [NSMutableArray array];
    for (TSDroppedFileInsertion *row in rows) {
        if (row.isOther) continue;
        NSMutableArray<NSString *> *kept = [NSMutableArray array];
        for (NSString *extension in row.extensions)
            if (insertions[extension] == nil) [kept addObject:extension];
        if (kept.count > 0)
            [result addObject:[[TSDroppedFileInsertion alloc] initWithExtensions:kept insertion:row.insertion]];
    }
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *extensionsOfText = [NSMutableDictionary dictionary];
    for (NSString *extension in extensions) {
        NSString *text = insertions[extension];
        if (extensionsOfText[text] == nil) {
            extensionsOfText[text] = [NSMutableArray array];
            [texts addObject:text];
        }
        [extensionsOfText[text] addObject:extension];
    }
    for (NSString *text in texts) {
        NSArray<NSString *> *extensionsWithText = extensionsOfText[text];
        if (extensionsWithText) [result addObject:[[TSDroppedFileInsertion alloc] initWithExtensions:extensionsWithText insertion:text]];
    }
    [result addObject:[TSDroppedFileInsertion otherWithInsertion:otherInsertion ?: TSDroppedFileOtherInsertion(rows)]];
    return result;
}

NSArray<NSDictionary<NSString *, id> *> *TSDragAndDropMacroSets(NSString *folder, BOOL (^check)(NSData *data), BOOL (^isMissing)(NSString *path))
{
    NSMutableArray<NSDictionary<NSString *, id> *> *sets = [NSMutableArray array];
    // As the Macros menu reads them for the engine of a document (TSMacroMenuController loadMacros), LaTeX first.
    for (NSString *name in @[@"Macros_Latex", @"Macros_Tex", @"Macros_Bibtex", @"Macros_Index", @"Macros_Metapost"]) {
        NSString *path = [[folder stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"plist"];
        // Only a file known to be missing is left out: a link whose file is away, or a folder not reached, waits.
        if (isMissing(path))
            continue;
        NSData *data = [NSData dataWithContentsOfFile:path.stringByResolvingSymlinksInPath];
        id macros = data && check(data) ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL] : nil;
        if (![macros isKindOfClass:NSDictionary.class])
            return nil;
        [sets addObject:macros];
    }
    return sets;
}

void TSMoveDragAndDropMacros(NSUserDefaults *defaults, NSArray<NSDictionary<NSString *, id> *> *macroSets)
{
    if (macroSets == nil || [defaults boolForKey:TSDragAndDropMacrosMovedKey])
        return;
    // One menu of the submenus of every engine, in order: the first item of a name counts.
    NSMutableArray *menus = [NSMutableArray array];
    for (NSDictionary<NSString *, id> *macros in macroSets) {
        NSArray *submenu = [macros[@"submenu"] isKindOfClass:NSArray.class] ? macros[@"submenu"] : nil;
        if (submenu) [menus addObjectsFromArray:submenu];
    }
    NSArray<TSDroppedFileInsertion *> *rows = TSDroppedFileInsertionsInDefaults(defaults);
    NSArray<TSDroppedFileInsertion *> *moved = TSDroppedFileInsertionsTakingMacros(rows, @{@"submenu": menus});
    if (moved != rows)
        TSSaveDroppedFileInsertions(moved, defaults);
    [defaults setBool:YES forKey:TSDragAndDropMacrosMovedKey];
}
