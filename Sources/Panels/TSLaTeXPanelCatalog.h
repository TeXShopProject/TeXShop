// SPDX-License-Identifier: GPL-2.0-or-later
// The LaTeX Panel's buttons as TeXShop comes with them (Resources/LaTeXPanel/DefaultButtons.plist, made by
// Tests/make-latexpanel-catalog.py from the layout file): the groups, the row of the panel each is in, the columns and
// rows of each page and its empty places, the identifier of each button and shape, the tag of each button's cell, the
// commands and pictures of the shapes, their titles and descriptions, the titles of the pages in each language and the
// least sizes of their cells, and what the former versions kept. The panel, the settings and the store of the user's
// changes share it; it never changes.
#import <Foundation/Foundation.h>
#import "TSLaTeXPanelButton.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupMath;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupGreek;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupSymbols;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupArrowsLogic;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupInternational;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupFunctions;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupEnvironments;
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupTypeface;
/// The Document page (the Custom page of the former versions, whose key it keeps).
FOUNDATION_EXPORT NSString *const TSLaTeXPanelGroupCustomized;

/// The two rows of the panel, each showing one of its pages.
typedef NS_ENUM(NSInteger, TSLaTeXPanelTier) {
	TSLaTeXPanelTierUpper = 0,
	TSLaTeXPanelTierLower = 1,
};

@interface TSLaTeXPanelCatalog : NSObject

/// The catalog inside TeXShop.
@property (class, readonly, nullable) TSLaTeXPanelCatalog *sharedCatalog;

- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
- (nullable instancetype)initWithPropertyList:(NSDictionary<NSString *, id> *)propertyList NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// The groups in the order of the panel's pages: those of the upper row, then those of the lower row.
@property (readonly, copy) NSArray<NSString *> *groups;
/// The row of the panel a group is in.
- (TSLaTeXPanelTier)tierOfGroup:(NSString *)group;
/// The groups of a row of the panel, in their order.
- (NSArray<NSString *> *)groupsOfTier:(TSLaTeXPanelTier)tier;
/// The key of a group in completion.plist of the former versions, for the groups migration takes (the custom buttons
/// of the former versions, whose page is now the Document page).
- (nullable NSString *)legacyKeyOfGroup:(NSString *)group;

/// The buttons of a group as TeXShop comes with them, in the order of their tags.
/// TeXShop comes with. Each has the default shape the catalog gives it (Default), if any: a catalog whose Default is not
/// one of the button's own shapes that inserts something is not read.
- (NSArray<TSLaTeXPanelButton *> *)defaultButtonsOfGroup:(NSString *)group;
- (nullable TSLaTeXPanelButton *)defaultButtonWithIdentifier:(NSString *)identifier;
/// The group of a button TeXShop comes with.
- (nullable NSString *)groupOfButton:(NSString *)identifier;
/// Whether a shape identifier is one of the shapes a button comes with.
- (BOOL)isDefaultShape:(NSString *)shapeIdentifier ofButton:(NSString *)buttonIdentifier;
/// The button TeXShop comes with that has a shape.
- (nullable NSString *)buttonOfDefaultShape:(NSString *)shapeIdentifier;
/// Where a button TeXShop comes with is used: m (in math), d (in displayed math), md (in math, inline or displayed),
/// t (in text), tp (in text, as a paragraph), mt (in math or in text).
- (nullable NSString *)modeOfButton:(NSString *)identifier;

/// The button TeXShop comes with in a cell of a group; nil for an empty place.
- (nullable NSString *)buttonIdentifierOfTag:(NSInteger)tag inGroup:(NSString *)group;
/// The tag of the cell of a button TeXShop comes with; NSNotFound for none.
- (NSInteger)tagOfButton:(NSString *)identifier;
/// The empty places of a page: the tags with no button TeXShop comes with, where the user's own buttons go.
- (NSIndexSet *)emptyTagsOfGroup:(NSString *)group;

/// What a shape TeXShop comes with has, by its identifier: its short title (Functions, Environments, Typeface), its
/// title in a language (an .lproj name; Base when the language has none, nil for a shape without titles), what it is
/// for in a language (Base when the language has none), whether it cannot be typeset without a selection, the
/// commands of the same meaning a search finds it by, and the shape of the former catalog with the same command.
- (nullable NSString *)titleBaseOfShapeIdentifier:(NSString *)shapeIdentifier;
- (nullable NSString *)titleOfShapeIdentifier:(NSString *)shapeIdentifier language:(nullable NSString *)language;
- (nullable NSString *)usageOfShapeIdentifier:(NSString *)shapeIdentifier language:(nullable NSString *)language;
- (BOOL)shapeIdentifierNeedsSelection:(NSString *)shapeIdentifier;
- (NSArray<NSString *> *)aliasesOfShapeIdentifier:(NSString *)shapeIdentifier;
- (nullable NSString *)legacyIdentifierOfShapeIdentifier:(NSString *)shapeIdentifier;
/// What a Mode tells of where a shape is used, in a language (Base when the language has none): only md and mt have it.
- (nullable NSString *)usageOfMode:(NSString *)mode language:(nullable NSString *)language;
/// What the description of a shape with marks adds, in a language (Base when the language has none).
- (NSString *)markUsageInLanguage:(nullable NSString *)language;

/// The titles (Section, Subsection, ...) and the commands of the twelve custom buttons the former versions came with,
/// in their order (completion.plist up to 6.00): an entry that is not the one at its place becomes a button of the
/// user's in an empty place when completion.plist is taken in.
@property (readonly, copy) NSArray<NSString *> *legacyCustomTitles;
@property (readonly, copy) NSArray<NSString *> *legacyCustomCommands;
/// A button of the Document page before the page was laid out again (Customized.0 to Customized.11 then, which name
/// other buttons now), by its very identifier then: its shapes as they came and its Default. Nil for any other
/// identifier (no number is read from it).
- (nullable TSLaTeXPanelButton *)formerCustomButtonWithIdentifier:(NSString *)identifier;
/// The title that button had as it came; nil for any other identifier.
- (nullable NSString *)formerCustomTitleOfButton:(NSString *)identifier;
/// The keys under which the former versions kept the shapes chosen (LaTeXPanelShapes), in order.
@property (readonly, copy) NSArray<NSString *> *legacyShapesKeys;
/// The shape a number kept under a key of LaTeXPanelShapes meant, by a table fixed once and for all: not the order of
/// the shapes here. Nil for a number the former versions had not, and for one whose shape is no longer one to choose
/// (it moved to a button of one shape).
- (nullable NSString *)legacyShapeOfKey:(NSString *)key number:(NSInteger)number;
/// The button of the former versions whose shape a key of LaTeXPanelShapes kept.
- (nullable NSString *)legacyButtonOfKey:(NSString *)key;

/// The languages of the compiled panels.
@property (readonly, copy) NSArray<NSString *> *languages;
/// The language of the compiled panels TeXShop shows: the first of the main bundle's localizations the catalog has;
/// nil for Base.
@property (readonly, copy, nullable) NSString *currentLanguage;
/// The title of a group in a language (Base when the language has none).
- (NSString *)titleOfGroup:(NSString *)group language:(nullable NSString *)language;

/// How a button looks on the panel and in the settings (the title rules of the LaTeX Panel): its picture or title,
/// whether it can be pressed, and its name as VoiceOver reads it (nameOfButton:language:).
- (TSLaTeXPanelFace *)faceOfButton:(TSLaTeXPanelButton *)button language:(nullable NSString *)language;
/// The name of a button: the name the user gave it, else the name of the shape it shows (nameOfShape:language:), else
/// the title it shows without a usable shape.
- (NSString *)nameOfButton:(TSLaTeXPanelButton *)button language:(nullable NSString *)language;
/// The name of a shape (menus, tooltips, VoiceOver): the title given it; else, with none given, for a shape TeXShop
/// comes with its title in the language, else its short title; else the name of what it inserts or its text title
/// (rules iii and iv). Changing the command does not change a title.
- (NSString *)nameOfShape:(TSLaTeXPanelShape *)shape language:(nullable NSString *)language;
/// The title a shape TeXShop comes with has when none is given (rule ii): International its title in the language, the
/// Document page none, the others their short titles; nil for none and for a shape of the user's.
- (nullable NSString *)defaultTitleOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group language:(nullable NSString *)language;
/// The title a shape shows: the one given, else (none given) its default title, else the name of what it inserts or a
/// few of its characters (TSLaTeXPanelDerivedTitle).
- (NSString *)titleOfShape:(TSLaTeXPanelShape *)shape group:(NSString *)group language:(nullable NSString *)language;
/// The name of a usable shape of a button in the chevron's and the right-click menus and the VoiceOver actions: its
/// name (nameOfShape:language:), told apart from the names of the button's other usable shapes by
/// TSLaTeXPanelDistinctNames with their places among them. A shape the button cannot use has its name alone.
- (NSString *)nameOfShape:(TSLaTeXPanelShape *)shape inButton:(TSLaTeXPanelButton *)button language:(nullable NSString *)language;
/// What a shape is for: the description given it (nil for an empty one); else, with none given, for a shape TeXShop
/// comes with the description of where its button is used (Mode md, mt), then its own, then what its marks are for
/// when it came with any, in the language (Base when the language has none); nil when it has none of them.
- (nullable NSString *)usageOfShape:(TSLaTeXPanelShape *)shape language:(nullable NSString *)language;

/// The matrix of a group: rows, columns and the tags of its cells from the top left, row by row.
- (NSInteger)rowsOfGroup:(NSString *)group;
- (NSInteger)columnsOfGroup:(NSString *)group;
- (NSArray<NSNumber *> *)tagsOfGroup:(NSString *)group;
/// The least size of a cell of a group in a language, as the compiled panel has it.
- (NSSize)cellSizeOfGroup:(NSString *)group language:(nullable NSString *)language;
/// Whether the cells of a group are as wide as their widest title needs (Functions, Environments, Typeface,
/// Customized; Chemistry and Numbering of the in-house catalog), or keep their width (the symbols and International).
- (BOOL)groupHasVariableWidth:(NSString *)group;

@end

NS_ASSUME_NONNULL_END
