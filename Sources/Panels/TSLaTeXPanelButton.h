// SPDX-License-Identifier: GPL-2.0-or-later
// The buttons of the LaTeX Panel as the panel and the settings show them: each button has one or more shapes, the
// texts it can insert, and shows the shape chosen. Values that never change once made.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The identifier of a button or shape the user made: "u:" and a UUID, in either case.
FOUNDATION_EXPORT BOOL TSLaTeXPanelIsUserIdentifier(NSString *identifier);
/// An identifier as identifiers are compared: the UUID of one the user made in capitals, any other as it is.
FOUNDATION_EXPORT NSString *TSLaTeXPanelNormalizedIdentifier(NSString *identifier);
/// Whether two identifiers name the same button or shape (TSLaTeXPanelNormalizedIdentifier).
FOUNDATION_EXPORT BOOL TSLaTeXPanelIdentifiersMatch(NSString *_Nullable one, NSString *_Nullable other);
/// A new identifier for a button or shape the user makes.
FOUNDATION_EXPORT NSString *TSLaTeXPanelNewUserIdentifier(void);

/// The name of what a text inserts (rule iii), from the text without its tokens #SEL#, #INS#, #PASTE# and its marks (•,
/// and •‹…› with its note): the environment it begins with, as figure for \begin{figure}, or \begin{…} when the name
/// is empty or from the selection only; or the command it begins with, as \textbf or \section*. Nil for a text that
/// begins with anything else.
FOUNDATION_EXPORT NSString *_Nullable TSLaTeXPanelInsertedName(NSString *command);
/// The title of a text that names no command (rule iv): up to 12 visible characters of its first line with any, after
/// the tokens #SEL#, #INS#, #PASTE# and the marks (•, and •‹…› with its note) are taken out, and … when more follow;
/// the tokens and a • for each mark when nothing else is visible; nil when there is not even a token or a mark (the
/// caller shows its word for blank).
FOUNDATION_EXPORT NSString *_Nullable TSLaTeXPanelTextTitle(NSString *command);
/// The title rules iii and iv give a text: the name of what it inserts, else its text title, else the word for blank.
FOUNDATION_EXPORT NSString *TSLaTeXPanelDerivedTitle(NSString *command);
/// A text without its tokens #SEL#, #INS#, #PASTE# and its marks (•, and •‹…› with its note), found in one scan from
/// the left.
FOUNDATION_EXPORT NSString *TSLaTeXPanelCommandWithoutMarks(NSString *command);
/// A text without the marks #SEL#, #INS# and #PASTE#, as VoiceOver reads a command.
FOUNDATION_EXPORT NSString *TSLaTeXPanelPlainCommand(NSString *command);
/// The name of a shape in the menus of a button, its VoiceOver actions and the pane's rows: the title of rule iv
/// (TSLaTeXPanelTextTitle), or the word for blank when not even a mark is there.
FOUNDATION_EXPORT NSString *TSLaTeXPanelShapeName(NSString *command);
/// A command as a button showing a picture is read and as the settings search finds it: whole, without the marks
/// #SEL#, #INS# and #PASTE#; the name of the shape when that shows nothing.
FOUNDATION_EXPORT NSString *TSLaTeXPanelCommandName(NSString *command);
/// The title of a text that shows nothing and has no mark: "(Blank)" in the language of the app.
FOUNDATION_EXPORT NSString *TSLaTeXPanelBlankTitle(void);
/// Names told apart: while some are the same, each of those not numbered yet gets its place (1 for the first) by the
/// format, a string with %@ for the name and %lu for the place; when all of those are numbered already, all of them
/// get it again. Places are each their own, so the names end up all different.
FOUNDATION_EXPORT NSArray<NSString *> *TSLaTeXPanelDistinctNames(NSArray<NSString *> *names, NSString *format);

@interface TSLaTeXPanelShape : NSObject <NSCopying>

- (instancetype)initWithIdentifier:(NSString *)identifier command:(NSString *)command
					defaultCommand:(nullable NSString *)defaultCommand pictureName:(nullable NSString *)pictureName;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, copy) NSString *identifier;
/// What the shape inserts; empty for a draft.
@property (readonly, copy) NSString *command;
/// For a shape TeXShop comes with: what it inserts and its picture, if any.
@property (readonly, copy, nullable) NSString *defaultCommand;
/// The picture a shape TeXShop comes with has in the catalog; nil for a shape of the user's.
@property (readonly, copy, nullable) NSString *pictureName;

/// What the user gave the shape in Settings › LaTeX Panel (§4 of the settings): its title, what it is for, its icon,
/// and whether it shows its title though it has an icon. Nil for the title and what it is for: as the shape came (the
/// catalog's for a shape TeXShop comes with, none for one of the user's); an empty title is the title made from what it
/// inserts. Nil for the icon: the picture it came with (pictureName). None of them changes when the command does.
@property (readonly, copy, nullable) NSString *title;
@property (readonly, copy, nullable) NSString *usage;
@property (readonly, copy, nullable) NSString *iconName;
@property (readonly) BOOL prefersTitle;
/// The icon of the shape: the one chosen, else the picture it came with; nil for none.
@property (readonly, copy, nullable) NSString *effectivePictureName;
/// Whether nothing is written in the shape: no command, title, description or icon.
@property (readonly, getter=isBlank) BOOL blank;

/// Whether the shape inserts anything: a shape with an empty command is a draft, and the panel does not use it.
@property (readonly, getter=isUsable) BOOL usable;
/// Whether the shape is one TeXShop comes with.
@property (readonly, getter=isDefault) BOOL isDefault;
/// The picture shown for the shape: its icon (effectivePictureName), unless it shows its title.
@property (readonly, copy, nullable) NSString *shownPictureName;

/// A shape with all it holds given (title, usage, icon: nil for as it came).
- (instancetype)initWithIdentifier:(NSString *)identifier command:(NSString *)command defaultCommand:(nullable NSString *)defaultCommand
					   pictureName:(nullable NSString *)pictureName title:(nullable NSString *)title usage:(nullable NSString *)usage
						  iconName:(nullable NSString *)iconName prefersTitle:(BOOL)prefersTitle NS_DESIGNATED_INITIALIZER;

- (TSLaTeXPanelShape *)shapeWithCommand:(NSString *)command;
- (TSLaTeXPanelShape *)shapeWithTitle:(nullable NSString *)title;
- (TSLaTeXPanelShape *)shapeWithUsage:(nullable NSString *)usage;
/// The same shape with an icon (nil for the picture it came with) and whether it shows its title.
- (TSLaTeXPanelShape *)shapeWithIconName:(nullable NSString *)iconName prefersTitle:(BOOL)prefersTitle;
/// The same shape as TeXShop comes with it: its command, title, description and picture as they came.
- (TSLaTeXPanelShape *)shapeAsItCame;

@end

@interface TSLaTeXPanelButton : NSObject <NSCopying>

- (instancetype)initWithIdentifier:(NSString *)identifier group:(NSString *)group explicitTitle:(nullable NSString *)explicitTitle
							shapes:(NSArray<TSLaTeXPanelShape *> *)shapes chosenShapeIdentifier:(nullable NSString *)chosenShapeIdentifier
			defaultShapeIdentifier:(nullable NSString *)defaultShapeIdentifier NS_DESIGNATED_INITIALIZER;
/// A button with no default shape: one of the user's.
- (instancetype)initWithIdentifier:(NSString *)identifier group:(NSString *)group explicitTitle:(nullable NSString *)explicitTitle
							shapes:(NSArray<TSLaTeXPanelShape *> *)shapes chosenShapeIdentifier:(nullable NSString *)chosenShapeIdentifier;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *group;
/// The title the user gave a custom button; nil when it shows the name of what it inserts.
@property (readonly, copy, nullable) NSString *explicitTitle;
@property (readonly, copy) NSArray<TSLaTeXPanelShape *> *shapes;
/// The shape chosen to be shown, as kept (Chosen); nil when none is kept, and the implicit shape is shown.
@property (readonly, copy, nullable) NSString *chosenShapeIdentifier;
/// The shape the catalog gives the button to insert when none is chosen (Default): only a button TeXShop comes with may
/// have one, and it is never kept in the stored value. It names a shape, wherever it is in the order.
@property (readonly, copy, nullable) NSString *defaultShapeIdentifier;
/// The shape of defaultShapeIdentifier among the shapes, usable or not; nil when there is none.
@property (readonly, nullable) TSLaTeXPanelShape *defaultShape;

@property (readonly, copy) NSArray<TSLaTeXPanelShape *> *usableShapes;
/// The name of a usable shape of the button as menus and VoiceOver say it: TSLaTeXPanelShapeName, told apart from the
/// names of the other usable shapes by TSLaTeXPanelDistinctNames with their places among them.
- (NSString *)spokenNameOfShape:(TSLaTeXPanelShape *)shape;
/// The shape the button shows and inserts: the one chosen, or when it is not usable the implicit shape.
@property (readonly, nullable) TSLaTeXPanelShape *displayedShape;
/// The shape chosen when none is kept, and in place of a chosen one that cannot be used: the default shape while it is
/// usable, else the first usable shape in the present order. Everything that decides the shape a button shows without
/// a usable choice (the panel, the settings, the store, migration, duplicating) goes by this one rule.
@property (readonly, nullable) TSLaTeXPanelShape *implicitShape;
/// The shape kept as chosen, if it is there.
@property (readonly, nullable) TSLaTeXPanelShape *chosenShape;
/// Whether the button can be pressed: it has a usable shape.
@property (readonly, getter=isUsable) BOOL usable;
/// Whether the button is a custom button: one the user added in an empty place (its identifier is one the user made).
@property (readonly, getter=isCustom) BOOL custom;

- (nullable TSLaTeXPanelShape *)shapeWithIdentifier:(NSString *)identifier;

- (TSLaTeXPanelButton *)buttonWithShapes:(NSArray<TSLaTeXPanelShape *> *)shapes;
- (TSLaTeXPanelButton *)buttonWithChosenShapeIdentifier:(nullable NSString *)identifier;
- (TSLaTeXPanelButton *)buttonWithExplicitTitle:(nullable NSString *)title;
/// The same button with the command of one shape changed; the button itself when it has no such shape.
- (TSLaTeXPanelButton *)buttonWithCommand:(NSString *)command ofShape:(NSString *)shapeIdentifier;
/// A custom button of the user's with what this one shows: a new identifier, and each shape under a new identifier
/// with its command written out, the ones TeXShop came with too. A shape kept as chosen is chosen in the copy under
/// its new identifier; with none kept, none is kept in the copy. The copy has no default shape: when it would then show
/// another shape than the one this button shows (its default shape at work), the copy of that one is chosen in it. A
/// button with no shape gives the copy one empty shape.
- (TSLaTeXPanelButton *)duplicateButton;

@end

/// How a button looks: a picture, or a title. A button without a usable shape is shown but cannot be pressed.
@interface TSLaTeXPanelFace : NSObject

- (instancetype)initWithTitle:(NSString *)title pictureName:(nullable NSString *)pictureName
		   accessibilityLabel:(NSString *)accessibilityLabel enabled:(BOOL)enabled NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, copy) NSString *title;
@property (readonly, copy, nullable) NSString *pictureName;
@property (readonly, copy) NSString *accessibilityLabel;
@property (readonly, getter=isEnabled) BOOL enabled;

@end

NS_ASSUME_NONNULL_END
