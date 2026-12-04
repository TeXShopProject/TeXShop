// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSSourceMagicComments.h"

/// Latin 9, which TeXShop reads unreadable bytes in (the same value as its global NSISOLatin9StringEncoding).
static NSStringEncoding TSLatin9Encoding(void)
{
    return CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISOLatin9);
}

@implementation TSSourceMagicComments

+ (NSString *)headerTextOfData:(NSData *)data
{
    const unsigned char *bytes = data.bytes;
    BOOL utf16 = data.length >= 2 && ((bytes[0] == 0xFE && bytes[1] == 0xFF) || (bytes[0] == 0xFF && bytes[1] == 0xFE));
    NSString *text = utf16 ? [[NSString alloc] initWithData:data encoding:NSUnicodeStringEncoding] : nil;
    if (text == nil)
        text = [[NSString alloc] initWithData:data encoding:TSLatin9Encoding()];
    return text ?: @"";
}

// The line with the first encoding marker in the first 20 lines and the marker's range and length in it, or nil.
static NSString *TSEncodingMarkerLine(NSString *headerText, BOOL allowsOldHeading, NSRange *markerRange, NSUInteger *offset)
{
    NSUInteger length = headerText.length;
    NSRange lineProbe = NSMakeRange(0, 1);
    NSInteger linesTested = 0;
    while (lineProbe.location < length && linesTested < 20) {
        NSUInteger start, end;
        [headerText getLineStart:&start end:&end contentsEnd:NULL forRange:lineProbe];
        lineProbe = NSMakeRange(end, 1);
        linesTested++;

        NSString *line = [headerText substringWithRange:NSMakeRange(start, end - start)];
        NSRange marker = [line rangeOfString:@"%!TEX encoding ="];
        *offset = 16;
        if (marker.location == NSNotFound) {
            marker = [line rangeOfString:@"% !TEX encoding ="];
            *offset = 17;
        }
        if (marker.location == NSNotFound && allowsOldHeading) {
            marker = [line rangeOfString:@"%&encoding="];
            *offset = 11;
        }
        if (marker.location == NSNotFound)
            continue;
        *markerRange = marker;
        return line;
    }
    return nil;
}

+ (nullable NSString *)encodingNameInHeaderText:(NSString *)headerText allowingOldHeading:(BOOL)allowsOldHeading
{
    NSRange marker;
    NSUInteger offset;
    NSString *line = TSEncodingMarkerLine(headerText, allowsOldHeading, &marker, &offset);
    if (line == nil)
        return nil;
    NSUInteger valueStart = marker.location + offset;
    if (valueStart >= line.length)
        return nil;
    return [[line substringFromIndex:valueStart]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

+ (nullable NSString *)encodingLineInHeaderText:(NSString *)headerText allowingOldHeading:(BOOL)allowsOldHeading
{
    if ([self encodingNameInHeaderText:headerText allowingOldHeading:allowsOldHeading] == nil)
        return nil;
    NSRange marker;
    NSUInteger offset;
    NSString *line = TSEncodingMarkerLine(headerText, allowsOldHeading, &marker, &offset);
    return [[line substringFromIndex:marker.location]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

@end

TSEncodingChoice TSEncodingChoiceMake(BOOL ownTextFile, NSStringEncoding ownTextEncoding, BOOL hasComment, BOOL known,
                                      NSStringEncoding resolved, NSStringEncoding current, NSStringEncoding unreadable)
{
    if (ownTextFile)
        return (TSEncodingChoice){TSEncodingRuleOwnTextFile, ownTextEncoding, YES};
    if (! hasComment)
        return (TSEncodingChoice){TSEncodingRuleNoComment, current, NO};
    // takeMagicCommentEncoding: leaves the encoding alone when the name gives the encoding the file could not be
    // read in, whether the name is known or not (an unknown one gives UTF-8).
    if (unreadable != 0 && resolved == unreadable)
        return (TSEncodingChoice){TSEncodingRuleUnreadableComment, current, NO};
    return (TSEncodingChoice){known ? TSEncodingRuleComment : TSEncodingRuleUnknownComment, resolved, YES};
}

BOOL TSEncodingChoiceAllowsReading(TSEncodingChoice choice, NSStringEncoding chosen, BOOL allowsSameComment)
{
    switch (choice.rule) {
        case TSEncodingRuleNoComment:
        case TSEncodingRuleUnreadableComment:
            return YES;
        case TSEncodingRuleComment:
        case TSEncodingRuleUnknownComment:
            return allowsSameComment && choice.encoding == chosen;
        case TSEncodingRuleOwnTextFile:
            return NO;
    }
    return NO;
}
