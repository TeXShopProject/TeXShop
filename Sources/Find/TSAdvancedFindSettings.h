// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import "TSRegexFindOptions.h"
#import "TSRegexReplacementTemplate.h"

@class NSPasteboard;

NS_ASSUME_NONNULL_BEGIN

/// The way a replacement is written (TSRegexReplacementSyntax); without it, the ICU way.
static NSString *const TSAdvancedFindReplacementSyntaxKey = @"AdvancedFindReplacementSyntax";
/// The Advanced Find panel stays in front of the document windows (Settings > Editor); without it, it does not.
static NSString *const TSAdvancedFindPanelFloatsKey = @"AdvancedFindPanelFloats";
/// How many recent searches, and recent replacement strings, are kept (Settings > Editor > Find); 20 without it.
static NSString *const TSAdvancedFindHistoryLimitKey = @"AdvancedFindHistoryLimit";

/// Posted by the settings when the find string, the replacement string, the options or the replacement syntax change,
/// so that the panel and the window of the TeX sources of a root, which share them, show the same.
FOUNDATION_EXPORT NSNotificationName const TSAdvancedFindSettingsDidChangeNotification;

/// The number of recent searches (and of recent replacement strings) kept when the setting is not set.
FOUNDATION_EXPORT const NSUInteger TSAdvancedFindDefaultHistoryLimit;
/// The most recent searches (and replacement strings) that can be kept.
FOUNDATION_EXPORT const NSUInteger TSAdvancedFindMaximumHistoryLimit;
/// The value of the AdvancedFindHistoryLimit setting as it is used: the default when it is not a number,
/// 0 when it is negative, the maximum when it is larger.
FOUNDATION_EXPORT NSUInteger TSAdvancedFindNormalizedHistoryLimit(id _Nullable value);
/// The options a recent search keeps: the known bits of TSRegexFindOptions.
FOUNDATION_EXPORT const TSRegexFindOptions TSAdvancedFindRecordedOptions;

/// One search, or one replacement, as the find field's menu of recent searches lists it: the find string, the
/// options and, for a replacement only, the replacement string and its syntax. Made when the search or replacement
/// starts, added when it has succeeded.
NS_SWIFT_NAME(AdvancedFindRecentSearch)
@interface TSAdvancedFindRecentSearch : NSObject <NSCopying>

@property (nonatomic, readonly, copy) NSString *findString;
/// nil for a search; for a replacement the replacement string, which may be empty.
@property (nonatomic, readonly, copy, nullable) NSString *replaceString;
@property (nonatomic, readonly) TSRegexFindOptions options;
/// The syntax of the replacement string; ICU for a search.
@property (nonatomic, readonly) TSRegexReplacementSyntax replacementSyntax;
@property (nonatomic, readonly) BOOL isReplacement;

- (instancetype)initWithFindString:(NSString *)findString replaceString:(nullable NSString *)replaceString
                           options:(TSRegexFindOptions)options replacementSyntax:(TSRegexReplacementSyntax)syntax NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
/// A stored record, or nil when it is not one of version 1 (no find string, a wrong type or value).
+ (nullable instancetype)recentSearchWithPropertyList:(id)propertyList;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, id> *propertyList;

@end

/// The state of the Advanced Find panel kept between launches (the AdvancedFind… settings).
/// The defaults are passed in, so tests can use their own.
NS_SWIFT_NAME(AdvancedFindSettings)
@interface TSAdvancedFindSettings : NSObject

@property (nonatomic) TSRegexFindOptions options;
/// Counts the changes of the find string and the options, however they are made (typing, the recent searches, the find
/// pasteboard): a match found before such a change is not taken as found, even when the change is undone later.
@property (nonatomic, readonly) NSUInteger conditionVersion;
@property (nonatomic) TSRegexReplacementSyntax replacementSyntax;
@property (nonatomic) BOOL inSelection;
@property (nonatomic) BOOL wraps;
/// The next search starts at the top of the text, then this turns itself off (OgreKit's "Origin: Top").
@property (nonatomic) BOOL startsFromTop;
@property (nonatomic) BOOL closesWhenDone;
/// The panel stays in front of the document windows. Settings writes it; the panel only reads it.
@property (nonatomic, readonly) BOOL panelFloats;
/// "Live Update" of the Find All list: the list searches again shortly after each edit.
@property (nonatomic) BOOL updatesResultsLive;
/// AdvancedFindHistoryLimit, normalized: the number of recent searches kept, and of recent replacement strings.
/// Setting it drops what is now beyond it from both histories.
@property (nonatomic) NSUInteger historyLimit;
/// The recent searches and replacements, latest first (AdvancedFindRecentSearches).
@property (nonatomic, readonly, copy) NSArray<TSAdvancedFindRecentSearch *> *recentSearches;
/// The recent replacement strings, latest first, for the replacement field's menu (AdvancedFindReplaceHistory).
@property (nonatomic, readonly, copy) NSArray<NSString *> *replaceHistory;

/// Shared with other applications through the find pasteboard.
@property (nonatomic, copy) NSString *findString;
@property (nonatomic, copy) NSString *replaceString;

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults findPasteboard:(nullable NSPasteboard *)pasteboard NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Reads the find pasteboard, which another application may have changed.
- (void)reloadFindStringFromPasteboard;
/// The current find string and options as a search, or with the replacement string and its syntax as a replacement;
/// nil when the find string is empty. It belongs to the histories as they are now: once they are cleared,
/// noting it adds nothing.
- (nullable TSAdvancedFindRecentSearch *)currentSearchReplacing:(BOOL)replacing;
/// Puts a search or replacement made by currentSearchReplacing: at the top of the recent searches (and, for a
/// replacement, its replacement string at the top of the recent replacement strings), unless the history it came
/// from has been cleared since.
- (void)noteSearch:(nullable TSAdvancedFindRecentSearch *)search;
/// Notes the current find string and options as a search.
- (void)noteFindString;
/// Puts the find string, the replacement string and the options of a recent search back, with a single
/// TSAdvancedFindSettingsDidChangeNotification. A search empties the replacement string and keeps the syntax.
- (void)restoreRecentSearch:(TSAdvancedFindRecentSearch *)search;
/// Drops what is beyond the limit from both histories, after AdvancedFindHistoryLimit was changed elsewhere.
- (void)trimHistories;
- (void)clearHistories;
- (void)clearFindHistory;
- (void)clearReplaceHistory;

@end

NS_ASSUME_NONNULL_END
