//
//  TSConsoleContents.m
//  TeXShop
//

#import "TSConsoleContents.h"

NSUInteger const TSConsoleContentsLimit = 500000;

static NSString *const OutputKey = @"TSConsoleOutput";
static NSString *const ErrorsKey = @"TSConsoleErrors";
static NSString *const LineKey = @"line";
static NSString *const PathKey = @"path";
static NSString *const TextKey = @"text";
static NSString *const BookmarkKey = @"TSConsoleDocumentBookmark";
static NSString *const URLKey = @"TSConsoleDocumentURL";

static NSString *_Nullable StringOrNil(id _Nullable value)
{
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

NSString *TSEndOfConsoleOutput(NSString *output)
{
    if (output.length > TSConsoleContentsLimit) {
        NSUInteger start = output.length - TSConsoleContentsLimit;
        NSRange character = [output rangeOfComposedCharacterSequenceAtIndex:start];
        output = [output substringFromIndex:character.location < start ? NSMaxRange(character) : start];
    }
    return output;
}

NSData *TSEndOfLogFile(NSString *path)
{
    // Only a regular file: opening a pipe would wait for its other end.
    NSURL *url = [NSURL fileURLWithPath:path].URLByResolvingSymlinksInPath;
    NSNumber *regular = nil;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL] || !regular.boolValue)
        return nil;
    NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:url error:NULL];
    unsigned long long length = 0;
    if (file == nil || ![file seekToEndReturningOffset:&length error:NULL])
        return nil;
    // At most four bytes make one UTF-16 unit. A character cut at the start is among the text that is left out.
    unsigned long long limit = 4 * TSConsoleContentsLimit;
    NSData *data = nil;
    if ([file seekToOffset:length > limit ? length - limit : 0 error:NULL])
        data = [file readDataUpToLength:(NSUInteger)limit error:NULL];
    [file closeAndReturnError:NULL];
    return data.length > 0 ? data : nil;
}

@implementation TSConsoleError

- (instancetype)initWithLine:(NSInteger)line path:(NSString *)path text:(NSString *)text
{
    if ((self = [super init])) {
        _line = line;
        _path = [path copy];
        _text = [text copy];
    }
    return self;
}

@end

@implementation TSConsoleContents
{
    NSData *_outputData;
    NSArray<NSDictionary<NSString *, id> *> *_errorValues;
}

- (instancetype)initWithOutput:(NSString *)output errors:(NSArray<TSConsoleError *> *)errors
{
    if ((self = [super init])) {
        _output = [TSEndOfConsoleOutput(output) copy];
        _errors = [errors copy];
        _outputData = [_output dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES] ?: [NSData data];
        NSMutableArray<NSDictionary<NSString *, id> *> *values = [NSMutableArray array];
        for (TSConsoleError *error in _errors) {
            NSMutableDictionary<NSString *, id> *value = [NSMutableDictionary dictionaryWithObject:@(error.line) forKey:LineKey];
            value[PathKey] = error.path;
            value[TextKey] = error.text;
            [values addObject:value];
        }
        _errorValues = values;
    }
    return self;
}

- (void)encodeWithStateCoder:(NSCoder *)coder
{
    [coder encodeObject:_outputData forKey:OutputKey];
    [coder encodeObject:_errorValues forKey:ErrorsKey];
}

+ (instancetype)contentsWithStateCoder:(NSCoder *)coder
{
    NSData *data = [coder decodeObjectOfClass:[NSData class] forKey:OutputKey];
    NSString *output = [data isKindOfClass:[NSData class]] ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (output.length == 0)
        return nil;
    NSArray *values = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSDictionary class], [NSString class], [NSNumber class], nil]
                                            forKey:ErrorsKey];
    NSMutableArray<TSConsoleError *> *errors = [NSMutableArray array];
    if ([values isKindOfClass:[NSArray class]])
        for (NSDictionary *value in values) {
            NSNumber *line = [value isKindOfClass:[NSDictionary class]] ? value[LineKey] : nil;
            if ([line isKindOfClass:[NSNumber class]] && line.integerValue > 0)
                [errors addObject:[[TSConsoleError alloc] initWithLine:line.integerValue path:StringOrNil(value[PathKey]) text:StringOrNil(value[TextKey])]];
        }
    return [[self alloc] initWithOutput:output errors:errors];
}

@end

void TSEncodeRestorationFileURL(NSURL *url, NSCoder *coder)
{
    if (!url.isFileURL)
        return;
    NSData *bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:NULL];
    if (bookmark)
        [coder encodeObject:bookmark forKey:BookmarkKey];
    [coder encodeObject:url forKey:URLKey];
}

NSURL *TSDecodeRestorationFileURL(NSCoder *coder)
{
    NSURL *url = nil;
    NSData *bookmark = [coder decodeObjectOfClass:[NSData class] forKey:BookmarkKey];
    if (bookmark)
        url = [NSURL URLByResolvingBookmarkData:bookmark options:NSURLBookmarkResolutionWithoutUI relativeToURL:nil bookmarkDataIsStale:NULL error:NULL];
    if (!url)
        url = [coder decodeObjectOfClass:[NSURL class] forKey:URLKey];
    return url.isFileURL ? url : nil;
}
