// SPDX-License-Identifier: GPL-2.0-or-later
// The sheet of Settings › LaTeX Panel that chooses the icon of a shape: LaTeX, the pictures of the panel's shapes and
// the 49 templates of the generic icons; Letters, the pictures of Greek and International; or Symbols, the SF Symbols of the generic icons; filtered by their names and
// commands. It opens with the shape's icon chosen, or with none the picture of a shape of the panel that inserts the
// same command.
#import <Cocoa/Cocoa.h>

@class TSLaTeXPanelCatalog;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSLaTeXPanelIconKind) {
	TSLaTeXPanelIconKindLaTeX = 0,
	TSLaTeXPanelIconKindLetters = 1,
	TSLaTeXPanelIconKindSymbols = 2,
};

/// The icons of the sheet, drawn in a grid; a click chooses one, a double click chooses it and closes the sheet.
@interface TSLaTeXPanelIconGrid : NSView <NSViewToolTipOwner>
/// The names of the icons shown, after the filter.
@property (readonly, copy) NSArray<NSString *> *shownNames;
@property (nonatomic, copy, nullable) NSString *selectedName;
/// The frame of an icon shown, in the grid's flipped coordinates; NSZeroRect for one not shown.
- (NSRect)frameOfName:(NSString *)name;
/// What a click on an icon does; for checks.
- (void)clickName:(NSString *)name count:(NSInteger)count;
@end

@interface TSLaTeXPanelIconPicker : NSObject

- (instancetype)initWithCatalog:(TSLaTeXPanelCatalog *)catalog language:(nullable NSString *)language NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// The pictures of the panel's shapes in the order of the catalog, then the templates (tpl-NN); the pictures of the
/// letters (those of Greek and International); and the SF Symbols (sf:<name>).
@property (readonly, copy) NSArray<NSString *> *latexNames, *letterNames, *symbolNames;
/// The texts an icon is found by: the commands of the shapes with that picture, the name and command of a template, the
/// name of a symbol.
- (NSArray<NSString *> *)filterTextsOfName:(NSString *)name;
/// The picture of a shape of the panel that inserts `command` (spaces around it aside); nil for none.
- (nullable NSString *)pictureMatchingCommand:(NSString *)command;

@property (readonly) NSPanel *panel;
@property (readonly) NSSegmentedControl *kindControl;
@property (readonly) NSSearchField *searchField;
@property (readonly) TSLaTeXPanelIconGrid *grid;
@property (readonly) NSButton *chooseButton, *cancelButton;
@property (readonly) TSLaTeXPanelIconKind kind;

/// Makes the sheet ready: no filter, the icon `current` chosen (else the picture matching `command`), and its kind shown.
- (void)prepareWithIcon:(nullable NSString *)current command:(NSString *)command;
/// What `completion` is given when the sheet closes: the icon chosen, or nil for Cancel.
@property (copy, nullable) void (^completion)(NSString *_Nullable icon);
- (void)showKind:(TSLaTeXPanelIconKind)kind;
- (void)setFilter:(NSString *)text;
- (IBAction)choose:(nullable id)sender;
- (IBAction)cancel:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
