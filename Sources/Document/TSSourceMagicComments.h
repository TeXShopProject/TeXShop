// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Magic comments read from the raw bytes of a source, with no side effects and Foundation only, exactly as
/// -[TSDocument dataEncoding:] has always read them before the text is decoded.
NS_SWIFT_NAME(SourceMagicComments)
@interface TSSourceMagicComments : NSObject

/// The text in which the magic comments of `data` are looked for: UTF-16 when the data starts with a UTF-16 byte
/// order mark and reads as UTF-16, otherwise the bytes one by one as Latin 9.
+ (NSString *)headerTextOfData:(NSData *)data;

/// The encoding name of "%!TEX encoding =" or "% !TEX encoding =" (case sensitive, anywhere on the line), or with
/// `allowsOldHeading` (UseOldHeadingCommands) "%&encoding=", in the first 20 lines of `headerText`. The first line
/// with a marker ends the search: its value, trimmed, is returned even when it is empty (TeXShop then asks
/// TSEncodingSupport for the empty name, as it always has), and nil is returned only when nothing follows the marker.
/// Nil when no line has a marker.
+ (nullable NSString *)encodingNameInHeaderText:(NSString *)headerText allowingOldHeading:(BOOL)allowsOldHeading;

/// The line that names the encoding, from its marker to the end of the line, trimmed (as "% !TEX encoding = UTF-8"),
/// found as encodingNameInHeaderText:allowingOldHeading: finds it. Nil when that method gives nil.
+ (nullable NSString *)encodingLineInHeaderText:(NSString *)headerText allowingOldHeading:(BOOL)allowsOldHeading;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

/// Which rule decides the encoding a source is saved in (Issue #90). A: TeXShop's own text file; B: no encoding magic
/// comment; C: a known name whose encoding is not the one the file could not be read in; D: a name (known or not)
/// whose encoding is the one the file could not be read in, so the file keeps the encoding it was read in;
/// E: an unknown name, saved in the default encoding (UTF-8).
typedef NS_ENUM(NSInteger, TSEncodingRule) {
    TSEncodingRuleOwnTextFile,      // A
    TSEncodingRuleNoComment,        // B
    TSEncodingRuleComment,          // C
    TSEncodingRuleUnreadableComment, // D
    TSEncodingRuleUnknownComment,   // E
};

typedef struct {
    TSEncodingRule rule;
    /// The encoding the next ordinary save writes (without the Option key).
    NSStringEncoding encoding;
    /// YES when the encoding cannot be chosen (A, C and E): the magic comment or TeXShop decides it.
    BOOL fixed;
} TSEncodingChoice;

/// The rule and encoding of a save, as -[TSDocument serializedSourceOfType:error:] and takeMagicCommentEncoding: decide
/// them. `hasComment` tells whether the header names an encoding; `known` and `resolved` are the answer of
/// -[TSEncodingSupport encodingForKey:known:] for the name; `current` is the document's encoding and `unreadable` the
/// encoding the file could not be read in (0 for none).
TSEncodingChoice TSEncodingChoiceMake(BOOL ownTextFile, NSStringEncoding ownTextEncoding, BOOL hasComment, BOOL known,
                                      NSStringEncoding resolved, NSStringEncoding current, NSStringEncoding unreadable);

/// YES when a reinterpretation in an encoding the user chose may go on (or a reinterpreted encoding may be kept) for a
/// file whose header gives `choice`: no magic comment, the comment the file could not be read in, or a comment whose
/// encoding is `chosen` itself (only when `allowsSameComment`, for the reinterpretation the user asks for).
BOOL TSEncodingChoiceAllowsReading(TSEncodingChoice choice, NSStringEncoding chosen, BOOL allowsSameComment);

NS_ASSUME_NONNULL_END
