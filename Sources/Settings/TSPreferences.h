/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSPreferences.h 133 2006-05-21 11:52:24Z fingolfin $
 *
 * Created by dirk on Thu Dec 07 2000.
 *
 */

#import <AppKit/AppKit.h>
#import "TSSettingsCategory.h"

@class TSKeyBindingsController, TSDroppedFileListController, HelpDocuments;
@class TSSettingsChangeNotes;
@interface TSPreferences : NSObject
{
	IBOutlet NSWindow	*_prefsWindow;			/*" connected to the window "*/
	IBOutlet NSTextField	*_documentFontTextField;	/*" connected to "Document Font" "*/
	IBOutlet NSButton		*_documentFontDefaultButton;	/*" gives the source the default font again "*/
    IBOutlet NSTextField	*_consoleFontTextField;     /*" connected to "Console Font" */
	IBOutlet NSMatrix	*_sourceWindowPosMatrix;	/*" connected to "Source Window Position" "*/
	IBOutlet NSButton	*_docWindowPosButton;		/* connected to set current position button */
    IBOutlet NSButton	*_consoleWindowPosButton;		/* connected to set current position button */
    IBOutlet NSMatrix	*_consoleWindowPosMatrix;		/* connected to set current position button */
	IBOutlet NSMatrix		*_commandCompletionMatrix; /* select ESCAPE or TAB */
	IBOutlet NSMatrix       *_findMatrix;                   /* connected to Find Panel */
	IBOutlet NSButton       *_findPanelFloatsButton;
	IBOutlet NSPopUpButton  *_findHistoryLimitPopup;
    IBOutlet NSMatrix       *_lineSizeMatrix;               /* connected to Line Number Size */
    IBOutlet NSMatrix       *_wrapMatrix;                    /* connected to Wrap Panel */

    IBOutlet NSButton       *_tabIndentButton;		    /*" connected to "Use Tab" "*/
    IBOutlet NSButton       *_syntaxColorLineButton;    /*" connected to "Syntax Active Line Coloring" "*/
    IBOutlet NSButton       *_blockCursorButton;        /*" connected to "Block Cursor" "*/
    IBOutlet NSButton       *_macroButton;              /*" connected to "Font for Log and Macro" "*/
	IBOutlet NSButtonCell   *_selectActivateButton;     /*" connected to "Select on Activate" "*/
	IBOutlet NSButtonCell	*_parensMatchButton;		/*" connected to "Parens Matching "*/
	IBOutlet NSButtonCell	*_spellCheckButton;		    /*" connected to "SpellChecking "*/
    IBOutlet NSButtonCell   *_autoSpellCorrectButton;   /*" connect to "Auto Spell Correcting "*/
    IBOutlet NSButtonCell   *_editorAddBracketsButton;  /*" connect to "Editor Can Add Brackets "*/
	IBOutlet NSButtonCell	*_autoCompleteButton;		/*" connected to "Auto Completion "*/
	IBOutlet NSButtonCell	*_bibDeskCompleteButton;	/*" connected to BibDesk Completions "*/
	IBOutlet NSButtonCell	*_lineNumberButton;			/*" connected to Line Number "*/
    IBOutlet NSButtonCell	*_tagMenuButton;			/*" connected to Line Number "*/
	IBOutlet NSButtonCell	*_midEastButton; /*" connected to Arabic, Persian, Hebrew "*/
	IBOutlet NSButton		*_externalEditorButton;		/*" use external editor "*/
	IBOutlet NSPopUpButton	*_defaultEncodeMatrix;		/*" text encoding "*/
    IBOutlet NSPopUpButton  *_openAsTabsMatrix;     /*" windows opening behavior "*/
	IBOutlet NSMatrix	*_pdfWindowPosMatrix;		/*" connected to "PDF Window Position" "*/
	IBOutlet NSButton	*_pdfWindowPosButton;		/* connected to current position button */
    IBOutlet NSMatrix    *_htmlWindowPosMatrix;        /*" connected to "HTML Window Position" "*/
    IBOutlet NSButton    *_htmlWindowPosButton;        /* connected to current position button */
	IBOutlet NSTextField	*_magTextField;			/*" connected to magnification text field "*/
	IBOutlet NSTextField	*_texCommandTextField;		/*" connected to "TeX program" "*/
	IBOutlet NSTextField	*_latexCommandTextField;	/*" connected to "Latex program" "*/
	IBOutlet NSButton	*_escapeWarningButton;		/*" connected to "Shell Escape Warning" "*/
	IBOutlet NSTextField	*_texGSCommandTextField;	/*" connected to "Tex + GS" "*/
	IBOutlet NSTextField	*_latexGSCommandTextField;	/*" connected to "Latex + GS" "*/
	IBOutlet NSTextField	*_tetexBinPathField;		/*" connected to tetex bin path "*/
    IBOutlet NSTextField    *_altPathField;             /*" connected to alternate path "*/
	IBOutlet NSTextField	*_gsBinPathField;		/*" connected to tetex bin path "*/
	IBOutlet NSTextField	*_texScriptCommandTextField;	/*" connected to "Personal Tex" "*/
	IBOutlet NSTextField	*_latexScriptCommandTextField; /*" connected to Personal Latex" "*/
	IBOutlet NSMatrix	*_defaultScriptMatrix;		/*" connected to "Default Script" "*/
	IBOutlet NSMatrix       *_defaultMetaPostMatrix;        /*" connected to "MetaPost" "*/
	IBOutlet NSMatrix       *_defaultBibtexMatrix;          /*" connected to "Bibtex" "*/ // comment out by Terada
	IBOutlet NSMatrix	*_syncMatrix;			/*" connected to "Sync Method" "*/
	IBOutlet NSMatrix	*_defaultCommandMatrix;		/*" connected to "Default Program" "*/
	IBOutlet NSMatrix	*_consoleMatrix;		/*" connected to "Show Console" "*/
    IBOutlet NSTextField *tabIndentField;
    IBOutlet NSTextField *firstParagraphIndentField;
    IBOutlet NSTextField *remainingParagraphIndentField;
    IBOutlet NSTextField *interlineSpacingField;
    IBOutlet NSButton   *_syncTabButton;
	IBOutlet NSButton       *_autoPDFButton;
	IBOutlet NSButton       *_ptexUtfOutputButton;          // zenitani 1.35 (C)
	IBOutlet NSButton		*_convertUTFButton;
    IBOutlet NSButton       *_openRootFileButton;
    IBOutlet NSButton       *_miniaturizeRootFileButton;
//	IBOutlet NSColorWell	*_sourceBackgroundColorWell;
 //   IBOutlet NSColorWell	*_sourceTextColorWell;
//	IBOutlet NSColorWell	*_previewBackgroundColorWell;
//	IBOutlet NSColorWell	*_consoleBackgroundColorWell;
//	IBOutlet NSColorWell	*_consoleForegroundColorWell;
//	IBOutlet NSColorWell	*_highlightBracesColorWell;
	IBOutlet NSMatrix		*_consoleResizeMatrix;
    IBOutlet NSMatrix       *_blockWidthMatrix;
    IBOutlet NSMatrix       *_blockSideMatrix;
 
	IBOutlet NSButton *_showInvisibleCharactersButton; // added by Terada
	IBOutlet NSButton *_showTabCharacterButton; // added by Terada
	IBOutlet NSButton *_showSpaceCharacterButton; // added by Terada
	IBOutlet NSButton *_showNewLineCharacterButton; // added by Terada
	IBOutlet NSButton *_showFullwidthSpaceCharacterButton; // added by Terada
	IBOutlet NSPopUpButton *_TabCharacterKindPopup; // added by Terada
	IBOutlet NSPopUpButton *_SpaceCharacterKindPopup; // added by Terada
	IBOutlet NSPopUpButton *_NewLineCharacterKindPopup; // added by Terada
	IBOutlet NSPopUpButton *_FullwidthSpaceCharacterKindPopup; // added by Terada
	IBOutlet NSButton *_alwaysHighlightButton; // added by Terada
	IBOutlet NSButton *_highlightContentButton; // added by Terada
	IBOutlet NSButton *_showIndicatorForMoveButton; // added by Terada
	IBOutlet NSButton *_beepButton; // added by Terada
	IBOutlet NSButton *_flashBackgroundButton; // added by Terada
	IBOutlet NSButton *_checkBraceButton; // added by Terada
	IBOutlet NSButton *_checkBracketButton; // added by Terada
	IBOutlet NSButton *_checkSquareBracketButton; // added by Terada
	IBOutlet NSButton *_checkParenButton; // added by Terada
	IBOutlet NSTextField *_kpsetoolField; // added by Terada
	IBOutlet NSTextField *_bibTeXengineField; // added by Terada
	IBOutlet NSButtonCell *_makeatletterButton; // added by Terada
	IBOutlet NSButtonCell *_expl3SyntaxColorButton;
	IBOutlet NSButton *_highlightFullwidthSymbolsButton;
	IBOutlet NSButton *_indexColorStartButton;
	IBOutlet NSButton *_autoSaveEnabledButton;
	IBOutlet NSButton *_keepBackupButton;
	IBOutlet NSButton *_saveEncodingMenuButton;
    
    IBOutlet NSTextField *_HtmlHomeField;
    
    IBOutlet NSButton  *_sparkleAutomaticButton;
    IBOutlet NSMatrix  *_sparkleIntervalMatrix;
    
    IBOutlet NSButton  *_useNewToolbarButton;
    
    IBOutlet NSButton *_texAwareSpellCheckButton;
    IBOutlet NSButton *_editSpellingExclusionsButton;
    IBOutlet NSButtonCell   *_spellCheckCommands;
    IBOutlet NSButtonCell   *_spellCheckParameters;
    IBOutlet NSButtonCell   *_spellCheckComments;

    IBOutlet NSPopUpButton  *dictionaryPopup;
	IBOutlet NSButton *_displayAsBookButton;
	IBOutlet NSButton *_linkPopupsButton;
	IBOutlet NSButton *_scrollPageTurnButton;
	IBOutlet NSButton *_arrowKeysPageButton;
	IBOutlet NSButton *_fullScreenKeepsDisplayButton;
	IBOutlet NSButton *_linkPopupPageLabelButton;
	IBOutlet NSPopUpButton	*_pageStylePopup;// mitsu 1.29 (O) /*" connected to page style popup button "*/
	IBOutlet NSMatrix       *_firstPageMatrix;// /*" radio buttons for first page left or right in multipage display "*/
	IBOutlet NSPopUpButton	*_resizeOptionPopup;// mitsu 1.29 (O) /*" connected to resize option popup button "*/
	IBOutlet NSPopUpButton	*_imageCopyTypePopup;// mitsu 1.29 (O) /*" connected to image copy type popup button "*/
	IBOutlet NSPopUpButton	*_mouseModePopup;// mitsu 1.29 (O) /*" connected to default mouse mode popup button "*/
	IBOutlet NSButton	*_colorMapButton;// mitsu 1.29 (O)
	// IBOutlet NSColorWell	*_copyForeColorWell;// mitsu 1.29 (O)
	// IBOutlet NSColorWell	*_copyBackColorWell;// mitsu 1.29 (O)
	IBOutlet NSPopUpButton	*_colorParam1Popup;// mitsu 1.29 (O)
	IBOutlet NSMatrix	*_afterTypesettingMatrix;
    IBOutlet NSButton *useTwoWindowsButton;
    IBOutlet NSButton *useOneWindowButton;
    IBOutlet NSButton *useLeftSourceButton;
    IBOutlet NSButton *useRightSourceButton;
    
    // Color Tab
    IBOutlet NSPopUpButton  *LiteStyle;
    IBOutlet NSPopUpButton  *DarkStyle;
    //Actual Colors
    IBOutlet NSColorWell    *SourceTextColorWell;
    IBOutlet NSColorWell    *SourceBackgroundColorWell;
    IBOutlet NSColorWell    *SourceInsertionPointColorWell;
    IBOutlet NSButton       *SourceInsertionPointSystemColorButton;
    IBOutlet NSColorWell    *SourceSelectionColorWell;
    IBOutlet NSButton       *SourceSelectionSystemColorButton;
    IBOutlet NSColorWell    *PreviewBackgroundColorWell;
    IBOutlet NSColorWell    *ConsoleTextColorWell;
    IBOutlet NSColorWell    *ConsoleBackgroundColorWell;
    IBOutlet NSColorWell    *LogTextColorWell;
    IBOutlet NSColorWell    *LogBackgroundColorWell;
    IBOutlet NSColorWell    *SyntaxCommentColorWell;
    IBOutlet NSColorWell    *SyntaxCommandColorWell;
    IBOutlet NSColorWell    *SyntaxMarkerColorWell;
    IBOutlet NSColorWell    *SyntaxIndexColorWell;
    IBOutlet NSColorWell    *FootnoteColorWell;
    IBOutlet NSColorWell    *EntryColorWell;
    
    IBOutlet NSColorWell    *EditorHighlightBracesColorWell;
    IBOutlet NSColorWell    *EditorHighlightContentColorWell;
    IBOutlet NSColorWell    *EditorInvisibleCharColorWell;
    IBOutlet NSColorWell    *EditorHighlightZenkakuSymbolColorWell;
    IBOutlet NSColorWell    *EditorHighlightZenkakuSymbolBackgroundColorWell;
    IBOutlet NSColorWell    *EditorFlashColorWell;
    IBOutlet NSColorWell    *EditorReverseSyncColorWell;
    IBOutlet NSColorWell    *PreviewDirectSyncColorWell;
    IBOutlet NSColorWell    *SourceAlphaColorWell;
    IBOutlet NSColorWell    *PreviewAlphaColorWell;
    IBOutlet NSColorWell    *ConsoleAlphaColorWell;
    IBOutlet NSColorWell    *ImageForegroundColorWell;
    IBOutlet NSColorWell    *ImageBackgroundColorWell;
    
    IBOutlet NSColorWell    *BlockCursorColorWell;
    
    IBOutlet NSColorWell    *XMLCommentColorWell;
    IBOutlet NSColorWell    *XMLTagColorWell;
    IBOutlet NSColorWell    *XMLSpecialColorWell;  // for &
    IBOutlet NSColorWell    *XMLParameterColorWell;
    IBOutlet NSColorWell    *XMLValueColorWell;
    
    IBOutlet NSColorWell    *explFunctionColorWell;
    IBOutlet NSColorWell    *explVariableColorWell;
    IBOutlet NSColorWell    *explIntenseFunctionColorWell;
    IBOutlet NSColorWell    *explIntenseVariableColorWell;
    IBOutlet NSColorWell    *explmykeyColorWell;
    IBOutlet NSColorWell    *explmykeyArgumentColorWell;
    IBOutlet NSColorWell    *explmsgColorWell;
    
    IBOutlet NSColorWell    *markerParenColorWell;
    IBOutlet NSColorWell    *markerCurlyColorWell;
    IBOutlet NSColorWell    *markerSquareColorWell;
    
    IBOutlet NSButton       *XMLchapter;
    IBOutlet NSButton       *XMLsection;
    IBOutlet NSButton       *XMLsubsection;
    IBOutlet NSButton       *XMLsubsubsection;
    IBOutlet NSButton       *XMLintroduction;
    IBOutlet NSButton       *XMLconclusion;
    IBOutlet NSButton       *XMLexercises;
    IBOutlet NSButton       *XMLproject;
    IBOutlet NSButton       *XMLfigure;
    IBOutlet NSButton       *XMLtable;
    IBOutlet NSButton       *XMLmark;
    
    NSMutableDictionary     *EditingColors;
    
}

@property (strong) TSSettingsChangeNotes *settingsChangeNotes;
@property NSUInteger themeOperationGeneration;
@property (strong) NSButton *legacySpellCheckButton;
@property (strong) NSButton *sparklePrereleaseButton;
@property (strong) NSButton *completionMarkKeysButton;
@property (strong) NSPopUpButton *engineProfilePopup;
@property (strong) NSPopUpButton *nothingOpenPopup;
@property (strong) NSPopUpButton *quitWindowsPopup;
// When a Document Opens in General and Preview: the full path in window titles and the Appearance of the Preview
// (Issue #117).
@property (strong) NSButton *fullPathTitlesButton;
// Editor › Typing: where ⌘← goes (LineStartMove).
@property (strong) NSPopUpButton *lineStartMovePopup;
// Settings › Console › Actions: Abort and Trash Aux Files as one button in the console.
@property (strong) NSButton *consoleAbortTrashButton;
@property (strong) NSPopUpButton *previewAppearancePopup;
// Display and Navigation in Preview: links that PDFKit makes of what it finds in the text (Issue #120).
@property (strong) NSButton *detectedLinksButton;
// The drawer comes out at the edge of the screen in full screen (Issue #122).
@property (strong) NSButton *drawerAtScreenEdgeButton;
// The font of notes in Preview, and their colors in the themes (Issue #123).
@property (strong) NSTextField *noteFontTextField;
@property (strong) NSButton *noteFontDefaultButton;
@property (strong) NSColorWell *noteTextColorWell;
@property (strong) NSColorWell *noteBackgroundColorWell;
@property (strong) id engineProfileWatcher;
// The profile that the sheet asks about, shown in the menu until the sheet ends; 0 when none.
@property NSInteger engineProfileAsked;
@property (strong) NSPopUpButton *defaultEnginePopup;
@property (strong) NSButton *editEnginesButton;
@property (strong) NSPopUpButton *alternateEnginePopup;
@property (strong) NSButton *editAlternateEnginesButton;
@property (strong) NSButton *alternateEngineInfoButton;
@property (strong) NSButton *programLineInfoButton;
@property (strong) NSTextField *makeIndexEngineField;
@property (strong) NSTextField *metaPostEngineField;
@property (strong) NSTextField *sparkleLastCheckField;
@property (strong) NSButton *sparkleCheckNowButton;
@property (strong) TSKeyBindingsController *keyBindings;
@property (strong) TSDroppedFileListController *droppedFiles;
@property (strong) HelpDocuments *settingsHelpDocuments;
- (IBAction)displayCommentLines:(id)sender;
- (IBAction)legacySpellCheckPressed:(NSButton *)sender;
- (void)updateSettingsDependenciesFromDefaults:(NSUserDefaults *)defaults;
@property (retain) NSFont		*documentFont;			/*" used to track the font that the user has selected for the document window "*/
@property (retain) NSFont		*consoleFont;			/*" used to track the font that the user has selected for the console window "*/
@property (retain) NSDictionary *fontAttributes;         /*" used to track the font attributes that the user has selected for the document window "*/

+ (id)sharedInstance;

//------------------------------------------------------------------------------
// target/action methods
//------------------------------------------------------------------------------
- (void)showKeyboardSettings:(id)sender;
- (void)showThemeSettings:(id)sender;
/// Opens Settings › LaTeX Panel with a group shown and a button chosen (see TSLaTeXPanelPaneController
/// -showGroup:button:; either may be nil); whether the pane chose them (NO while a sheet is open on Settings).
- (BOOL)showLaTeXPanelSettingsWithGroup:(NSString *)group button:(NSString *)button;
/// The same with an empty place of a page chosen (TSLaTeXPanelPaneController -showGroup:emptyTag:).
- (BOOL)showLaTeXPanelSettingsWithGroup:(NSString *)group emptyTag:(NSInteger)tag;
- (IBAction)showPreferences:sender;
- (IBAction)discoverEnginePaths:(id)sender;
- (void)discoverInitialEnginePaths;

- (IBAction)changeDocumentFont:sender;
- (IBAction)restoreDefaultDocumentFont:(id)sender;
- (IBAction)changeConsoleFont:sender;
- (IBAction)sourceWindowPosChanged:sender;
- (IBAction)currentDocumentWindowPosDefault:sender;
- (IBAction)syntaxColorLinePressed:sender;
- (IBAction)blockCursorPressed:sender;
- (IBAction)MacroPressed:sender;
- (IBAction)blockWidthPressed:sender;
- (IBAction)blockSidePressed:sender;
- (IBAction)selectActivatePressed:sender;
- (IBAction)parensMatchPressed:sender;
- (IBAction)spellCheckPressed:sender;
- (IBAction)spellCorrectPressed:sender;
- (IBAction)editorAddBracketsPressed:sender;
- (IBAction)autoCompletePressed:sender;
- (IBAction)bibDeskCompletePressed:sender;
- (IBAction)tagMenuButtonPressed:sender;
- (IBAction)showInvisibleCharacterButtonPressed:sender; // added by Terada
- (IBAction)midEastButtonPressed:sender;
- (IBAction)externalEditorButtonPressed:sender;
- (IBAction)encodingChanged:sender;
- (IBAction)openAsTabsChanged:sender;
- (IBAction)useTabPressed:sender;
- (IBAction)tabIndentPressed:sender;
- (IBAction)firstParagraphIndentPressed:sender;
- (IBAction)remainingParagraphIndentPressed:sender;
- (IBAction)interlineSpacingPressed:sender;
- (IBAction)commandCompletionChanged:sender;
- (IBAction)findPanelChanged:sender;
- (IBAction)findPanelFloatsChanged:(NSButton *)sender;
- (IBAction)findHistoryLimitChanged:(NSPopUpButton *)sender;
- (IBAction)lineSizeChanged:sender;
- (IBAction)wrapPanelChanged:sender;


- (IBAction)pdfWindowPosChanged:sender;
- (IBAction)currentPdfWindowPosDefault:sender;
- (IBAction)htmlWindowPosChanged:sender;
- (IBAction)currentHtmlWindowPosDefault:sender;
- (IBAction)firstDoublePageChanged:sender;
- (IBAction)displayAsBookChanged:(NSButton *)sender;
- (IBAction)linkPopupsChanged:(NSButton *)sender;
- (IBAction)scrollPageTurnChanged:(NSButton *)sender;
- (IBAction)arrowKeysPageChanged:(NSButton *)sender;
- (IBAction)fullScreenKeepsDisplayChanged:(NSButton *)sender;
- (IBAction)linkPopupPageLabelChanged:(NSButton *)sender;
- (IBAction)detectedLinksChanged:(NSButton *)sender;
- (IBAction)drawerAtScreenEdgeChanged:(NSButton *)sender;
- (IBAction)changeNoteFont:(NSButton *)sender;
- (IBAction)restoreDefaultNoteFont:(NSButton *)sender;
- (IBAction)dictionaryPressed: sender;
- (IBAction)texProgramChanged:sender;
- (IBAction)latexProgramChanged:sender;
- (IBAction)escapeWarningChanged:sender;
- (IBAction)texGSProgramChanged:sender;
- (IBAction)latexGSProgramChanged:sender;
- (IBAction)tetexBinPathChanged:sender;
- (IBAction)altPathChanged:sender;
- (IBAction)gsBinPathChanged:sender;
- (IBAction)texScriptProgramChanged:sender;
- (IBAction)latexScriptProgramChanged:sender;
- (IBAction)alternateEngineChosen:(NSPopUpButton *)sender;
- (IBAction)showAlternateEngineInfo:(NSButton *)sender;
- (IBAction)showProgramLineInfo:(NSButton *)sender;
- (IBAction)defaultScriptChanged:sender;
- (IBAction)syncChanged:sender;
// - (IBAction)defaultMetaPostChanged:sender;
//- (IBAction)defaultBibtexChanged:sender; // comment out by Terada
- (IBAction)defaultProgramChanged:sender;
- (IBAction)defaultEngineChosen:(NSPopUpButton *)sender;
- (IBAction)openEnginesFolder:(id)sender;
- (IBAction)consoleBehaviorChanged:sender;
- (IBAction)syncTabButtonPressed:sender;
- (IBAction)autoPDFChanged:sender;
- (IBAction)ptexUtfOutputPressed:sender; // zenitani 1.35 (C)
- (IBAction)convertUTFPressed:sender;
- (IBAction)openRootFilePressed:sender;
- (IBAction)miniaturizeRootFilePressed:sender;
- (IBAction)afterTypesettingChanged:sender;
- (IBAction)changeConsoleResize:sender;
- (IBAction)sourceAndPreviewInSameWindowChanged:sender;
- (IBAction)sourceOnLeftChanged:sender;

- (IBAction)pageStyleChanged:sender; // mitsu 1.29 (O)
- (IBAction)resizeOptionChanged:sender; // mitsu 1.29 (O)
- (IBAction)imageCopyTypeChanged:sender; // mitsu 1.29 (O)
- (NSPopUpButton *)imageCopyTypePopup; // mitsu 1.29b
- (IBAction)mouseModeChanged:sender; // mitsu 1.29 (O)
- (IBAction)colorMapChanged:sender; // mitsu 1.29 (O)
- (IBAction)colorParam1Changed:sender; // mitsu 1.29 (O)

- (IBAction)applyEngineProfile:(id)sender;

- (IBAction)highlightChanged:sender; // added by Terada
- (IBAction)invisibleCharacterChanged:sender; // added by Terada
- (IBAction)kpsetoolChanged:sender; // added by Terada
- (IBAction)bibTeXengineChanged:sender; // added by Terada
- (IBAction)makeIndexEngineChanged:(id)sender;
- (IBAction)metaPostEngineChanged:(id)sender;
- (IBAction)makeatletterChanged:sender; // added by Terada
- (IBAction)expl3SyntaxColorPressed:sender;
- (IBAction)highlightFullwidthSymbolsChanged:(NSButton *)sender;
- (IBAction)indexColorStartChanged:(NSButton *)sender;
- (IBAction)autoSaveEnabledPressed:sender;
- (IBAction)keepBackupPressed:sender;
- (IBAction)saveEncodingMenuPressed:sender;

- (IBAction)HtmlHomeChanged:sender;

- (IBAction)sparkleAutomaticCheck:sender;
- (IBAction)sparkleInterval:sender;
- (IBAction)sparklePrereleaseUpdates:(NSButton *)sender;
- (IBAction)nothingOpenChosen:(NSPopUpButton *)sender;
- (IBAction)quitWindowsChosen:(NSPopUpButton *)sender;
- (IBAction)fullPathTitlesChanged:(NSButton *)sender;
- (IBAction)lineStartMoveChosen:(NSPopUpButton *)sender;
- (void)showLineStartMoveFromDefaults:(NSUserDefaults *)defaults;
- (IBAction)consoleAbortTrashChanged:(NSButton *)sender;
- (IBAction)previewAppearanceChosen:(NSPopUpButton *)sender;
- (void)refreshQuitWindows;
- (void)refreshWindowTabs;
- (IBAction)completionMarkKeysPressed:(NSButton *)sender;
- (IBAction)checkForUpdatesFromSettings:(id)sender;
- (void)sparkleStatusControlsDidLoad;
- (void)refreshSparkleLastCheck;


- (IBAction)texAwareSpellCheckPressed:(NSButton *)sender;
- (IBAction)editSpellingExclusions:(id)sender;
- (void)updateSpellingControlsFromDefaults:(NSUserDefaults *)defaults;
- (IBAction)spellCheckCommandPressed:sender;
- (IBAction)spellCheckParameterPressed:sender;
- (IBAction)spellCheckCommentPressed:sender;


//------------------------------------------------------------------------------
// API used by other TeXShop classes
//------------------------------------------------------------------------------
- (NSString *)relativePath: (NSString *)path fromFile: (NSString *)file; // added by zenitani, Feb 13, 2003

- (void)registerFactoryDefaults;

//------------------------------------------------------------------------------
// private API
//------------------------------------------------------------------------------
- (void)updateControlsFromUserDefaults:(NSUserDefaults *)defaults;
- (void)updateSettingsCategory:(TSSettingsCategoryID)identifier fromDefaults:(NSUserDefaults *)defaults;
- (void)updateDocumentFontTextField;
- (void)updateConsoleFontTextField;
- (void)updateNoteFontTextField;


- (IBAction)consoleWindowPosChanged:(id)sender;
- (IBAction)consoleWindowPosDefault:(id)sender;
- (IBAction)lineNumberButtonPressed:(id)sender;

@end

@interface TSPreferences (Color)
- (IBAction)XMLCommentChanged:(id)sender;
- (void)deactivatePreferenceColorWells;
- (IBAction)themeSelectionChanged:(id)sender;

- (void)PrepareColorPane:(NSUserDefaults *)defaults;

- (IBAction)SaveEditedStyle:sender;
// Actual Colors
- (IBAction)SourceTextColorChanged:sender;
- (IBAction)SourceBackgroundColorChanged:sender;
- (IBAction)SourceInsertionPointColorChanged:sender;
- (IBAction)SourceInsertionPointSystemColorChanged:sender;
- (IBAction)SourceSelectionColorChanged:sender;
- (IBAction)SourceSelectionSystemColorChanged:sender;
- (IBAction)PreviewBackgroundColorChanged:sender;
- (IBAction)ConsoleTextColorChanged:sender;
- (IBAction)ConsoleBackgroundColorChanged:sender;
- (IBAction)LogTextColorChanged:sender;
- (IBAction)LogBackgroundColorChanged:sender;
- (IBAction)SyntaxCommentColorChanged:sender;
- (IBAction)SyntaxCommandColorChanged:sender;
- (IBAction)SyntaxMarkerColorChanged:sender;
- (IBAction)SyntaxIndexColorChanged:sender;
- (IBAction)FootnoteColorChanged:sender;
- (IBAction)EntryColorChanged:sender;

- (IBAction)explFunctionColorChanged:sender;
- (IBAction)explVariableColorChanged:sender;
- (IBAction)explIntenseFunctionColorChanged:sender;
- (IBAction)explIntenseVariableColorChanged:sender;
- (IBAction)explmykeyColorChanged:sender;
- (IBAction)explmykeyArgumentColorChanged:sender;
- (IBAction)explmsgColorChanged:sender;
- (IBAction)noteTextColorChanged:(NSColorWell *)sender;
- (IBAction)noteBackgroundColorChanged:(NSColorWell *)sender;

- (IBAction)markerParenColorChanged:sender;
- (IBAction)markerCurlyColorChanged:sender;
- (IBAction)markerSquareColorChanged:sender;

- (IBAction)EditorReverseSyncChanged:sender;
- (IBAction)PreviewDirectSyncChanged:sender;
- (IBAction)EditorHighlightBracesChanged:sender;
- (IBAction)EditorHighlightContentChanged:sender;
- (IBAction)EditorInvisibleCharChanged:sender;
- (IBAction)EditorHighlightZenkakuSymbolChanged:sender;
- (IBAction)EditorHighlightZenkakuSymbolBackgroundChanged:sender;
- (IBAction)EditorFlashChanged:sender;
- (IBAction)SourceAlphaChanged:sender;
- (IBAction)PreviewAlphaChanged:sender;
- (IBAction)ConsoleAlphaChanged:sender;
- (IBAction)ImageForegroundChanged:sender;
- (IBAction)ImageBackgroundChanged:sender;
- (IBAction)BlockCursorColorChanged:sender;

- (IBAction)XMLTagChanged:sender;
- (IBAction)XMLSpecialChanged:sender;
- (IBAction)XMLParameterChanged:sender;
- (IBAction)XMLValueChanged:sender;

- (IBAction)XMLChapterButtonChanged:(id)sender;
- (IBAction)XMLSectionButtonChanged:(id)sender;
- (IBAction)XMLSubsectionButtonChanged:(id)sender;
- (IBAction)XMLSubsubsectionButtonChanged:(id)sender;
- (IBAction)XMLIntroductionButtonChanged:(id)sender;
- (IBAction)XMLConclusionButtonChanged:(id)sender;
- (IBAction)XMLExercisesButtonChanged:(id)sender;
- (IBAction)XMLProjectButtonChanged:(id)sender;
- (IBAction)XMLFigureButtonChanged:(id)sender;
- (IBAction)XMLTableButtonChanged:(id)sender;
- (IBAction)XMLMarkButtonChanged:(id)sender;






@end
