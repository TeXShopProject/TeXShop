// SPDX-License-Identifier: GPL-2.0-or-later
// The LaTeX Panel's buttons as TeXShop comes with them (Resources/LaTeXPanel/DefaultButtons.plist, made by
// Tests/make-latexpanel-catalog.py): the groups, the identifier of each button and shape, the tag of each button's
// cell, the commands and pictures of the shapes, the titles of the compiled panels in each language and the sizes
// of their matrices. The panel, the settings and the store of the user's changes share it; it never changes.
#import <Foundation/Foundation.h>
#import "TSLaTeXPanelButton.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupMath;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupGreek;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupSymbols;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupFunctions;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupInternational;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupEnvironments;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupTypeface;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupCustomized;

/// The most custom buttons there are: 5 rows of 6.
FOUNDATION_EXPORT const NSUInteger TSLaTeXPanelCustomLimit;

@interface TSLaTeXPanelCatalog : NSObject

/// The catalog inside TeXShop.
@property (class, readonly, nullable) TSLaTeXPanelCatalog *sharedCatalog;

- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
- (nullable instancetype)initWithPropertyList:(NSDictionary<NSString *, id> *)propertyList NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// The groups in the order of the panel's pages.
@property (readonly, copy) NSArray<NSString *> *groups;
/// The key of a group in completion.plist of the former versions.
- (nullable NSString *)legacyKeyOfGroup:(NSString *)group;

/// The buttons of a group as TeXShop comes with them, in the order of their places in completion.plist; for the
/// custom buttons, the twelve TeXShop comes with.
- (NSArray<TSLaTeXPanelButton *> *)defaultButtonsOfGroup:(NSString *)group;
- (nullable TSLaTeXPanelButton *)defaultButtonWithIdentifier:(NSString *)identifier;
/// The group of a button TeXShop comes with.
- (nullable NSString *)groupOfButton:(NSString *)identifier;
/// Whether a shape identifier is one of the shapes a button comes with.
- (BOOL)isDefaultShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;

/// The button of a cell of a group other than the custom buttons (whose tags are their places in the list).
- (nullable NSString *)buttonIdentifierOfTag:(NSInteger)tag inGroup:(NSString *)group;
/// The tag of the cell of a button TeXShop comes with; NSNotFound for none.
- (NSInteger)tagOfButton:(NSString *)identifier;
/// The place of a button in its group's list in completion.plist; NSNotFound for none.
- (NSInteger)legacyPositionOfButton:(NSString *)identifier;

/// The key under which the former versions kept the shape chosen for a button (LaTeXPanelShapes), if any.
- (nullable NSString *)legacyShapesKeyOfButton:(NSString *)identifier;
/// The button whose shape the former versions kept under a key of LaTeXPanelShapes.
- (nullable NSString *)buttonOfLegacyShapesKey:(NSString *)key;
/// The title one of the twelve custom buttons came with (Section, Subsection, ...).
- (nullable NSString *)legacyTitleOfButton:(NSString *)identifier;
/// The shape the former versions had under a number of LaTeXPanelShapes for a button (0 its own, the one its entry
/// of completion.plist filled), by a table fixed once and for all: not the order of the shapes here, which a later
/// catalog may change. Nil for a number they had not; the shape may be one this catalog no longer has.
- (nullable NSString *)legacyShapeOfButton:(NSString *)identifier number:(NSInteger)number;
/// What completion.plist came with for a button: what its entry had when the user had not changed it.
- (nullable NSString *)legacyCommandOfButton:(NSString *)identifier;

/// The title a compiled panel gives the cell of a button of words, in a language (an .lproj name; Base when the
/// language has none).
- (nullable NSString *)compiledTitleOfButton:(NSString *)identifier language:(nullable NSString *)language;
/// The languages of the compiled panels.
@property (readonly, copy) NSArray<NSString *> *languages;
/// The language of the compiled panels TeXShop shows: the first of the main bundle's localizations the catalog has;
/// nil for Base.
@property (readonly, copy, nullable) NSString *currentLanguage;
/// The title of a group, as the page of the compiled panel of a language has it (Base when the language has none).
- (NSString *)titleOfGroup:(NSString *)group language:(nullable NSString *)language;

/// How a button looks (the title rules of the LaTeX Panel). The present title of a button of words is the one its
/// compiled panel gives it: compiledTitle when the caller has it, else the catalog's in the language.
- (TSLaTeXPanelFace *)faceOfButton:(TSLaTeXPanelButton *)button compiledTitle:(nullable NSString *)compiledTitle
						  language:(nullable NSString *)language;

/// The matrix of a group: rows, columns and the tags of its cells from the top left, row by row (-1 for none).
- (NSInteger)rowsOfGroup:(NSString *)group;
- (NSInteger)columnsOfGroup:(NSString *)group;
- (NSArray<NSNumber *> *)tagsOfGroup:(NSString *)group;
/// The size of a cell of a group in the compiled panel of a language: the least width of a button of words.
- (NSSize)cellSizeOfGroup:(NSString *)group language:(nullable NSString *)language;
/// Whether the cells of a group are as wide as their widest title needs (Functions, Environments, Typeface,
/// Customized), or keep their width (the symbols and International).
- (BOOL)groupHasVariableWidth:(NSString *)group;

@end

NS_ASSUME_NONNULL_END
