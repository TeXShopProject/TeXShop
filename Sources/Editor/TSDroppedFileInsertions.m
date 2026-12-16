// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSDroppedFileInsertions.h"

NSString *const TSDroppedFileInsertionsKey = @"DroppedFileInsertions";
static NSString *const TSDroppedFileExtensionsField = @"Extensions";
static NSString *const TSDroppedFileInsertionField = @"Insertion";
static NSString *const TSDroppedFileOtherExtensions = @"*";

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
