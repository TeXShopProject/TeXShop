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
 * $Id: TSDocument.h 262 2007-08-17 01:33:24Z richard_koch $
 *
 * Created by koch in July, 2000.
 *
 */

#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <Quartz/Quartz.h>
#import "NoodleLineNumberView.h"
#import "NoodleLineNumberMarker.h"
#import "TSPreviewWindow.h"
#import "TSHTMLWindow.h"
#import "ScrapTextView.h"
#import "ScrapPDFKitView.h"
#import "TSWindowController.h"
#import "CustomModalWindowController.h"
#import "TSColorSupport.h"
#import "TSWindowTheme.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationGuard.h"
#import "TSPreferenceKey.h"

@class TSConsoleContents;
@class TSAnnotationTextPopover, TSAnnotationAutosaver;
@class TSFileChangeMonitor;
@class TSSpecialInsertionTemplate;
@class TSExperimentConsoleController;
@class TSConsoleOutputReturn;
@class TSConsoleWaitDetector;
@class TSFullSplitDivider, TSPreviewSplitDivider;
@class TSSourceStatusBar;
@class TSTextStatisticsPopover;
@class TSSyntaxColorScheme;
@class TSMutableSyntaxTeXOptions;

#define NUMBEROFERRORS	20

/*" Symbolic constants for the default Typeset program to use. "*/
enum DefaultCommand
{
	DefaultCommandTeX = 0,
	DefaultCommandLaTeX = 1,
	DefaultCommandUser = 2
};

//     DefaultCommandConTEXt = 2,


typedef enum
{
	kTypesetViaPDFTeX			= 100,
	kTypesetViaGhostScript		= 101,
	kTypesetViaPersonalScript	= 102
} DefaultTypesetMode;

typedef enum {
	isTeX		= 0,
	isOther		= 1,
	isPDF		= 2,
	isEPS		= 3,
	isJPG		= 4,
	isTIFF		= 5
} TSDocumentType;

// The files File › Show in Finder selects: those of the source window, the Preview, or the single
// window, which shows both.
typedef NS_ENUM(NSInteger, TSFinderFiles) {
	TSFinderFilesSource,
	TSFinderFilesPreview,
	TSFinderFilesBoth
};

/*" Symbolic constants for Root File tests "*/
enum RootCommand
{
	RootForOpening = 1,
	RootForTexing = 2,
	RootForPrinting = 3,
	RootForSwitchWindow = 4,
	RootForPdfSync = 5,
	RootForTrashAUX = 6,
	RootForLogFile = 7,
	RootForConsole = 8,
    RootForRedisplayLog = 9
};

@class MyPDFKitView;
@class TSTextView;
@class MyPDFView;
@class MySelection;
@class ScrapTextView;

// FIX RULER SCROLL
@class NoodleLineNumberView;
// END FIX RULER SCROLL

@class TSScriptTypesetRequest;

@interface TSDocument : NSDocument <NSTextViewDelegate, NSToolbarDelegate, NSWindowDelegate, NSMenuDelegate, TSActivePartLineOwner>
{
	IBOutlet NSTextView			*textView1;
	IBOutlet NSTextView			*textView2;
    IBOutlet NSScrollView		*scrollView2;
	IBOutlet NSSplitView		*splitView;

	IBOutlet NSTextView			*textView;		/*" textView displaying the current TeX source "*/
	IBOutlet NSScrollView		*scrollView;		/*" scrollView for textView"*/
	IBOutlet NSWindow			*textWindow;		/*" window displaying the current document "*/
	
	IBOutlet MyPDFView			*pdfView;		/*" view displaying the current preview "*/
	IBOutlet NSWindow			*pdfWindow;		/*" window displaying the current pdf preview "*/
    
    IBOutlet NSPanel            *scrapWindow;
    IBOutlet NSPanel            *scrapPDFWindow;
    IBOutlet ScrapTextView     *scrapTextView;
    IBOutlet ScrapPDFKitView    *scrapPDFKitView;
    
    // The annotation toolbar and the state it shows; see TSDocument-AnnotationBar.m.
    TSAnnotationBar             *_annotationBar;
    TSAnnotationTextPopover     *_annotationReader;  // shows a note outside edit mode
    BOOL                        _annotationSaveAllPages;
    // Unsaved annotations (Issue #92); see TSDocument-AnnotationGuard.m.
    NSMutableArray<NSURL *>     *_annotationRescueURLs;
    NSURL                       *_annotationSaveURL;
    // Saves to it by itself; nil until all the pages were saved.
    TSAnnotationAutosaver       *_annotationAutosaver;
    NSURL                       *_annotationExportURL;
    BOOL                        _annotationPDFUpdatePending;
    // Trash Aux & Typeset: asked for the next typeset request, done for this request once
    // the annotations allow it, with the keys held when it was chosen.
    BOOL                        _trashAUXForNextRequest;
    BOOL                        _trashAUXNextPDF;
    NSUInteger                  _trashAUXRequest;
    BOOL                        _trashAUXPDF;
    NSInteger                   _trashAUXPDFOverride;
    // Whether the typeset request may ask a question (NO for a script that may not interact).
    BOOL                        _typesetMayAskNext;
    BOOL                        _typesetMayAsk;
    // Typeset requests of scripts (Issue #92): the last one asked here, which taskdone answers for;
    // the one the next run takes (from a script here, or from a chapter this root file typesets
    // for); and the one of the run in progress.
    TSScriptTypesetRequest      *_scriptRequest;
    TSScriptTypesetRequest      *_scriptRequestNext;
    TSScriptTypesetRequest      *_scriptRequestRun;
    
    
    IBOutlet    NSWindow        *fullSplitWindow;
    IBOutlet    NSView          *leftView;
    IBOutlet    NSView          *rightView;
    IBOutlet    NSDrawer        *myDrawer;
    BOOL                        useFullSplitWindow;
    
    IBOutlet    NSSearchField   *mySearchField;
    IBOutlet    NSSearchField   *myFullSearchField;
    

	// IBOutlet MyPDFKitView		*myPDFKitView;
	// IBOutlet TSPreviewWindow	*pdfKitWindow;
	// IBOutlet MyPDFKitView		*myPDFKitView2;

	IBOutlet NSWindow			*outputWindow;		/*" window displaying the output of the running TeX process "*/
	IBOutlet NSTextView			*outputText;		/*" text displaying the output of the running TeX process "*/
	IBOutlet NSTextField		*texCommand;		/*" connected to the command textField on the errors panel "*/
	IBOutlet NSPopUpButton		*popupButton;		/*" popupButton displaying all the TeX templates "*/
    IBOutlet NSPopUpButton      *spopupButton;        /*" popupButton displaying all the TeX templates "*/
	IBOutlet NSPanel			*projectPanel;
	IBOutlet NSTextField		*projectName;
	IBOutlet NSPanel			*requestWindow;
	IBOutlet NSPanel			*printRequestPanel;
	IBOutlet NSPanel			*pagenumberPanel;
	IBOutlet NSPanel			*pagenumberKitPanel;
	IBOutlet NSPanel			*magnificationPanel;
	IBOutlet NSPanel			*magnificationKitPanel;
	IBOutlet NSPanel			*extensionPanel;
	IBOutlet NSTextField		*extensionResult;
	IBOutlet NSPopUpButton		*openSaveBox;		// TODO: Rename this to 'encodingPopUp' (don't forget to update the NIBs)
	IBOutlet NSView				*openSaveView;
	IBOutlet NSPanel			*linePanel;
	IBOutlet NSTextField		*lineBox;
	IBOutlet NSButton			*typesetButton;
	IBOutlet NSButton			*typesetButtonEE;
    IBOutlet NSButton           *stypesetButton;

    IBOutlet NSButton			*shareButton;
    IBOutlet NSButton           *shareButtonFull;
	IBOutlet NSButton			*shareButtonEE;
	IBOutlet NSPopUpButton		*programButton;
	IBOutlet NSPopUpButton		*programButtonEE;
    IBOutlet NSPopUpButton      *sprogramButton;

	IBOutlet NSBox				*gotopageOutletKK;
    IBOutlet NSBox				*sgotopageOutletKK;
    IBOutlet NSBox              *smagnificationOutletKK;
	IBOutlet NSBox				*magnificationOutletKK;
	IBOutlet NSMatrix			*mouseModeMatrixKK;
    IBOutlet NSMatrix           *mouseModeMatrixFull;
	IBOutlet NSSegmentedControl	*backforthKK;
    IBOutlet NSSegmentedControl *sbackforthKK;
	IBOutlet NSImageView		*drawerKK;


	IBOutlet NSPopUpButton		*tags;
    IBOutlet NSPopUpButton		*stags;
    IBOutlet NSPopUpButton      *labels;   //NDS added dropdown for going to a label
    IBOutlet NSPopUpButton      *slabels;  //NDS added dropdown for going to a label
    NSToolbarItem               *theLabels;
    NSToolbarItem               *theSLabels;
    

	IBOutlet NSMatrix			*mouseModeMatrix; // mitsu 1.29 (O)
	IBOutlet NSMenu				*mouseModeMenu; // mitsu 1.29 (O)
	IBOutlet NSPopUpButton		*macroButton;		/*" pull-down list for macros "*/
    IBOutlet NSPopUpButton		*smacroButton;		/*" pull-down list for macros "*/
	IBOutlet NSPopUpButton		*macroButtonEE;          /*" same in pdf window "*/
	IBOutlet NSButton			*autoCompleteButton;
	IBOutlet NSButton           *showFullPathButton; // added by Terada
    IBOutlet NSButton			*autoCompleteSplitButton;
    

    
    IBOutlet	id              gotopageOutlet;
    IBOutlet	id              magnificationOutlet;
    IBOutlet	id              previousButton;
    IBOutlet	id              nextButton;
    
    IBOutlet    NSControl       *eLog;
    IBOutlet    NSControl       *fLog;
    IBOutlet    NSControl       *hLog;
    IBOutlet    NSControl       *iLog;
    IBOutlet    NSControl       *oLog;
    IBOutlet    NSControl       *pLog;
    IBOutlet    NSControl       *rLog;
    IBOutlet    NSControl       *sLog;
    IBOutlet    NSControl       *tLog;
    IBOutlet    NSControl       *uLog;
    IBOutlet    NSControl       *vLog;
    IBOutlet    NSControl       *wLog;
    IBOutlet    NSControl       *errorLog;
    
    
    IBOutlet    NSBox           *myURLField;
    
    IBOutlet    NSMenu          *annotationMenu;
    
    
    NSMenu				*mouseModeMenuKit; // mitsu 1.29 (O)
    
//	NSWindow					*logWindow;
//	NSTextView					*logTextView;
//	NSScrollView				*logScrollView;
//	NSString					*logExtension;

//  NSConnection    *_completionConnection; //Adam Maxwell
//  id              _completionServer; //Adam Maxwell
    
    
	BOOL		windowIsSplit;
	BOOL		lineNumbersShowing;
	BOOL		invisibleCharactersShowing; // added by Terada
    
//   TSDocument          *rootDocument;
    

    NSWindow            *WindowAfterTypeset;
	NSStringEncoding	_encoding;
	NSStringEncoding	_tempencoding;
	DefaultTypesetMode			whichScript;		/*" 100 = pdftex, 101 = gs, 102 = personal script "*/
	NSInteger			whichEngine;		/*" 1 = tex, 2 = latex, 3 = bibtex, 4 = makeindex, 5 = megapost, 6 = context,
													7 = metafont "*/
	BOOL		tagLine;
    BOOL        skipTextWindow;


	BOOL                typesetStart;		/*" YES if tex output "*/
//	NSFileHandle        *writeHandle;
//	NSFileHandle        *readHandle;
//	NSPipe              *inputPipe;
//	NSPipe              *outputPipe;
//	NSTask              *texTask;
//	NSTask              *bibTask;
//	NSTask              *indexTask;
//	NSTask              *metaFontTask;
//	NSTask              *synctexTask;
//	NSPipe              *synctexPipe;
//	NSFileHandle        *synctexHandle;
    struct synctex_scanner_t *scanner;
    
   

//	NSDate		*startDate;
//	NSPDFImageRep	*texRep;
	BOOL		fileIsTex;
    

    
//    TSDocumentType			_documentType;
	NSInteger			errorLine[NUMBEROFERRORS];
	NSString	*errorLinePath[NUMBEROFERRORS];
	NSString	*errorText[NUMBEROFERRORS];
	NSInteger			errorNumber;
	NSInteger			whichError;
	DefaultTypesetMode			theScript;		/*" script currently executing; 100, 101, 102 "*/
	
	NSUInteger	colorStart, colorEnd;
//	NSDictionary		*regularColorAttribute;
//	NSDictionary		*commandColorAttribute;
//	NSDictionary		*commentColorAttribute;
//	NSDictionary		*markerColorAttribute;
//	NSDictionary		*indexColorAttribute;
    
    dispatch_queue_t process_queue;
    
    // for full screen operation
    NSInteger           oldPageStyle;
    NSInteger           oldResizeOption;
    NSInteger           fullscreenPageStyle;
    NSInteger           fullscreenResizeOption;
    // The Preview window went full screen as it was, so leaving full screen
    // changes nothing either (#63).
    BOOL                fullscreenKeptDisplay;


//	NSTimer		*tagTimer;		/*" Timer that repeatedly handles tag updates "*/
 
	NSUInteger	tagLocation;
	NSUInteger	tagLocationLine;
    
 	BOOL				makeError;
	SEL					tempSEL;
	BOOL                taskDone;
	NSInteger                 pdfSyncLine;
//	id                  syncBox;
	BOOL                aggressiveTrash;
	BOOL				willClose;
    BOOL                doAbort;
    BOOL                xmlNoParameter;
  
	BOOL		_externalEditor;
// added by mitsu --(H) Macro menu; macroButton
	BOOL		doAutoComplete;
	BOOL        showFullPath; // added by Terada
	BOOL		autoCompleting; // added by Terada
	BOOL	    contentHighlighting; // added by Terada
	BOOL	    braceHighlighting; // added by Terada
	// The braces and the contents highlighted last, given again when the text is colored again, and the
	// number of the last brace highlight and background flash, so that a reset scheduled earlier does nothing.
	NSArray		*highlightedBraceLocations;
	NSRange		highlightedContentRange;
	NSUInteger	highlightedTextLength, highlightedGeneration;
	NSUInteger	braceHighlightGeneration, braceFlashGeneration;
	BOOL		warningGiven;
	BOOL		omitShellEscape;
	BOOL		withLatex;

    // for Jobs
    NSString    *parameterString;
    BOOL        parameterExists;
    
    BOOL        fromAlternate;
    // Each Typeset asked for is a request; its save ends in saveFinished:, which starts only the
    // request asked for last, once, not when Abort stopped it, and with its own Alternate.
    NSUInteger  typesetRequest;
    NSUInteger  savedTypesetRequest;
    NSUInteger  abortedTypesetRequest;
    // The request whose question about -shell-escape is up.
    NSUInteger  askingTypesetRequest;
    BOOL        typesetRequestFromAlternate;
    // plain TeX, LaTeX or MetaPost chosen by name in the Typeset menu: the next request runs that
    // engine, whatever a % !TEX TS-program line says.
    BOOL        _typesetNamedNext;
    // The request asked for last: whether its engine was chosen by name (also BibTeX and MakeIndex,
    // and a toolbar button or a script command), and its engine, kept from when it was asked for.
    // A root file typesets with both for the file that asked.
    BOOL        _typesetRequestNamed;
    NSInteger   _typesetRequestEngine;
    // The title of that engine when it is one of ~/Library/TeXShop/Engines: each window lists the folder
    // as it was when the window opened, so a root file finds the engine by its title, not its number.
    NSString    *_typesetRequestEngineTitle;
    // The title a root file is given with a request it continues (continueTypesetRequestOf:), for doTemporaryJob.
    NSString    *_typesetContinuedEngineTitle;
    
//	NSDate              *_pdfLastModDate;
//	NSTimer             *_pdfRefreshTimer;
//  id                  _pdfActivity;
	BOOL                _pdfRefreshTryAgain;

	BOOL                typesetContinuously;
	NSInteger                 tempEngine;
	BOOL                useTempEngine;
	BOOL                realEngine;
//	NSWindow            *callingWindow;
	NSStringEncoding	_badEncoding;
	BOOL                _encodingFromMagicComment;
	NSInteger           _ownTextFile;	// TeXShop's own text files (TSOwnTextFileKind): plain text, not TeX source
	NSInteger           _savingOwnTextFile;	// while writing: 1 + the kind of file written to, else 0
	NSStringEncoding    _savingOwnTextEncoding;	// the encoding it is being written in
	BOOL                _duplicating;	// writing the copy for Duplicate
	BOOL                _hasReadSource;
	BOOL                _illustratorPreview;	// a PDF-compatible Illustrator file shown as a PDF, decided once when it is read
	PDFDocument         *_illustratorModel;	// the PDF read to decide it, shown first
	NSString            *_illustratorSignature;	// the file state it was read in
	NSString            *_illustratorChangeTime;
	NSInteger           _illustratorRefreshError;	// why the PDF was last not read again (refreshPDFAndBringFront:)
	BOOL                _illustratorShownUnconfirmed;	// read from a copy AppKit restored it from: the original is checked at the first observation
	NSInteger           _sourceByteOrderMark;	// TSByteOrderMark of the file when it was read
	NSStringEncoding    _sourceMarkEncoding;	// the encoding it was read in
	NSInteger           _lineEndingNotice;		// line endings converted to LF when the file was read
	NSData              *_consoleCarry;			// the start of a character split between two pieces of output
	id                  _consoleCarryHandle;	// the output the carried bytes came from
	NSUInteger          _consoleCarryGeneration;	// counts pieces of output, so that a late showing of carried bytes is dropped
	NSStringEncoding    _unreadableEncoding;	// the encoding that could not read the file, which was read in Latin 9
	NSStringEncoding    _reinterpretedEncoding;	// the encoding the user chose to reinterpret the file in, 0 for none; when not 0, it is _encoding
	NSStringEncoding    _forcedReadEncoding;	// while reinterpreting: the encoding the file is read in
	BOOL                _choosingEncoding;	// while an encoding chosen in the status bar is converted or reinterpreted
	NSInteger           _presenterSaves;	// saves another process's file coordination asked for, not yet ended
	BOOL                _readsWithoutEncodingName;	// while reading in a forced encoding: dataEncoding: leaves the encoding magic comment alone
	NSUInteger          _encodingHeaderEnd;	// where the first 20 lines ended when the encoding in the status bar was last found
	NSInteger           _openingNoticeAttempts;	// times the notices about the opened file waited for a window
	BOOL                showBadEncodingDialog;
	BOOL				PDFfromKit;
	NSUInteger		pdfCharacterIndex;
	BOOL				textSelectionYellow;
	BOOL				showIndexColor; // Source > Highlight Index Entries for this document
	BOOL				showSync; // this fixes a bug in which the pdfkit draws a final time and accesses a toolbar button after it is disposed
	BOOL				isLoading;
	BOOL				firstTime;
	NSTimeInterval		colorTime;
    BOOL                secondTime;
//	NSString			*spellLanguage;
	BOOL				consoleCleanStart;

	NSInteger lastCursorLocation; // added by Terada
	NSInteger lastStringLength; // added by Terada
	BOOL lastInputIsDelete; // added by Terada
	// The same state for the source of the Experiment window
	NSInteger scrapLastCursorLocation, scrapLastStringLength;
	BOOL scrapLastInputIsDelete, scrapBraceHighlighting, scrapContentHighlighting;
	NSArray *scrapHighlightedBraceLocations;
	NSRange scrapHighlightedContentRange;
	NSUInteger scrapHighlightedTextLength, scrapHighlightedGeneration;
	NSUInteger scrapBraceHighlightGeneration, scrapBraceFlashGeneration;
	
	//Michael Witten: mfwitten@mit.edu
	NSLineBreakMode		lineBreakMode;
	// end witten
    
// end addition
// ULRICH BAUER PATCH
   TSFileChangeMonitor *sourceFileMonitor;
   NSData *sourceAcceptedFingerprint, *sourceWrittenFingerprint, *sourceReloadData, *sourceReloadFingerprint;
   NSUInteger sourceIOGeneration;
   BOOL sourceSaving;
   BOOL sourceExternalWriteFinished; // set off the main thread under @synchronized (self)
// END PATCH
    
// NSDate              *_pdfLastModDate;
// NSTimer             *_pdfRefreshTimer;
// id                  _pdfActivity;
    
//    NoodleLineNumberView		*lineNumberView1;
//	NoodleLineNumberView		*lineNumberView2;
//	NoodleLineNumberView		*logLineNumberView;

 
//  MySelection		*mSelection;
//  NSTextStorage	*_textStorage;


    
}


@property (retain)  NSDictionary		*regularColorAttribute;
@property (retain)  NSDictionary		*commandColorAttribute;
@property (retain)  NSDictionary		*commentColorAttribute;
@property (retain)  NSDictionary		*markerColorAttribute;
@property (retain)  NSDictionary        *markerColorParenAttribute;
@property (retain)  NSDictionary        *markerColorCurlyAttribute;
@property (retain)  NSDictionary        *markerColorSquareAttribute;
@property (retain)  NSDictionary		*indexColorAttribute;
@property (retain)  NSDictionary        *footnoteColorAttribute;
// Fullwidth letters, digits and symbols; nil when the theme does not color them.
@property (retain)  NSDictionary        *fullwidthSymbolColorAttribute;

@property (retain)  NSDictionary        *commentXMLColorAttribute;
@property (retain)  NSDictionary        *tagXMLColorAttribute;
@property (retain)  NSDictionary        *parameterXMLColorAttribute;
@property (retain)  NSDictionary        *valueXMLColorAttribute;
@property (retain)  NSDictionary        *specialXMLColorAttribute;
@property (retain)  NSDictionary        *EntryColorAttribute;

@property (retain)  NSDictionary        *explColorAttribute1;
@property (retain)  NSDictionary        *explColorAttribute2;
@property (retain)  NSDictionary        *explColorAttribute3;
@property (retain)  NSDictionary        *explColorAttribute4;
@property (retain)  NSDictionary        *explColorAttribute5;
@property (retain)  NSDictionary        *explColorAttribute6;
@property (retain)  NSDictionary        *explColorAttribute7;
// The colors of syntax coloring, made from the theme; the attributes above come from it.
@property (strong)  TSSyntaxColorScheme *syntaxColorScheme;


@property (retain)  NSTask              *synctexTask;
@property (retain)  NSPipe              *synctexPipe;
@property (retain)  NSFileHandle        *synctexHandle;

@property (retain) NSFileHandle        *writeHandle;
@property (retain) NSFileHandle        *readHandle;
@property (retain) NSPipe              *inputPipe;
@property (strong) TSConsoleOutputReturn *consoleOutputReturn;
@property (retain) NSPipe              *outputPipe;
@property (retain) NSTask              *texTask;
@property (strong) TSExperimentConsoleController *experimentConsole;
@property (retain) NSTask              *bibTask;
@property (retain) NSTask              *indexTask;
@property (retain) NSTask              *metaFontTask;
@property (retain) NSTask              *texloganalyserTask;
@property (retain) NSPipe              *texloganalyserPipe;
@property (retain) NSFileHandle        *texloganalyserHandle;

@property (retain) NSTask              *backwardSyncTask;
@property (retain) NSPipe              *backwardSyncPipe;
@property (retain) NSFileHandle        *backwardSyncHandle;
@property (retain) NSTask              *backwardSyncTaskExternal;
@property (retain) NSPipe              *backwardSyncPipeExternal;
@property (retain) NSFileHandle        *backwardSyncHandleExternal;
@property (retain) NSTask              *forwardSyncTask;
@property (retain) NSPipe              *forwardSyncPipe;
@property (retain) NSFileHandle        *forwardSyncHandle;
@property (strong) CustomModalWindowController *encodingWindowController;

@property (retain) NSDate              *startDate;
@property (retain) NSPDFImageRep       *texRep;

@property (retain)  NSString            *spellLanguage;
@property           BOOL                automaticSpelling;
// YES while the document uses the dictionary chosen in Settings: not one from a
// "% !TEX spellcheck" line, nor one chosen in the Spelling panel for it.
@property           BOOL                spellLanguageFollowsDefault;
// What the spell checker reported after resetSpelling gave it this document's language.
@property (copy)    NSString            *appliedSpellLanguage;
@property           BOOL                appliedAutomaticSpelling;
@property           BOOL                syntaxcolorEntry;
@property           BOOL                coloringWaitsForMarkedText;
@property           BOOL                blockCursor;
// Set once -close has begun: AppKit then closes each window of the document itself.
@property (readonly) BOOL                closingDocument;


@property           BOOL                fileIsXML;

@property           BOOL                pdfSinglePage;

@property (retain)  NSWindow            *ourCallingWindow;
// Set by a typeset or Command-1 given in this document's source window; the next
// root file check then makes that window the calling window again.
@property BOOL                           directRootCommand;
// Abort & Trash Aux Files of the console: the root the files are trashed for stops its typesetting first.
@property BOOL                           abortsRootBeforeTrash;
// The document the request this one typesets for was made in, when a root typesets for another file, however
// far along the roots (continueTypesetRequestOf:); nil: a request made here.
@property (weak) TSDocument              *typesetRequester;
// The requester continueTypesetRequestOf: hands to the request it makes, taken when the request is accepted.
@property (weak) TSDocument              *typesetRequesterNext;
@property (retain)  NSDate              *pdfLastModDate;
@property (retain) NSTimer             *pdfRefreshTimer;
@property (retain) id                  pdfActivity;
@property (retain) NSTimer              *tagTimer;		/*" Timer that repeatedly handles tag updates "*/

@property (retain)	id                  syncBox;

@property TSDocumentType			documentType;

@property (retain) 	NSConnection    *completionConnection; //Adam Maxwell
@property (retain) id               completionServer; //Adam Maxwell

@property (retain)  NoodleLineNumberView		*lineNumberView1;
@property (retain)  NoodleLineNumberView		*lineNumberView2;
@property (retain)  NoodleLineNumberView		*logLineNumberView;

@property (retain) NSWindow                     *logWindow;
@property (retain) NSTextView					*logTextView;
@property (retain) NSScrollView                 *logScrollView;
@property (retain) NSString                     *logExtension;

@property (retain)  TSDocument          *rootDocument;
@property (retain)  IBOutlet    MyPDFKitView				*myPDFKitView;
@property (retain)  IBOutlet    MyPDFKitView				*myPDFKitView2;
@property (retain)  IBOutlet    TSPreviewWindow				*pdfKitWindow;
@property (copy)    NSString                    *previewTitlePath;
// The PDF the Preview has read and shows, for File › Show in Finder; nil while it shows none.
@property (copy)    NSString                    *loadedPDFPath;
@property (copy)    NSString                    *consoleTitlePath;
// The console holds the output of typesetting, of this launch or of the last one. While it does not, it shows
// the log file whenever it is shown (#129).
@property           BOOL                        consoleHasRun;
// The document whose console was shown last for this file, or that last typeset for it: itself or a root.
// Kept until this one closes: Goto Error still goes to the errors of a root closed since.
@property (strong)  TSDocument                  *shownConsoleDocument;
// Its file, as kept by the last launch, until a console is shown for this file.
@property (copy)    NSString                    *restoredConsolePath;
// The root is being asked to show the console or the log for this document.
@property           BOOL                        askingRootDocument;
// What is kept of the console for the next launch (#71); nil once the console has changed.
@property (strong)  TSConsoleContents           *keptConsoleContents;
@property (copy)    NSString                    *imageTitlePath;
@property (weak)    NSWindow                    *consoleReturnWindow;
// Where Show Console returns, for the console made key by TeXShop itself; used once, when it becomes key.
@property (weak)    NSWindow                    *consolePendingReturnWindow;
// The run whose output the console shows: how it waits, its first process, its Show Console setting,
// and a number that changes when another run begins, when it is stopped and when the document closes.
@property (strong)  TSConsoleWaitDetector       *consoleWaitDetector;
@property (weak)    NSTask                      *consoleWaitTask;
@property           NSInteger                   consoleRunBehavior;
@property           NSUInteger                  consoleRunGeneration;
// The console was opened by Show Without Changing Focus and has not been key since.
@property           BOOL                        consoleShownByTypesetting;
// The window and the part of it that had the keyboard when a typesetting job of this document began.
@property (weak)    NSWindow                    *typesetReturnWindow;
@property (weak)    NSResponder                 *typesetReturnResponder;
@property            BOOL                        typesetReturnHandedOver;
// The running job is this document typeset as the root of another file, which the keyboard returns to.
@property            BOOL                        typesetReturnFromOtherFile;

@property (retain)   MySelection         *mSelection;
@property (retain)   NSTextStorage       *textStorage;

@property (retain)  TSWindowController  *standardController;
@property (retain)  TSWindowController  *splitController;
@property (strong)  NSButton            *fullPathSplitButton;
    
@property           BOOL            useTabs;
@property           BOOL            useTabsWithFiles;
@property           NSInteger       numberOfTabs;
@property (retain)  NSMutableArray  *includeFiles;
@property (retain)  NSMutableArray  *includeFileShortNames;

@property           BOOL            useOldSyncParser;
@property           BOOL            useConTeXtSyncParser;
@property           BOOL            useAlternatePath;
@property BOOL previewInitialBookDisplay;
@property BOOL previewInitialRTLDisplay;
@property BOOL previewHasDirectionComment;
@property (strong) NSNumber *previewBookOverride;
@property (strong) NSNumber *previewDirectionOverride;
// The box of the pages both parts of the Preview display, and the boxes whose outlines they draw
// over the pages (TSPreviewPageBox.h). Not saved: closing the Preview gives back CropBox, no outlines.
@property PDFDisplayBox previewDisplayBox;
@property NSUInteger previewBoxOutlines;
@property           BOOL            bookDisplay;
// Whether the previews of this document show link popups: Link Popups in Settings when
// the document is opened, then Link Popups in the Preview menu. Both panes share it.
@property           BOOL            linkPopups;
@property           BOOL            RTLDisplay;
@property           BOOL            useExplColor;
@property           NSInteger       numberingCorrection;
@property           BOOL            automaticCorrection;


// forScrap
@property NSStringEncoding scrapEffectiveEncoding;
@property NSInteger scrapScript;
@property (retain)  NSString    *scrapEncoding;
@property (retain)  NSString    *scrapProgram;
@property           NSInteger   scrapMenuEngine;
@property (copy)    NSArray<NSString *> *scrapMenuTitles;
@property           BOOL        scrapDVI;
@property           BOOL        syntaxColor;

// for Applescript
@property           NSInteger   syncLine;
@property           NSInteger   syncIndex;
@property (retain)  NSString    *syncName;

// for Sync
@property           NSInteger   syncEditorMethod; // 0 = no editor, 1 = other editor, 2 = TextMate editor
@property           NSInteger   syncWith; // 0 = OtherEditor, 1 = TextMate
@property           NSInteger   syncWithOvals; // 0 = NO, 1 = YES

// for switch view

@property           NSRange     firstrange;
@property           NSRange     secondrange;
@property           NSInteger   activeview; // values are 1, 2




// for HTML
@property (nonatomic, strong) IBOutlet TSHTMLWindow *htmlWindow;
@property (nonatomic, strong) IBOutlet NSView *htmlViewContainer;
@property (nonatomic, strong) IBOutlet WKWebView *htmlView;

// Values for PreviewType:  0 = use old method
//                          1 = no Preview
//                          2 = pdf Preview
//                          3 = html Preview
//                          4 = both pdf and html Preview
@property NSInteger PreviewType;

// Remembers where the user leaves the divider of the window that shows the source and the Preview.
@property (strong) TSFullSplitDivider *fullSplitDivider;
@property (strong) TSPreviewSplitDivider *sourceSplitDivider; // the minimum length of the two parts of the source, and folding one away
@property (strong) NSArray<NSNumber *> *sourceSplitLengthsBeforeFold; // the parts before one was dragged away, for the next split
@property BOOL sourceSplitFoldedSideBySide; // whether those parts were side by side
@property BOOL fullSplitKeyboardInPreview; // the single window: the Preview side, not the source, last had the keyboard in a part (#89)
// The places of the parts of the source kept for the next launch, put back again once the colors are on (#71).
@property (copy) void (^sourcePlacesAfterColors)(void);
@property BOOL sourceColorsPutOn;

// The status bar under the source; it moves with the source between the windows.
@property (strong) TSSourceStatusBar *sourceStatusBar;
// Text Statistics, opened from the status bar or Edit > Statistics….
@property (strong) TSTextStatisticsPopover *textStatistics;
- (void)showStatisticsFromView:(NSView *)anchor;





- (IBAction)changeMouseMode: sender;

- (NSWindow *)previewWindowForRestoration;
- (NSWindow *)consoleWindowForRestoration;
+ (BOOL)autosavesInPlace;
- (void)configureTypesetButton;
- (BOOL)prepareSavePanel:(NSSavePanel *)savePanel;

- (void)restoreStateWithCoder:(NSCoder *)coder;
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder;


- (IBAction)reFillLog: sender;

// forsp
- (void) splitWindow: sender;
- (void) switchSplitViews: (id)sender;
- (void) splitPreviewWindow: sender;
- (void) showHideLineNumbers: sender;
- (void) showHideInvisibleCharacters: sender;// added by Terada
- (void) setTextView: (id)aView;
- (void)resetHighlight:(id)sender;
- (void)resetBackgroundColor:(id)sender;
- (BOOL) isSplit;
- (BOOL) isSplitSideBySide;
- (void) splitSourceSideBySide: (BOOL)vertical;

// endforsplit
- (id) magnificationPanel;
- (id) pagenumberPanel;
- (void) doTextMagnify: sender;   // for toolbar in text mode
- (void) doTextPage: sender;      // for toolbar in text mode
- (void) magnificationDidEnd:(NSWindow *)sheet returnCode: (NSInteger)returnCode contextInfo: (void *)contextInfo;
- (void) pagenumberDidEnd:(NSWindow *)sheet returnCode: (NSInteger)returnCode contextInfo: (void *)contextInfo;
- (void) quitMagnificationPanel: sender;
- (void) quitPagenumberPanel: sender;
- (void) okForPanel: sender;  //needed?
- (void) cancelForPanel: sender;  //needed?
- (void) showStatistics: sender;

- (IBAction) saveAnnotations: sender;
- (IBAction) setEditMode: sender;
- (IBAction) removeStreams: sender;
- (IBAction) showColorPanel: sender;
- (IBAction) showFontPanel: sender;

- (IBAction) doTemplate: sender;
- (IBAction) doPDFSearch: sender;
- (IBAction) doHtmlSearch: sender;
- (IBAction) doPDFSearchFullWindow: sender;
- (void) printSource: sender;
- (BOOL) useFullSplitWindow;
- (IBAction)toggleSyntaxColor:sender;
- (IBAction)toggleSyntaxColorEntry:sender;
- (IBAction)toggleExplColor: sender;
- (IBAction)toggleIndexColor:sender;
- (IBAction)toggleBlockCursor:sender;
- (IBAction)RescanMagicComments:sender;
- (void)readNumberingCorrectionFromText:(NSString *)text;
- (void)readNumberingCorrectionFromData:(NSData *)data;
- (IBAction)endTheSheetWithOK:(id)sender;
- (IBAction)endTheSheetWithCancel:(id)sender;


// - (void) tryScrap:(id)sender;
// - (IBAction) typesetScrap:(id)sender;

- (IBAction) convertTiff:(id)sender;
// - (void) okForRequest: sender;
// - (void) okForPrintRequest: sender;

- (void) initializeTempEncoding;
- (void) chooseTempEncoding: sender;
- (void) activateTempEncoding;
- (NSStringEncoding) encoding;
/// A Replace All in the TeX sources of a root is putting its replacements in the text (Issue #45).
- (BOOL)isBeingReplacedIn;
- (NSStringEncoding) currentDocumentEncoding;
- (NSStringEncoding) temporaryEncoding;

- (void) close;
- (void) setProjectFile: sender;
- (void) doLine: sender;
- (void) changeEncoding: sender;
- (IBAction) doTag: sender;
- (IBAction) doLabel: sender;
- (IBAction) chooseProgram: sender;
- (id) pdfView;
- (id) pdfKitView;
- (void) doCompletion:(NSNotification *)notification;
// - (void) updateTagsAtClick2:(NSNotification *)notification;
+ (void) updateTagsMenuInMenuBar:(NSMenu *)menu;
  

- (void) doMatrix:(NSNotification *)notification; // Matrix by Jonas
- (void) changeAutoComplete: sender;
- (void) changeShowFullPath: sender; // added by Terada
- (void) fixAutoMenu;
- (void) fixExplMenu;
- (void) fixShowFullPathButton; // added by Terada
- (NSString*) fileTitleName; // added by Terada
- (BOOL) showsFullPath;
- (NSButton *) showFullPathSplitButton;
- (void) showPreviewTitleForPath: (NSString *)path;
- (void) showConsoleTitleForPath: (NSString *)path;
- (void) refreshPreviewTitle;
- (NSString *) shownPDFPath; // the PDF the Preview window shows; nil for a new document
- (NSArray<NSURL *> *) finderURLsForFiles: (TSFinderFiles)files;
- (BOOL) canShowFilesInFinder: (TSFinderFiles)files;
- (void) showFilesInFinder: (TSFinderFiles)files;
- (BOOL) sourceWindowIsKey;
- (IBAction) showInFinder: (id)sender;
- (void) refreshConsoleTitle;
- (void) showImageTitleForPath: (NSString *)path;
- (BOOL) documentIsPDF;
// A PDF-compatible Illustrator (.ai) file opened by itself and shown as a PDF.
- (BOOL) isIllustratorPreview;
// Whether a file is named as an Illustrator file: the extension ai, in either case.
+ (BOOL) isIllustratorPath: (NSString *)path;
- (NSInteger) illustratorRefreshError;
// The files TeXShop must not write or delete while Illustrator files are shown as PDFs: the
// originals and the private clones they are read from.
+ (NSArray<NSURL *> *) illustratorProtectedURLs;
// Whether the file or folder at the URL is, or holds, one of them.
+ (BOOL) illustratorProtectsURL: (NSURL *)url;
// Tells that a file chosen to be written is one of them. Modal.
+ (void) saveIllustratorRefusedData: (NSData *)data extension: (NSString *)extension window: (NSWindow *)window;
+ (void) reportIllustratorProtectedURL: (NSURL *)url;
// A save panel delegate that refuses them, so another name is chosen.
+ (id<NSOpenSavePanelDelegate>) illustratorSavePanelGuard;
// - (void) openStyleFile: (id)sender; // added by Terada
- (void) setAutoCompleting:(BOOL)flag; // added by Terada
- (IBAction) showCharacterInfo:(id)sender; // added by Terada
- (void) fixMacroMenu;
- (void) fixMacroMenuForWindowChange;
- (NSRange) lineRange: (NSInteger)line;
- (void) toLine: (NSInteger)line;
- (void) toLine: (NSInteger) line andSubstring: theString;
- (void) doChooseMethod: sender;
- (void) fixTypesetMenu;
- (void) fixSyntaxColorMenu;
- (void) doError: sender;
- (IBAction)showLogFileInFinder:(id)sender;
- (void)gotoNextError;
- (NSInteger) textViewCountTabs: (NSTextView *) aTextView andSpaces: (NSInteger *) spaces;
- (BOOL)keepBackupFile;
- (void) setupTags;
- (TSDocumentType) documentType;
- (id) pdfWindow;
- (id) fullSplitWindow;
- (id) textWindow;
- (id) textView;
- (id) topView;
- (void)fixUpTabs;
- (BOOL) externalEditor;
- (BOOL) isCommandCompletionFile;	// one of TeXShop's command completion files
- (BOOL) isSameFileAs: (NSURL *)url;
- (NSStringEncoding)ownTextEncodingForKind:(NSInteger)kind;
- (void)takeOwnTextFileKindOfURL:(NSURL *)url;
- (void) refreshPDFAndBringFront: (BOOL)front;
- (BOOL) refreshPDFAndBringFront: (BOOL)front interactive: (BOOL)interactive;
- (BOOL) refreshPDFAndBringFront: (BOOL)front interactive: (BOOL)interactive orderWindow: (BOOL)orderWindow;
- (void)notePDFLoadedAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime;
- (BOOL)externalPDFChecksAllowed;
- (void) refreshTEXT;
- (NSString *)displayName;
- (BOOL) isTexExtension: (NSString *)extension;  //needed?
- (BOOL)isDocumentEdited;
- (BOOL)fileIsTex; // added by zenitani, Feb 13, 2003
- (void)bringPdfWindowFront;
- (NSWindow *)getCallingWindow;
- (void)setCallingWindow: (NSWindow *)thisWindow;
- (void)setPdfSyncLine:(NSInteger)line;
- (void)showSyncMarks:sender;
- (void) flipShowSync: sender;
- (BOOL)indexColorState;
- (void)doPreviewSyncWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
- (BOOL)doNewPreviewSyncWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
- (void)trashAUXFiles: sender;
// The one button of the console that aborts and trashes the auxiliary files (Settings › Console).
- (IBAction)abortAndTrashAUXFiles:(id)sender;
- (BOOL)trashAUXFilesAggressively:(BOOL)aggressive;
- (BOOL)trashAUXWithAggressiveness:(BOOL)aggressive;
- (BOOL)trashAUX;
- (void)tryBadEncodingDialog: (NSWindow *)theWindow;
- (BOOL)fromKit;
- (BOOL)revertToContentsOfURL:(NSURL *)absoluteURL ofType:(NSString *)typeName error:(NSError **)outError;
- (void)doBackForward: (id)sender;
- (void)doBack: (id)sender;
- (void)doForward: (id)sender;
- (id) mousemodeMenu;
- (id) mousemodeMatrix;
- (void) setCharacterIndex:(NSUInteger)idx;
- (BOOL) textSelectionYellow;
// The reverse sync marks the selection of the view in use (textView) with its own color until the next click or key;
// that view is kept, so that its theme color comes back to it even when the other part of a split is in use by then.
- (void) setTextSelectionYellow:(BOOL)value;
@property (weak, readonly) NSTextView *reverseSyncTextView;
// The color of the selection in the source (the theme's, or the system's: TSColorSupport), set with the theme's colors.
@property (strong) NSColor *sourceSelectionColor;
// More colors of this document's theme, set with the theme's colors. Each document keeps its own, as documents may have
// different themes: the mark of the reverse sync in the source, the marks of the invisible characters (handed to the
// layout managers of its source and Experiment), the colors of the images copied from its Preview, and the mark of the
// sync in its Preview.
@property (strong) NSColor *reverseSyncColor;
// The color of the text on the mark of the reverse sync: black or white, whichever reads there (when both do, the one
// farther from the theme's text color). A mark of nearly the color of the background, or of the highlight of the active
// line while it is on, is underlined in it too.
@property (strong) NSColor *reverseSyncTextColor;
@property (assign) BOOL reverseSyncNearBackground, reverseSyncNearActiveLine;
// The selection the reverse sync marked; location NSNotFound until the sync has made it.
@property (assign) NSRange reverseSyncRange;
@property (strong) NSColor *invisibleCharacterColor;
@property (strong) NSColor *imageForegroundColor;
@property (strong) NSColor *imageBackgroundColor;
@property (strong) NSColor *previewDirectSyncColor;
// The background the theme gives the source, which a flash of the background leaves alone; the divider
// of a split source is set apart from it (#93).
@property (strong) NSColor *sourceThemeBackgroundColor;
// The theme of this document's windows chosen in Source › Theme, and its colors; nil while they follow Settings.
@property (copy) NSString *windowThemeTitle;
@property (strong) NSDictionary *windowThemeColors;
// The Appearance of this document's Preview and Experiment (TSPreviewAppearanceMode): taken from Settings when the
// document opens, then changed by the Appearance item for this document only (Issue #117).
@property (assign) TSPreviewAppearanceMode previewAppearance;
- (void) saveSourcePosition;
- (void) savePreviewPosition;
- (void) savePortableSourcePosition;
- (void) savePortablePreviewPosition;
- (void)displayConsole: (id)sender;
// The console of this document, or of its root; Show Console in it then returns to origin.
- (void)displayConsoleReturningTo: (NSWindow *)origin;
- (void)returnFromConsole;
- (void)consoleDidResignKey;
- (void)displayLog: (id)sender;
- (void)checkLogFile;
- (void)reDisplayLog;
- (void)resetSpelling;
- (void)resignSpelling;
- (void)spellingLanguageDefaultChanged:(NSNotification *)notification;
- (BOOL)spellingWindowIsMain;
+ (void)applySpellingDefaultUnlessDocumentIsMain;
- (void)closeCurrentEnvironment:(id)sender;
- (void)invalidateCompletionConnection;
// Forward Routines Not Found by Source
- (BOOL)fillLogWindow;
- (void)fillLogWindowIfVisible;
- (void)enterFullScreen: (NSNotification *)notification;
- (void)exitFullScreen: (NSNotification *)notification;
- (BOOL)skipTextWindow;
- (void)doShareSource:(id)sender;
- (void)doSharePreview:(id)sender;
- (BOOL)canSharePreview;
- (void)setupTextView:(NSTextView *)aTextView;
- (NSPopUpButton *)programButton;
- (BOOL) useDVI;
- (BOOL) canUseOneWindow;
- (void) doMove: sender;
- (void) followSourceSideInFullSplitWindow;
- (void) doSeparateWindows: sender;
- (void) doAssociatedWindow;
// The single window: opens the side of the source (YES) or of the Preview (NO) when it is folded away.
- (void) revealFullSplitSide: (BOOL)source;
- (void)showPreviewAfterSourceSync;
- (void) revealFullSplitSideOfView: (NSView *)view;
- (NSResponder *) fullSplitResponderFor: (NSResponder *)responder;
- (NSView *) fullSplitPreviewPart;
// The single window: the keyboard is on the side of the Preview.
- (BOOL) fullSplitFocusIsInPreview;
- (void) fullSplitKeyboardMovedTo: (NSResponder *)responder;
- (void) showActivePart; // the line along the part that last had the keyboard, in each window with a split part (#89)
- (void) makeWindowControllers;
- (void) runPageLayout:sender;
- (NSSearchField *) mySearchField;
- (NSSearchField *) myFullSearchField;
- (void) addTabbedWindows;
- (NSTextView *)textView1;
- (NSTextView *)textView2;
- (void)switchFrontWindow;
- (void)activateFrontWindow;
- (void)readExplColors;
- (NSMenu *)getAnnotationMenu;
- (BOOL)experimentActive;
- (void)activateExperimentWindow;
- (void)switchExperimentWindows;



//BibDesk Completion
//---------------------------
 - (NSConnection *)completionConnection; //Adam Maxwell
 - (void)setCompletionConnection:(NSConnection *)completionConnection;
 - (id)completionServer; //Adam Maxwell
 - (void)setCompletionServer:(id)completionServer;
 - (void)registerForConnectionDidDieNotification;
//----------//------------------

// - (void) printDocumentWithSettings: (NSDictionary :)printSettings showPrintPanel:(BOOL)showPrintPanel delegate:(id)delegate 
// 	didPrintSelector:(SEL)didPrintSelector contextInfo:(void *)contextInfo;
//-----------------------------------------------------------------------------
// Timer methods
//-----------------------------------------------------------------------------
- (void)fixTags:(NSTimer *)timer;
// - (void)fixColor1:(NSTimer *)timer;

// added by NDS
- (void)fixLabels;


//-----------------------------------------------------------------------------
// Extra methods
//-----------------------------------------------------------------------------

// added by mitsu --(J) Typeset command
- (NSInteger)whichEngine;
// end addition

// mitsu 1.29
- (BOOL)isDoAutoCompleteEnabled; // mitsu 1.29 (T4)
- (BOOL)insertSpecial:(NSString *)theString undoKey:(NSString *)key;
- (BOOL)insertSpecialTemplate:(TSSpecialInsertionTemplate *)insertion undoKey:(NSString *)key;
- (void)insertSpecialNonStandard:(NSString *)theString undoKey:(NSString *)key;
- (void)registerUndoWithString:(NSString *)oldString location:(NSUInteger)oldLocation
	length: (NSUInteger)newLength key:(NSString *)key;
- (void)undoSpecial:(id)theDictionary;
- (void)doCommentOrIndent: (id)sender;
- (void)doCommentOrIndentForTag: (NSInteger)tag;
- (void)newTag: (id)sender;
- (void)saveDocument: (id)sender;
// end mitsu 1.29

// Michael Witten: mfwitten@mit.edu
- (void)removeCharactersUsingIndexes: (NSArray*)indexes withActionName: (NSString*)actionName;				//mfwitten@mit.edu 22 June 2005
- (void) setLineBreakMode:(id)sender;                                                                       //mfwitten@mit.edu 31 May 2005
- (void)hardWrapSelection: (id)sender;																		//mfwitten@mit.edu 7 June 2005
- (void)removeNewLinesFromSelection: (id)sender;															//mfwitten@mit.edu 22 June 2005
// end witten
- (bool)isTextSelected;
- (NSRange)getTextSelectionOrWholeDocument;
- (bool)textContainsComment: (NSString*)inspectedText
                 withPrefix: (NSString**)prefix;
- (bool)textContainsComment: (NSString*)inspectedText;
- (bool)lastCharacterOfRange: (NSRange)currentLine
                      equals: (NSString*)character;
- (bool)lastCharacterOfRangeIsLinebreak: (NSRange)currentLine;
- (void)insertCharactersFromSelectionUsingIndexes: (NSArray*)indexes
                                       characters: (NSArray*)characters
                                   withActionName: (NSString*)actionName;
- (void)setLineBreakModeNew;

//BULLET (H. Neary) (modified by (HS))
- (void) placeComment: (id)sender;
- (void) placeBullet: (id)sender;
- (void)doNextBullet: (id)sender;
- (void)doPreviousBullet: (id)sender;
- (void)doNextBulletAndDelete: (id)sender;
- (void)doPreviousBulletAndDelete: (id)sender;
//end BULLET (H. Neary) (modified by (HS))

//-----------------------------------------------------------------------------
// private API
//-----------------------------------------------------------------------------
- (void)registerForNotifications;
- (void)setSourceTextColorFromPreferences:(NSNotification *)notification; // added by Terada
- (void)setDocumentFontFromPreferences:(NSNotification *)notification;
- (void)setConsoleFontFromPreferences:(NSNotification *)notification;
- (void)reColor:(NSNotification *)notification;
- (void)viewBoundsDidChange:(NSNotification *)notification;
- (void)viewFrameDidChange:(NSNotification *)notification;
- (void)checkATaskStatus:(NSNotification *)notification;
- (void)setupFromPreferencesUsingWindowController:(NSWindowController *)windowController;
- (void) makeMenuFromDirectory: (NSMenu *)menu basePath: (NSString *)basePath action:(SEL)action level:(NSUInteger)level; // added by S. Zenitani
- (void)resetMacroButton:(NSNotification *)notification;

- (NSString *)filterBackslashes:(NSString *)aString;
- (NSStringEncoding)dataEncoding:(NSData *)theData;
- (void)readPreviewArrangementFromData:(NSData *)data;


// Brace matching for the document's source, or for the source of the Experiment window
- (void)matchBracesForSelectionInTextView:(NSTextView *)aTextView;
- (void)flashMatchForCharacter:(NSString *)replacementString range:(NSRange)affectedCharRange inTextView:(NSTextView *)aTextView;

@end




// The annotation toolbar (Issue #49); see TSDocument-AnnotationBar.m.
@interface TSDocument (AnnotationBar) <TSAnnotationBarHost>
@property (nonatomic, readonly) TSAnnotationBar *annotationBar;
// Preview > Show Annotation Toolbar / Hide Annotation Toolbar.
- (IBAction)displayChoicesPanel:(id)sender;
- (BOOL)validateAnnotationBarItem:(NSMenuItem *)item;
- (void)showAnnotationBar;
// The annotation menu's Edit Text item.
- (IBAction)editAnnotationText:(id)sender;
// Outside edit mode: shows the text of a note at its icon, with or without the bar.
- (void)showAnnotationNote:(PDFAnnotation *)note inView:(PDFView *)view;
- (BOOL)annotationNoteIsOpen:(PDFAnnotation *)note;
- (void)closeAnnotationNote;
// The font of notes in Settings or the colors of the theme changed.
- (void)annotationNoteStyleChanged:(NSNotification *)notification;
// The window that shows the Preview changes (one window and separate windows).
- (void)annotationBarFollowWindowChange;
// The Preview window or the one window is about to close.
- (void)annotationWindowWillClose:(NSWindow *)window;
// The second part of the Preview stops being shown.
- (void)annotationPartWillCollapse:(PDFView *)view;
// The two parts of a split Preview change places with everything they show, edit mode too.
- (void)annotationPartsWillSwitch;
// Edit mode of one part of the Preview; the bar and its tools follow the part in use.
- (void)setAnnotationEditMode:(BOOL)on ofPart:(PDFView *)part;
- (void)annotationsWillBeSaved;
// Text changed in the window of the annotation's text goes into the annotation, and the window closes.
- (void)keepPendingAnnotationText;
- (void)keepAndCloseAnnotationText;
- (void)annotationTextMayHaveChanged;
- (void)keepAnnotationTextOf:(PDFAnnotation *)annotation;
// Text being typed for an annotation of the Preview's PDF, not in the annotation yet.
- (BOOL)annotationTextPending;
- (void)annotationWillBeRemoved:(PDFAnnotation *)annotation;
- (void)annotationViewDocumentChanged:(NSNotification *)notification;
@end

// Unsaved annotations and the question asked before an action would lose them (Issue #92);
// see TSDocument-AnnotationGuard.m.
// Tests answer the question and the save panel in place of the user.
void TSAnnotationGuardUseUI(id<TSAnnotationGuardUI> ui);

@interface TSDocument (AnnotationGuard)
// The PDF the annotations are made in: the one the Preview shows.
@property (nonatomic, readonly) PDFDocument *annotationModel;
@property (nonatomic) BOOL annotationPDFUpdatePending;
// Asks, if the PDF is unsaved, before the action with this token discards it. Modal.
- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive;
// Without cancellable, Cancel is not offered: the annotations are saved or let go.
- (TSAnnotationGuardResult)guardAnnotationsWithToken:(TSAnnotationToken)token interactive:(BOOL)interactive cancellable:(BOOL)cancellable;
// Whether the action with this token may replace or close the PDF now.
- (BOOL)annotationModelMayBeDiscardedWithToken:(TSAnnotationToken)token;
// Unsaved annotations, or text being typed for one.
- (BOOL)annotationsUnsaved;
// Before annotations saved by themselves are given up as saved: unsaved again if their file is gone.
- (void)checkAnnotationAutosaveFile;
// A PDF kept after typesetting for its unsaved annotations: asks, and reads the new one.
- (void)readPendingAnnotatedPDF;
- (void)revokeAnnotationDiscardWithToken:(TSAnnotationToken)token;
// Toolbar › Save Annotations…: all the pages, or the pages with annotations (`output`).
- (void)saveAnnotationsOfModel:(PDFDocument *)model output:(PDFDocument *)output allPages:(BOOL)allPages;
// The files the annotations were saved to, in every open document: Trash Aux leaves them.
+ (NSArray<NSURL *> *)annotationProtectedFiles;
// Asks first; then `ahead` passes the given reply on to NSDocument, whose answer reaches `delegate`.
- (void)annotationGuardedCloseWithDelegate:(id)delegate shouldCloseSelector:(SEL)shouldCloseSelector
                               contextInfo:(void *)contextInfo
                                     token:(TSAnnotationToken)token
                               interactive:(BOOL)interactive
                                     ahead:(void (^)(id delegate, SEL selector, void *contextInfo))ahead;
// Typesetting
- (void)takeTypesetRequestOptionsFrom:(TSDocument *)document;
// taskdone: whether the last typeset request of a script here has ended, also when a root file
// typesets for this file; an error, once, when unsaved annotations kept it from starting.
- (id)answerTaskDoneCommand:(NSScriptCommand *)command;
// The request the next run takes, and the run it belongs to; the end of a run, or of a request
// that did not start.
- (TSScriptTypesetRequest *)takeNextScriptTypesetRequest;
- (void)endScriptTypesetRequest:(TSScriptTypesetRequest *)request;
- (void)beginScriptTypesetRun:(TSScriptTypesetRequest *)request;
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)refused;
- (BOOL)typesetMayReplacePreviewWithEngine:(NSInteger)engine;
- (BOOL)annotationsLetTypesetStart;
- (BOOL)keepAnnotatedPDFAfterTypesetAtPath:(NSString *)path;
- (void)endTypesetAnnotationLock;
// AppleScript
- (BOOL)annotationScriptCommand:(NSScriptCommand *)command mayTypesetWithEngine:(NSInteger)engine;
- (void)refreshPDFForScriptCommand:(NSScriptCommand *)command front:(BOOL)front;
@end

@interface TSDocument (JobProcessing)

- (NSString *)subTaskSearchPath;
- (NSDictionary *)environmentForSubTask;

- (void) doTex: sender;
- (void) doTex1: sender;
- (void) doLatex: sender;
- (void) doLatex1: sender;
- (void) doBibtex: sender;
- (void) doMetapost: sender;
- (void) doMetapost1: sender;
// - (void) doContext: sender;
// - (void) doContext1: sender;
- (void) doIndex: sender;
- (void) doMetaFont: sender;
- (void) doTexTemp: sender;
- (void) doLatexTemp: sender;
- (void) doBibtexTemp: sender;
- (void) doMetapostTemp: sender;
// - (void) doContextTemp: sender;
- (void) doIndexTemp: sender;
- (void) doMetaFontTemp: sender;
- (IBAction) doTypeset: sender;
- (IBAction) doAlternateTypeset: sender;
// This document is the root of document: it typesets with the engine of document's request.
- (void) continueTypesetRequestOf:(TSDocument *)document;
// The name on the first % !TEX TS-program line in the first 20 lines of source that typesetting
// knows, in lower case: a built-in name, or the name of an engine (engineTitles: the titles of the
// toolbar's engine menu). Lines with other names are skipped. nil: none.
+ (NSString *) knownProgramLineNameInSource:(NSString *)source engineTitles:(NSArray<NSString *> *)engineTitles;
- (void) setupTagsAndLabelsAfterLoading;
- (void) doTypesetForScriptContinuously:(BOOL)method;
- (void) doJob:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous;
- (void) setTypesetReturnWindow:(NSWindow *)window responder:(NSResponder *)responder;
- (BOOL) holdsTypesetReturnWindow:(NSWindow *)window;
- (void) takeTypesetReturnFrom:(TSDocument *)document;
- (void) doJobForScript:(NSInteger)type withError:(BOOL)error runContinuously:(BOOL)continuous;
- (void) doTypesetEE: sender;

- (void) saveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo;

- (void)checkATaskStatusFromTerminationRoutine: (NSTask *)theTask;

- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine;
- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine usersOwnCommand: (BOOL)usersOwnCommand;
- (BOOL) startTask: (NSTask*) task running: (NSString*) leafname withArgs: (NSMutableArray*) args inDirectoryContaining: (NSString*) sourcePath withEngine: (NSInteger)theEngine usersOwnCommand: (BOOL)usersOwnCommand environment: (NSDictionary *)environment;

- (void) completeSaveFinished;
- (void) autosaveFinished: (NSDocument *)doc didSave:(BOOL)didSave contextInfo:(void *)contextInfo;

- (void) doTexCommand: sender;
- (BOOL) sendConsoleLine: (NSString *)line;
- (void) convertDocument;
- (void) abort:sender;
- (BOOL) hasRunningJobTask;
- (void) abortTypesettingOutputOnly:(BOOL)outputOnly announcingIdle:(BOOL)announcingIdle;
- (void) abortTypesettingAskedForHere;
- (void) sheetDidEnd:(NSWindow *)sheet returnCode:(NSInteger)returnCode contextInfo:(void *)contextInfo;
- (BOOL) getWillClose;
- (void) setWillClose: (BOOL)value;
- (void) killRunningTasks;
// Whether a task of the run in progress is still to end: TeX, BibTeX, MakeIndex or MetaFont.
- (BOOL)typesetRunHasTask;
- (NSString *) separate: (NSString *)myEngine into:(NSMutableArray *)args;

@end



@interface TSDocument (RootFile)

- (id) rootDocument;

- (BOOL) checkMasterFile:(NSString *)theSource forTask:(NSInteger)task;
- (BOOL) checkRootFile_forTask:(NSInteger)task;
/* Ulrich Bauer patch */
- (void) checkFileLinksA;
// End Bauer
- (NSString *) decodeFile:(NSString *)relFile homePath:(NSString *)home job:(NSString *)jobname;
- (NSString *)projectRootPath;   // nil: none
- (NSString *)namedRootPath;     // nil: none
- (BOOL)isFileAtRootPath:(NSString *)path;
- (TSDocument *)experimentRootDocument;	// nil: the root file named cannot be found
- (BOOL)namesRootDocument:(TSDocument *)root;
- (BOOL)rootDocumentDoesTask:(NSInteger)task;

@end



@interface TSDocument (SyntaxHighlighting)

- (void)setupColors;

- (void)fixColor:(NSUInteger)from :(NSUInteger)to;
- (void)colorizeAll;
- (void)colorizeVisibleAreaInTextView:(NSTextView *)aTextView;
- (BOOL)coloringWaitsForMarkedTextIn:(NSTextView *)aTextView;
- (void)colorAfterMarkedTextEnds;
- (BOOL)braceHighlightFits:(NSRange)range inTextView:(NSTextView *)aTextView;
- (void)cursorMoved: (NSTextView *)aTextView;
- (void)removeCurrentLineColor: (NSTextView *)aTextView;
/// The options of the TeX scanner of the source (Copy with Style scans with them too).
- (TSMutableSyntaxTeXOptions *)sourceScannerOptionsWithScheme:(TSSyntaxColorScheme *)scheme;

@end

@interface TSDocument (StyledCopy)
/// Copy with Style: the selection of a source of this document (the source, a part of a split window or the
/// Experiment source) with the font and the colors of the theme of Light or Dark Mode, with or without its
/// background. NO when nothing is selected.
- (BOOL)copyStyledSelectionOfTextView:(NSTextView *)sourceView darkTheme:(BOOL)dark withBackground:(BOOL)withBackground;
@end


@interface TSDocument (SyncTeX)

- (BOOL)doSyncTeXForPage: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition;
- (BOOL)doPreviewSyncTeXWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
- (void)allocateSyncScanner;
- (void)doPreviewSyncTeXExternalWithFilename: (NSString *) filePath andLine: (NSInteger)line andCharacterIndex: (NSUInteger)characterIndex;


@end

@interface TSDocument (SyncOld)

- (BOOL)doSyncTeXForPageOld: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition;
- (BOOL)doPreviewSyncTeXWithFilenameOld:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
- (void)allocateSyncScannerOld;
- (void)StopSyncScannerOld;


@end

@interface TSDocument (SyncConTeXt)

// The folder whose mtxrun the ConTeXt sync scripts run, and the environment they run with (#119).
- (NSString *)conTeXtSyncFolderWithEnvironment:(NSDictionary **)environment;
- (BOOL)doSyncTeXForPageConTeXt: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition;
- (BOOL)doPreviewSyncTeXWithFilenameConTeXt:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView;
- (BOOL)finishBackwardContextSync;
- (BOOL)finishBackwardContextSyncExternal;
- (BOOL)finishForwardContextSync;
- (void)doPreviewSyncTeXExternalWithFilenameConTeXt:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx;
@end

@interface TSDocument (Console)

/*
 - (NSRect)windowWillUseStandardFrame:(NSWindow *)window defaultFrame:(NSRect)defaultFrame;
 - (NSSize)windowWillResize:(NSWindow *)window toSize:(NSSize)proposedFrameSize;
*/

// Show Console returns from a console to these windows of any document.
+ (void)installConsoleReturnTracker;
- (BOOL)isConsoleReturnWindow:(NSWindow *)window;
// Show Console in this document's console, or its Experiment console, returns only to these: its own
// windows, and those of the open files that name it as their root.
- (BOOL)isConsoleReturnCandidate:(NSWindow *)window;
// The windows of all documents the console, or the Experiment console, is put back behind.
+ (NSArray<NSWindow *> *)consoleLowerCandidates;
+ (NSArray<NSWindow *> *)experimentConsoleLowerCandidates;
- (void)makeConsoleKeyReturningTo:(NSWindow *)origin;
- (void)consoleDidBecomeKey;
// A run begins: a new detector, and Show Console as it is now.
- (void)beginConsoleRun;
// Its first process has started.
- (void)consoleRunStartedTask:(NSTask *)task;
- (void)consoleRunFailedToLaunch;
// A task has ended: the detector stops when it is the first process of the run.
- (void)consoleRunTaskEnded:(NSTask *)task;
// Another run begins, the run is stopped, or the document closes.
- (void)endConsoleRun;
// The console at the start of a run with Show Without Changing Focus.
- (void)showConsoleKeepingFocus;
// The console on the next launch (#71): its output and errors are kept with the document.
- (void)keepConsoleForNextLaunch;
- (void)encodeConsoleWithCoder:(NSCoder *)coder;
- (void)restoreConsoleWithCoder:(NSCoder *)coder;
// The log file in the console, while the console holds no output of typesetting (#129).
- (void)showLogInConsole;
// NO while the console shown for this file, here or in its root, shows the log file.
- (BOOL)canGotoError;
- (void)updateConsoleAbortEnabled;
// NO while the console shows the log file and nothing here can be stopped.
- (BOOL)canAbort;
- (void)recordShownConsoleDocument:(TSDocument *)document;
- (void)takeRestoredConsoleDocument;
- (void)consoleStateChanged;
// The open documents that can have a console.
+ (NSArray<TSDocument *> *)consoleDocuments;
// The document whose errors Goto Error goes to; nil: one of the last launch that is not open.
- (TSDocument *)errorDocument;
@end

@interface TSDocument (Scrap)
- (void) tryScrap:(id)sender;
- (void) refreshExperimentTitles;
- (IBAction) typesetScrap:(id)sender;
- (void)showExperimentPreviewAfterTypesetReturningTo:(NSWindow *)origin;
// - (void)checkScrapTaskStatus:(NSNotification *)notification;

// NSWindowDelegate methods
- (void)windowWillClose:(NSNotification *)notification;
@end


// ULRICH BAUER PATCH
@interface TSDocument (FileWatching)

- (void) watchFile:(NSString*)fileName;
- (void) reloadFileOnExternalChange;
@end


@interface TSDocument (Color)

- (void) changeColors:(BOOL)toDark;
- (void) applySourceSelectionColorToTextView: (NSTextView *)aTextView;
// Marks the selection of a source view of this document as the reverse sync does, in the color of this document's theme.
- (void) applyReverseSyncColorToTextView: (NSTextView *)aTextView;
- (void) refreshReverseSyncMark;
- (void) settleReverseSyncRange;
- (void) reverseSyncSelectionDidChangeIn: (NSTextView *)aTextView;
- (void) reverseSyncToLine: (NSInteger)line;
// Hands the color of the invisible characters to the layout managers that draw them for this document.
- (void) applyInvisibleCharacterColor;
// Takes the colors of the Preview from the theme's colors: its sync mark and the colors of the images copied from it.
- (void) applyPreviewColorsFromDictionary: (NSDictionary *)colorDictionary dark: (BOOL)withDarkColors;
// A Preview of this document changed between light and dark. A document opened without its source (a PDF opened by
// itself) takes the Preview's colors of the appearance now, as nothing else asks it to.
- (void) previewDidChangeEffectiveAppearance;
// Gives the view the reverse sync marked its selection color again.
- (void) endReverseSyncSelection;
- (void) changeColorsUsingDictionary: (NSDictionary *)colorDictionary;
- (void) changeColorsFromNotification:(NSNotification *)notification;
@end

@interface TSDocument (WindowTheme) <TSWindowThemePreviewing>
// The colors of the theme of this document's windows: the one chosen in Source › Theme, or that of Settings for Light
// or Dark Mode.
- (NSDictionary *) themeColorsForDark: (BOOL)dark;
- (NSDictionary *) reloadWindowTheme;
- (IBAction) useDefaultTheme: (id)sender;
- (IBAction) chooseWindowTheme: (id)sender;
- (BOOL) validateWindowThemeItem: (NSMenuItem *)item;
- (void) themeTitleChanged: (NSNotification *)notification;
- (void) updateExperimentThemeColors;
// The Appearance of this document's Preview and Experiment, which the Appearance item changes for this document only.
- (TSPreviewAppearanceMode) previewAppearanceMode;
- (void) choosePreviewAppearance: (NSInteger)mode;
@end

@interface TSDocument (XML)

- (NSInteger)xmlTag: (NSString *)line;
- (NSString *)xmlGetTitle: (NSString *)titleLine;
- (NSString *)xmlGetImageSource: (NSString *)titleLine;
- (IBAction) toggleXML: sender;
@end

@interface TSDocument (HTML)
- (void)showHTMLWindow: sender;
- (void)saveHTMLPosition: sender;
- (IBAction) gotoURL: sender;
@end


// END PATCH


@interface TSDocument (PreviewLayoutControls)
- (BOOL)previewDisplaysAsBook;
- (void)toggleLinkPopups:(id)sender;
- (BOOL)previewDisplaysRTL;
- (void)changePreviewLayout:(id)sender;
- (void)changePreviewArrangement:(id)sender;
- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item;
- (void)updatePreviewLayoutControls;
@end

@interface TSDocument (PreviewPageBox)
- (void)changePreviewDisplayBox:(id)sender;
- (void)togglePreviewBoxOutline:(id)sender;
- (void)showAllPreviewBoxOutlines:(id)sender;
- (void)hideAllPreviewBoxOutlines:(id)sender;
- (BOOL)validatePreviewPageBoxItem:(NSMenuItem *)item;
- (BOOL)isPreviewPageBoxAction:(SEL)action;
- (void)updatePreviewPageBoxControls;
// CropBox and no outlines, as when the Preview window is closed.
- (void)resetPreviewPageBox;
// Unlocks a locked PDF opened for printing with the password given before for this document, or asks
// for it in a sheet and prints again once it unlocks: NO if printing has to wait or stop.
- (BOOL)unlockPrintDocument:(PDFDocument *)document showingPrintPanel:(BOOL)showsPanel;
@end

// The source of the Experiment window shows its text as the document's source does.
@interface TSDocument (ExperimentSource)
- (void)observeExperimentSource;
- (void)syncExperimentSourceDisplay;
- (void)applyExperimentTextLayout;
- (void)applyExperimentFontToSource:(NSFont *)font;
- (void)applyExperimentInvisibleCharacters;
- (void)applyExperimentLineNumbers;
- (void)colorizeExperimentSource;
- (void)refreshExperimentCurrentLine;
- (void)resetExperimentHighlight:(id)sender;
- (void)highlightExperimentBracesAt:(NSArray *)locations;
- (void)highlightExperimentContent:(NSString *)rangeString;
- (void)showExperimentIndicator:(NSString *)rangeString;
- (void)resetExperimentBackgroundColor:(id)sender;
- (void)resetExperimentBackgroundColorOfTextView:(id)sender;
@end

@interface TSDocument (Experiment)
- (BOOL)experimentHasKeyWindow;
- (void)showExperimentConsole;
- (void)closeExperiment;
@end
