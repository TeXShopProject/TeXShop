#import "TSDocumentWindowGlass.h"
#import "TSSearchPath.h"
#import "TSSpecialInsertion.h"
#import "TSDrawerSide.h"
#import "TSSavedFrame.h"
#import "TSFontSupport.h"
#import "TSSourceStatusBar.h"
#import "TSSourceOtherView.h"
#import "TSTextStatisticsPopover.h"
#import "TSFindInterface.h"
#import "TSPreferenceKey.h"
#import "TSSettingsChangeNote.h"
#import "TSPreferenceProfile.h"
/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2007 Richard Koch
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
 * $Id: TSDocument.m 262 2007-08-17 01:33:24Z richard_koch $
 *
 * Created by koch in July, 2000.
 *
 */

// See MOUNTAINLIONFIX for patch for Mountain Lion and above

#import "UseMitsu.h"
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#import "TSApplication.h"
#import "TSDocument.h"
#import "TSTIFFConverter.h"
#import "TSAlertQueue.h"
#import "TSWindowTitles.h"
#import "TSThemeSystemColor.h"
#import "TSSourceMagicComments.h"
#import "TSDialogButtonLayout.h"
#import "TSOlderPanelLayout.h"
#import "TSConsoleButtonRow.h"
#import "TSExperimentConsoleController.h"
#include <sys/xattr.h>
#import <OgreKit/OgreKit.h> // zenitani 1.35 (A)

#if 0
#import <Security/Authorization.h>
#import <Security/AuthorizationTags.h>
#endif

#import "MyPDFView.h"
#import "MyPDFKitView.h"

#import "TSConsoleOutput.h"
#import "TSConsoleWaitDetector.h"
#import "globals.h"
#import "GlobalData.h"

#import "TSPrintView.h"
#import "TSPreviewPageBox.h"
#import "TSPDFPrinting.h"
#import "TSPreferences.h"
#import "TSWindowManager.h"
#import "TSLaTeXPanelController.h"
#import "TSMatrixPanelController.h" // Matrix panel addition by Jonas
#import "TSToolbarController.h"
#import "TSAppDelegate.h"
#import "TSTextView.h"
#import "TSSpellSupport.h"
#import "TSSpellExclusions.h"
#import "TSSpellingLanguage.h"
#import "TSEncodingSupport.h"
#import "TSMacroMenuController.h"
#import "TSDocumentController.h"
#import "TSLayoutManager.h" // added by Terada 
#import "TSSyntaxColorScheme.h"
#import "TSToolbar.h"
#import "NSString-Extras.h"  // Terada
#import "NSString-CharacterConversion.h"
#import "NSMutableString-Extras.h"
#import "NSText-Extras.h"  // Terada
#import "TSGlyphPopoverController.h"  // Terada
#import "TSWindowController.h"
#import "TSFileChangeMonitor.h"
#import "TSTeXRootDocumentApplier.h"
#import <objc/message.h>
#import <sys/stat.h>
#import "TSExternalPDFReload.h"
#import "TSHelpAnchor.h"
#import "TSSourceFormatRanges.h"
#import "TSPreviewAppearance.h"  // added by Terada
#import "TSFullSplitDivider.h"
#import "TSPreviewSplitDivider.h"
#import "TSPreviewPanePlace.h"
#import "TSAdvancedFindPanelController.h"
#import "TSWindowTheme.h"
#import "TSRootFileResolver.h"
#import "TSImagePages.h"
#import "TSTestDocumentView.h"
#import "TSDocument-SpreadCombine.h"
#import "TSSpreadCombineJob.h"


#define COLORTIME  0.02
#define COLORLENGTH 5000
#define MAXNUMOFTABS 20

// Refuses in a save panel a file that is, or holds, the original of an Illustrator file shown as a PDF.
@interface TSIllustratorSavePanelGuard : NSObject <NSOpenSavePanelDelegate>
@end

// An Illustrator file: the extension ai, in either case.
static BOOL TSIsIllustratorPath(NSString *path)
{
	return [path.pathExtension.lowercaseString isEqualToString: @"ai"];
}

// A file, through links: not a folder, nor missing. What is shared is the file itself.
static BOOL TSIllustratorIsFile(NSURL *url)
{
	if (url == nil)
		return NO;
	NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath: url.path.stringByResolvingSymlinksInPath error: NULL];
	return [attributes.fileType isEqualToString: NSFileTypeRegular];
}

@interface TSDocument ()
// The other view of a source that is not split, for Swap Views (#83).
@property (strong) TSSourceOtherView *sourceOtherView;
// While macOS brings the windows of the document back on launch: they are then put in their place among
// the windows by macOS, and the source is not brought in front of them (#71).
@property BOOL loadingRestoredWindows;
// Keep external PDF observation independent of source-file watching.
@property (copy) NSString *externalPDFLoadedSignature;
// The state of the file when the PDF on display was read, also for a locked PDF, which shows no
// pages until it is unlocked: Command-1 shows a closed Preview again without reading an unchanged
// file (#70).
@property (copy) NSString *shownPDFSignature;
// Its change time, which also tells an overwrite that keeps the size and modification time.
@property (copy) NSString *shownPDFChangeTime;
// Change time last known to belong to the loaded content, and that content.
@property (copy) NSString *externalPDFLoadedChangeTime;
@property (strong) TSExternalPDFContent *externalPDFLoadedContent;
@property (copy) NSString *externalPDFPendingSignature;
@property (copy) NSString *externalPDFFailedSignature;
@property NSTimeInterval externalPDFFailedRetryTime;
@property BOOL externalPDFObservationClosed;
// File checks and snapshots run on a serial queue; results carry a generation.
@property (strong) dispatch_queue_t externalPDFQueue;
@property NSUInteger externalPDFGeneration;
@property BOOL externalPDFCheckRunning;
// After a check started by returning to the preview finds a change, follow the
// file for a short while; see -followExternalPDFChange.
@property (strong) NSTimer *externalPDFFollowTimer;
@property NSTimeInterval externalPDFFollowDeadline;
@property NSTimeInterval externalPDFQuietSince;
- (void)configureExternalPDFObservation;
- (void)stopExternalPDFObservation;
- (BOOL)externalPDFObservationEnabled;
- (void)externalPDFSettingsChanged:(NSNotification *)notification;
- (NSString *)externalPDFPath;
- (void)startExternalPDFObservation;
- (void)acceptExternalPDFAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime
                        document:(PDFDocument *)document;
- (void)prepareExternalPDFContent;

- (void)setConsoleBackgroundColorFromPreferences:(NSNotification *)notification;
- (void)setConsoleForegroundColorFromPreferences:(NSNotification *)notification;
- (void)setLogWindowBackgroundColorFromPreferences:(NSNotification *)notification;
- (void)setLogWindowForegroundColorFromPreferences:(NSNotification *)notification;
- (void)setLogWindowFontFromPreferences:(NSNotification *)notification;
- (void)setSourceBackgroundColorFromPreferences:(NSNotification *)notification;
- (void)fixPDFPageNumberBox:(NSNotification *)notification;
@end

// TeXShop's own text files are not TeX source. However one is opened, it is a plain text file:
// no encoding magic comment, no \UTF commands and no conversion of characters for TeX, read and
// saved in the encoding TeXShop reads it in, and edited in TeXShop also when an external editor
// is used for sources. The spell checking rules and the file of the LaTeX Panel's buttons are read
// only as UTF-8; the command completion file as UTF-8, or else in the encoding of new files.
typedef NS_ENUM(NSInteger, TSOwnTextFileKind) {
	TSOwnTextFileNone = 0,
	TSOwnTextFileSpellingRules,
	TSOwnTextFileCommandCompletion,
	TSOwnTextFileLaTeXPanel
};

static BOOL TSIsSameFile(NSURL *url, NSString *path)
{
	// New URLs, with symbolic links resolved: a URL caches its resource values, saving replaces
	// the file, and the identifier of a link is the link's own.
	NSURL *one = [NSURL fileURLWithPath: url.path].URLByStandardizingPath.URLByResolvingSymlinksInPath;
	NSURL *other = [NSURL fileURLWithPath: path.stringByExpandingTildeInPath].URLByStandardizingPath.URLByResolvingSymlinksInPath;
	id oneID = nil, otherID = nil;
	if ([one getResourceValue: &oneID forKey: NSURLFileResourceIdentifierKey error: NULL] && oneID &&
		[other getResourceValue: &otherID forKey: NSURLFileResourceIdentifierKey error: NULL] && otherID)
		return [oneID isEqual: otherID];
	return [one.path caseInsensitiveCompare: other.path] == NSOrderedSame;
}

// An untitled copy of an own text file (a duplicate, an autosave of one) records its kind on the
// file it is written to, so that it is read again as that kind of file.
static const char *TSOwnTextFileAttribute = "org.texshop.own-text-file";

static void TSRecordOwnTextFileKind(NSURL *url, TSOwnTextFileKind kind)
{
	char value = (char)('0' + kind);
	setxattr(url.fileSystemRepresentation, TSOwnTextFileAttribute, &value, 1, 0, 0);
}

static TSOwnTextFileKind TSRecordedOwnTextFileKind(NSURL *url)
{
	char value = 0;
	if (! url.isFileURL || getxattr(url.fileSystemRepresentation, TSOwnTextFileAttribute, &value, 1, 0, 0) != 1)
		return TSOwnTextFileNone;
	return (value >= '1' && value <= '3') ? (TSOwnTextFileKind)(value - '0') : TSOwnTextFileNone;
}

static TSOwnTextFileKind TSOwnTextFileForURL(NSURL *url)
{
	if (! url.isFileURL)
		return TSOwnTextFileNone;
	NSString *rules = [TSSpellExclusions userRulesPath];
	if (rules.length > 0 && TSIsSameFile(url, rules))
		return TSOwnTextFileSpellingRules;
	if (TSIsSameFile(url, CommandCompletionPathRegular) || TSIsSameFile(url, CommandCompletionPathXML))
		return TSOwnTextFileCommandCompletion;
	if (TSIsSameFile(url, [LatexPanelPath stringByAppendingPathComponent: @"completion.plist"]))
		return TSOwnTextFileLaTeXPanel;
	return TSOwnTextFileNone;
}

// What Share hands on: a combined PDF as a link that outlives its window.
static NSArray *TSShareableItems(NSArray *items)
{
    NSMutableArray *shared = [NSMutableArray arrayWithCapacity:items.count];
    for (id item in items) {
        // A combined PDF that cannot be copied is not handed on.
        id handed = [item isKindOfClass:[NSURL class]] ? TSSpreadCombineShareableURL(item) : item;
        if (handed)
            [shared addObject:handed];
    }
    return shared;
}

@implementation TSDocument

static NSInteger strSort(id s1, id s2, void *context)
{
    NSComparisonResult result;
        
    result =  [(NSString *)s1 localizedCaseInsensitiveCompare: (NSString *)s2];
               
    return result;
}


- (void)readExplColors
{
    BOOL    withDarkColors;
    NSColor *myColor1, *myColor2, *myColor3, *myColor4, *myColor5, *myColor6, *myColor7;

/*
#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && ([self textWindow].effetiveAppearance.name == NSAppearanceNameDarkAqua))
        withDarkColors = YES;
    else
#endif
        withDarkColors = NO;
*/
withDarkColors = NO;

    {
        myColor1 = [[TSColorSupport sharedInstance] colorForKey: @"explVariable" isWindowDark: withDarkColors];
        self.explColorAttribute1 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor1, NSForegroundColorAttributeName, nil];
        myColor2 = [[TSColorSupport sharedInstance] colorForKey:  @"explFunction" isWindowDark: withDarkColors];
        self.explColorAttribute2 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor2, NSForegroundColorAttributeName, nil];
        myColor3 = [[TSColorSupport sharedInstance] colorForKey:  @"explIntenseVariable" isWindowDark: withDarkColors];
        self.explColorAttribute3 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor3, NSForegroundColorAttributeName, nil];
        myColor4 = [[TSColorSupport sharedInstance] colorForKey:  @"explIntenseFunction" isWindowDark: withDarkColors];
        self.explColorAttribute4 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor4, NSForegroundColorAttributeName,nil];
        myColor5 = [[TSColorSupport sharedInstance] colorForKey: @"explmsg" isWindowDark: withDarkColors];
        self.explColorAttribute5 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor5, NSForegroundColorAttributeName,nil];
        myColor6 = [[TSColorSupport sharedInstance] colorForKey:  @"explmykey" isWindowDark: withDarkColors];
        self.explColorAttribute6 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor6, NSForegroundColorAttributeName,nil];
        myColor7 = [[TSColorSupport sharedInstance] colorForKey: @"explmykeyArgument" isWindowDark: withDarkColors];
        self.explColorAttribute7 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor7, NSForegroundColorAttributeName,nil];
    }
}

- (NSMenu *)getAnnotationMenu
{
    return annotationMenu;
}

- (BOOL)experimentActive
{
    return [self experimentHasKeyWindow];
}

- (void)activateExperimentWindow
{
    [scrapWindow makeKeyAndOrderFront: self];
}

- (void)activateExperimentPDFWindow
{
    [scrapPDFWindow makeKeyAndOrderFront: self];
}

- (void)switchExperimentWindows
{
    NSInteger level1, level2;
    
    if ([scrapWindow isVisible] && [scrapPDFWindow isVisible])
    {
        if ([scrapWindow isKeyWindow])
            [scrapPDFWindow makeKeyAndOrderFront: self];
        else if ([scrapPDFWindow isKeyWindow])
            [scrapWindow makeKeyAndOrderFront: self];
        else {
            level1 = [scrapWindow level];
            level2 = [scrapPDFWindow level];
            if (level1 < level2)
                [scrapPDFWindow makeKeyAndOrderFront: self];
            else
                [scrapWindow makeKeyAndOrderFront: self];
        }
      }
}


-  (NSMenu *)getContextMenu
{
    
    if (self.docUseAnnotationMenu)
        return [self getAnnotationMenu];
    else
        return nil;
        
}

- (id)init
{
	//id result = [super init];
    id result = [super init];
    self = result;
    [TSDocument installConsoleReturnTracker];
    
    self.docUseAnnotationMenu = NO;
    self.previewDisplayBox = kPDFDisplayBoxCropBox;
    // The Appearance of the Preview this document opens with (Issue #117); the Appearance item changes it for this
    // document only.
    self.previewAppearance = TSPreviewAppearanceModeFromDefaults(SUD);
	

	errorNumber = 0;
	whichError = 0;
	makeError = NO;

	colorStart = 0;
	colorEnd = 0;
    self.activeview = 1;

	self.regularColorAttribute = 0;
	self.commandColorAttribute = 0;
	self.commentColorAttribute = 0;
	self.indexColorAttribute = 0;
	self.markerColorAttribute = 0;
    self.markerColorParenAttribute = 0;
    self.markerColorCurlyAttribute = 0;
    self.markerColorSquareAttribute = 0;
    
    [self readExplColors];
    WindowAfterTypeset = textWindow;
    
    
    /*
    myColor1 = [NSColor colorWithRed: 1.0 green: 0.0 blue: 1.0 alpha: 1.00];
    self.explColorAttribute1 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor1, NSForegroundColorAttributeName, nil];
    myColor2 = [NSColor colorWithRed: .2 green: 0.5 blue: 0.5 alpha: 1.00];
    self.explColorAttribute2 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor2, NSForegroundColorAttributeName, nil];
    myColor3 = [NSColor colorWithRed: .5 green: 0.5 blue: .5 alpha: 1.00];
    self.explColorAttribute3 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor3, NSForegroundColorAttributeName, nil];
    myColor4 = [NSColor colorWithRed: .8 green: 0.8 blue: 0.1 alpha: 1.00];
    self.explColorAttribute4 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor4, NSForegroundColorAttributeName,nil];
    myColor5 = [NSColor colorWithRed: 1.0 green: 1.0 blue: 0.0 alpha: 1.00];
    self.explColorAttribute5 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor5, NSForegroundColorAttributeName,nil];
    myColor6 = [NSColor colorWithRed: 0.0 green: 1.0 blue: 1.0 alpha: 1.00];
    self.explColorAttribute6 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor6, NSForegroundColorAttributeName,nil];
    myColor7 = [NSColor colorWithRed: 0.7 green: 0.0 blue: 0.7 alpha: 1.00];
    self.explColorAttribute7 = [[NSDictionary alloc] initWithObjectsAndKeys:myColor7, NSForegroundColorAttributeName,nil];
    */
     
    fullscreenPageStyle = 0;
    fullscreenResizeOption = 0;
    oldPageStyle = 2;
    oldResizeOption = 2;
    useFullSplitWindow = NO;
    
    self.useTabs = NO;
    self.useTabsWithFiles = NO;
    self.numberOfTabs = 0;
    self.includeFiles = [NSMutableArray arrayWithCapacity:20];
    self.includeFileShortNames = [NSMutableArray arrayWithCapacity:20];

    self.useOldSyncParser = NO;
    self.useConTeXtSyncParser = NO;
    self.useAlternatePath = NO;
    self.numberingCorrection = 0;
    self.automaticCorrection = YES;
    self.syncEditorMethod = 0;
    if ([SUD boolForKey: TextMateSyncKey])
        self.syncEditorMethod = 2;
    if ([SUD boolForKey: OtherEditorSyncKey])
        self.syncEditorMethod = 1;
    if ([SUD boolForKey: syncWithRedOvalsKey])
        self.syncWithOvals = 1;
    else
        self.syncWithOvals = 0;
    _annotationSaveAllPages = YES;
    _typesetMayAskNext = YES;
    _typesetMayAsk = YES;
    _trashAUXPDFOverride = -1;
    
 	tagLine = NO;
	self.texRep = nil;
	fileIsTex = YES;
    self.fileIsXML = NO;
	self.mSelection = nil;
	self.rootDocument = nil;
	warningGiven = NO;
	omitShellEscape = NO;
	taskDone = YES;
	self.pdfLastModDate = nil;
	self.pdfRefreshTimer = nil;
    self.pdfActivity = nil;
    self.pdfSinglePage = NO;
	typesetContinuously = NO;
	_pdfRefreshTryAgain = NO;
	useTempEngine = NO;
	self.ourCallingWindow = nil;
	_badEncoding = 0;
	showBadEncodingDialog = NO;
	PDFfromKit = NO;
	textSelectionYellow = NO;
	showSync = NO;
	showIndexColor = NO;
	isLoading = NO;
	firstTime = NO;
	willClose = NO;
    NSString *defaultSpellLanguage = nil;
    self.automaticSpelling = TSSpellingDefaultIsAutomatic(SUD, [[NSSpellChecker sharedSpellChecker] availableLanguages], &defaultSpellLanguage);
    self.spellLanguage = defaultSpellLanguage;
    self.spellLanguageFollowsDefault = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(spellingLanguageDefaultChanged:)
        name:TSSpellingLanguageChangedNotification object:nil];
    fromAlternate = NO;
    self.PreviewType = 0; // use old method
    self.syntaxcolorEntry = [SUD boolForKey:SyntaxColorEntryLineKey];
    self.blockCursor = [SUD boolForKey:BlockCursorKey];
    if (self.blockCursor)
        self.syntaxcolorEntry = YES;
    
	lineNumbersShowing = [SUD boolForKey:LineNumberEnabledKey];
	invisibleCharactersShowing = [SUD boolForKey:ShowInvisibleCharactersEnabledKey]; // added by Terada
	self.lineNumberView1 = nil;
	self.lineNumberView2 = nil;
	self.logLineNumberView = nil;
	self.logExtension = nil;
    // Read once, so that changing Settings later leaves this document as it is.
    self.linkPopups = [SUD boolForKey:LinkPopupsKey];
    self.bookDisplay = [SUD boolForKey:DisplayAsBookKey];
    self.previewInitialBookDisplay = self.bookDisplay;
    NSInteger tempInt = [SUD integerForKey: PdfFirstPageStyleKey];
    if (tempInt == 1)
        self.RTLDisplay = NO;
    else
        self.RTLDisplay = YES;
    
    self.previewInitialRTLDisplay = self.RTLDisplay;


	lastCursorLocation = 0; // added by Terada
	lastStringLength = 0; // added by Terada
	lastInputIsDelete = NO;  // added by Terada

/*
	CGFloat r, g, b;
	r = [SUD floatForKey: highlightBracesRedKey];
	g = [SUD floatForKey: highlightBracesGreenKey];
	b = [SUD floatForKey: highlightBracesBlueKey];
	highlightBracesColorDict = [NSDictionary dictionaryWithObjectsAndKeys:
								 [NSColor colorWithDeviceRed:r green:g blue:b alpha:1], NSForegroundColorAttributeName, nil ] ;	 // added by Terada
	
	r = [SUD floatForKey: highlightContentRedKey];
	g = [SUD floatForKey: highlightContentGreenKey];
	b = [SUD floatForKey: highlightContentBlueKey];
	highlightContentColorDict = [NSDictionary dictionaryWithObjectsAndKeys:
								 [NSColor colorWithDeviceRed:r green:g blue:b alpha:1], NSBackgroundColorAttributeName, nil ] ;	 // added by Terada
	// highlightBracesColorDict = [[NSDictionary dictionaryWithObjectsAndKeys:
	// 							 [NSColor magentaColor], NSForegroundColorAttributeName, nil ] retain];	 // added by Terada magentaColor
	// highlightContentColorDict = [[NSDictionary dictionaryWithObjectsAndKeys:
	// 							  [NSColor colorWithDeviceRed:1 green:1 blue:0.5 alpha:1], NSBackgroundColorAttributeName, nil ] retain];	 // added by Terada
 */
    
    process_queue = dispatch_queue_create("Serialisation queue", DISPATCH_QUEUE_SERIAL);
	
	_encoding = [[TSDocumentController sharedDocumentController] encoding];

	_textStorage = [[NSTextStorage alloc] init];
    
//ULRICH BAUER PATCH
    sourceFileMonitor = nil;
//END PATCH
    

	return result;
}

// Adds the objects that the instance variables of a class (not of its superclasses) hold strongly to held; with
// clear, the variables let go of them, so that held holds them. Weak properties are left out: their variables are
// not read. Nothing is autoreleased, which would keep it in the pool of the thread.
static void TSStrongObjectIvars(id object, Class cls, BOOL clear, NSMutableArray *held)
{
    NSMutableSet<NSString *> *weak = [[NSMutableSet alloc] init];
    unsigned int count = 0;
    objc_property_t *properties = class_copyPropertyList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        char *isWeak = property_copyAttributeValue(properties[i], "W");
        char *variable = property_copyAttributeValue(properties[i], "V");
        NSString *name = variable != NULL ? [[NSString alloc] initWithUTF8String:variable] : nil;
        if (isWeak != NULL && name != nil)
            [weak addObject:name];
        free(isWeak);
        free(variable);
    }
    free(properties);
    Ivar *ivars = class_copyIvarList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        const char *type = ivar_getTypeEncoding(ivars[i]);
        const char *variable = ivar_getName(ivars[i]);
        NSString *name = variable != NULL ? [[NSString alloc] initWithUTF8String:variable] : nil;
        if (type == NULL || type[0] != '@' || name == nil || [weak containsObject:name])
            continue;
        id value = object_getIvar(object, ivars[i]);
        if (value == nil)
            continue;
        [held addObject:value];
        if (clear)
            object_setIvarWithStrongDefault(object, ivars[i], nil);
    }
    free(ivars);
}

// The variables of a document that it stops or closes when it goes away.
static const char *const TSDocumentStoppedVariables[] = {"_tagTimer", "_pdfRefreshTimer", "_pdfKitWindow", "_htmlWindow", "_completionConnection"};

// What a document stops and closes when it goes away, by the name of its variable; with everything, also
// all the objects that its variables hold strongly, which they let go of. Retained for TSDocumentLetGo:
// once it is handed over, nothing on this thread keeps them (#107).
static void *TSDocumentHandOver(TSDocument *document, BOOL everything)
{
    NSMutableDictionary<NSString *, id> *objects = [[NSMutableDictionary alloc] init];
    for (size_t i = 0; i < sizeof(TSDocumentStoppedVariables) / sizeof(TSDocumentStoppedVariables[0]); i++) {
        Ivar ivar = class_getInstanceVariable([TSDocument class], TSDocumentStoppedVariables[i]);
        NSString *name = [[NSString alloc] initWithUTF8String:TSDocumentStoppedVariables[i]];
        id value = ivar != NULL ? object_getIvar(document, ivar) : nil;
        if (value != nil && name != nil)
            objects[name] = value;
    }
    if (everything) {
        NSMutableArray *held = [[NSMutableArray alloc] init];
        TSStrongObjectIvars(document, [TSDocument class], YES, held);
        objects[@"held"] = held;
    }
    return (__bridge_retained void *)objects;
}

// On the main thread: the timers stop, the Preview and HTML windows close, and the connection of command
// completion ends; then the objects handed over go away.
static void TSDocumentLetGo(void *context)
{
    NSDictionary<NSString *, id> *objects = (__bridge_transfer NSDictionary *)context;
    [objects[@"_tagTimer"] invalidate];
    [objects[@"_pdfRefreshTimer"] invalidate];
    [objects[@"_pdfKitWindow"] close];
    [objects[@"_htmlWindow"] close];
    id connection = objects[@"_completionConnection"];
    [[connection sendPort] invalidate];
    [[connection receivePort] invalidate];
    [connection invalidate];
}

- (void)dealloc
{
    [sourceFileMonitor stop];
	NSInteger	i;
    
    if (scanner != NULL)
    {
        if (self.useOldSyncParser)
            [self StopSyncScannerOld];
            // old_synctex_scanner_free(scanner);
        else if (! self.useConTeXtSyncParser)
            synctex_scanner_free(scanner);
    }
	scanner = NULL;
	
	for (i = 0; i < NUMBEROFERRORS; i++) {
		if (errorLinePath[i] != nil)
//			[errorLinePath[i] release];
		errorLinePath[i] = nil;
	}
	
	for (i = 0; i < NUMBEROFERRORS; i++) {
		if (errorText[i] != nil)
//			[errorText[i] release];
		errorText[i] = nil;
	}
	
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[[NSNotificationCenter defaultCenter] removeObserver:pdfView];// mitsu 1.29 (O) need to remove here, otherwise updateCurrentPage fails
    if ((self.pdfActivity != nil) && ([[NSProcessInfo processInfo] respondsToSelector: @selector(endActivity:)]))
        [[NSProcessInfo processInfo] endActivity: self.pdfActivity];
    self.pdfActivity = nil;

    /*
	[self.regularColorAttribute release];
	[self.commentColorAttribute release];
	[self.commandColorAttribute release];
	[self.markerColorAttribute release];
	[self.indexColorAttribute release];

	[self.mSelection release];
	[_textStorage release];
	[self.lineNumberView1 release];
	[self.lineNumberView2 release];
	[self.logLineNumberView release];
     */
	 /* The next line line could be dangerous! It is needed if the source window 
	is initialized, so without it there is a small memory leak. 
	But if a pdf file is opened and doesn't open the source window, 
	then the line causes a crash when TeXShop quits.
	(Later this was fixed by retaining it even if the source window doesn't open) 
	*/
//	[scrollView2 release];

/* toolbar stuff */
    /*
	[typesetButton release];
	[programButton release];
	[typesetButtonEE release];
	[programButtonEE release];
	[tags release];
	[popupButton release];
	[previousButton release];
	[nextButton release];
	[gotopageOutlet release];
	[magnificationOutlet release];
	[macroButton release]; // mitsu 1.29 -- I for got this
	[macroButtonEE release];
	[mouseModeMatrix release]; // mitsu 1.29 (O)

	[self.pdfLastModDate release];
	
	[self.spellLanguage release];
	
	if (self.logExtension != nil)
		[self.logExtension release];
*/
    // The timers, the windows and the connection are stopped and closed on the main thread. The last
    // reference to a closed document can go away on another thread, such as the queue of NSDocument's file
    // presenting: the objects of AppKit that the document holds then go away on the main thread too (#107).
    TSLetGoOnMainThread(TSDocumentHandOver(self, ! NSThread.isMainThread), TSDocumentLetGo);

//	[super dealloc];
}

- (void) makeWindowControllers
{
    // [super makeWindowControllers];
    self.standardController = [[TSWindowController alloc] initWithWindowNibName: @"TSDocument" owner: self];
    [self addWindowController: self.standardController];
   self.splitController = [[TSWindowController alloc] initWithWindow: fullSplitWindow];
  //  [self addWindowController: self.splitController];
    
}

// AppKit puts the document's title menu (the arrow next to the name, #77) and its sheets on this window. While the
// source and the Preview share one window, that window is the one the user sees, not the hidden source window.
- (NSWindow *)windowForSheet
{
    if (self.splitController != nil && [self.windowControllers containsObject: self.splitController])
        return fullSplitWindow;
    return [super windowForSheet];
}

#pragma mark Replace All in the TeX sources of a root

// While a Replace All of the window "Find in TeX Sources with the Same Root File" puts its replacements in this document's text, a part at a
// time, the text is neither saved, closed, reverted nor typeset: the request is refused at once, never held or waited
// for on the main thread (Issue #45, spec §2.5.3a).
- (BOOL)isBeingReplacedIn
{
    return [TSTeXRootReplaceGuard isApplyingToTextStorage:_textStorage];
}

- (void)saveDocumentAs:(id)sender
{
    if ([self isBeingReplacedIn]) {
        NSBeep();
        return;
    }
    [super saveDocumentAs:sender];
}

- (void)saveDocumentTo:(id)sender
{
    if ([self isBeingReplacedIn]) {
        NSBeep();
        return;
    }
    [super saveDocumentTo:sender];
}

- (void)duplicateDocument:(id)sender
{
    if ([self isBeingReplacedIn]) {
        NSBeep();
        return;
    }
    [super duplicateDocument:sender];
}

// A copy of one of TeXShop's own text files is written and read as that kind of file.
- (NSDocument *)duplicateAndReturnError:(NSError **)outError
{
    _duplicating = YES;
    NSDocument *copy = nil;
    @try {
        copy = [super duplicateAndReturnError:outError];
    } @finally {
        _duplicating = NO;
    }
    return copy;
}

// TeXShop's own text files are written in UTF-8, which TeXShop reads: the rules only as UTF-8,
// the command completion file as UTF-8 first.
- (NSStringEncoding)ownTextEncodingForKind:(NSInteger)kind
{
	return NSUTF8StringEncoding;
}

// The kind of file follows the document when it is saved elsewhere or moved. Selections are
// not registered in a command completion file while it is open; when a document stops being
// one, the list is read again and registering resumes if no other is open.
- (void)takeOwnTextFileKindOfURL:(NSURL *)url
{
	if (url == nil)
		return;
	TSOwnTextFileKind kind = TSOwnTextFileForURL(url), previous = (TSOwnTextFileKind)_ownTextFile;
	if (kind == previous)
		return;
	_ownTextFile = kind;
	if (kind == TSOwnTextFileCommandCompletion)
		g_canRegisterCommandCompletion = NO;
	else if (previous == TSOwnTextFileCommandCompletion)
		[(TSAppDelegate *)[NSApp delegate] reReadCommandCompletionData];
}

// A command completion file being edited: a copy open for preview only does not count.
- (BOOL)isCommandCompletionFile
{
    return _ownTextFile == TSOwnTextFileCommandCompletion && ! _externalEditor;
}

- (BOOL)isSameFileAs:(NSURL *)url
{
    return [self fileURL].isFileURL && url.isFileURL && TSIsSameFile([self fileURL], url.path);
}

- (void)canCloseDocumentWithDelegate:(id)delegate shouldCloseSelector:(SEL)shouldCloseSelector contextInfo:(void *)contextInfo
{
    if ([self isBeingReplacedIn]) {
        NSBeep();
        if (delegate && shouldCloseSelector)
            ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(delegate, shouldCloseSelector, self, NO, contextInfo);
        return;
    }
    // Unsaved annotations are asked about first, then unsaved text as usual.
    [self annotationGuardedCloseWithDelegate:delegate shouldCloseSelector:shouldCloseSelector contextInfo:contextInfo
                                       token:[TSDocumentController reviewingForQuit] ? TSAnnotationTokenQuit : TSAnnotationTokenClose
                                 interactive:YES
                                       ahead:^(id reply, SEL selector, void *info) {
        [super canCloseDocumentWithDelegate:reply shouldCloseSelector:selector contextInfo:info];
    }];
}

// Closing the single window of the source and the Preview closes the document, so its unsaved
// annotations and text are asked about first, as when the source window closes. AppKit asks only
// when the last window controller closes, and the hidden source window keeps its own. Cancel keeps
// the window open.
- (void)shouldCloseWindowController:(NSWindowController *)windowController delegate:(id)delegate
                shouldCloseSelector:(SEL)shouldCloseSelector contextInfo:(void *)contextInfo
{
    if (windowController != nil && windowController == self.splitController && ! windowController.shouldCloseDocument
        && [self.windowControllers containsObject: windowController]) {
        [self canCloseDocumentWithDelegate:delegate shouldCloseSelector:shouldCloseSelector contextInfo:contextInfo];
        return;
    }
    [super shouldCloseWindowController:windowController delegate:delegate shouldCloseSelector:shouldCloseSelector contextInfo:contextInfo];
}

// Cancelled: AppKit tries again later.
- (void)autosaveWithImplicitCancellability:(BOOL)autosavingIsImplicitlyCancellable completionHandler:(void (^)(NSError *errorOrNil))completionHandler
{
    if ([self isBeingReplacedIn]) {
        completionHandler([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
        return;
    }
    // An Illustrator file shown as a PDF is never written, edited or not: autosaving it fails.
    NSError *illustratorError = nil;
    if ([self isIllustratorPreview] && ! [self illustratorAllowsWriteToURL: self.fileURL error: &illustratorError]) {
        completionHandler(illustratorError);
        return;
    }
    // While an encoding chosen in the status bar is converted or reinterpreted, autosaving waits until that has ended:
    // autosaving waits only for file access, and would otherwise write the changes the user is discarding (Issue #90).
    // A save another process's file coordination asked for does not wait: that process holds the file meanwhile, and
    // the reinterpretation waits for it. The two are read under the lock they are changed under, from any thread.
    BOOL waits;
    @synchronized (self) {
        waits = _choosingEncoding && _presenterSaves == 0;
    }
    if (waits) {
        [self performActivityWithSynchronousWaiting:NO usingBlock:^(void (^activityDone)(void)) {
            [self continueActivityUsingBlock:^{
                [super autosaveWithImplicitCancellability:autosavingIsImplicitlyCancellable completionHandler:^(NSError *errorOrNil) {
                    activityDone();
                    completionHandler(errorOrNil);
                }];
            }];
        }];
        return;
    }
    [super autosaveWithImplicitCancellability:autosavingIsImplicitlyCancellable completionHandler:completionHandler];
}

// Another process that writes the file for merging asks the document to save first. While an encoding chosen in the
// status bar is converted or reinterpreted, the request is declined: saving then could write changes the user is
// discarding, and waiting for the choice would keep both waiting for each other (Issue #90).
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *errorOrNil))completionHandler
{
    // An Illustrator file shown as a PDF has nothing to write back: another process writing it goes on.
    if ([self isIllustratorPreview]) {
        completionHandler(nil);
        return;
    }
    // Called on the file presenter queue: deciding and counting happen under the lock the choice is marked under.
    BOOL declined;
    @synchronized (self) {
        declined = _choosingEncoding;
        if (!declined)
            _presenterSaves++;
    }
    if (declined) {
        completionHandler([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
        return;
    }
    [super savePresentedItemChangesWithCompletionHandler:^(NSError *errorOrNil) {
        @synchronized (self) {
            self->_presenterSaves--;
        }
        completionHandler(errorOrNil);
    }];
}

+ (BOOL)autosavesInPlace
{

    return doAutoSave;
    
}

- (NSPopUpButton *)programButton
{
    return programButton;
}

- (BOOL)useDVI
{
    if (whichScript == 101)
        return YES;
    else
        return NO;
}

- (void)setTabBehavior: (NSWindow *) theWindow
{
    if (! atLeastSierra)
        return;
    
    NSInteger value = [SUD integerForKey:OpenAsTabsKey];
    
    switch (value) {
            
        case 0: break;
            
        case 1: theWindow.tabbingMode = NSWindowTabbingModePreferred; break;
            
        case 2: theWindow.tabbingMode = NSWindowTabbingModeDisallowed; break;
            
        default: break;
        
    }
}

- (void)restoreStateWithCoder:(NSCoder *)coder
{
    NSString        *windowState, *rangeString;
    
    BOOL            fromFullSplitWindow;
    
    NSRange         theRange;
    NSInteger       drawerState, tabPreference;
    
    MyPDFKitView    *aView;
    NSInteger       pageIndex;
    
    [super restoreStateWithCoder:coder];
    
    if ([coder containsValueForKey:@"NumberingCorrectionKey"]) {
        
        self.numberingCorrection = [coder decodeIntegerForKey:@"NumberingCorrectionKey"];
        
    }
        
        
        
    // The source and the Preview come back in one window, or in separate windows, as they were
    // when TeXShop quit (#71). Settings › General decides only for documents without a saved state.
    // This comes before the drawer: moving between the windows closes it.
    if ([coder containsValueForKey:@"ForFullSplitWindow"])
        [self restoreUseOfFullSplitWindow: [coder decodeBoolForKey:@"ForFullSplitWindow"]];

    [self.pdfKitWindow restoreDrawerContentsWithCoder: coder];
    if (atLeastSierra)
    {
        tabPreference = [SUD integerForKey:OpenAsTabsKey];
        if ((tabPreference != 1) && ([coder containsValueForKey:@"TeXShopDrawerState"]))
        {
            drawerState = [coder decodeIntegerForKey:@"TeXShopDrawerState"];
            [self restoreDrawerOpen: drawerState == NSDrawerOpenState];
        }
    }
 
    
    if ([coder containsValueForKey:@"ForFullSplitWindow"]) {
        
        fromFullSplitWindow = [coder decodeBoolForKey:@"ForFullSplitWindow"];

        if (! fromFullSplitWindow) {
            
            if ([coder containsValueForKey:@"TeXShopPDFWindow"]) {
                
                if ([coder respondsToSelector:@selector(decodeObjectOfClass:forKey:)])
                    windowState = (NSString *)[coder decodeObjectOfClass:[NSString class] forKey:@"TeXShopPDFWindow"];
                else
                    windowState = (NSString *)[coder decodeObjectForKey:@"TeXShopPDFWindow"];
                [self.pdfKitWindow setFrameFromString:windowState];
            }
            
            // The display format, magnification, split and place of the Preview (#71); a state saved by
            // an earlier version has only the page.
            if (! [self.pdfKitWindow restorePreviewStateWithCoder: coder] && [coder containsValueForKey:@"VisiblePDFPage"])
            {
                pageIndex = [coder decodeIntegerForKey:@"VisiblePDFPage"];
                aView = (MyPDFKitView *)self.myPDFKitView;
                [aView goToPage: [[aView document] pageAtIndex: pageIndex]];
            }
            
            // Opened again as the source opened, a Preview closed when TeXShop quit is closed again.
            if ([coder decodeBoolForKey:@"TSPreviewClosed"] && ! useFullSplitWindow && [self.pdfKitWindow isVisible])
                [self.pdfKitWindow close];
            
            /*
            if ([coder containsValueForKey:@"TeXShopPDFWindowOrigin"]) {
                thePoint = [coder decodePointForKey:@"TeXShopPDFWindowOrigin"];
                [self.pdfKitWindow setFrameOrigin: thePoint];
            }
            
            if ([coder containsValueForKey:@"VisiblePDFRect"]) {
                theVisibleRect = [coder decodeRectForKey:@"VisiblePDFRect"];
                [[self.myPDFKitView documentView] scrollRectToVisible: theVisibleRect];
            }
            */
        }
  
                    
        if (fromFullSplitWindow) {
            if ([coder containsValueForKey:@"SplitWindow"])
            {
                if ([coder respondsToSelector:@selector(decodeObjectOfClass:forKey:)])
                    windowState = (NSString *)[coder decodeObjectOfClass:[NSString class] forKey:@"SplitWindow"];
                else
                    windowState = (NSString *)[coder decodeObjectForKey:@"SplitWindow"];
                [fullSplitWindow setFrameFromString:windowState];
            }
            
            if (! [self.pdfKitWindow restorePreviewStateWithCoder: coder] && [coder containsValueForKey:@"SplitVisiblePDFPage"])
            {
                pageIndex = [coder decodeIntegerForKey:@"SplitVisiblePDFPage"];
                aView = (MyPDFKitView *)self.myPDFKitView;
                [aView goToPage: [[aView document] pageAtIndex: pageIndex]];
            }
            
            /*
            if ([coder containsValueForKey:@"SplitWindowOrigin"])
            {
                splitPoint = [coder decodePointForKey:@"SplitWindowOrigin"];
                [fullSplitWindow setFrameOrigin: splitPoint];
            }
            if ([coder containsValueForKey:@"VisibleSplitPDFRect"]) {
                theVisibleRect = [coder decodeRectForKey:@"VisibleSplitPDFRect"];
                [[self.myPDFKitView documentView] scrollRectToVisible: theVisibleRect];
            }
            */
            if ([coder containsValueForKey:@"TextSelection"]) {
                rangeString = [coder decodeObjectForKey:@"TextSelection"];
                theRange = NSRangeFromString(rangeString);
                [self.textView setSelectedRange: theRange];
                [self.textView scrollRangeToVisible: theRange];
            }
            [self restoreFullSplitDivider];
            NSInteger folded = [coder decodeIntegerForKey:@"TSFullSplitFoldedSide"];
            if (folded == 1 || folded == 2) {
                [self.fullSplitDivider fold: folded == 1];
                // As wide as it was, even narrower than a tenth of a wide window.
                double share = [coder decodeDoubleForKey:@"TSFullSplitOpenSourceShare"];
                if (isfinite(share) && share > 0 && share < 1)
                    self.fullSplitDivider.openSourceFraction = share;
            }
            
            if (fullSplitWindow.tabbingMode == NSWindowTabbingModePreferred)
                [fullSplitWindow mergeAllWindows: fullSplitWindow];
        }
    }

    // The split of the source and the place of each part (#71), after the move into one window, which
    // carries the parts of the source along.
    [self restoreSourceStateWithCoder: coder];
}

// macOS keeps the windows of a document that belong to its window controllers, and on the next launch
// asks the document for each by its identifier. The single window of the source and the Preview is one
// of them: it comes back as the window macOS restores, in its place among the windows and minimized if
// it was, while the source window stays hidden (#71). Otherwise the source window would take its place.
- (void)restoreDocumentWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state
                          completionHandler:(void (^)(NSWindow *, NSError *))completionHandler
{
    BOOL loading = self.loadingRestoredWindows;
    self.loadingRestoredWindows = YES;
    if (! [identifier isEqualToString: TSFullSplitWindowRestorationIdentifier]) {
        [super restoreDocumentWindowWithIdentifier: identifier state: state completionHandler: completionHandler];
        self.loadingRestoredWindows = loading;
        return;
    }
    if (self.windowControllers.count == 0)
        [self makeWindowControllers];
    NSWindow *sourceWindow = [self.standardController window];
    self.loadingRestoredWindows = loading;
    [self restoreUseOfFullSplitWindow: YES];
    completionHandler(useFullSplitWindow ? fullSplitWindow : sourceWindow, nil);
}

// The Preview of a source in a window of its own, which macOS restores in its place among the windows
// (#71); nil when the document shows no Preview of its own.
- (NSWindow *)previewWindowForRestoration
{
    BOOL loading = self.loadingRestoredWindows;
    self.loadingRestoredWindows = YES;
    if (self.windowControllers.count == 0)
        [self makeWindowControllers];
    [self.standardController window];
    self.loadingRestoredWindows = loading;
    if (skipTextWindow || _externalEditor || ! PDFfromKit)
        return nil;
    // The Preview had a window of its own when TeXShop quit, whatever the setting for new documents.
    [self restoreUseOfFullSplitWindow: NO];
    if (useFullSplitWindow || ! [self.pdfKitWindow isVisible])
        return nil;
    return self.pdfKitWindow;
}

- (void)restoreUseOfFullSplitWindow:(BOOL)oneWindow
{
    if (oneWindow == useFullSplitWindow || skipTextWindow || _externalEditor || ! PDFfromKit)
        return;
    if (oneWindow) {
        // Under the same conditions as the setting for new documents.
        if (self.useTabs || self.useTabsWithFiles)
            return;
        [self doMove: self];
        if (useFullSplitWindow)
            [self performSelector: @selector(hideTextWindow) withObject: self afterDelay: .1];
    } else {
        // The setting moved the document into one window when it opened; the source window must not
        // be hidden afterwards.
        [NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(hideTextWindow) object: self];
        [self doSeparateWindows: self];
    }
}

- (void)restoreDrawerOpen:(BOOL)open
{
    NSWindow *parent = useFullSplitWindow ? fullSplitWindow : self.pdfKitWindow;
    // A drawer already out when the document moved between the windows (the hidden setting
    // PreviewDrawerOpen puts it out as the Preview opens) takes its new window only once it is in;
    // opened again before that, it would stay on the hidden window. Use Separate Windows takes in
    // only a drawer that is all the way out.
    if (parent != nil && myDrawer.parentWindow != parent && myDrawer.state != NSDrawerClosedState) {
        [myDrawer close];
        if (! open)
            return;
        // Waiting ends when the drawer is in, or when it starts to open before that (the toolbar).
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        __weak NSDrawer *drawer = myDrawer;
        __block id closed = nil, opening = nil;
        void (^stopWaiting)(void) = ^{
            [center removeObserver: closed];
            [center removeObserver: opening];
            closed = nil;
            opening = nil;
        };
        opening = [center addObserverForName: NSDrawerWillOpenNotification object: myDrawer queue: nil
            usingBlock: ^(NSNotification *note) { stopWaiting(); }];
        closed = [center addObserverForName: NSDrawerDidCloseNotification object: myDrawer queue: nil
            usingBlock: ^(NSNotification *note) {
                stopWaiting();
                [drawer open];
            }];
        return;
    }
    if (open)
        [myDrawer open];
    else
        [myDrawer close];
}

- (void)encodeRestorableStateWithCoder:(NSCoder *)coder
{
    [super encodeRestorableStateWithCoder: coder];
    
    // record numberingCorrection
    [coder encodeInteger: self.numberingCorrection forKey: @"NumberingCorrectionKey"];
    
    // record PDF window's size and position
    NSString *theCode, *theSplitCode;
    MyPDFKitView *aView;
    NSInteger pageIndex;
     
    [coder encodeBool:useFullSplitWindow forKey:@"ForFullSplitWindow"];
    // A Preview closed while its source stays open is not opened again on the next launch (#71). It was
    // ordered out: an open Preview is not visible while TeXShop is hidden or the Preview is minimized,
    // but neither orders it out.
    [coder encodeBool:(! skipTextWindow && ! useFullSplitWindow && PDFfromKit && ! self.pdfKitWindow.orderedIn)
               forKey:@"TSPreviewClosed"];
    [coder encodeInteger:[myDrawer state] forKey:@"TeXShopDrawerState"];
    // The display format, magnification, split and place of the Preview (#71).
    if (! skipTextWindow)
        [self.pdfKitWindow encodePreviewStateWithCoder: coder];

    if (! useFullSplitWindow) {
        
        aView = (MyPDFKitView *)self.myPDFKitView;
        pageIndex = [[aView document] indexForPage: [aView currentPage]];
        [coder encodeInteger: pageIndex forKey:@"VisiblePDFPage"];
        
        // NSRect theRect = [self.pdfKitWindow frame];
        // NSPoint theOrigin = theRect.origin;
        //NSRect theVisibleRect = [[self.myPDFKitView documentView] visibleRect];
       
        theCode = [self.pdfKitWindow stringWithSavedFrame];
        [coder encodeObject: theCode forKey:@"TeXShopPDFWindow"];
        // [coder encodePoint: theOrigin forKey:@"TeXShopPDFWindowOrigin"];
        // [coder encodeRect: theVisibleRect forKey:@"VisiblePDFRect"];
     }
    
    if (useFullSplitWindow) {
        // NSRect theSplitRect = [fullSplitWindow frame];
        // NSPoint theSplitOrigin = theSplitRect.origin;
        // NSRect theVisibleSplitRect = [[self.myPDFKitView documentView] visibleRect];
        NSRange theSelectedRange = [self.textView selectedRange];
        NSString *stringForRange = NSStringFromRange(theSelectedRange);
       
        theSplitCode = [fullSplitWindow stringWithSavedFrame];
        [coder encodeObject: theSplitCode forKey:@"SplitWindow"];
        aView = (MyPDFKitView *)self.myPDFKitView;
        pageIndex = [[aView document] indexForPage: [aView currentPage]];
        [coder encodeInteger: pageIndex forKey:@"SplitVisiblePDFPage"];
        
        // [coder encodePoint: theSplitOrigin forKey: @"SplitWindowOrigin"];
        // [coder encodeRect: theVisibleSplitRect forKey:@"VisibleSplitPDFRect"];
        [coder encodeObject:stringForRange forKey:@"TextSelection"];
        // A side folded away, and how wide the source was before.
        NSInteger folded = [self.fullSplitDivider isFolded: YES] ? 1 : [self.fullSplitDivider isFolded: NO] ? 2 : 0;
        [coder encodeInteger: folded forKey:@"TSFullSplitFoldedSide"];
        [coder encodeDouble: self.fullSplitDivider.openSourceFraction forKey:@"TSFullSplitOpenSourceShare"];
        // Whether the keyboard was on the side of the Preview.
        [coder encodeBool: self.fullSplitKeyboardInPreview forKey:@"TSFullSplitKeyboardInPreview"];
 
    }
    
    // The split of the source and the place of each part (#71).
    [self encodeSourceStateWithCoder: coder];
}

#pragma mark - The source on the next launch (#71)

// The scroll positions, the selections, the divider and the parts change the state kept for the next launch.
- (void) sourceStateChanged: (NSNotification *)notification
{
    [self invalidateRestorableState];
}

// A part of the source: the character at its top, how far below the top of its line, how far it is
// scrolled sideways, and its selection.
- (void) encodeSourcePart: (NSTextView *)part withCoder: (NSCoder *)coder prefix: (NSString *)prefix
{
    NSScrollView *scroll = part.enclosingScrollView;
    if (part == nil || scroll == nil)
        return;
    CGFloat offset = 0;
    NSUInteger top = [TSPreviewSplitDivider topCharacterOfTextView: part offset: &offset];
    if (top != NSNotFound) {
        [coder encodeInteger: (NSInteger)top forKey: [prefix stringByAppendingString: @"Top"]];
        [coder encodeDouble: offset forKey: [prefix stringByAppendingString: @"TopOffset"]];
    }
    [coder encodeDouble: TSSourcePartSeenLeft(scroll) forKey: [prefix stringByAppendingString: @"Left"]];
    [coder encodeObject: NSStringFromRange([part selectedRange]) forKey: [prefix stringByAppendingString: @"Selection"]];
}

- (void) encodeSourceStateWithCoder: (NSCoder *)coder
{
    if (skipTextWindow || textView1 == nil)
        return;
    [self encodeSourcePart: textView1 withCoder: coder prefix: @"TSSourceFirst"];
    NSArray<NSView *> *parts = splitView.arrangedSubviews;
    BOOL split = windowIsSplit && scrollView2.superview == splitView && parts.count == 2;
    [coder encodeBool: split forKey: @"TSSourceSplit"];
    if (! split)
        return;
    BOOL sideBySide = splitView.isVertical;
    [coder encodeBool: sideBySide forKey: @"TSSourceSplitSideBySide"];
    // After Swap Views the second part comes first.
    [coder encodeBool: parts[0] == scrollView2 forKey: @"TSSourceSplitSwapped"];
    // The share of the part that comes first, without the band under the toolbar over parts one above
    // the other, so that the divider keeps its place in a window of another size.
    CGFloat one = sideBySide ? NSWidth(parts[0].frame) : NSHeight(parts[0].frame) - TSDocumentWindowHiddenTop(splitView);
    CGFloat two = sideBySide ? NSWidth(parts[1].frame) : NSHeight(parts[1].frame);
    one = MAX(0, one);
    two = MAX(0, two);
    if (one + two > 0)
        [coder encodeDouble: one / (one + two) forKey: @"TSSourceSplitShare"];
    [coder encodeBool: textView == textView2 forKey: @"TSSourceSecondInUse"];
    [self encodeSourcePart: textView2 withCoder: coder prefix: @"TSSourceSecond"];
}

// What restoreSourcePart:place: puts back of a part: nil when nothing of it was kept.
- (NSDictionary *) decodeSourcePartWithCoder: (NSCoder *)coder prefix: (NSString *)prefix
{
    NSString *selectionKey = [prefix stringByAppendingString: @"Selection"];
    if (! [coder containsValueForKey: selectionKey])
        return nil;
    NSMutableDictionary *place = [NSMutableDictionary dictionary];
    NSString *selection = [coder decodeObjectOfClass: [NSString class] forKey: selectionKey];
    if ([selection isKindOfClass: [NSString class]])
        place[@"selection"] = selection;
    NSString *topKey = [prefix stringByAppendingString: @"Top"];
    if ([coder containsValueForKey: topKey]) {
        place[@"top"] = @([coder decodeIntegerForKey: topKey]);
        place[@"offset"] = @([coder decodeDoubleForKey: [prefix stringByAppendingString: @"TopOffset"]]);
    }
    NSString *leftKey = [prefix stringByAppendingString: @"Left"];
    if ([coder containsValueForKey: leftKey])
        place[@"left"] = @([coder decodeDoubleForKey: leftKey]);
    return place;
}

// A part shows again the text at its top and its selection, as far as the text, which may have changed
// since, allows.
- (void) restoreSourcePart: (NSTextView *)part place: (NSDictionary *)place
{
    NSScrollView *scroll = part.enclosingScrollView;
    if (place == nil || scroll == nil)
        return;
    NSUInteger length = part.string.length;
    if (place[@"selection"] != nil) {
        NSRange range = NSRangeFromString(place[@"selection"]);
        NSUInteger start = MIN(range.location, length);
        NSUInteger end = MAX(start, (range.length > length - start) ? length : start + range.length);
        [part setSelectedRange: NSMakeRange(start, end - start)];
    }
    NSNumber *top = place[@"top"];
    if (top != nil && top.integerValue >= 0) {
        CGFloat offset = [place[@"offset"] doubleValue];
        NSUInteger index = MIN((NSUInteger)top.integerValue, length);
        [TSPreviewSplitDivider scrollTextView: part toCharacter: index offset: isfinite(offset) ? offset : 0];
    }
    // Scrolled to the left end too: showing the selection may have scrolled the part sideways.
    NSNumber *left = place[@"left"];
    if (left != nil && isfinite(left.doubleValue))
        TSSourcePartScrollToSeenLeft(scroll, MAX(0, left.doubleValue));
}

// The source is split again as it was, and each part shows what it showed, once the window is laid out;
// the keyboard goes back to the part, or in the single window to the side, that had it.
- (void) restoreSourceStateWithCoder: (NSCoder *)coder
{
    if (skipTextWindow || textView1 == nil || ! [coder containsValueForKey: @"TSSourceSplit"])
        return;
    BOOL split = [coder decodeBoolForKey: @"TSSourceSplit"] && scrollView2 != nil && textView2 != nil;
    if (split && ! windowIsSplit)
        [self splitSourceSideBySide: [coder decodeBoolForKey: @"TSSourceSplitSideBySide"]];
    split = split && windowIsSplit && splitView.arrangedSubviews.count == 2;
    if (split && [coder decodeBoolForKey: @"TSSourceSplitSwapped"] && splitView.arrangedSubviews[0] == scrollView) {
        // As Swap Views: AppKit reorders the parts without taking them out of the window.
        [splitView setSubviews: @[scrollView2, scrollView]];
        [splitView adjustSubviews];
    }
    double share = [coder containsValueForKey: @"TSSourceSplitShare"] ? [coder decodeDoubleForKey: @"TSSourceSplitShare"] : -1;
    BOOL secondInUse = split && [coder decodeBoolForKey: @"TSSourceSecondInUse"];
    BOOL keyboardInPreview = useFullSplitWindow && [coder decodeBoolForKey: @"TSFullSplitKeyboardInPreview"];
    NSDictionary *first = [self decodeSourcePartWithCoder: coder prefix: @"TSSourceFirst"];
    NSDictionary *second = split ? [self decodeSourcePartWithCoder: coder prefix: @"TSSourceSecond"] : nil;
    __weak TSDocument *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf finishRestoringSourceSplit: split share: share first: first second: second
                                 secondInUse: secondInUse keyboardInPreview: keyboardInPreview];
    });
}

- (void) finishRestoringSourceSplit: (BOOL)split share: (double)share first: (NSDictionary *)first second: (NSDictionary *)second
                        secondInUse: (BOOL)secondInUse keyboardInPreview: (BOOL)keyboardInPreview
{
    NSWindow *window = splitView.window;
    [window layoutIfNeeded];
    if (split && windowIsSplit && splitView.arrangedSubviews.count == 2) {
        if (share >= 0 && share <= 1)
            TSDocumentWindowSplitInShares(splitView, share, 1 - share);
        [splitView layoutSubtreeIfNeeded];
    }
    // The part of the source in use, also when the keyboard is on the side of the Preview; before the
    // selections, as the part not in use keeps only the start of its selection.
    BOOL secondPart = secondInUse && split && windowIsSplit;
    if (secondPart ? textView != textView2 : textView != textView1)
        [self setTextView: secondPart ? textView2 : textView1];
    [self restoreSourcePart: textView1 place: first];
    if (split && windowIsSplit)
        [self restoreSourcePart: textView2 place: second];
    if (window != nil) {
        NSResponder *responder = window.firstResponder;
        BOOL inSource = responder == textView1 || responder == textView2;
        if (keyboardInPreview && useFullSplitWindow && window == fullSplitWindow) {
            NSView *part = [self fullSplitPreviewPart];
            if (part != nil)
                [window makeFirstResponder: part];
        } else if (inSource || (useFullSplitWindow && window == fullSplitWindow)) {
            // The part of the source that had the keyboard.
            [window makeFirstResponder: (secondInUse && windowIsSplit) ? textView2 : textView1];
        }
        [self showActivePart];
    }
    if (! self.sourceColorsPutOn) {
        // Only the places, and only until the selection of a part changes, as it does with every key
        // typed: what is typed or selected before the colors stays (see textViewDidChangeSelection:).
        NSMutableDictionary *firstPlace = [first mutableCopy];
        [firstPlace removeObjectForKey: @"selection"];
        NSMutableDictionary *secondPlace = [second mutableCopy];
        [secondPlace removeObjectForKey: @"selection"];
        // A copy of the text as restored, for an edit that moves no selection, as Replace All.
        NSString *restoredText = [textView1.string copy];
        __weak TSDocument *weakSelf = self;
        self.sourcePlacesAfterColors = ^{
            TSDocument *document = weakSelf;
            if (document == nil || ! [document->textView1.string isEqualToString: restoredText])
                return;
            [document restoreSourcePart: document->textView1 place: firstPlace];
            if (split && document->windowIsSplit)
                [document restoreSourcePart: document->textView2 place: secondPlace];
        };
    }
}



- (IBAction)convertTiff:(id)sender
{ 
    NSArray         *fileTypes;
    NSString        *filePath, *directoryPath;
    NSWindow        *theWindow;
    
    fileTypes = [NSArray arrayWithObjects: @"tif", @"tiff", nil];
    NSOpenPanel * openPanel = [NSOpenPanel openPanel];
    [openPanel setTitle: @"Convert tiff to png"];
    [openPanel setPrompt: NSLocalizedString(@"Convert", @"Convert")];
    filePath = [[self fileURL] path];
    directoryPath = [filePath stringByDeletingLastPathComponent];
    
    if (! directoryPath) {
        directoryPath = NSHomeDirectory();
        }
    [openPanel setDirectoryURL: [NSURL fileURLWithPath: directoryPath isDirectory:YES]];
    [openPanel setAllowsMultipleSelection: YES];
    [openPanel setAllowedFileTypes: fileTypes];
    // result = [openPanel runModal];
    if (useFullSplitWindow )
        theWindow = fullSplitWindow;
    else
        theWindow = textWindow;
    [openPanel beginSheetModalForWindow:theWindow completionHandler:^(NSInteger result1)
     {
        if (result1 != NSModalResponseOK)
            return;
        // Converted one selection after another away from the main thread; the result is shown as an
        // application alert, also when this window was closed meanwhile.
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        for (NSURL *url in [openPanel URLs])
            if (url.path != nil)
                [paths addObject:url.path];
        dispatch_async(TSTIFFConverter.queue, ^{
            NSString *report = [TSTIFFConverter reportForProblems:[TSTIFFConverter convertFiles:paths]];
            if (report == nil)
                return;
            dispatch_async(dispatch_get_main_queue(), ^{
                NSAlert *alert = [[NSAlert alloc] init];
                alert.messageText = NSLocalizedString(@"Some pages were not converted to PNG.", @"Convert TIFF: title of the alert");
                alert.informativeText = report;
                [[TSAlertQueue sharedQueue] showAlert:alert group:nil];
            });
        });
     }];
}

- (id)topView
{
	return self.myPDFKitView;
}

- (void) showHideLineNumbers: sender
{
	if (!lineNumbersShowing) {
		if (self.lineNumberView1 == nil) {
			self.lineNumberView1 = [[NoodleLineNumberView alloc] initWithScrollView:scrollView];
			self.lineNumberView2 = [[NoodleLineNumberView alloc] initWithScrollView:scrollView2];
			self.logLineNumberView = [[NoodleLineNumberView alloc] initWithScrollView:self.logScrollView];
			
			[scrollView setVerticalRulerView:self.lineNumberView1];
            [scrollView2 setVerticalRulerView:self.lineNumberView2];
            [self.logScrollView setVerticalRulerView:self.logLineNumberView];
            
			
			[scrollView setHasVerticalRuler:YES];
			[scrollView setHasHorizontalRuler:NO];
			
			[scrollView2 setHasVerticalRuler:YES];
			[scrollView2 setHasHorizontalRuler:NO];
			
			[self.logScrollView setHasVerticalRuler:YES];
			[self.logScrollView setHasHorizontalRuler:NO];
		}
		[scrollView setRulersVisible:YES];
		[scrollView2 setRulersVisible:YES];
		[self.logScrollView setRulersVisible:YES];
        [scrollView tile];
        [scrollView2 tile];
        [self.logScrollView tile];
		lineNumbersShowing = YES;
	} else {
		[scrollView setRulersVisible:NO];
		[scrollView2 setRulersVisible:NO];
		[self.logScrollView setRulersVisible:NO];
        [scrollView tile];
        [scrollView2 tile];
        [self.logScrollView tile];
 		lineNumbersShowing = NO;
	}
	[self applyExperimentLineNumbers];
}

- (void) applyInvisibleCharactersShowing
{
	// Only a TSLayoutManager draws invisible characters. A text view with another layout
	// manager is skipped instead of stopping the document window from opening.
	NSTextView *views[] = {textView, textView1, textView2};
	for (NSUInteger i = 0; i < sizeof(views) / sizeof(views[0]); i++) {
		NSLayoutManager *layoutManager = [views[i] layoutManager];
		if ([layoutManager isKindOfClass:[TSLayoutManager class]])
			[(TSLayoutManager *)layoutManager setInvisibleCharactersEnabled:invisibleCharactersShowing];
	}
	[self applyExperimentInvisibleCharacters];
}

// added by Terada (- (void) showHideInvisibleCharacters:)
- (void) showHideInvisibleCharacters: sender
{
	invisibleCharactersShowing = !invisibleCharactersShowing;
	[self applyInvisibleCharactersShowing];
	[self colorizeAll];
}

// Opened while an external editor is used for sources, a document is for preview only;
// TeXShop's own text files are always edited in TeXShop.
- (BOOL)opensForPreview
{
	return [(TSAppDelegate *)[[NSApplication sharedApplication] delegate] forPreview] &&
		TSOwnTextFileForURL([self fileURL]) == TSOwnTextFileNone;
}

-(BOOL)doNotReadSource;
{
	NSString	*theFileName;
	NSString	*fileExtension;
	BOOL		doPreview;
    
	
	theFileName = [[self fileURL] path];
	fileExtension = [theFileName pathExtension];
	
	doPreview = [self opensForPreview];


	if (theFileName == nil)
		return NO;  // this line was YES, but that broke Apple's Resume feature for Untitled Documents
	// An Illustrator file is never read as a source, whatever the settings: it is shown as a PDF or not opened.
	// One shown as a PDF stays so when it is renamed.
	else if ([self isIllustratorPreview] || [TSDocument isIllustratorPath: theFileName])
		return YES;
	// A document opened for editing while an external editor is used ("Open for Editing...",
	// TeXShop's own files) has read its source, and reads it again when it changes on disk.
	else if ( doPreview && ! _hasReadSource)
		return YES;
	else if 
		(([[fileExtension lowercaseString] isEqualToString: @"pdf"]) ||
		([fileExtension isEqualToString: @"jpeg"]) ||
		([fileExtension isEqualToString: @"jpg"]) ||
		([fileExtension isEqualToString: @"JPG"]) ||
		([fileExtension isEqualToString: @"tif"]) ||
		([fileExtension isEqualToString: @"tiff"]) ||
		([fileExtension isEqualToString: @"eps"]) ||
		([fileExtension isEqualToString: @"png"]) ||
		([fileExtension isEqualToString: @"dvi"]) ||
		([fileExtension isEqualToString: @"ps"]))
			return YES;
		else
			return NO;
}

- (void)findInterfacePreferencesChanged:(NSNotification *)notification
{
    NSInteger current = [SUD integerForKey:FindMethodKey];
    NSNumber *initial = TSSettingsLaunchValues()[FindMethodKey];
    if (current != TSFindMethodAdvancedPanel) {
        // Away from the Advanced Find panel: it closes, and its highlights in this document, its console, log and
        // Experiment windows go, since nothing else removes them.
        if (TSAdvancedFindPanelController.hasSharedPanelController)
            [TSAdvancedFindPanelController.sharedPanelController close];
        NSTextView *views[] = {textView1, outputText, self.logTextView, scrapTextView, self.experimentConsole.outputText};
        for (size_t index = 0; index < sizeof(views) / sizeof(views[0]); index++) {
            NSTextStorage *storage = views[index].textStorage;
            if (storage)
                [[TSAdvancedFindHighlights existingHighlightsForTextStorage:storage] removeAll];
        }
    }
    if (current == 2 || (initial != nil && initial.integerValue == 2)) return;
    BOOL incremental = [SUD boolForKey:IncrementalSearchKey];
    TSConfigureFindInterface(textView1, current, incremental);
    TSConfigureFindInterface(textView2, current, incremental);
    TSConfigureFindInterface(outputText, current, incremental);
    TSConfigureFindInterface(self.logTextView, current, incremental);
}

- (void)setupConsole;
{
	[self setConsoleBackgroundColorFromPreferences: nil];
	[self setConsoleForegroundColorFromPreferences: nil];
	[self setConsoleFontFromPreferences:nil];
    if ([SUD integerForKey: FindMethodKey] == 0)
        [outputText setUsesFindPanel: YES];
    else if ([SUD integerForKey: FindMethodKey] == 1)
    {
        [outputText setUsesFindBar:YES];
        if ([SUD boolForKey:IncrementalSearchKey] == YES)
            [outputText setIncrementalSearchingEnabled: YES];
    }
    else
        [outputText setUsesFindPanel: YES];
    
    // The buttons come first, so the saved frame meets the smallest width of the row as it is shown.
    [self addConsoleFinderButton];
    [self updateConsoleAbortTrash:nil];
    if ( ConsoleWindowPosFixed == [SUD integerForKey:ConsoleWindowPosModeKey])
    {
        [outputWindow setFrameFromString:[SUD stringForKey:ConsoleWindowFixedPosKey]];
    }
    else
    {
        [outputWindow setFrameAutosaveName:ConsoleWindowNameKey];
    }
    
    [self setTabBehavior: outputWindow];
	
/*
	minWindowSize = [outputWindow minSize];
	maxWindowSize = [outputWindow maxSize];
 
	
	if ([SUD boolForKey: ConsoleWidthResizeKey] == YES) {
		minWindowSize.width = 200;
		maxWindowSize.width = 2000; 
		}
	else {
		minWindowSize.width = 504;
		maxWindowSize.width = 504;
		}
		
	[outputWindow setMinSize: minWindowSize];
	[outputWindow setMaxSize: maxWindowSize];
 
    
*/
}

// The console: the Finder button right of Goto Error, which selects the log file in the
// Finder, and on macOS 26 and later the row of Liquid Glass buttons (TSConsoleButtonRow.h).
- (void)addConsoleFinderButton
{
    NSString *title = NSLocalizedString(@"Show Log File in Finder", @"Console: help tag and VoiceOver name of the button with the Finder icon, which selects the log file in the Finder");
    TSAddConsoleFinderButton(outputWindow, self, @selector(showLogFileInFinder:), @selector(doError:), title);
}

// The console: Abort and Trash Aux Files as one button or as two, as Settings › Console says now.
- (void)updateConsoleAbortTrash:(NSNotification *)notification
{
    NSString *title = NSLocalizedString(@"Abort & Trash Aux Files", @"Console: the one button that aborts typesetting and trashes the auxiliary files, chosen in Settings › Console");
    TSSetConsoleAbortTrashCombined(outputWindow, [SUD boolForKey:ConsoleAbortTrashesAuxFilesKey], title, @selector(abort:), @selector(trashAUXFiles:), @selector(abortAndTrashAUXFiles:));
}

// The console's one button: stops the typesetting of this document, of the roots typesetting for it and of the
// document whose files are trashed, then trashes the auxiliary files. It neither stops the output alone with Option
// nor goes to the Experiment console, so no task runs on while files go.
- (IBAction)abortAndTrashAUXFiles:(id)sender
{
    [self abortTypesettingAskedForHere];
    self.abortsRootBeforeTrash = YES;
    [self trashAUXFiles:sender];
    self.abortsRootBeforeTrash = NO;
}

// Selects the log file of the document in the Finder, or the document while it has no log file (a folder of
// that name is not one).
- (IBAction)showLogFileInFinder:(id)sender
{
    NSURL *source = self.fileURL;
    if (source == nil) {
        NSBeep();
        return;
    }
    NSURL *log = [[source URLByDeletingPathExtension] URLByAppendingPathExtension:@"log"];
    BOOL folder = NO;
    BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:log.path isDirectory:&folder];
    NSURL *target = exists && !folder ? log : source;
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[target]];
}

- (void)setupLogWindow
{
    
    [self setLogWindowBackgroundColorFromPreferences: nil];
    [self setLogWindowForegroundColorFromPreferences: nil];
    [self setLogWindowFontFromPreferences:nil];
    if ([SUD integerForKey: FindMethodKey] == 0)
        [self.logTextView setUsesFindPanel: YES];
    else if ([SUD integerForKey: FindMethodKey] == 1)
    {
        [self.logTextView setUsesFindBar:YES];
        if ([SUD boolForKey:IncrementalSearchKey])
            [self.logTextView setIncrementalSearchingEnabled: YES];
    }
    else
        [self.logTextView setUsesFindPanel: YES];
    [self.logTextView setAutoresizingMask: NSViewWidthSizable];
    self.logTextView.continuousSpellCheckingEnabled = NO;
    self.logTextView.grammarCheckingEnabled = NO;
    [self setTabBehavior: [self logWindow]];
    
}



// Finds the main menu item whose submenu holds commands with the given action.
static NSMenuItem *TSMainMenuItemWithSubmenuAction(NSMenu *menu, SEL action)
{
	for (NSMenuItem *item in [menu itemArray]) {
		NSMenu *submenu = [item submenu];
		if (!submenu)
			continue;
		for (NSMenuItem *subitem in [submenu itemArray])
			if ([subitem action] == action)
				return item;
		NSMenuItem *found = TSMainMenuItemWithSubmenuAction(submenu, action);
		if (found)
			return found;
	}
	return nil;
}

// Adds a copy of an Edit menu submenu to the text view's context menu. Key
// equivalents and shortcut identities stay with the main menu.
static void TSAddContextCopyOfSubmenu(NSMenu *contextMenu, SEL action)
{
	NSMenuItem *original = TSMainMenuItemWithSubmenuAction([NSApp mainMenu], action);
	if (!original || [contextMenu indexOfItemWithTitle:[original title]] != -1)
		return;
	NSMenuItem *copy = [original copy];
	for (NSMenuItem *item in [[copy submenu] itemArray]) {
		[item setKeyEquivalent:@""];
		[item setKeyEquivalentModifierMask:0];
		[item setIdentifier:nil];
	}
	[copy setIdentifier:nil];
	[contextMenu addItem:copy];
}

- (void)setupTextView:(NSTextView *)aTextView
{

/*
	foregroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:foreground_RKey]
												green: [SUD floatForKey:foreground_GKey]
												 blue: [SUD floatForKey:foreground_BKey]
												alpha:1.0];
												
	backgroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:background_RKey]
												green: [SUD floatForKey:background_GKey]
												 blue: [SUD floatForKey:background_BKey]
												alpha: ([SUD floatForKey:backgroundAlphaKey] == 0 ) ? 1.0 : [SUD floatForKey:backgroundAlphaKey]]; // modified by Terada

	insertionpointColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:insertionpoint_RKey]
													green: [SUD floatForKey:insertionpoint_GKey]
													 blue: [SUD floatForKey:insertionpoint_BKey]
													alpha:1.0];
*/
   
  //  aTextView.writingToolsBehavior = .limited;
  //  aTextView.writingToolsAllowedInputOptions = [.plainText];
    
    
	[aTextView setAutoresizingMask: NSViewWidthSizable];
	[[aTextView textContainer] setWidthTracksTextView:YES];
	[aTextView setDelegate:self];
	[aTextView setAllowsUndo:YES];
	[aTextView setRichText:NO]; // was NO
	[aTextView setUsesFontPanel:YES];
    [aTextView setFontSafely:TSDefaultDocumentFont(TSDefaultDocumentFontSize)];
	// [aTextView setTextColor: foregroundColor];
	// [aTextView setBackgroundColor: backgroundColor];
	// [aTextView setInsertionPointColor: insertionpointColor];
	[aTextView setAcceptsGlyphInfo: YES]; // suggested by Itoh 1.35 (A)
    if ([SUD integerForKey: FindMethodKey] == 0)
        [aTextView setUsesFindPanel: YES];
    else if ([SUD integerForKey: FindMethodKey] == 1)
    {
        [aTextView setUsesFindBar:YES];
        if ([SUD boolForKey:IncrementalSearchKey])
            [aTextView setIncrementalSearchingEnabled: YES];
    }
    else
        [aTextView setUsesFindPanel: YES];
    
    //  [aTextView setUsesFindBar: YES]; //
    // [aTextView setUsesInspectorBar: YES]; // this worked!
    
    // Add context menu item "Character Info" by Terada
    NSMenu* aMenu = [aTextView menu];
    if([aMenu indexOfItemWithTitle:NSLocalizedString(@"Character Info", @"Character Info")] == -1)
        [aMenu addItemWithTitle:NSLocalizedString(@"Character Info", @"Character Info") action:@selector(showCharacterInfo:) keyEquivalent:@""];
    TSAddContextCopyOfSubmenu(aMenu, @selector(convertCharacterType:));
    TSAddContextCopyOfSubmenu(aMenu, @selector(normalizeSelectedString:));

 
	[(TSTextView *)aTextView setDocument: self];
}

#pragma mark NSDocument interface

- (NSString *)windowNibName
{
	// Override returning the nib file name of the document
	return @"TSDocument";
}


// this method gives a name "Untitled-n" for new documents
 // KOCH: This code fixed a bug which bothered lots of users. The Mac
 // automatically names untitled files: Untitled, Untitled 2, Untitled 3, etc.
 // Since these files have names with spaces, TeX wouldn't accept them.
 // I'm reluctant to change this. The TeX in Gerben's release allows spaces in names
 // (I think). But other TeX distributions may not.
-(NSString *)displayName
{
	if ([self fileURL] == nil) // file is a new one
	{
        NSString *displayString = [super displayName];
		if (displayString == nil) // these two lines fix a Panther problem
			return displayString;
		else {
			NSMutableString *newString = [NSMutableString stringWithString: displayString];
			[newString replaceOccurrencesOfString: @" " withString: @"-"
										  options: 0 range: NSMakeRange(0, [newString length])];
			// mitsu 1.29 (V)
			if ([[[[[NSBundle mainBundle] pathForResource:@"MainMenu" ofType:@"nib"]
				stringByDeletingLastPathComponent] lastPathComponent]
				isEqualToString: @"Japanese.lproj"] && [newString length]==5)
				[newString appendString: @"-1"];
			// end mitsu 1.29
			return newString;
		}
	}
	return [super displayName];
}

- (void) callNotification: (NSNotification *) notification
{
    // The colors lay the text out again, and AppKit then scrolls a part to its selection: the places
    // of the parts restored on launch are put back once more (#71).
    void (^places)(void) = self.sourcePlacesAfterColors;
    self.sourcePlacesAfterColors = nil;
    self.sourceColorsPutOn = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName: SourceColorChangedNotification object: self userInfo: nil];
    if (places != nil)
        places();
}

// FIXME/TODO: Obviously windowControllerDidLoadNib is *way* too big. Need to simplify it,
// and possibly move code to other functions.
- (void)windowControllerDidLoadNib:(NSWindowController *)aController
{
	BOOL			spellExists;
	// BOOL			skipTextWindow;
	NSString		*imagePath;
	NSString		*theSource;
	NSString		*fileExtension;
	NSRange			myRange;
	BOOL			imageFound;
	NSString		*theFileName;
	NSInteger				defaultcommand;
	// NSSize			contentSize;
	NSDictionary	*myAttributes;
	NSInteger				i;
	BOOL			done;
	NSString		*defaultCommand;
    BOOL            optionKeyPressed;
    

	[super windowControllerDidLoadNib:aController];
	// Older nibs put OK and Cancel edge to edge; space them as the guidelines describe.
	NSMutableArray<NSWindow *> *dialogPanels = [NSMutableArray array];
	if (linePanel) [dialogPanels addObject:linePanel];
	if (projectPanel) [dialogPanels addObject:projectPanel];
	if (extensionPanel) [dialogPanels addObject:extensionPanel];
	for (NSWindow *panel in dialogPanels)
		TSLayoutDialogButtonRow(panel);
	if (self.logWindow) TSLayoutLogWindow(self.logWindow);

    // Terada: Create WebKit views on the running OS instead of archiving OS-specific internals in nibs.
    if (self.htmlViewContainer && !self.htmlView) {
        WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
        configuration.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
        self.htmlView = [[WKWebView alloc] initWithFrame:self.htmlViewContainer.bounds configuration:configuration];
        self.htmlView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.htmlViewContainer addSubview:self.htmlView];
    }

    
  
      
    self.syntaxColor = [SUD boolForKey: SyntaxColoringEnabledKey];
    self.useExplColor = [SUD boolForKey: expl3SyntaxColoringKey];
    showIndexColor = [SUD boolForKey: IndexColorStartKey];
    [self applyInvisibleCharactersShowing]; // added by Terada
    self.pdfKitWindow.previewClosed = NO;
    
 //   [self.splitController setWindow: fullSplitWindow];
    
    NSUInteger optionPressed = NSEvent.modifierFlags & NSEventModifierFlagOption;
    if (optionPressed == 0)
        optionKeyPressed = NO;
    else
        optionKeyPressed = YES;
    
	// WARNING: I moved this to the start from much further on; the original location is still present
	// but commented out. This speeds up loading dramatically, and I think it causes no problems. The basic idea is
	// to resize windows before they have data rather than afterward; resizing after editing data is present
	// causes all of the data to be reformatted.

	[self setupFromPreferencesUsingWindowController:aController];

	for (i = 0; i < NUMBEROFERRORS; i++) {
		 errorLinePath[i] = nil;
		errorText[i] = nil;
	}
	
	/* when opening an empty document, must open the source editor */
	theFileName = [[self fileURL] path];
    fileExtension = [theFileName pathExtension];
    
    if (! (theFileName == nil))
    {
        if (
            ([fileExtension isEqualToString: @"xml"]) ||
            ([fileExtension isEqualToString: @"XML"]) ||
            ([fileExtension isEqualToString: @"ptx"]) ||
            ([fileExtension isEqualToString: @"PTX"]) ||
            ([fileExtension isEqualToString: @"html"]) ||
            ([fileExtension isEqualToString: @"HTML"]) 
            )
        {
            self.fileIsXML = TRUE;
           g_canRegisterCommandCompletion = NO;
           [GlobalData sharedGlobalData].CommandCompletionPath = CommandCompletionPathXML;
            [(TSAppDelegate *)[[NSApplication sharedApplication] delegate] reReadCommandCompletionData];
        }
     }
 
	_externalEditor = [self opensForPreview];
	if ((theFileName == nil) && _externalEditor)
		_externalEditor = NO;
		
	self.documentType = isTeX;
	
	fileIsTex = YES;
	
	// An Illustrator file shown as a PDF is not a source, even when its extension is one of the
	// other TeX extensions.
	if ([self isIllustratorPreview] ||
		((! [self isTexExtension: fileExtension])
		&& ([[NSFileManager defaultManager] fileExistsAtPath: theFileName])))
	{
		[self setFileType: fileExtension];
		[typesetButton setEnabled: NO];
		[typesetButtonEE setEnabled: NO];
		self.documentType = isOther;
		fileIsTex = NO;
	}


	if (theFileName == nil)
		skipTextWindow = NO;
	else if ([self doNotReadSource]) {
		skipTextWindow = YES;
		}
	else
		skipTextWindow = NO;


// WARNING: May be dangerous!!
// MOUNTAINLIONFIX
// The code below was commented out for Lion, but it works and
// and is definitely needed for Mountain Lion; otherwise a blank
// edit window appears when opening graphic files and in external editor mode
    
    if (skipTextWindow) {
 //       if (NSAppKitVersionNumber > NSAppKitVersionNumber10_7_2) //i.e., Mountain Lion or higher
          if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_7)
              ; // on a version of Lion or lower
            else
                [[[self windowControllers] objectAtIndex:0] setWindow: nil];
        // [[[self windowControllers] objectAtIndex:0] setShouldCloseDocument: NO];
        // [[[self windowControllers] objectAtIndex:0] close];
        // Its only window is the Preview: macOS keeps it, and opens the file again with it on the
        // next launch, as other applications do with their documents (#71).
        // A combined PDF is a temporary file: it does not come back.
        self.pdfKitWindow.restorable = ! TSSpreadCombineURLIsTemporary(self.fileURL);
        self.pdfKitWindow.restorationClass = [TSPreviewWindow class];
        self.pdfKitWindow.identifier = TSPreviewWindowRestorationIdentifier;
    } else if (! _externalEditor) {
        // The Preview of a source is kept as well, and so is the single window of the source and the
        // Preview: macOS brings each back in its place among the windows, minimized if it was (#71).
        self.pdfKitWindow.restorable = YES;
        self.pdfKitWindow.restorationClass = [TSPreviewWindow class];
        self.pdfKitWindow.identifier = TSPreviewWindowOfSourceRestorationIdentifier;
        fullSplitWindow.identifier = TSFullSplitWindowRestorationIdentifier;
    }
    // With the hidden setting RestoreWindows NO, macOS keeps none of the windows of the document.
    TSApplyRestoreWindows(textWindow);
    TSApplyRestoreWindows(self.pdfKitWindow);
    TSApplyRestoreWindows(fullSplitWindow);
    TSApplyRestoreWindows(outputWindow);





    
    
     
 	// can this fix the printer; Feb 1, 2006
	
	// [self setPrintInfo:[NSPrintInfo sharedPrintInfo]];
	
	// the code below exists because the spell checker sometimes did not exist
	// in Panther developer releases; it is probably not necessary for
	// the final release
	NS_DURING
		NSSpellChecker *myChecker = [NSSpellChecker sharedSpellChecker];
		spellExists = (myChecker != 0);
	NS_HANDLER
		spellExists = NO;
	NS_ENDHANDLER
	
	self.pdfKitWindow.activeView = self.myPDFKitView;

	switch ([SUD integerForKey: LineBreakModeKey]) {
		case 0: lineBreakMode = NSLineBreakByClipping;          break;
		case 1: lineBreakMode = NSLineBreakByWordWrapping;		break;
		case 2: lineBreakMode = NSLineBreakByCharWrapping;		break;
		// FIXME: Shouldn't we handle invalid values better?
		default: lineBreakMode = NSLineBreakByCharWrapping;		break;
	}

	// The following code replaced by the next three lines
	/*
	contentSize = [scrollView contentSize];
	textView1 = [[TSTextView alloc] initWithFrame: NSMakeRect(0, 0, contentSize.width, contentSize.height)];
	[self setupTextView:textView1];
	[(TSTextView *)textView1 setDocument: self];
	[scrollView setDocumentView:textView1];
	[textView1 release];
	textView = textView1;
	// forsplit

	contentSize = [scrollView2 contentSize];
	textView2 = [[TSTextView alloc] initWithFrame: NSMakeRect(0, 0, contentSize.width, contentSize.height)];
	[self setupTextView:textView2];
	[(TSTextView *)textView2 setDocument: self];
	*/
	
	// The next lines are needed because we may access scrollView2 even if the source window doesn't open
//	[scrollView2 retain];
	[scrollView2 removeFromSuperview];
	
//	[myPDFKitView2 retain];
	[self.myPDFKitView2 removeFromSuperview];
	
	// The following line is needed because otherwise there is a crash if a document is closed but the log file was never opened. Mysterious!
//	[self.logScrollView retain];

	[self setupConsole];
 	[self setupLogWindow];
    

if (! skipTextWindow) {
	textView = textView1;
	[self setupTextView:textView1];
	[self setupTextView:textView2];
 
    
    
    


    
    

    if (spellExists) {
		[textView2 setContinuousSpellCheckingEnabled:[SUD boolForKey:SpellCheckEnabledKey]];
        [textView2 setAutomaticSpellingCorrectionEnabled:[SUD boolForKey:AutomaticSpellingCorrectionEnabledKey]];
    }

	//mfwitten@mit.edu: Ruler stuff; ruler should not have formatting tools
	[scrollView2 setHasHorizontalRuler: NO];
	[textView2 setUsesRuler: NO];
	// end witten

	// Again the next commented out
	/*
	[scrollView2 setDocumentView:textView2];
	[textView2 release];
	*/

	// Create a custom NSTextStorage and make sure the two NSTextViews both use it.
	[[textView1 layoutManager] replaceTextStorage:_textStorage];
	[[textView2 layoutManager] replaceTextStorage:_textStorage];

	// [scrollView2 retain];
	// [scrollView2 removeFromSuperview];
	windowIsSplit = NO;
	//  endforsplit
    
	if (lineNumbersShowing) {
		if (self.lineNumberView1 == nil) {
            
           	 self.lineNumberView1 = [[NoodleLineNumberView alloc] initWithScrollView:scrollView];
			 self.lineNumberView2 = [[NoodleLineNumberView alloc] initWithScrollView:scrollView2];
			self.logLineNumberView = [[NoodleLineNumberView alloc] initWithScrollView:self.logScrollView];
			
			 [scrollView setVerticalRulerView:self.lineNumberView1];
			 [scrollView2 setVerticalRulerView:self.lineNumberView2];
			 [self.logScrollView setVerticalRulerView: self.logLineNumberView];
            
			
			 [scrollView setHasVerticalRuler:YES];
			 [scrollView setHasHorizontalRuler:NO];
			
			 [scrollView2 setHasVerticalRuler:YES];
			 [scrollView2 setHasHorizontalRuler:NO];
			
			[self.logScrollView setHasVerticalRuler:YES];
			[self.logScrollView setHasHorizontalRuler:NO];
			}
		  [scrollView setRulersVisible:YES];
		 [scrollView2 setRulersVisible:YES];
		[self.logScrollView setRulersVisible:YES];
		}
    
    // Terada: Stop bouncing scrolling on Yosemite
    // May 27, 2018; Koch turned off elasticity for everyone

    {
        scrollView.horizontalScrollElasticity = NSScrollElasticityNone;
        scrollView.verticalScrollElasticity = NSScrollElasticityNone;
        scrollView2.horizontalScrollElasticity = NSScrollElasticityNone;
        scrollView2.verticalScrollElasticity = NSScrollElasticityNone;
    }

    // The status bar under the source.
    __weak TSDocument *weakDocument = self;
    self.sourceStatusBar = [[TSSourceStatusBar alloc] initWithTextStorage:_textStorage textViews:@[textView1, textView2]
                                                           activeTextView:^NSTextView *{ return [weakDocument textView]; }];
    // The encoding the source is saved in, which can be chosen there (Issue #90).
    self.sourceStatusBar.encodingMenu = ^NSArray<NSMenuItem *> *{
        // A title, as CotEditor's.
        NSMenu *menu = [[NSMenu alloc] init];
        [menu addItem: [NSMenuItem sectionHeaderWithTitle: NSLocalizedString(@"Text Encoding", @"status bar: accessibility label of the encoding pop-up button, title of its menu")]];
        [[TSEncodingSupport sharedInstance] addEncodingsToMenu: menu withTarget: nil action: NULL];
        NSArray *items = [menu.itemArray copy];
        [menu removeAllItems];
        return items;
    };
    self.sourceStatusBar.chooseEncoding = ^(NSStringEncoding encoding) { [weakDocument statusBarChoseEncoding: encoding]; };
    self.sourceStatusBar.updateEncoding = ^{ [weakDocument encodingDidChange]; };
    [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(sourceTextDidProcessEditingForEncoding:)
                                                 name: NSTextStorageDidProcessEditingNotification object: _textStorage];
    [self.sourceStatusBar placeBelowView:splitView];
    [self.sourceStatusBar fileDidChangeAtURL:[self fileURL]];
    // The two parts of the split source stop at a minimum length; one dragged away folds into the other.
    self.sourceSplitDivider = [[TSPreviewSplitDivider alloc] initWithSplitView:splitView];
    self.sourceSplitDivider.partFolded = ^(NSView *part, NSArray<NSNumber *> *lengthsBefore) {
        [weakDocument sourceSplitPartFolded:part lengthsBefore:lengthsBefore];
    };
    self.sourceStatusBar.showStatistics = ^(NSView *anchor) { [weakDocument showStatisticsFromView:anchor]; };
    
/*
#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && (textView1.effectiveAppearance.name == NSAppearanceNameDarkAqua))
        [self changeColors: YES];
    else
#endif
        [self changeColors: NO];

    
    [NSTimer scheduledTimerWithTimeInterval:1.0
                                     target:self
                                   selector:@selector(callNotification:)
                                   userInfo:nil
                                    repeats:NO];
 */
	}


    
    
   
    [self setupToolbar];
  
    [self configureTypesetButton];
     


	if ([SUD boolForKey:ShowSyncMarksKey]) {
		[self.syncBox setState:1];
		showSync = YES;
	}
    
#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && (textView1.effectiveAppearance.name == NSAppearanceNameDarkAqua))
        [self changeColors: YES];
    else
#endif
        [self changeColors: NO];

    [NSTimer scheduledTimerWithTimeInterval:1.0
                                     target:self
                                   selector:@selector(callNotification:)
                                   userInfo:nil
                                    repeats:NO];

	[self setupColors];

	doAutoComplete = [SUD boolForKey:AutoCompleteEnabledKey];
	[self fixAutoMenu];

	showFullPath = [SUD boolForKey:ShowFullPathEnabledKey]; // added by Terada
	[self fixShowFullPathButton]; // added by Terada

	[self registerForNotifications];
    
    
	
	// The following line was moved to the top of the routine to speed up document loading; Koch
	// However, the portion of this routine which sets the font needs to wait until now. 
	// [self setupFromPreferencesUsingWindowController:aController];
	if ([SUD boolForKey:SaveDocumentFontKey] == YES)
	{
		[self setDocumentFontFromPreferences:nil];
	}
	else
	{
		// The font given when the text views were made may not have stayed after they were joined to the text
		// storage; the tabs are left as they were made.
		NSFont *defaultFont = TSDefaultDocumentFont(TSDefaultDocumentFontSize);
		[textView1 setFontSafely:defaultFont];
		[textView2 setFontSafely:defaultFont];
	}


	[pdfView setDocument: self]; /* This was commented out!! Don't do it; needed by Ghostscript; Dick */
	// the next line caused jpg and tiff files to fail, so we do it later
	//   [pdfView resetMagnification];


	whichScript = (DefaultTypesetMode)[SUD integerForKey:DefaultScriptKey];
	// This line fixes an obscure error
	if ((whichScript < 100) || (whichScript > 102))
		whichScript = 100;
	[self fixTypesetMenu];

	/* handle images */

	// mitsu 1.29 (S4)-- flipped clip view
	// the following code allows the window to be anchored at top left when scrolled
//	[pdfView retain]; // hold it when clipView is released
	NSScrollView *pdfScrollView = [pdfView enclosingScrollView];
	NSClipView *pdfClipView = [pdfScrollView contentView];
	NSRect clipFrame = [pdfClipView frame];
	pdfClipView = [[FlippedClipView alloc] initWithFrame: clipFrame];	// it returns YES for isFlipped
	// The replacement is made after the window is prepared, so it has to clip on its own.
	// A scrolled page otherwise paints into the toolbar and covers its separator.
	if (@available(macOS 14.0, *))
		pdfClipView.clipsToBounds = YES;
	[pdfScrollView setContentView: pdfClipView];
	[pdfClipView setBackgroundColor: [NSColor windowBackgroundColor]];
	[pdfClipView setDrawsBackground: YES];
//	[pdfClipView release];
	[pdfScrollView setDocumentView: pdfView];
//	[pdfView release];
	[pdfView setAutoresizingMask: NSViewNotSizable];
	// notification for scroll
	[[NSNotificationCenter defaultCenter] addObserver:pdfView selector:@selector(wasScrolled:)
												 name:NSViewBoundsDidChangeNotification object:[pdfView superview]];
	// end mitsu 1.29

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(colorizeAll)
												 name:@"NeedsForRecolorNotification" object:nil]; // added by Terada
    
    
	[pdfView setImageType: self.documentType];

	if (!fileIsTex) {
		imageFound = NO;
		imagePath = [[self fileURL] path];

		// A PDF whose extension is written in capitals (.PDF) is a PDF too, and so is an Illustrator
		// file saved with PDF content.
		if ([[fileExtension lowercaseString] isEqualToString: @"pdf"] || [self isIllustratorPreview]) {
			imageFound = YES;

			if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) {
				myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
				self.pdfLastModDate = [myAttributes objectForKey:NSFileModificationDate] ;
			}

			[self showPreviewTitleForPath: [[self fileURL] path]];
			// [pdfWindow setRepresentedFilename: [self fileName]]; //mitsu July4;
			// supposed to allow command click of window title to lead to file, but doesn't
			self.documentType = isPDF;
            [self configureExternalPDFObservation];
		} else if (([fileExtension isEqualToString: @"jpg"]) ||
				 ([fileExtension isEqualToString: @"jpeg"]) ||
				 ([fileExtension isEqualToString: @"JPG"])) {
			imageFound = YES;
			self.texRep = (NSPDFImageRep *)[NSBitmapImageRep imageRepWithContentsOfFile: imagePath];
			[pdfWindow setTitle: [[[self fileURL] path] lastPathComponent]];
			// [pdfWindow setRepresentedFilename: [self fileName]]; //mitsu July4
			self.documentType = isJPG;
			[previousButton setEnabled:NO];
			[nextButton setEnabled:NO];
		} else if (([fileExtension isEqualToString: @"tiff"]) ||
				 ([fileExtension isEqualToString: @"png"]) ||
				 ([fileExtension isEqualToString: @"tif"])) {
			imageFound = YES;
			// A TIFF of several pages is shown as the pages of a PDF.
			NSData *pages = TSImagePagesPDFData([NSURL fileURLWithPath: imagePath], YES);
			self.texRep = pages ? [NSPDFImageRep imageRepWithData: pages] : (NSPDFImageRep *)[NSBitmapImageRep imageRepWithContentsOfFile: imagePath];
			[pdfWindow setTitle: [[[self fileURL] path] lastPathComponent]];
			// [pdfWindow setRepresentedFilename: [self fileName]]; //mitsu July4
			self.documentType = isTIFF;
			[previousButton setEnabled:pages != nil];
			[nextButton setEnabled:pages != nil];
		} else if (([fileExtension isEqualToString: @"dvi"]) ||
				 ([fileExtension isEqualToString: @"ps"]) ||
				 ([fileExtension isEqualToString:@"eps"]))
		{
			self.documentType = isPDF;
			[pdfView setImageType: self.documentType];
			// [pdfWindow setRepresentedFilename: [self fileName]]; //mitsu July4
			[self convertDocument];
			return;
		}

		if (imageFound) {
			if (self.documentType == isPDF) {

                [self checkLogFile];
				PDFfromKit = YES;
				// An Illustrator file shows the PDF read when it was opened, not the file read again.
				if (_illustratorPreview && _illustratorModel) {
					[self.myPDFKitView showDocument: _illustratorModel path: imagePath
										 signature: _illustratorSignature changeTime: _illustratorChangeTime];
					_illustratorModel = nil;
				} else
					[self.myPDFKitView showWithPath: imagePath];
  				// [myPDFKitView2 prepareSecond];
				// [[myPDFKitView document] retain];
				if (self.pdfKitWindow.windowIsSplit)
					[self.myPDFKitView2 setDocument: [self.myPDFKitView document]];
				[self.myPDFKitView2 showForSecond];
				[self.pdfKitWindow setRepresentedFilename: imagePath];
				[self showPreviewTitleForPath: imagePath];
				[self.pdfKitWindow makeKeyAndOrderFront: self];
				[self fillLogWindowIfVisible];

			} else {
				[pdfView setImageType: [self.texRep isKindOfClass: [NSPDFImageRep class]] ? isPDF : self.documentType];
				[pdfView setImageRep: self.texRep]; // this releases old one!

				if (self.texRep != nil)
					[pdfView display];
				[pdfWindow makeKeyAndOrderFront: self];


			}
            return;
		}
	}
    
    
    
	/* end of images */

	if (_externalEditor)
		[self setHasUndoManager: NO];  // so reporting no changes does not lead to error messages

	self.texTask = nil;
	self.bibTask = nil;
	self.indexTask = nil;
	self.metaFontTask = nil;
    self.backwardSyncTask = nil;
    self.backwardSyncPipe = nil;
    self.forwardSyncTask = nil;
    self.forwardSyncPipe = nil;
    
	// synctexTask = nil;
	// synctexPipe = nil;

	if (!_externalEditor) {
		[self setupTags];
        
        // the next line initializes tags and labels
        // this is only important in "text only mode" on the toolbar, since otherwise it happens automatically
        
        if (  [SUD boolForKey:UseNewTagsAndLabelsKey])
            {
                [self setupTags2];
                [self setupLabels1];
            }
     
		myRange.location = 0;
		myRange.length = 0;
		[textView setSelectedRange: myRange];
        if (spellExists) {
			[textView setContinuousSpellCheckingEnabled:[SUD boolForKey:SpellCheckEnabledKey]];
            [textView setAutomaticSpellingCorrectionEnabled:[SUD boolForKey:AutomaticSpellingCorrectionEnabledKey]];
            }
        
  		[textWindow setInitialFirstResponder: textView];
		[textWindow makeFirstResponder: textView];
	}

	if (!fileIsTex)
		return;
    
    [self setTabBehavior: textWindow];
    [self setTabBehavior: self.pdfKitWindow];
    [self setTabBehavior: self.fullSplitWindow];
    
    [self checkLogFile];
    
	// changed by mitsu --(J) Typeset command and (J++) Program popup button indicating Program name
	defaultcommand = [SUD integerForKey:DefaultCommandKey];
	switch (defaultcommand) {
		case DefaultCommandTeX: [programButton selectItemWithTitle: @"plain TeX"];
            [sprogramButton selectItemWithTitle: @"plain TeX"];
			[programButtonEE selectItemWithTitle: @"plain TeX"];
			whichEngine = TexEngine;	// just remember the default command
			break;
		case DefaultCommandLaTeX:   [programButton selectItemWithTitle: @"LaTeX"];
            [sprogramButton selectItemWithTitle: @"LaTeX"];
			[programButtonEE selectItemWithTitle: @"LaTeX"];
			whichEngine = LatexEngine;	// just remember the default command
			break;
/*
		case DefaultCommandConTEXt: [programButton selectItemWithTitle: @"ConTeXt"];
            [sprogramButton selectItemWithTitle: @"ConTeXt"];
			[programButtonEE selectItemWithTitle: @"ConTeXt"];
			whichEngine = ContextEngine;	// just remember the default command
			break;
 */
		case DefaultCommandUser:    i = UserEngine;
			done = NO;
			defaultCommand = [[SUD stringForKey: DefaultEngineKey] lowercaseString];
			while ((i <= [programButton numberOfItems]) && (! done)) {
				i++;
				if ([[[[programButton itemAtIndex: (i - 2)] title] lowercaseString] isEqualToString: defaultCommand]) {
					done = YES;
					[programButton selectItemAtIndex: (i - 2)];
                    [sprogramButton selectItemAtIndex: (i - 2)];
					[programButtonEE selectItemAtIndex: (i - 2)];
					whichEngine = i - 1;
				}
			}
			if (!done) {
				[programButton selectItemWithTitle: @"LaTeX"];
                [sprogramButton selectItemWithTitle: @"LaTeX"];
				[programButtonEE selectItemWithTitle: @"LaTeX"];
				whichEngine = LatexEngine;	// just remember the default command
			}
			break;
	}
	[self fixMacroMenu];

	// end change

	theSource = [_textStorage string];
	if ([self checkMasterFile: theSource forTask:RootForOpening])
		return;
	if ([self checkRootFile_forTask: RootForOpening])
		return;
    [self configureExternalPDFObservation];

 
    
    
	imagePath = [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
    
    if (! [[NSFileManager defaultManager] fileExistsAtPath: imagePath])
        self.pdfKitWindow.noPdfFile = YES;
    else
        self.pdfKitWindow.noPdfFile = NO;
    
    
	if (([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) && (! optionKeyPressed)) {

 		PDFfromKit = YES;
		myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: imagePath error:NULL];
		self.pdfLastModDate = [myAttributes objectForKey:NSFileModificationDate];

		[self.myPDFKitView showWithPath: imagePath];
        
 		// [myPDFKitView2 prepareSecond];
		// [[myPDFKitView document] retain];
		if (self.pdfKitWindow.windowIsSplit)
			[self.myPDFKitView2 setDocument: [self.myPDFKitView document]];
		[self.myPDFKitView2 showForSecond];
		
		[self.pdfKitWindow setRepresentedFilename: imagePath];
		[self showPreviewTitleForPath: imagePath];
		[self fillLogWindowIfVisible];
        
 	} else if (_externalEditor) {

		PDFfromKit = YES;
		[self showPreviewTitleForPath: imagePath];
		[self.pdfKitWindow makeKeyAndOrderFront: self];


		// [pdfWindow setTitle: [imagePath lastPathComponent]];
		// [pdfWindow makeKeyAndOrderFront: self];
	}
	// added by mitsu --(A) g_texChar filtering
	[texCommand setDelegate: [TSEncodingSupport sharedInstance]];
	TSConfigureConsoleInput(texCommand);
	// end addition
	__weak TSDocument *weakSelf = self;
	self.consoleOutputReturn = [[TSConsoleOutputReturn alloc] initWithInputField: texCommand
		canSend: ^BOOL{
			TSDocument *document = weakSelf;
			return document && document->typesetStart && document.inputPipe;
		}
		sendEmptyLine: ^BOOL{ return [weakSelf sendConsoleLine: @""]; }];
	[outputText setDelegate: self.consoleOutputReturn];

    if (!_externalEditor)
    {
        if (self.useOldSyncParser)
            [self allocateSyncScannerOld];
        else if (! self.useConTeXtSyncParser)
            [self allocateSyncScanner];
        
        [self setLineBreakModeNew];
    }
    



	if (_externalEditor && [SUD boolForKey: ExternalEditorTypesetAtStartKey]) {

		NSString *texName = [[self fileURL] path];
		if (texName && [[NSFileManager defaultManager] fileExistsAtPath:texName]) {
			myAttributes = [[NSFileManager defaultManager] attributesOfItemAtPath: texName error:NULL];
			NSDate *texDate = [myAttributes objectForKey:NSFileModificationDate];
			if ((self.pdfLastModDate == nil) || ([texDate compare:self.pdfLastModDate] == NSOrderedDescending))
				[self doTypeset:self];
		}
	}
    
  
//    [self addTabbedWindows];
    
    NSInteger value = [SUD integerForKey:OpenAsTabsKey];
    
    if (([SUD boolForKey:SourceAndPreviewInSameWindowKey])  && (! _externalEditor) && PDFfromKit && (! self.useTabs) && (! self.useTabsWithFiles))
    {
        [self doMove:self];
        SEL aSelector = @selector(hideTextWindow);
        [self performSelector: aSelector withObject: self afterDelay: .1];
    }
    
    else if ((atLeastSierra) && (value == 1) && (! [SUD boolForKey:SourceAndPreviewInSameWindowKey])  && (! _externalEditor) && PDFfromKit && (! self.useTabs) && (! self.useTabsWithFiles))
    {
        // A document macOS brings back keeps its place among the windows (#71).
        if (! self.loadingRestoredWindows) {
            SEL aSelector = @selector(activateFrontWindow);
            [self performSelector: aSelector withObject: self afterDelay: .5];
        }
    }
    
    else
    {
        // Open With Source in Front is for a document opened now; one macOS brings back keeps its place
        // among the windows (#71).
        if (! self.loadingRestoredWindows) {
            SEL aSelector = @selector(switchFrontWindow);
            [self performSelector: aSelector withObject: self afterDelay: .5];
        }
    
     if ((self.useTabs) || (self.useTabsWithFiles))
    {
        SEL bSelector = @selector(addTabbedWindows);
        [self performSelector: bSelector withObject: self afterDelay: 1];
    }
    
    }
    
}


- (void)activateFrontWindow
   {
       if ([textWindow isVisible])
       {
        [textWindow makeKeyAndOrderFront: self];
       }
   }

    
- (void)switchFrontWindow
   {
       if (([SUD boolForKey: OpenWithSourceInFrontKey]) && ([textWindow isVisible]))
       {
        [textWindow makeKeyAndOrderFront: self];
       }
   }

- (void)hideTextWindow
{
    [[self textWindow] orderOut: self];
}

- (void)showWindows
{
    if (skipTextWindow)
        return;
    else
        [super showWindows];
}

- (void)runModalSavePanelForSaveOperation:(NSSaveOperationType)saveOperation delegate:(id)delegate didSaveSelector:(SEL)didSaveSelector contextInfo:(void *)contextInfo
{
	_tempencoding = _encoding;
	[super runModalSavePanelForSaveOperation:saveOperation delegate:delegate didSaveSelector:didSaveSelector contextInfo:contextInfo];
}


- (void)saveToURL:(NSURL *)absoluteURL ofType: (NSString *)typeName forSaveOperation:(NSSaveOperationType)saveOperation delegate:(id)delegate didSaveSelector:(SEL)didSaveSelector contextInfo:(void *)contextInfo
{
	if (absoluteURL != nil)
		[self takeEncoding: _tempencoding];
	[super saveToURL: absoluteURL ofType:typeName forSaveOperation: saveOperation delegate: delegate didSaveSelector: didSaveSelector contextInfo: contextInfo];
}


// A magic comment decides the encoding the file is saved in, so the menu shows that
// encoding and cannot be changed.
- (void)setUpEncodingMenuInSavePanel: (NSPopUpButton *)menu
{
	// One of TeXShop's own files is written in what TeXShop reads, wherever it is saved.
	if (_ownTextFile != TSOwnTextFileNone) {
		_tempencoding = [self ownTextEncodingForKind: _ownTextFile];
		[menu selectItemWithTag: _tempencoding];
		menu.enabled = NO;
		return;
	}
	NSString *name = [self encodingNameInMagicComment];
	BOOL known = (name != nil) && [[TSEncodingSupport sharedInstance] knowsEncodingKey: name];
	NSStringEncoding magic = known ? [[TSEncodingSupport sharedInstance] stringEncodingForKey: name] : 0;
	// A file that could not be read in its magic comment's encoding is saved in Latin 9, so the menu is not fixed.
	BOOL fixed = known && ! (_unreadableEncoding && magic == _unreadableEncoding);
	if (fixed)
		_tempencoding = magic;
	[menu selectItemWithTag: _tempencoding];
	menu.enabled = ! fixed;
}

- (BOOL)prepareSavePanel:(NSSavePanel *)savePanel
{
    if (! [SUD boolForKey:EncodingMenuInSaveDialogKey])
        return YES;

    // Create the contents of the encoding menu on the fly
    [openSaveBox removeAllItems];
    [[TSEncodingSupport sharedInstance] addEncodingsToMenu:[openSaveBox menu] withTarget:0 action:0];
    // The items have no action of their own, so choosing one sends the pop-up's action.
    openSaveBox.target = self;
    openSaveBox.action = @selector(chooseTempEncoding:);

    // Select active encoding
    [self setUpEncodingMenuInSavePanel: openSaveBox];

    // NSDocument's own accessory view holds the File Format pop-up. It goes into our view as a whole,
    // where its controls used to be, so that its layout stays its own. The one from an earlier save
    // panel is taken out first.
    for (NSView *subview in [openSaveView.subviews copy])
        if ([subview.identifier isEqualToString:@"TSDocumentSaveAccessory"])
            [subview removeFromSuperview];
    NSView *documentAccessory = [savePanel accessoryView];
    if (documentAccessory && documentAccessory != openSaveView) {
        documentAccessory.identifier = @"TSDocumentSaveAccessory";
        [documentAccessory setFrameOrigin:NSZeroPoint];
        [openSaveView addSubview:documentAccessory];
    }
    [savePanel setAccessoryView: openSaveView];
    return YES;
}

/* A user reported that while working with an external editor, he quit TeXShop and was
asked if he wanted to save documents. When he did, the source file was replaced with an
empty file. He had used Page Setup, which marked the file as changed. The code below
insures that files opened with an external editor are never marked as changed.
WARNING: This causes stack problems if the undo manager is enabled, so it is disabled
in other code when an external editor is being used. */

- (BOOL)isDocumentEdited
{
	if (_externalEditor)
		return NO;
	else
		return [super isDocumentEdited];
}

// Check if should syntax color and allow typesetting by some engine or other
- (BOOL) isTexExtension: (NSString *)extension
{
	NSArray         *otherExtensions;
	NSEnumerator    *arrayEnumerator;
	NSString		*stringObject;
	
	if (([extension isEqualToString: @"tex"]) || ([extension isEqualToString: @"TEX"])
        || ([extension isEqualToString: @"html"])
        || ([extension isEqualToString: @"HTML"])
		|| ([extension isEqualToString: @"dtx"]) || ([extension isEqualToString: @"ins"])
		|| ([extension isEqualToString: @"sty"]) || ([extension isEqualToString: @"cls"])
		|| ([extension isEqualToString: @"Rnw"])
        || ([extension isEqualToString: @"rnw"])
		// added by mitsu --(N) support for .def, .fd, .ltx. .clo
		|| ([extension isEqualToString: @"def"]) || ([extension isEqualToString: @"fd"])
		|| ([extension isEqualToString: @"ltx"]) || ([extension isEqualToString: @"clo"])
		// end addition
		|| ([extension isEqualToString: @""]) || ([extension isEqualToString: @"mp"])
		|| ([extension isEqualToString: @"mf"])
		|| ([extension isEqualToString: @"bib"])
		|| ([extension isEqualToString: @"htx"]) || ([extension isEqualToString: @"HTX"]) 
		|| ([extension isEqualToString: @"sk"]) || ([extension isEqualToString: @"skt"])
		|| ([extension isEqualToString: @"htx"])
		|| ([extension isEqualToString: @"ly"])
		|| ([extension isEqualToString: @"Stex"])
		|| ([extension isEqualToString: @"lytex"])
		|| ([extension isEqualToString: @"ctx"])
		|| ([extension isEqualToString: @"bbx"])
		|| ([extension isEqualToString: @"cbx"])
        || ([extension isEqualToString: @"gabc"])
        || ([extension isEqualToString: @"gtex"])
        || ([extension isEqualToString: @"md"])
        || ([extension isEqualToString: @"fdd"])
        || ([extension isEqualToString: @"lhs"])
        || ([extension isEqualToString: @"lua"])
        || ([extension isEqualToString: @"xml"])
        || ([extension isEqualToString: @"html"])
        || ([extension isEqualToString: @"ptx"])
        || ([extension isEqualToString: @"asy"])
		|| ([extension isEqualToString: @"lbx"])
        || ([extension isEqualToString: @"typ"])
        )
		return YES;
		
	otherExtensions = [SUD stringArrayForKey: OtherTeXExtensionsKey];
	arrayEnumerator = [otherExtensions objectEnumerator];
	while ((stringObject = [arrayEnumerator nextObject])) 
		if ([extension isEqualToString:stringObject])
				return YES;
			
	return NO;
}

// Check if should read at all for source window; graphic files shoulnd't go to text window
- (BOOL) isTextExtension: (NSString *)extension
{
	if (
		([extension isEqualToString: @"dvi"]) || ([extension isEqualToString: @"ps"])
		|| ([extension isEqualToString: @"eps"]) || ([extension isEqualToString: @"png"]) 
		|| ([extension isEqualToString: @"tif"]) || ([extension isEqualToString: @"tiff"])
		|| ([extension isEqualToString: @"jpg"]) || ([extension isEqualToString: @"JPG"])
		|| ([extension isEqualToString: @"jpeg"]) 
		)
		return NO;
	else
		return YES;
}


// Source serialization is also used by NSDocument safe saves.
    
// - (NSData *)dataRepresentationOfType:(NSString *)aType {
// Record exactly the bytes supplied to a successful safe save.
- (NSData *)dataOfType:(NSString *)typeName error:(NSError **)outError
{
    NSData *data = [self serializedSourceOfType:typeName error:outError];
    if (sourceSaving) sourceWrittenFingerprint = TSSourceFingerprint(data);
    return data;
}

// The encoding named by "% !TEX encoding =" (or "%&encoding=" with UseOldHeadingCommands)
// in the first 20 lines of the source, or nil if there is none.
- (NSString *)encodingNameInMagicComment
{
	NSRange             encodingRange, newEncodingRange, myRange, theRange;
	NSUInteger            length;
	NSString            *text, *testString;
	NSInteger                 linesTested, offset;
	NSUInteger            start, end;

	text = [_textStorage string];
	length = [text length];
	linesTested = 0;
	myRange.location = 0;
	myRange.length = 1;

	while ((myRange.location < length) && (linesTested < 20)) {
		[text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		myRange.length = 1;
		linesTested++;

		theRange.location = start; theRange.length = (end - start);
		testString = [text substringWithRange: theRange];
		encodingRange = [testString rangeOfString:@"%!TEX encoding ="];
		offset = 16;
		if (encodingRange.location == NSNotFound) {
			encodingRange = [testString rangeOfString:@"% !TEX encoding ="];
			offset = 17;
			}
		if ((encodingRange.location == NSNotFound) && [SUD boolForKey:UseOldHeadingCommandsKey]) {
			encodingRange = [testString rangeOfString:@"%&encoding="];
			offset = 11;
			}
		if (encodingRange.location != NSNotFound) {
			newEncodingRange.location = encodingRange.location + offset;
			newEncodingRange.length = [testString length] - newEncodingRange.location;
			if (newEncodingRange.length == 0)
				return nil;
			return [[testString substringWithRange: newEncodingRange]
				stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
		}
	}
	return nil;
}

- (NSData *)serializedSourceOfType:(NSString *)typeName error:(NSError **)outError {
	NSString            *encodingString;

	// One of TeXShop's own files, or written where one is: plain text, in what TeXShop reads. The
	// encoding chosen when saving or for the document does not apply.
	TSOwnTextFileKind target = _savingOwnTextFile ? _savingOwnTextFile - 1 : _ownTextFile;
	if (target != TSOwnTextFileNone) {
		NSString *text = [_textStorage string];
		NSStringEncoding encoding = [self ownTextEncodingForKind: target];
		_savingOwnTextEncoding = encoding;
		NSMutableData *data = [NSMutableData data];
		if (encoding == NSUTF8StringEncoding && _sourceMarkEncoding == NSUTF8StringEncoding && _sourceByteOrderMark == TSUTF8ByteOrderMark)
			[data appendBytes: "\xEF\xBB\xBF" length: 3];
		[data appendData: [text dataUsingEncoding: encoding allowLossyConversion: YES]];
		return data;
	}

	// FIXME: Unify this with the code in readFromFile:
	if ((GetCurrentKeyModifiers() & optionKey) == 0) {
		encodingString = [self encodingNameInMagicComment];
		if (encodingString != nil)
			[self takeMagicCommentEncoding: encodingString];
	}



	BOOL ptexOutput;
	NSString *text = [self sourceTextForSavingInEncoding: _encoding ptexOutput: &ptexOutput];
	// The \UTF output has no byte order mark.
	return [[TSEncodingSupport sharedInstance] dataForText: text encoding: _encoding
		byteOrderMark: (! ptexOutput && _encoding == _sourceMarkEncoding) ? _sourceByteOrderMark : TSNoByteOrderMark];
}

// The text a save writes, before -[TSEncodingSupport dataForText:encoding:byteOrderMark:] turns it into bytes: with
// AutomaticUTF8MACtoUTF8Conversion in modified NFC, and with ptexUtfOutputEnabled, when it has characters ISO-2022-JP
// cannot hold, with them written as \UTF and \CID commands (ptexOutput is then YES). Converting the encoding asks
// whether this text can be written in the new encoding (Issue #90).
- (NSString *)sourceTextForSavingInEncoding: (NSStringEncoding)encoding ptexOutput: (BOOL *)ptexOutput
{
	// zenitani 1.35 (C) --- utf.sty output
	NSString *text = [_textStorage string];
	if ([SUD boolForKey:AutomaticUTF8MACtoUTF8ConversionKey])
		text = [text normalizedStringWithModifiedNFC];
	BOOL ptex = [SUD boolForKey:ptexUtfOutputEnabledKey] &&
		[[TSEncodingSupport sharedInstance] ptexUtfOutputCheck: text withEncoding: encoding];
	if (ptexOutput)
		*ptexOutput = ptex;
	// The \UTF output is made from the text as it is shown, which it normalizes itself afterwards.
	return ptex ? [[TSEncodingSupport sharedInstance] ptexUtfOutputText: textView] : text;
}

// The magic comment names the encoding the file is saved in, except when the file could not
// be read in that encoding: its text was read in Latin 9 and is saved in Latin 9, unchanged.
// Once the user names another encoding, the magic comment decides again, even if it is later
// changed back to the encoding that could not read the file.
- (void)takeMagicCommentEncoding: (NSString *)name
{
	NSStringEncoding encoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: name];
	if (_unreadableEncoding && encoding == _unreadableEncoding)
		return;
	_unreadableEncoding = 0;
	// The file is now saved as the magic comment says; an encoding it was reinterpreted in no longer holds.
	_reinterpretedEncoding = 0;
	[self takeEncoding: encoding];
}

// the next routine looks at a line of text after tabRange, checking for (name1, name2, name3, ...), storing these
// in self.shortNamesForTabs; at most MAXNUMOFTABS entries are used; all must occur on one line

- (void)checkOptionalEntries: (NSString *)line fromRange: (NSRange) tabRange;
{
    NSRange checkRange, startRange;
    NSString *theRest, *aName;
    NSInteger aLength;
    NSArray   *names;
    NSInteger i, size;
    
    checkRange.location = tabRange.location + tabRange.length;
    checkRange.length = [line length] - checkRange.location;
    theRest = [line substringWithRange:checkRange];
    startRange = [theRest rangeOfString: @"("];
    if (startRange.location == NSNotFound)
        return;
    
    checkRange.location = startRange.location + 1;
    aLength = [theRest length] - startRange.location - 1;
    if (aLength <= 0)
        return;
    checkRange.length = aLength;
    theRest = [theRest substringWithRange: checkRange];
    
    startRange = [theRest rangeOfString: @")"];
    if (startRange.location == NSNotFound)
        return;
    checkRange.location = 0;
    aLength = startRange.location;
    if (aLength <= 0)
        return;
    checkRange.length = aLength;
    theRest = [theRest substringWithRange: checkRange];
    
    names = [theRest componentsSeparatedByString:@","];
    size = [names count];
    if (size > MAXNUMOFTABS)
        size = MAXNUMOFTABS;
    for (i = 0; i < size; i++)
    {
        aName = names[i];
        aName = [aName stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
        self.includeFileShortNames[i] = aName;
    }
    
    
}


// The page numbering correction of the document being opened or reloaded, never of an
// inserted template: the same reading as Rescan Magic Comments. The data is read as
// dataEncoding: reads it for magic comments.
- (void)readNumberingCorrectionFromData:(NSData *)data
{
    NSString *source = nil;
    TSByteOrderMark mark = [TSEncodingSupport byteOrderMarkOfData: data];
    if (mark == TSUTF16BigEndianByteOrderMark || mark == TSUTF16LittleEndianByteOrderMark)
        source = [[NSString alloc] initWithData: data encoding: NSUnicodeStringEncoding];
    if (! source)
        source = [[NSString alloc] initWithData: data encoding: NSISOLatin9StringEncoding];
    [self readNumberingCorrectionFromText: source];
}

// Parse only the document being opened/reloaded, never an inserted template.
- (void)readPreviewArrangementFromData:(NSData *)data
{
    self.bookDisplay = self.previewInitialBookDisplay;
    self.RTLDisplay = self.previewInitialRTLDisplay;
    self.previewHasDirectionComment = NO;
    NSString *source = [[NSString alloc] initWithData:data encoding:NSISOLatin9StringEncoding];
    NSUInteger location = 0, count = 0;
    while (location < source.length && count++ < 20) {
        NSRange line = [source lineRangeForRange:NSMakeRange(location, 0)];
        NSString *testString = [source substringWithRange:line];
        NSRange parserRange;
        parserRange = [testString rangeOfString:@"% !TEX bookDisplay"];
            if (parserRange.location != NSNotFound)
                self.bookDisplay = YES;
        parserRange = [testString rangeOfString:@"% !TEX standardDisplay"];
            if (parserRange.location != NSNotFound)
            {
                self.bookDisplay = NO;
            }
        parserRange = [testString rangeOfString:@"% !TEX PageDirectionL2R"];
            if (parserRange.location != NSNotFound) {
                self.RTLDisplay = NO;
                self.previewHasDirectionComment = YES;
            }
        parserRange = [testString rangeOfString:@"% !TEX PageDirectionR2L"];
            if (parserRange.location != NSNotFound)
            {
                self.RTLDisplay = YES;
                self.previewHasDirectionComment = YES;
            }
        location = NSMaxRange(line);
    }
    [self.myPDFKitView applyPreviewArrangement];
    [self.myPDFKitView2 applyPreviewArrangement];
    [self updatePreviewLayoutControls];
}

- (NSStringEncoding)dataEncoding:(NSData *)theData {
	NSString            *firstBytes, *encodingString, *testString, *spellcheckString;
	NSRange             myRange, theRange, spellcheckRange, tabRange, pdfRange, parserRange;
	NSUInteger          length, start, end;
	BOOL                done;
	NSInteger           linesTested, offset;
    NSInteger           i;
	NSStringEncoding	theEncoding;
    
    // theEncoding = [[TSEncodingSupport sharedInstance] defaultEncoding]; this error broke the encoding menu in the save panel
	theEncoding = _encoding;
	_encodingFromMagicComment = NO;
	// A UTF-16 file is scanned for magic comments in UTF-16; other files byte by byte.
	TSByteOrderMark mark = [TSEncodingSupport byteOrderMarkOfData: theData];
	if (mark == TSUTF16BigEndianByteOrderMark || mark == TSUTF16LittleEndianByteOrderMark)
		firstBytes = [[NSString alloc] initWithData:theData encoding:NSUnicodeStringEncoding];
	else
		firstBytes = nil;
	if (! firstBytes)
		firstBytes = [[NSString alloc] initWithData:theData encoding:NSISOLatin9StringEncoding];
	
	// First check for new spelling language
	
	length = [firstBytes length];
	done = NO;
	linesTested = 0;
	myRange.location = 0;
	myRange.length = 1;
	
	while ((myRange.location < length) && (!done) && (linesTested < 20)) {
		[firstBytes getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		myRange.length = 1;
		linesTested++;
		
		// FIXME: Simplify the following code
		theRange.location = start; theRange.length = (end - start);
		testString = [firstBytes substringWithRange: theRange];
		spellcheckRange = [testString rangeOfString:@"%!TEX spellcheck ="];
		offset = 18;
		if (spellcheckRange.location == NSNotFound) {
			spellcheckRange = [testString rangeOfString:@"% !TEX spellcheck ="];
			
			offset = 19;
		}
		if (spellcheckRange.location != NSNotFound) {
			done = YES;
			spellcheckRange.location = spellcheckRange.location + offset;
			spellcheckRange.length = [testString length] - spellcheckRange.location;
			if (spellcheckRange.length > 0) {
				spellcheckString = [[testString substringWithRange: spellcheckRange]
									stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
				// NSLog(spellcheckString);
                
                self.automaticSpelling = NO;
                // As in Settings › Spell Checking: "de-DE" is read as "de_DE", the name the checker uses.
                self.spellLanguage = TSSpellingLanguageMatching(spellcheckString, [[NSSpellChecker sharedSpellChecker] availableLanguages])
                    ?: TSSpellingLanguageNormalized(spellcheckString);
                self.spellLanguageFollowsDefault = NO;
                // While a file is being opened, another document's window is main.
                if ([self spellingWindowIsMain])
                    [self resetSpelling];
                
              /*
                NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
                if ([theChecker setLanguage:spellcheckString])
                    {
                    self.spellLanguage = spellcheckString;
                    self.automaticSpelling = NO;
                                                  
                    [theChecker setAutomaticallyIdentifiesLanguages:NO];
                    }
               */
                 
                
                /*
				NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
                if (! specialWindowOpened) {
                    // get language and spellingAutomatic and set SUD to those
                    NSString *spellingLanguage = [[NSSpellChecker sharedSpellChecker] language];
                    BOOL    spellingAutomatic = [[NSSpellChecker sharedSpellChecker] automaticallyIdentifiesLanguages];
                    [GlobalData sharedGlobalData].g_defaultLanguage = spellingLanguage;
                    automaticLanguage = spellingAutomatic;
                    [SUD setObject: spellingLanguage forKey: SpellingLanguageKey];
                    [SUD setBool: spellingAutomatic forKey: SpellingAutomaticLanguageKey];
                    [SUD synchronize];
                    }
                
                if ([theChecker setLanguage:spellcheckString])
                {
                    [theChecker setAutomaticallyIdentifiesLanguages:NO];
                    specialWindowOpened = YES;
                    self.spellLanguage = spellcheckString;
                }
                */
            }
		}
	}
    
    
    length = [firstBytes length];
 
    done = NO;
    linesTested = 0;
    myRange.location = 0;
    myRange.length = 1;
    
    while ((myRange.location < length) && (!done) && (linesTested < 20)) {
        [firstBytes getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
        myRange.location = end;
        myRange.length = 1;
        linesTested++;
        
        // FIXME: Simplify the following code
        theRange.location = start; theRange.length = (end - start);
        testString = [firstBytes substringWithRange: theRange];
        pdfRange = [testString rangeOfString:@"% !TEX pdfSinglePage"];
        if (pdfRange.location != NSNotFound) {
            self.pdfSinglePage = YES;
         }
    }
    
    done = NO;
    linesTested = 0;
    myRange.location = 0;
    myRange.length = 1;
    
    while ((myRange.location < length) && (!done) && (linesTested < 20)) {
        [firstBytes getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
        myRange.location = end;
        myRange.length = 1;
        linesTested++;
        
        // FIXME: Simplify the following code
        theRange.location = start; theRange.length = (end - start);
        testString = [firstBytes substringWithRange: theRange];
        parserRange = [testString rangeOfString:@"% !TEX useOldSyncParser"];
        if (parserRange.location != NSNotFound)
            self.useOldSyncParser = YES;
        parserRange = [testString rangeOfString:@"% !TEX useConTeXtSyncParser"];
            if (parserRange.location != NSNotFound)
                self.useConTeXtSyncParser = YES;
        parserRange = [testString rangeOfString:@"% !TEX useAlternatePath"];
            if (parserRange.location != NSNotFound)
                self.useAlternatePath = YES;
    }
        
    if (self.useConTeXtSyncParser)
        self.useOldSyncParser = NO;


    
    if (atLeastSierra)
    {
        done = NO;
        linesTested = 0;
        myRange.location = 0;
        myRange.length = 1;
        
         while ((myRange.location < length) && (!done) && (linesTested < 20)) {
            [firstBytes getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
            myRange.location = end;
            myRange.length = 1;
            linesTested++;
     
   
            theRange.location = start; theRange.length = (end - start);
            testString = [firstBytes substringWithRange: theRange];
            tabRange = [testString rangeOfString:@"% !TEX useTabsWithFiles"];
            if (tabRange.location != NSNotFound)
                {
                self.useTabsWithFiles = YES;
                done = YES;
                }
            else
                {
                tabRange = [testString rangeOfString:@"% !TEX useTabs"];
                if (tabRange.location != NSNotFound)
                    {
                    self.useTabs = YES;
                    for (i = 0; i < MAXNUMOFTABS; i++)
                        self.includeFileShortNames[i] = @"";
                    [self checkOptionalEntries: testString fromRange: tabRange];
                    done = YES;
                    }
                }
        }
        
    }
    
	
	// FIXME: Unify this with the code in dataRepresentationOfType:
	// A file read in an encoding the user chose (Issue #90) leaves the name alone, and gives no alert for an unknown one.
	if ((GetCurrentKeyModifiers() & optionKey) == 0 && ! _readsWithoutEncodingName) {
		encodingString = [TSSourceMagicComments encodingNameInHeaderText: firstBytes
		                                              allowingOldHeading: [SUD boolForKey:UseOldHeadingCommandsKey]];
		if (encodingString) {
			theEncoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
			_encodingFromMagicComment = YES;
		}
	}
	
//	[firstBytes release];
	
    
	return theEncoding;
}

//ULRICH BAUER PATCH

/* The sleep command was added by Martin Hairer, who wrote
 "Here is a small improvement which is very useful to me.
 I use a version control system (git) for some of my papers.
	When git updates a file, it deletes it and then replaces it more or less
	immediately by an updated copy with the same name. The
	current version of TeXShop detects this, but it often just notices
	that the file was pulled away under it's feet and then either
	closes the document or replaces it by a blank.
 
	''I propose to introduce a small latency between the moment TeXShop
	gets notified of the file's deletion and the moment it checks for its status
	so that it correctly handles changes to the file made in that manner.
	More precisely, in TSDocument.h, I propose to add a sleep command
	at line 1580, "
*/


// Keep monitoring active during reads, writes, and reverts.
- (void)watchFile:(NSString *)fileName
{
    if (!activateBauerPatch || !fileName || [self doNotReadSource]) {
        [self cancelWatchFile];
        return;
    }
    NSString *path = fileName.stringByStandardizingPath;
    if ([sourceFileMonitor.path isEqualToString:path]) return;
    [self cancelWatchFile];
    __weak TSDocument *weakSelf = self;
    sourceFileMonitor = [[TSFileChangeMonitor alloc] initWithPath:path prepare:^NSNumber *{
        TSDocument *document = weakSelf;
        if (!document || ![document.fileURL.path.stringByStandardizingPath isEqualToString:path]) return nil;
        if (document->sourceSaving || [document isDocumentEdited] || [document hasUnautosavedChanges] || [document isBeingReplacedIn]) return nil;
        return @(document->sourceIOGeneration);
    } accept:^BOOL(NSData *data, NSData *fingerprint, NSNumber *generation) {
        TSDocument *document = weakSelf;
        if (!document || ![document.fileURL.path.stringByStandardizingPath isEqualToString:path]) return NO;
        // A save/read/path change during background I/O invalidates this snapshot,
        // even when the document has become clean again by the time it arrives.
        if (generation.unsignedIntegerValue != document->sourceIOGeneration ||
            document->sourceSaving || [document isDocumentEdited] || [document hasUnautosavedChanges] || [document isBeingReplacedIn]) return NO;
        if ([fingerprint isEqual:document->sourceAcceptedFingerprint]) return YES;
        document->sourceReloadData = data;
        document->sourceReloadFingerprint = fingerprint;
        BOOL result = NO;
        // This runs from a main-queue block; an escaping exception would
        // terminate the application. Report the reload as rejected instead,
        // so that the monitor retries and keeps watching.
        @try {
            result = [document revertToContentsOfURL:document.fileURL ofType:document.fileType error:NULL];
        } @catch (NSException *exception) {
            NSLog(@"Automatic reload of %@ failed: %@", path, exception);
            result = NO;
        } @finally {
            document->sourceReloadData = nil;
            document->sourceReloadFingerprint = nil;
        }
        return result;
    }];
}

- (void)cancelWatchFile
{
    ++sourceIOGeneration;
    [sourceFileMonitor stop];
    sourceFileMonitor = nil;
}

- (void)setFileURL:(NSURL *)url
{
    [self illustratorFileURLWillChangeTo:url];
    [super setFileURL:url];
    if (_hasReadSource)
        [self takeOwnTextFileKindOfURL:url];
    [self watchFile:url.isFileURL ? url.path : nil];
    // A PDF opened by itself is named after the document.
    [self refreshPreviewTitle];
}

// Never acknowledge the current disk state after saving;
// another process may already have replaced it. Accept only our serialized bytes.
- (BOOL)writeSafelyToURL:(NSURL *)url ofType:(NSString *)typeName
      forSaveOperation:(NSSaveOperationType)operation error:(NSError **)error
{
    if (! [self illustratorAllowsWriteToURL:url error:error])
        return NO;
    ++sourceIOGeneration;
    sourceSaving = YES;
    sourceWrittenFingerprint = nil;
    // Whether this writes one of TeXShop's own files is decided by where it goes; an autosave
    // elsewhere is a copy of the document's own file.
    // Written where one of TeXShop's own files is, or from one (a copy, an autosave elsewhere, a
    // duplicate), it is written as that kind of file. An untitled copy records its kind.
    BOOL copy = _duplicating || operation == NSAutosaveElsewhereOperation;
    TSOwnTextFileKind destination = copy ? (TSOwnTextFileKind)_ownTextFile : TSOwnTextFileForURL(url);
    TSOwnTextFileKind target = (destination != TSOwnTextFileNone) ? destination : (TSOwnTextFileKind)_ownTextFile;
    _savingOwnTextFile = target + 1;
    _savingOwnTextEncoding = 0;
    BOOL result = NO, becomesFile = NO;
    @try {
        result = [super writeSafelyToURL:url ofType:typeName forSaveOperation:operation error:error];
        if (result && copy && target != TSOwnTextFileNone)
            TSRecordOwnTextFileKind(url, target);
        // These operations make the written file the document's file. Save To
        // and Autosave Elsewhere write copies and leave the baseline unchanged.
        becomesFile = result && ! _duplicating && (operation == NSSaveOperation || operation == NSSaveAsOperation ||
                       operation == NSAutosaveInPlaceOperation || operation == NSAutosaveAsOperation);
        if (becomesFile) {
            sourceAcceptedFingerprint = sourceWrittenFingerprint;
            if (_savingOwnTextEncoding != 0)
                [self takeEncoding: _savingOwnTextEncoding];
            [self takeOwnTextFileKindOfURL:url];
        }
        // The command completion list follows what was just written to a command completion
        // file, also by a document that is not one (Save To).
        if (result && ! copy && TSOwnTextFileForURL(url) == TSOwnTextFileCommandCompletion)
            dispatch_async(dispatch_get_main_queue(), ^{
                [(TSAppDelegate *)[NSApp delegate] reReadCommandCompletionData];
            });
    } @finally {
        sourceSaving = NO;
        sourceWrittenFingerprint = nil;
        _savingOwnTextFile = 0;
    }
    return result;
}

//END PATCH

// The page numbering correction of the Preview from "% !TEX numberingCorrection = n" in the
// first 20 lines; the last such line counts. Without it, the correction is read from the log
// ("Start of main material:"). The number is read from just after the comment, wherever the
// comment starts on its line.
- (void)readNumberingCorrectionFromText: (NSString *)text
{
    NSString        *marker = @"% !TEX numberingCorrection = ";
    NSUInteger      length, start, end;
    NSInteger       linesTested = 0;
    NSRange         lineRange = NSMakeRange(0, 1), parserRange;
    BOOL            found = NO;

    self.numberingCorrection = 0;
    length = [text length];
    while ((lineRange.location < length) && (linesTested < 20)) {
        [text getLineStart: &start end: &end contentsEnd: nil forRange: lineRange];
        lineRange = NSMakeRange(end, 1);
        linesTested++;
        NSString *line = [text substringWithRange: NSMakeRange(start, end - start)];
        parserRange = [line rangeOfString: marker];
        if (parserRange.location == NSNotFound)
            continue;
        NSString *numberingString = [line substringFromIndex: NSMaxRange(parserRange)];
        if ([[numberingString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0)
            continue;
        self.numberingCorrection = [numberingString integerValue];
        found = YES;
    }
    self.automaticCorrection = ! found;
}

- (void)RescanMagicComments:sender
{
    [self readNumberingCorrectionFromText: [self.textView string]];
}

// The encoding of a file without an encoding magic comment. When the file is read again,
// its current encoding is kept as long as it reads the file.
- (NSStringEncoding)encodingForUnmarkedData: (NSData *)data URL: (NSURL *)url
{
	if (_hasReadSource && [[NSString alloc] initWithData: data encoding: _encoding])
		return _encoding;
	if ([SUD objectForKey: EncodingAutoDetectionKey] && ! [SUD boolForKey: EncodingAutoDetectionKey])
		return _encoding;
	return [[TSEncodingSupport sharedInstance] detectedEncodingForData: data fileURL: url
		preferredEncoding: [[TSEncodingSupport sharedInstance] defaultEncoding]];
}

- (BOOL)readFromURL: (NSURL *)absoluteURL ofType: (NSString *)typeName error: (NSError **)outError {
// - (BOOL)readFromFile:(NSString *)fileName ofType:(NSString *)type {
	NSData				*myData;
	NSUInteger		theLength;
	

	BOOL illustratorRead;
	if ([self readIllustratorFileOpenedAtURL: absoluteURL result: &illustratorRead error: outError])
		return illustratorRead;

	if ([self doNotReadSource])
		return YES;

    [self watchFile:([self fileURL] ?: absoluteURL).path]; // Register before reading.
	myData = sourceReloadData ?: [NSData dataWithContentsOfURL:absoluteURL options:0 error:outError];
    if (!myData) return NO;
	// The encoding is decided here and taken below, once the text is read: taking a provisional one would end a
	// reinterpretation (Issue #90). Reinterpreting reads the file in the encoding the user chose; reading a
	// reinterpreted document again keeps that encoding while the new data has no magic comment that decides another
	// one and reads in it.
	NSStringEncoding forcedEncoding = _forcedReadEncoding;
	if (forcedEncoding == 0 && _reinterpretedEncoding != 0) {
		if (_hasReadSource && [self keepsReinterpretedEncodingForData: myData])
			forcedEncoding = _reinterpretedEncoding;
		else
			_reinterpretedEncoding = 0;
	}
	NSStringEncoding encoding;
	_readsWithoutEncodingName = (forcedEncoding != 0);
	@try {
		encoding = [self dataEncoding: myData];
	} @finally {
		_readsWithoutEncodingName = NO;
	}
	// An encoding chosen in the Open dialog is used once, for this file; a magic comment still wins.
	// Reading a document again, as for a reload, is not the opening it was chosen for.
	NSStringEncoding chosenEncoding;
	BOOL encodingWasChosen = [[TSDocumentController sharedDocumentController] takeEncoding: &chosenEncoding chosenForURL: absoluteURL];
	if (_hasReadSource)
		encodingWasChosen = NO;
	_ownTextFile = TSOwnTextFileForURL([self fileURL] ?: absoluteURL);
	if (_ownTextFile == TSOwnTextFileNone && [self fileURL] == nil)
		_ownTextFile = TSRecordedOwnTextFileKind(absoluteURL);
	// While a command completion file is open, selections are not registered in it.
	if (_ownTextFile == TSOwnTextFileCommandCompletion)
		g_canRegisterCommandCompletion = NO;
	if (_ownTextFile != TSOwnTextFileNone) {
		_encodingFromMagicComment = NO;
		forcedEncoding = 0;
		BOOL utf8 = [[NSString alloc] initWithData: myData encoding: NSUTF8StringEncoding] != nil;
		encoding = (utf8 || _ownTextFile == TSOwnTextFileSpellingRules || _ownTextFile == TSOwnTextFileLaTeXPanel) ?
			NSUTF8StringEncoding : [[TSEncodingSupport sharedInstance] defaultEncoding];
	} else if (forcedEncoding != 0)
		encoding = forcedEncoding;
	else if (! _encodingFromMagicComment)
		encoding = encodingWasChosen ? chosenEncoding : [self encodingForUnmarkedData: myData URL: absoluteURL];
    [self readPreviewArrangementFromData:myData];
    [self readNumberingCorrectionFromData:myData];
    
/*

	// FIXME: Unify this with the code in dataRepresentationOfType:
	if ((GetCurrentKeyModifiers() & optionKey) == 0) {
		firstBytes = [[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding];
		length = [firstBytes length];
		done = NO;
		linesTested = 0;
		myRange.location = 0;
		myRange.length = 1;

		while ((myRange.location < length) && (!done) && (linesTested < 20)) {
			[firstBytes getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
			myRange.location = end;
			myRange.length = 1;
			linesTested++;

			// FIXME: Simplify the following code
			theRange.location = start; theRange.length = (end - start);
			testString = [firstBytes substringWithRange: theRange];
			encodingRange = [testString rangeOfString:@"%!TEX encoding ="];
			if (encodingRange.location != NSNotFound) {
				done = YES;
				newEncodingRange.location = encodingRange.location + 16;
				newEncodingRange.length = [testString length] - newEncodingRange.location;
				if (newEncodingRange.length > 0) {
					encodingString = [[testString substringWithRange: newEncodingRange]
						stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
					_encoding = _tempencoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
				}
			} else if ([SUD boolForKey:UseOldHeadingCommandsKey]) {
				encodingRange = [testString rangeOfString:@"%&encoding="];
				if (encodingRange.location != NSNotFound) {
					done = YES;
					newEncodingRange.location = encodingRange.location + 11;
					newEncodingRange.length = [testString length] - newEncodingRange.location;
					if (newEncodingRange.length > 0) {
						encodingString = [[testString substringWithRange: newEncodingRange]
							stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
						_encoding = _tempencoding = [[TSEncodingSupport sharedInstance] stringEncodingForKey: encodingString];
					}
				}
			}
		}

		[firstBytes release];
	}
	
*/



	NSString *content;
	content = [[NSString alloc] initWithData:myData encoding:encoding] ;
	if (!content) {
		_badEncoding = encoding;
		showBadEncodingDialog = YES;
		content = [[NSString alloc] initWithData:myData encoding:NSISOLatin9StringEncoding] ;
		// The text is Latin 9 now; saving it in the old encoding would garble the whole file.
		_unreadableEncoding = encoding;
		[self takeEncoding: NSISOLatin9StringEncoding];
    }
	else {
		// An encoding the user chose keeps the record of the encoding a magic comment named and could not read
		// the file in, so the file is still saved in the encoding it is read in (Issue #90).
		if (forcedEncoding == 0)
			_unreadableEncoding = 0;
		[self takeEncoding: encoding];
		if (_forcedReadEncoding != 0 && forcedEncoding == _forcedReadEncoding) {
			_reinterpretedEncoding = encoding;
			showBadEncodingDialog = NO;
		}
	}
	_sourceByteOrderMark = [TSEncodingSupport byteOrderMarkOfData: myData];
	_sourceMarkEncoding = _encoding;
    
        if (content)
        {

    
		// zenitani 1.35 (A) -- normalizing newline character for regular expression
		if ([SUD boolForKey:ConvertLFKey]) {
			// Tell the user, once, when a file that was just opened had other line endings.
			if (! _hasReadSource)
				_lineEndingNotice = [self lineEndingNoticeForText: content URL: absoluteURL];
			content = [OGRegularExpression replaceNewlineCharactersInString:content
															  withCharacter:OgreLfNewlineCharacter];
		}
		// zenitani 2.10 (A) -- decode utf.sty format
		// Decoded whether or not utf.sty output is on, so that a file saved with
		// \UTF commands opens as text with any setting.
		if (_ownTextFile == TSOwnTextFileNone) {
			content = [content stringByDecodingUTFCommandsForReading];
			content = [[TSEncodingSupport sharedInstance] textForEditing: content encoding: _encoding];
		}
		
		theLength = [content length];
		// NSLog([NSString stringWithFormat:@"%d", theLength]);
		if (theLength > 100000) {
			// safeLength = theLength - 100000;
			isLoading = YES;
			firstTime = YES;
			}
		
		[[_textStorage mutableString] setString:content];
        sourceAcceptedFingerprint = sourceReloadFingerprint ?: TSSourceFingerprint(myData);
        ++sourceIOGeneration;
		_hasReadSource = YES;
		return YES;
	}
else {
		return NO;
	}
}

- (BOOL)writeToURL:(NSURL *)absoluteURL ofType:(NSString *)typeName error:(NSError **)outError
{

	BOOL		result;

	result = [super writeToURL: absoluteURL ofType:typeName error:outError];
	if (result) {
		// We have to break the undo coalescing after saving, otherwise the "document edited symbol"
		// and the undo stack will get out of sync, leading to bad behavior.
		// Note that breakUndoCoalescing was only added in 10.4, before that we had to do some
		// dirty tricks to get acceptable behavior.
		[textView breakUndoCoalescing];
	}

	return result;
}



- (BOOL)revertToContentsOfURL:(NSURL *)absoluteURL ofType:(NSString *)typeName error:(NSError **)outError
{

	BOOL	value;
	BOOL	afterExternalWrite = NO;

	// An Illustrator file shown as a PDF is not read again as a source when AppKit reverts it, for example
	// after another application wrote it; its Preview follows its file as for a PDF.
	if ([self isIllustratorPreview])
		return YES;

	// TeXShop's own monitor reverts with sourceReloadData; NSDocument may still revert after it.
	if (!sourceReloadData) {
		@synchronized (self) {
			afterExternalWrite = sourceExternalWriteFinished;
			sourceExternalWriteFinished = NO;
		}
	}
	if (afterExternalWrite && [self keepsSourceAfterExternalWriteToURL:absoluteURL])
		return YES;

	NSString *previousText = [[_textStorage string] copy];
	NSArray *viewStates = [self sourceViewStates];
	value = [super revertToContentsOfURL:absoluteURL ofType:typeName error:outError];
	if (value) {
		[self setupTags];
		[self colorizeAll];
		[self restoreSourceViewStates:viewStates previousText:previousText];
	}

	// FIXME: Is the following even needed? Changin the textstorage should trigger a redraw anyway,
	// shouldn't it? But if we do have to call this, shouldn't we also do the same for textView2?
	[textView setNeedsDisplayInRect: [textView bounds]];

	return value;
}

// NSDocument reverts after every coordinated write by another process, even when only the
// attributes or the modification date changed, when the same bytes were written again, and
// when the document has unsaved edits. File providers such as OneDrive and Google Drive do
// this repeatedly while the user types. Each revert replaced the text, moved the insertion
// point to the end and discarded the keystrokes typed since the last autosave.
// Mark a write that changed the file, so that the revert that follows it can be checked.
- (void)relinquishPresentedItemToWriter:(void (^)(void (^reacquirer)(void)))writer
{
	NSString *path = [[self presentedItemURL] path];
	__weak TSDocument *weakSelf = self;
	[super relinquishPresentedItemToWriter:^(void (^reacquirer)(void)) {
		NSString *before = [TSDocument sourceStampAtPath:path];
		writer(^{
			TSDocument *document = weakSelf;
			NSString *after = [TSDocument sourceStampAtPath:path];
			if (document && !(before == after || [before isEqualToString:after])) {
				@synchronized (document) {
					document->sourceExternalWriteFinished = YES;
				}
			}
			if (reacquirer)
				reacquirer();
		});
	}];
}

+ (NSString *)sourceStampAtPath:(NSString *)path
{
	struct stat s;
	if (!path || stat([path fileSystemRepresentation], &s) != 0)
		return nil;
	return [NSString stringWithFormat:@"%llu/%llu/%lld/%lld:%ld/%lld:%ld",
			(unsigned long long)s.st_dev, (unsigned long long)s.st_ino, (long long)s.st_size,
			(long long)s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec,
			(long long)s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec];
}

// Keep the editor after another process's write when the source still has the bytes the
// document last read or saved; adopt the new modification date so that saving does not
// report a change. Also keep unsaved edits: a real change is reported when saving, as
// TeXShop's own monitor does.
- (BOOL)keepsSourceAfterExternalWriteToURL:(NSURL *)url
{
	NSString *path = [url isFileURL] ? [[url path] stringByStandardizingPath] : nil;
	if (!path || ![path isEqualToString:[[[self fileURL] path] stringByStandardizingPath]])
		return NO;
	if (sourceAcceptedFingerprint) {
		NSFileManager *manager = [NSFileManager defaultManager];
		NSDate *before = [manager attributesOfItemAtPath:path error:NULL][NSFileModificationDate];
		NSData *data = [NSData dataWithContentsOfFile:path options:0 error:NULL];
		NSDate *after = [manager attributesOfItemAtPath:path error:NULL][NSFileModificationDate];
		if (data && before && [before isEqual:after] &&
			[TSSourceFingerprint(data) isEqual:sourceAcceptedFingerprint]) {
			[self setFileModificationDate:after];
			return YES;
		}
	}
	return [self isDocumentEdited] || [self hasUnautosavedChanges];
}

// The selection and the first visible line of each editing view.
- (NSArray *)sourceViewStates
{
	NSMutableArray *states = [NSMutableArray array];
	NSMutableArray<NSTextView *> *views = [NSMutableArray array];
	if (textView1) [views addObject:textView1];
	if (textView2) [views addObject:textView2];
	for (NSTextView *view in views) {
		NSRect visible = [view visibleRect];
		NSLayoutManager *layout = [view layoutManager];
		NSTextContainer *container = [view textContainer];
		NSUInteger top = 0;
		CGFloat offset = 0;
		if (layout && container && [[view textStorage] length] > 0) {
			NSPoint origin = [view textContainerOrigin];
			NSUInteger glyph = [layout glyphIndexForPoint:NSMakePoint(NSMinX(visible) - origin.x, NSMinY(visible) - origin.y)
										  inTextContainer:container];
			top = [layout characterIndexForGlyphAtIndex:glyph];
			offset = NSMinY(visible) - (NSMinY([layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL]) + origin.y);
		}
		[states addObject:@{@"view": view, @"ranges": [view selectedRanges], @"top": @(top),
							@"offset": @(offset), @"x": @(NSMinX(visible))}];
	}
	return states;
}

// Text before and after the changed part keeps its selection and scroll position;
// a position inside the changed part moves to the end of its replacement.
- (void)restoreSourceViewStates:(NSArray *)states previousText:(NSString *)previous
{
	NSString *text = [_textStorage string];
	NSUInteger oldLength = [previous length], newLength = [text length];
	NSUInteger shared = MIN(oldLength, newLength);
	NSUInteger prefix = [TSDocument sharedLengthOf:previous and:text limit:shared fromEnd:NO];
	NSUInteger suffix = [TSDocument sharedLengthOf:previous and:text limit:shared - prefix fromEnd:YES];
	NSUInteger (^map)(NSUInteger) = ^NSUInteger(NSUInteger location) {
		location = MIN(location, oldLength);
		if (location <= prefix)
			return location;
		if (location >= oldLength - suffix)
			return location + newLength - oldLength;
		return newLength - suffix;
	};
	for (NSDictionary *state in states) {
		NSTextView *view = state[@"view"];
		NSMutableArray *ranges = [NSMutableArray array];
		for (NSValue *value in state[@"ranges"]) {
			NSRange range = [value rangeValue];
			NSUInteger start = map(range.location), end = map(NSMaxRange(range));
			[ranges addObject:[NSValue valueWithRange:NSMakeRange(start, end > start ? end - start : 0)]];
		}
		if ([ranges count] > 0)
			[view setSelectedRanges:ranges affinity:NSSelectionAffinityDownstream stillSelecting:NO];
		NSLayoutManager *layout = [view layoutManager];
		NSTextContainer *container = [view textContainer];
		if (!layout || !container || ![view enclosingScrollView])
			continue;
		CGFloat y = 0;
		if (newLength > 0) {
			NSUInteger top = MIN(map([state[@"top"] unsignedIntegerValue]), newLength - 1);
			NSUInteger glyph = [layout glyphIndexForCharacterAtIndex:top];
			y = NSMinY([layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL]) +
				[view textContainerOrigin].y + [state[@"offset"] doubleValue];
		}
		[view scrollPoint:NSMakePoint([state[@"x"] doubleValue], y)];
	}
}

// The number of characters two strings share at their start, or at their end.
+ (NSUInteger)sharedLengthOf:(NSString *)a and:(NSString *)b limit:(NSUInteger)limit fromEnd:(BOOL)fromEnd
{
	enum { chunk = 1024 };
	unichar x[chunk], y[chunk];
	NSUInteger aLength = [a length], bLength = [b length], done = 0;
	while (done < limit) {
		NSUInteger count = MIN((NSUInteger)chunk, limit - done);
		[a getCharacters:x range:fromEnd ? NSMakeRange(aLength - done - count, count) : NSMakeRange(done, count)];
		[b getCharacters:y range:fromEnd ? NSMakeRange(bLength - done - count, count) : NSMakeRange(done, count)];
		if (memcmp(x, y, count * sizeof(unichar)) != 0) {
			for (NSUInteger i = 0; i < count; i++) {
				NSUInteger k = fromEnd ? count - 1 - i : i;
				if (x[k] != y[k])
					return done + i;
			}
		}
		done += count;
	}
	return done;
}

//ULRICH BAUER PATCH
- (void)revertDocumentToSaved:(id)sender {
    // An Illustrator file shown as a PDF has no source to revert to; its PDF is read again from Preview.
    if ([self isIllustratorPreview] || [self isBeingReplacedIn]) {
        NSBeep();
        return;
    }
    // A revert the user asks for is never one that follows another process's write.
    @synchronized (self) {
        sourceExternalWriteFinished = NO;
    }
    [super revertDocumentToSaved: sender];
}
//END PATCH

- (void)resetSpelling {
    
    if ([SUD boolForKey: originalSpellingKey])
        return;
	NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
    theChecker.automaticallyIdentifiesLanguages = self.automaticSpelling;
    if ([self.spellLanguage length] > 0)
        [theChecker setLanguage:self.spellLanguage];
    // The checker may name the language differently ("en" for "en_US").
    self.appliedSpellLanguage = [theChecker language];
    self.appliedAutomaticSpelling = theChecker.automaticallyIdentifiesLanguages;
}

- (void)resignSpelling {
    
    if ([SUD boolForKey: originalSpellingKey])
        return;
    NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
    BOOL identifiesLanguages = theChecker.automaticallyIdentifiesLanguages;
    NSString *theLanguage = [theChecker language];
    // A language chosen in the Spelling panel belongs to this document from now on.
    if (identifiesLanguages != self.appliedAutomaticSpelling ||
        (! identifiesLanguages && ! [theLanguage isEqualToString:self.appliedSpellLanguage]))
        self.spellLanguageFollowsDefault = NO;
    self.automaticSpelling = identifiesLanguages;
    self.spellLanguage = theLanguage;
}

// A new dictionary chosen in Settings applies to the documents that still use the old one.
- (void)spellingLanguageDefaultChanged:(NSNotification *)notification {
    
    if (! self.spellLanguageFollowsDefault)
        return;
    NSString *defaultSpellLanguage = nil;
    self.automaticSpelling = TSSpellingDefaultIsAutomatic(SUD, [[NSSpellChecker sharedSpellChecker] availableLanguages], &defaultSpellLanguage);
    self.spellLanguage = defaultSpellLanguage;
    if ([self spellingWindowIsMain])
        [self resetSpelling];
}

// The spell checker has this document's language while its source window is main.
- (BOOL)spellingWindowIsMain {
    
    NSWindow *mainWindow = [NSApp mainWindow];
    return mainWindow != nil && (mainWindow == textWindow || mainWindow == fullSplitWindow);
}

// While no document's source window is main (at launch, after the last document
// closes, while Settings is in front), the spell checker has the dictionary chosen
// in Settings. A stored value that names no installed language leaves it alone.
+ (void)applySpellingDefaultUnlessDocumentIsMain {
    
    if ([SUD boolForKey: originalSpellingKey])
        return;
    for (id document in [[TSDocumentController sharedDocumentController] documents])
        if ([document isKindOfClass:self] && [document spellingWindowIsMain])
            return;
    NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
    NSArray *available = [theChecker availableLanguages];
    NSString *defaultSpellLanguage = nil;
    BOOL automatic = TSSpellingDefaultIsAutomatic(SUD, available, &defaultSpellLanguage);
    if (! automatic && ! [available containsObject:defaultSpellLanguage])
        return;
    theChecker.automaticallyIdentifiesLanguages = automatic;
    if (! automatic)
        [theChecker setLanguage:defaultSpellLanguage];
}



// - (void) printDocumentWithSettings: (NSDictionary :)printSettings showPrintPanel:(BOOL)showPrintPanel delegate:(id)delegate 
// 	didPrintSelector:(SEL)didPrintSelector contextInfo:(void *)contextInfo
- (void)printShowingPrintPanel:(BOOL)flag
{
	id				printView;
	NSPrintOperation	*printOperation;
	PDFDocument		*printDocument = nil;
	NSString		*imagePath;
	NSString		*theSource;
	id				aRep;
    NSString        *fileName;
    NSPrintPanel    *printPanel;
	
    fileName = [[self fileURL] path];
    
	if (self.documentType == isTeX) {
		
		if (!_externalEditor) {
			theSource = [_textStorage string];
			if ([self checkMasterFile:theSource forTask:RootForPrinting])
				return;
			if ([self checkRootFile_forTask:RootForPrinting])
				return;
		}
		
		imagePath = [[fileName stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
	}
	// An Illustrator file shown as a PDF prints itself, not a PDF of the same name beside it.
	else if (self.documentType == isPDF && ! [self isIllustratorPreview])
		imagePath = [[fileName stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
	else
		imagePath = fileName;
	
	aRep = nil;
	if ([[NSFileManager defaultManager] fileExistsAtPath: imagePath]) {
		// NSPDFImageRep reads a file named .pdf only; an Illustrator file is read from its data.
		if ([self isIllustratorPreview]) {
			NSData *data = [NSData dataWithContentsOfFile: imagePath options: NSDataReadingMappedIfSafe error: NULL];
			aRep = data ? [NSPDFImageRep imageRepWithData: data] : nil;
		} else if ((self.documentType == isTeX) || (self.documentType == isPDF))
			aRep = [NSPDFImageRep imageRepWithContentsOfFile: imagePath];
		else if (self.documentType == isTIFF && [self.texRep isKindOfClass: [NSPDFImageRep class]])
			aRep = self.texRep; // the pages of a TIFF of several pages
		else if (self.documentType == isJPG || self.documentType == isTIFF)
			aRep = [NSImageRep imageRepWithContentsOfFile: imagePath];
		if (aRep == nil)
			return;
        // A PDF prints as Preview prints it: pages as shown (their /Rotate applied), turned to suit
        // the paper and scaled to fit it, with these choices in the print panel.
        if ([aRep isKindOfClass: [NSPDFImageRep class]]) {
            // A TIFF of several pages prints each page at its own size.
            printDocument = (self.documentType == isTIFF) ? [[PDFDocument alloc] initWithData: TSImagePagesPDFData([NSURL fileURLWithPath: imagePath], NO) ?: [(NSPDFImageRep *)aRep PDFRepresentation]]
                : [[PDFDocument alloc] initWithURL: [NSURL fileURLWithPath: imagePath]];
            // A locked PDF prints once it is unlocked, with either of its passwords asked for in a sheet.
            BOOL wasLocked = printDocument.isLocked;
            if (wasLocked && ![self unlockPrintDocument:printDocument showingPrintPanel:flag])
                return;
            // A PDF that does not allow printing prints as it would if it did, from a copy without
            // that restriction: PDFKit makes no print operation for it. Such a PDF, and one that was
            // locked, prints only through PDFKit (below): the print view draws a PDF that needs a
            // password blank. Without the copy it does not print at all.
            BOOL restricted = printDocument && !printDocument.allowsPrinting;
            if (wasLocked || restricted) {
                PDFDocument *printable = TSPDFPrintableDocument(printDocument);
                if (!printable) {
                    NSBeep();
                    return;
                }
                printDocument = printable;
            }
            // The pages print the box the Preview shows (Preview › Page Box).
            if (self.documentType != isTIFF && self.previewDisplayBox != kPDFDisplayBoxCropBox) {
                TSPageBoxPrepareForPrinting(printDocument, self.previewDisplayBox);
                NSData *prepared = printDocument.dataRepresentation;
                NSPDFImageRep *preparedRep = prepared ? [NSPDFImageRep imageRepWithData:prepared] : nil;
                if (preparedRep) aRep = preparedRep;
            }
            printOperation = printDocument ? TSPDFPrintOperation(printDocument, [self printInfo], self) : nil;
            if (printOperation == nil && (wasLocked || restricted))
                return;
            if (printOperation == nil)
                printDocument = nil;
        }
        if (printOperation == nil) {
            printView = [[TSPrintView alloc] initWithImageRep: aRep];
            printOperation = [NSPrintOperation printOperationWithView:printView printInfo: [self printInfo]];
        }
        
        
  // Dirk-Willem van Gulik: code to add job title to print job
         // try to set some sensible job title - and try to improve on it by
        // checking if there is a /title in the PDF.
        //
        [printOperation setJobTitle:[[imagePath lastPathComponent] stringByDeletingPathExtension]];
        
		if ((_documentType == isTeX) || (_documentType == isPDF)) {
            NSData * raw = [aRep PDFRepresentation];
#if (__MAC_OS_X_VERSION_MIN_REQUIRED >= 1040)
            PDFDocument * doc = printDocument ?: [[PDFDocument alloc] initWithData:raw];
            for(NSString * entry in @[PDFDocumentTitleAttribute, PDFDocumentSubjectAttribute]) {
                if ([[[doc documentAttributes] objectForKey:entry] length]) {
                    [printOperation setJobTitle:[[doc documentAttributes] objectForKey:entry]];
                    break;
                }
            }
#else
#define TITLESIG "/Title("
#define SUBJCSIG "/Subject("
            for(const void *endptr, * ptr = [raw bytes] + MAX(0, [raw length] - 16 * 1024);
                ptr < [raw bytes] + [raw length] - MAX(sizeof(TITLESIG), sizeof(SUBJCSIG)) - 4;
                ptr++) {
                
                if ((*((char*)ptr) == '/') && (bcmp(ptr,TITLESIG,sizeof(TITLESIG)-1) == 0) && ((endptr = index(ptr, ')')) != NULL)) {
                    [printOperation setJobTitle:[[NSString alloc] initWithBytes:ptr+sizeof(TITLESIG)-1
                                                                         length:endptr-ptr-sizeof(TITLESIG)+1
                                                                       encoding:NSUTF8StringEncoding]];
                    break;
                }
                if ((*(char*)ptr == '/') && (bcmp(ptr,SUBJCSIG,sizeof(SUBJCSIG)-1)  == 0) && ((endptr = index(ptr, ')')) != NULL)) {
                    [printOperation setJobTitle:[[NSString alloc] initWithBytes:ptr+sizeof(SUBJCSIG)-1
                                                                         length:endptr-ptr-sizeof(SUBJCSIG)+1
                                                                       encoding:NSUTF8StringEncoding]];
                    break;
                }
            }
#endif
        }
        
 // Dirk-Willem van Gulik: end of job title addition
        
        
        
        
        
        
        
        
        
        
        
        
        [printOperation setShowsPrintPanel:flag];
        [printOperation setShowsProgressPanel:flag];
        printPanel = [printOperation printPanel];
        if (printDocument == nil)
            [printPanel setOptions:([printPanel options] | NSPrintPanelShowsOrientation | NSPrintPanelShowsScaling | NSPrintPanelShowsPaperSize)];
       //  [printPanel setOptions: (NSPrintPanelShowsPreview | NSPrintPanelShowsOrientation | NSPrintPanelShowsPageRange) ]; //( NSPrintPanelShowsPageSetupAccessory & [printPanel options])]; // NSPrintPanelShowsOrientation)];
        
		if (printDocument == nil)
            [printOperation runOperation];
        else if (TSPDFPrintRun(printOperation))
            TSPDFPrintKeepChoices(printOperation, self);
//		[printView release];
	} else if (self.documentType == isTeX)
		{
		[TSAlertForNoticePanel(printRequestPanel) runModal];
		}
}

- (BOOL)keepBackupFile
{
	return [SUD boolForKey:KeepBackupKey];
}

// NSDocument sets the date whenever the file is read, saved or reverted: the status bar reads the file's size again.
- (void)setFileModificationDate:(NSDate *)date
{
    [super setFileModificationDate:date];
    dispatch_block_t update = ^{ [self.sourceStatusBar fileDidChangeAtURL:[self fileURL]]; };
    if (NSThread.isMainThread)
        update();
    else
        dispatch_async(dispatch_get_main_queue(), update);
}

- (void)close
{
    // Closed only by the paths that ask first (canCloseDocumentWithDelegate:), or by AppleScript: not now.
    if ([self isBeingReplacedIn]) {
        NSBeep();
        return;
    }
    _closingDocument = YES;
    // A typesetting job does not outlive its document: it is stopped as Abort stops it.
    [self killRunningTasks];
    // Nor does a job of Open Combined Spreads.
    [self cancelSpreadCombineJob];
    [self.sourceStatusBar stop];
    [self.textStatistics close];
    [self closeExperiment];
    [self cancelWatchFile];
    [self stopExternalPDFObservation];

    [self.myPDFKitView breakConnections];
    [self.myPDFKitView2 breakConnections];
	
	[self.tagTimer invalidate];
//	[self.tagTimer release];
	self.tagTimer = nil;
    
    if ((self.pdfActivity != nil) && ([[NSProcessInfo processInfo] respondsToSelector: @selector(endActivity:)]))
        [[NSProcessInfo processInfo] endActivity: self.pdfActivity];
    self.pdfActivity = nil;
	[self.pdfRefreshTimer invalidate];
//	[self.pdfRefreshTimer release];
	self.pdfRefreshTimer = nil;

	// [[pdfWindow toolbar] setVisible: NO];
	// [[self.pdfKitWindow toolbar] setVisible: NO];
	[(TSToolbar *)[pdfWindow toolbar] turnVisibleOff:YES];
	[(TSToolbar *)[self.pdfKitWindow toolbar] turnVisibleOff:YES];
    [self annotationWindowWillClose: nil];
	[pdfWindow close];
    [_htmlWindow close];
	[self.pdfKitWindow close];
    [outputWindow close];
    [self.logWindow close];
    [scrapPDFWindow close];
    [scrapWindow close];
    // The dividers take what they put into the windows out again here, on the main thread: the last
    // reference to the document can go away on another thread (#107).
    [self.fullSplitDivider tearDown];
    [self.sourceSplitDivider tearDown];
    [self.pdfKitWindow.previewSplitDivider tearDown];
    // The shared color and font panels close only if this document's annotation toolbar opened
    // them and they still serve it (annotationWindowWillClose: above).
	
	/* The next line fixes a crash bug in Jaguar; see notifyActiveTextWindowClosed for
	a description. */
	[[TSWindowManager sharedInstance] notifyActiveTextWindowClosed];

	[super close];
	// A combined PDF goes with its window.
	TSSpreadCombineRemoveWorkFolderOfURL(self.fileURL);
    [TSDocument applySpellingDefaultUnlessDocumentIsMain];
	// Selections can be registered again once no command completion file is open.
	if (_ownTextFile == TSOwnTextFileCommandCompletion)
		[(TSAppDelegate *)[NSApp delegate] reReadCommandCompletionData];
}

- (NSDictionary *)fileAttributesToWriteToURL:(NSURL *)absoluteURL ofType:(NSString *)typeName forSaveOperation:(NSSaveOperationType)saveOperation
                         originalContentsURL:(NSURL *)absoluteOriginalContentsURL error:(NSError **)outError
{
	NSDictionary	*myDictionary;
    
	myDictionary = [super fileAttributesToWriteToURL: absoluteURL ofType: typeName
                                    forSaveOperation: saveOperation originalContentsURL:absoluteOriginalContentsURL error:outError];
    return myDictionary;
/*
	aDictionary = [NSMutableDictionary dictionaryWithDictionary: myDictionary];
	myNumber = [NSNumber numberWithLong:'TEXT'];
	[aDictionary setObject: myNumber forKey: NSFileHFSTypeCode];
	myNumber = [NSNumber numberWithLong:'TeXs'];
	[aDictionary setObject: myNumber forKey: NSFileHFSCreatorCode];
	return aDictionary;
 */
}

- (void)saveDocument: (id)sender
{
	if ([self isBeingReplacedIn]) {
		NSBeep();
		return;
	}
	[super saveDocument: sender];
  
	// if CommandCompletion list is being saved, reload it.
	if (_ownTextFile == TSOwnTextFileCommandCompletion)
        {
         //   NSLog(@"AHA, WRITING");
           // [[NSApp delegate] finishCommandCompletionConfigure];
            // write is immediately followed by read and these can occur in the wrong order; so ...
            
          //  [GlobalData sharedGlobalData].CommandCompletionPath = CommandCompletionPathRegular;
          //  [self reReadCommandCompletionData];
            
           [(TSAppDelegate *)[NSApp delegate] performSelector:@selector(reReadCommandCompletionData) withObject: nil afterDelay:2.0];
            
         //  [(TSAppDelegate *)[NSApp delegate] performSelector:@selector(finishCommandCompletionConfigure) withObject: nil afterDelay:2.0]; //0.2
        }
}


#pragma mark Text Statistics

// Edit > Statistics… and the status bar's Text Statistics… open the same popover: from the button of the status bar,
// or, while the status bar is hidden, from the bottom edge of the source being typed in. It counts the source as the
// status bar does and what detex leaves of it; nothing is saved.
- (void)showStatistics: sender
{
    NSView *anchor = self.sourceStatusBar.statisticsButton;
    if (anchor) {
        [self showStatisticsFromView:anchor];
        return;
    }
    NSScrollView *scroll = [textView enclosingScrollView] ?: scrollView;
    if (!scroll.window)
        return;
    NSRect bottom = scroll.bounds;
    bottom.origin.y = scroll.isFlipped ? NSMaxY(bottom) - 1 : NSMinY(bottom);
    bottom.size.height = 1;
    [self showStatisticsRelativeToRect:bottom ofView:scroll];
}

- (void)showStatisticsFromView:(NSView *)anchor
{
    [self showStatisticsRelativeToRect:anchor.bounds ofView:anchor];
}

- (void)showStatisticsRelativeToRect:(NSRect)rect ofView:(NSView *)view
{
    if (!self.textStatistics) {
        __weak TSDocument *weakSelf = self;
        self.textStatistics = [[TSTextStatisticsPopover alloc] initWithSource:^(NSString **text, NSArray<NSValue *> **ranges, NSURL **folder, NSStringEncoding *encoding) {
            TSDocument *document = weakSelf;
            if (!document)
                return;
            NSTextView *view = [document textView];
            *text = [view.textStorage.string copy];
            *ranges = view.selectedRanges;
            NSURL *file = [document fileURL];
            *folder = file.isFileURL ? file.URLByDeletingLastPathComponent : nil;
            *encoding = document->_encoding;
        }];
        // Bytes are counted as TeXShop writes the text, in the encodings of its list, composed as it is saved
        // when UTF-8-MAC is converted to UTF-8.
        self.textStatistics.composesForSaving = ^BOOL{ return [SUD boolForKey:AutomaticUTF8MACtoUTF8ConversionKey]; };
        self.textStatistics.textForEncoding = ^NSString *(NSString *text, NSStringEncoding encoding) {
            return [[TSEncodingSupport sharedInstance] textForSaving:text encoding:encoding];
        };
        self.textStatistics.contentController.addEncodings = ^(NSMenu *menu) {
            [[TSEncodingSupport sharedInstance] addEncodingsToMenu:menu withTarget:nil action:NULL];
        };
    }
    // The popover opens above the anchor, over the source. NSPopover takes the edge in the anchor's own coordinates,
    // where the top is the minimum y of a flipped view (the status bar's button, the source's scroll view).
    [self.textStatistics showRelativeToRect:rect ofView:view preferredEdge:view.isFlipped ? NSRectEdgeMinY : NSRectEdgeMaxY];
}


#pragma mark Encodings


// The next five methods implement the encoding button in the save panel

- (void) initializeTempEncoding
{
    _tempencoding = _encoding;
}

// Done in the Convert Encoding sheet: the sheet's completion converts to _tempencoding (Issue #90).
- (void) activateTempEncoding
{
}

- (void) chooseTempEncoding: sender
{
	_tempencoding = [[sender selectedCell] tag];
}

#pragma mark Encoding in the status bar (Issue #90)

// Every change of _encoding goes through here, except reinterpreting and undoing a conversion, which set the
// reinterpreted encoding with it: an encoding the file was reinterpreted in holds only while it is the encoding.
- (void)takeEncoding: (NSStringEncoding)encoding
{
	if (encoding != _reinterpretedEncoding)
		_reinterpretedEncoding = 0;
	_encoding = _tempencoding = encoding;
	[self encodingDidChange];
}

// The rule that decides the encoding the next save writes in (as serializedSourceOfType: without the Option key), for
// the header of the text being edited, with no alert and no change.
- (TSEncodingChoice)encodingChoice
{
	BOOL own = (_ownTextFile != TSOwnTextFileNone);
	NSString *name = own ? nil : [self encodingNameInMagicComment];
	BOOL known = YES;
	NSStringEncoding resolved = name ? [[TSEncodingSupport sharedInstance] encodingForKey: name known: &known] : 0;
	return TSEncodingChoiceMake(own, own ? [self ownTextEncodingForKind: _ownTextFile] : 0, name != nil, known, resolved,
								_encoding, _unreadableEncoding);
}

// The same rule for the header of data read from the file. The reinterpreted encoding stands for the document's.
- (TSEncodingChoice)encodingChoiceForData: (NSData *)data encoding: (NSStringEncoding)current line: (NSString **)line
{
	NSString *header = [TSSourceMagicComments headerTextOfData: data];
	BOOL old = [SUD boolForKey: UseOldHeadingCommandsKey];
	NSString *name = [TSSourceMagicComments encodingNameInHeaderText: header allowingOldHeading: old];
	if (line)
		*line = [TSSourceMagicComments encodingLineInHeaderText: header allowingOldHeading: old];
	BOOL known = YES;
	NSStringEncoding resolved = name ? [[TSEncodingSupport sharedInstance] encodingForKey: name known: &known] : 0;
	return TSEncodingChoiceMake(NO, 0, name != nil, known, resolved, current, _unreadableEncoding);
}

// Reading a reinterpreted document again keeps its encoding when the new data has no magic comment that decides another
// encoding and reads in it.
- (BOOL)keepsReinterpretedEncodingForData: (NSData *)data
{
	if (_ownTextFile != TSOwnTextFileNone)
		return NO;
	TSEncodingChoice choice = [self encodingChoiceForData: data encoding: _reinterpretedEncoding line: NULL];
	return TSEncodingChoiceAllowsReading(choice, _reinterpretedEncoding, NO) &&
		[[NSString alloc] initWithData: data encoding: _reinterpretedEncoding] != nil;
}

// The window the sheets about the encoding go to.
- (NSWindow *)encodingSheetWindow
{
	return useFullSplitWindow ? fullSplitWindow : textWindow;
}

#pragma mark Showing

- (void)encodingDidChange
{
	if (! [NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{ [self encodingDidChange]; });
		return;
	}
	[NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(updateEncodingInStatusBar) object: nil];
	[self performSelector: @selector(updateEncodingInStatusBar) withObject: nil afterDelay: 0 inModes: @[NSRunLoopCommonModes]];
}

// The status bar shows the encoding of the next save; it is found again while the bar is shown.
- (void)updateEncodingInStatusBar
{
	[NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(updateEncodingInStatusBar) object: nil];
	TSSourceStatusBar *bar = self.sourceStatusBar;
	if (! bar.superview)
		return;
	TSEncodingChoice choice = [self encodingChoice];
	_encodingHeaderEnd = [self encodingHeaderEnd];
	TSEncodingSupport *support = [TSEncodingSupport sharedInstance];
	[bar setEncoding: choice.encoding title: [support menuNameForStringEncoding: choice.encoding]
			  listed: [support listsEncoding: choice.encoding] enabled: ! choice.fixed];
}

// The end of the first 20 lines, which hold the encoding magic comment.
- (NSUInteger)encodingHeaderEnd
{
	NSString *text = [_textStorage string];
	NSUInteger length = [text length], location = 0;
	for (NSInteger lines = 0; location < length && lines < 20; lines++) {
		NSUInteger end;
		[text getLineStart: NULL end: &end contentsEnd: NULL forRange: NSMakeRange(location, 0)];
		location = end;
	}
	return location;
}

// Typing in the first 20 lines may change the magic comment; the encoding is found again a moment after typing stops.
- (void)sourceTextDidProcessEditingForEncoding: (NSNotification *)notification
{
	if (! ([_textStorage editedMask] & NSTextStorageEditedCharacters))
		return;
	if ([_textStorage editedRange].location > _encodingHeaderEnd)
		return;
	if (! self.sourceStatusBar.superview)
		return;
	[NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(updateEncodingInStatusBar) object: nil];
	[self performSelector: @selector(updateEncodingInStatusBar) withObject: nil afterDelay: 0.3 inModes: @[NSRunLoopCommonModes]];
}

#pragma mark Choosing

// An encoding chosen in the status bar: converted at once in a document never saved, otherwise converted or
// reinterpreted as the user says.
- (void)statusBarChoseEncoding: (NSStringEncoding)encoding
{
	TSEncodingChoice choice = [self encodingChoice];
	if (choice.fixed || encoding == choice.encoding) {
		[self updateEncodingInStatusBar];
		return;
	}
	[self performActivityWithSynchronousWaiting: YES usingBlock: ^(void (^activityDone)(void)) {
		__block BOOL finished = NO;
		// Read on the file presenter queue too (savePresentedItemChangesWithCompletionHandler:).
		@synchronized (self) {
			self->_choosingEncoding = YES;
		}
		void (^finish)(void) = ^{
			if (finished)
				return;
			finished = YES;
			@synchronized (self) {
				self->_choosingEncoding = NO;
			}
			[self updateEncodingInStatusBar];
			activityDone();
		};
		NSWindow *window = [self encodingSheetWindow];
		if ([self fileURL] == nil || ! window) {
			[self convertToEncoding: encoding window: window completion: finish];
			return;
		}
		NSString *name = [[TSEncodingSupport sharedInstance] menuNameForStringEncoding: encoding];
		NSAlert *alert = [[NSAlert alloc] init];
		alert.messageText = NSLocalizedString(@"Change Text Encoding", @"title of the sheet that asks whether to convert or reinterpret");
		alert.informativeText = [NSString stringWithFormat: NSLocalizedString(@"Convert keeps the text and saves it in “%1$@” from now on. Reinterpret reads the file again in “%1$@”.",
			@"sheet that asks whether to convert or reinterpret; %@ is the encoding"), name];
		[alert addButtonWithTitle: NSLocalizedString(@"Encoding Change: Convert", @"button: convert the document to the encoding")];
		[alert addButtonWithTitle: NSLocalizedString(@"Encoding Change: Reinterpret", @"button: read the file again in the encoding")];
		NSButton *cancel = [alert addButtonWithTitle: NSLocalizedString(@"Cancel", @"Cancel")];
		cancel.keyEquivalent = @"\e";
		[TSHelpAnchor showHelpButtonInAlert: alert anchor: @"change_encoding"];
		[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {
			if (response == NSAlertFirstButtonReturn)
				[self convertToEncoding: encoding window: window completion: finish];
			else if (response == NSAlertSecondButtonReturn)
				[self reinterpretInEncoding: encoding window: window completion: finish];
			else
				finish();
		}];
	}];
}

#pragma mark Converting

// YES when the text the next save writes holds no character the encoding cannot write.
- (BOOL)sourceCanBeSavedInEncoding: (NSStringEncoding)encoding
{
	NSString *text = [self sourceTextForSavingInEncoding: encoding ptexOutput: NULL];
	return [[[TSEncodingSupport sharedInstance] textForSaving: text encoding: encoding] canBeConvertedToEncoding: encoding];
}

// The document is saved in encoding from now on; the text stays. When the text has characters encoding cannot hold,
// the user is told first.
- (void)convertToEncoding: (NSStringEncoding)encoding window: (NSWindow *)window completion: (void (^)(void))completion
{
	if ([self sourceCanBeSavedInEncoding: encoding]) {
		[self setEncodingUndoably: encoding reinterpreted: 0];
		completion();
		return;
	}
	NSString *name = [[TSEncodingSupport sharedInstance] menuNameForStringEncoding: encoding];
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = [NSString stringWithFormat: NSLocalizedString(@"Some characters cannot be saved in “%@”.",
		@"alert when converting to an encoding that cannot hold every character; %@ is the encoding"), name];
	alert.informativeText = NSLocalizedString(@"If you convert, those characters are replaced or left out when the document is saved.",
		@"alert when converting to an encoding that cannot hold every character");
	[alert addButtonWithTitle: NSLocalizedString(@"Lossy Encoding: Change Encoding", @"button: convert although some characters are lost")];
	NSButton *cancel = [alert addButtonWithTitle: NSLocalizedString(@"Cancel", @"Cancel")];
	cancel.keyEquivalent = @"\e";
	void (^answer)(NSModalResponse) = ^(NSModalResponse response) {
		if (response == NSAlertFirstButtonReturn)
			[self setEncodingUndoably: encoding reinterpreted: 0];
		completion();
	};
	if (window)
		[alert beginSheetModalForWindow: window completionHandler: answer];
	else
		answer([alert runModal]);
}

// Sets the encoding (and the reinterpreted encoding) so that Undo sets them back. The text is not changed; the document
// counts the change as an edit, from the undo registration.
- (void)setEncodingUndoably: (NSStringEncoding)encoding reinterpreted: (NSStringEncoding)reinterpreted
{
	NSUndoManager *manager = [textView undoManager] ?: [self undoManager];
	[textView1 breakUndoCoalescing];
	[textView2 breakUndoCoalescing];
	[[manager prepareWithInvocationTarget: self] setEncodingUndoably: _encoding reinterpreted: _reinterpretedEncoding];
	[manager setActionName: NSLocalizedString(@"Undo: Change Encoding", @"undo action name: converting the encoding of the document, as the Change Encoding menu item")];
	_encoding = _tempencoding = encoding;
	_reinterpretedEncoding = reinterpreted;
	[textView1 breakUndoCoalescing];
	[textView2 breakUndoCoalescing];
	[self encodingDidChange];
}

#pragma mark Reinterpreting

// The icon a critical alert badges the warning triangle with: the application icon. Since macOS 26 AppKit leaves the
// application icon out of a critical alert shown as a sheet, unless the alert is given an icon of its own; a copy of the
// application icon, not the shared image of that name, has AppKit draw the triangle with the application icon there
// too, as it draws any critical alert.
static NSImage * _Nullable TSCriticalAlertApplicationIcon(void)
{
	return [[NSImage imageNamed: NSImageNameApplicationIcon] copy];
}

// An alert for a reinterpretation that did not happen, as CotEditor shows it.
- (void)showReinterpretFailureForEncoding: (NSStringEncoding)encoding information: (NSString *)information
								   window: (NSWindow *)window completion: (void (^)(void))completion
{
	NSString *name = [[TSEncodingSupport sharedInstance] menuNameForStringEncoding: encoding];
	NSAlert *alert = [[NSAlert alloc] init];
	alert.alertStyle = NSAlertStyleCritical;
	alert.icon = TSCriticalAlertApplicationIcon();
	alert.messageText = [NSString stringWithFormat: NSLocalizedString(@"The file could not be read in “%@”.",
		@"alert when reinterpreting fails; %@ is the encoding"), name];
	alert.informativeText = information;
	[alert addButtonWithTitle: NSLocalizedString(@"OK", @"OK")];
	if (window)
		[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) { completion(); }];
	else {
		[alert runModal];
		completion();
	}
}

// Reads the file again in encoding, after asking whether to discard unsaved changes.
- (void)reinterpretInEncoding: (NSStringEncoding)encoding window: (NSWindow *)window completion: (void (^)(void))completion
{
	if (! ([self isDocumentEdited] || [self hasUnautosavedChanges])) {
		[self readFileInEncoding: encoding window: window completion: completion];
		return;
	}
	NSString *name = [[TSEncodingSupport sharedInstance] menuNameForStringEncoding: encoding];
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = NSLocalizedString(@"Reading the file again loses the changes you have not saved.", @"sheet before reinterpreting an edited document");
	alert.informativeText = [NSString stringWithFormat: NSLocalizedString(@"Discard the changes and read the file in “%@”?",
		@"sheet before reinterpreting an edited document; %@ is the encoding"), name];
	NSButton *discard = [alert addButtonWithTitle: NSLocalizedString(@"Reinterpret: Discard Changes", @"button: discard the unsaved changes and reinterpret")];
	NSButton *cancel = [alert addButtonWithTitle: NSLocalizedString(@"Cancel", @"Cancel")];
	// As in CotEditor, Return does not discard the changes.
	discard.keyEquivalent = @"";
	discard.hasDestructiveAction = YES;
	cancel.keyEquivalent = @"\e";
	// The changes are lost: the warning triangle with the application icon, as when reinterpreting fails.
	alert.alertStyle = NSAlertStyleCritical;
	alert.icon = TSCriticalAlertApplicationIcon();
	[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) {
		if (response == NSAlertFirstButtonReturn)
			[self readFileInEncoding: encoding window: window completion: completion];
		else
			completion();
	}];
}

// Reads the file once and puts its text in the document read in encoding, all under one coordinated read. Alerts come
// after file access and file coordination have ended.
- (void)readFileInEncoding: (NSStringEncoding)encoding window: (NSWindow *)window completion: (void (^)(void))completion
{
	NSURL *url = [self fileURL];
	[self performAsynchronousFileAccessUsingBlock: ^(void (^fileAccessDone)(void)) {
		void (^work)(void) = ^{
			NSError *error = nil;
			NSString *information = nil;
			BOOL done = [self reinterpretFileAtURL: url encoding: encoding error: &error information: &information];
			fileAccessDone();
			if (done)
				completion();
			else if (information)
				[self showReinterpretFailureForEncoding: encoding information: information window: window completion: completion];
			else {
				NSAlert *alert = [NSAlert alertWithError: error];
				// An error alert is critical on recent systems: the same triangle with the application icon.
				if (alert.alertStyle == NSAlertStyleCritical)
					alert.icon = TSCriticalAlertApplicationIcon();
				if (window)
					[alert beginSheetModalForWindow: window completionHandler: ^(NSModalResponse response) { completion(); }];
				else {
					[alert runModal];
					completion();
				}
			}
		};
		if ([NSThread isMainThread])
			work();
		else
			dispatch_async(dispatch_get_main_queue(), work);
	}];
}

// Under one coordinated read: reads the bytes and their modification date, checks that they read in encoding and that
// their header does not decide another encoding, and puts the text in the document. A coordinated writer waits until
// the document holds the text read. Returns NO with *information (the second line of the failure alert) or *error.
- (BOOL)reinterpretFileAtURL: (NSURL *)url encoding: (NSStringEncoding)encoding error: (NSError **)outError
				 information: (NSString **)information
{
	__block BOOL done = NO, missing = (url == nil);
	__block NSError *failure = nil;
	__block NSString *reason = nil;
	if (url) {
		NSError *coordinationError = nil;
		__block BOOL accessed = NO;
		NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter: self];
		[coordinator coordinateReadingItemAtURL: url options: 0 error: &coordinationError byAccessor: ^(NSURL *readURL) {
			accessed = YES;
			NSURL *fresh = [NSURL fileURLWithPath: readURL.path];
			id value = nil;
			NSDate *date = nil;
			if ([fresh getResourceValue: &value forKey: NSURLContentModificationDateKey error: NULL])
				date = value;
			NSError *readError = nil;
			NSData *data = [NSData dataWithContentsOfURL: fresh options: 0 error: &readError];
			if (! data) {
				if (! readError || [self isMissingFileError: readError])
					missing = YES;
				else
					failure = readError;
				return;
			}
			reason = [self reinterpretFailureForData: data encoding: encoding];
			if (reason)
				return;
			NSError *revertError = nil;
			done = [self takeReinterpretedData: data fingerprint: TSSourceFingerprint(data) modificationDate: date
									  encoding: encoding error: &revertError];
			if (! done)
				failure = revertError;
		}];
		if (! accessed) {
			if (! coordinationError || [self isMissingFileError: coordinationError])
				missing = YES;
			else
				failure = coordinationError;
		}
	}
	if (done)
		return YES;
	if (information)
		*information = reason;
	if (reason)
		return NO;
	if (missing)
		failure = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadNoSuchFileError userInfo: @{
			NSLocalizedDescriptionKey: NSLocalizedString(@"There is no file to read again.",
				@"error when the file of the document to reinterpret is missing")}];
	if (outError)
		*outError = failure ?: [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadUnknownError userInfo: nil];
	return NO;
}

- (BOOL)isMissingFileError: (NSError *)error
{
	return [error.domain isEqualToString: NSCocoaErrorDomain] &&
		(error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError);
}

// nil when data reads in encoding and its header leaves encoding; otherwise the second line of the failure alert.
- (NSString *)reinterpretFailureForData: (NSData *)data encoding: (NSStringEncoding)encoding
{
	if (! [[NSString alloc] initWithData: data encoding: encoding])
		return NSLocalizedString(@"It may have been saved in another encoding, or it may not be a text file.",
			@"alert when reinterpreting fails");
	NSString *line = nil;
	TSEncodingChoice choice = [self encodingChoiceForData: data encoding: encoding line: &line];
	if (! TSEncodingChoiceAllowsReading(choice, encoding, YES))
		return [NSString stringWithFormat: NSLocalizedString(@"The encoding specified by “%@” in the file differs from the selected encoding.",
			@"alert when reinterpreting fails because of the encoding magic comment; %@ is its line"), line ?: @""];
	return nil;
}

// Puts the text of data, read in encoding, in the document, as an external change is read again. The document keeps
// the modification date of data, so that a later version of the file is still a change it has not taken.
- (BOOL)takeReinterpretedData: (NSData *)data fingerprint: (NSData *)fingerprint modificationDate: (NSDate *)date
					 encoding: (NSStringEncoding)encoding error: (NSError **)outError
{
	BOOL done = NO;
	sourceReloadData = data;
	sourceReloadFingerprint = fingerprint;
	_forcedReadEncoding = encoding;
	@try {
		@synchronized (self) {
			sourceExternalWriteFinished = NO;
		}
		done = [self revertToContentsOfURL: [self fileURL] ofType: [self fileType] error: outError];
		if (done && date)
			[self setFileModificationDate: date];
	} @finally {
		sourceReloadData = nil;
		sourceReloadFingerprint = nil;
		_forcedReadEncoding = 0;
	}
	[self encodingDidChange];
	return done;
}

- (NSStringEncoding) encoding
{
     return _encoding;
}

- (NSStringEncoding) currentDocumentEncoding
{
    return _encoding;
}

- (NSStringEncoding) temporaryEncoding
{
    return _tempencoding;
}

// Line endings of a file before they are converted to LF: 0 when all are LF or the user
// asked not to be told again for this file, 1 for CRLF, 2 for CR, 3 for a mixture.
static const char *TSLineEndingNoticeAttribute = "org.texshop.line-ending-notice-off";

- (NSInteger)lineEndingNoticeForText: (NSString *)text URL: (NSURL *)url
{
	NSUInteger length = text.length, lf = 0, crlf = 0, cr = 0;
	for (NSUInteger i = 0; i < length; i++) {
		unichar c = [text characterAtIndex: i];
		if (c == '\r') {
			if (i + 1 < length && [text characterAtIndex: i + 1] == '\n') { crlf++; i++; }
			else cr++;
		} else if (c == '\n')
			lf++;
	}
	if (crlf == 0 && cr == 0)
		return 0;
	if (url.isFileURL && getxattr(url.fileSystemRepresentation, TSLineEndingNoticeAttribute, NULL, 0, 0, 0) >= 0)
		return 0;
	if ((lf > 0) + (crlf > 0) + (cr > 0) > 1)
		return 3;
	return crlf ? 1 : 2;
}

- (void)tryLineEndingNotice: (NSWindow *)theWindow
{
	NSInteger notice = _lineEndingNotice;
	_lineEndingNotice = 0;
	if (! notice || ! theWindow)
		return;
	NSAlert *alert = [[NSAlert alloc] init];
	if (notice == 3)
		alert.messageText = NSLocalizedString(@"This document mixes different line endings.", @"Line ending notice: mixed");
	else if (notice == 1)
		alert.messageText = NSLocalizedString(@"This document uses Windows line endings (CRLF).", @"Line ending notice: CRLF");
	else
		alert.messageText = NSLocalizedString(@"This document uses classic Mac line endings (CR).", @"Line ending notice: CR");
	alert.informativeText = NSLocalizedString(@"TeXShop changed all line endings to LF. When you save the document, the file will have LF line endings.", @"Line ending notice: explanation");
	alert.showsSuppressionButton = YES;
	alert.suppressionButton.title = NSLocalizedString(@"Don\u2019t show again for this document", @"Line ending notice: suppression check box");
	NSURL *url = self.fileURL;
	[alert beginSheetModalForWindow: theWindow completionHandler: ^(NSModalResponse response) {
		if (alert.suppressionButton.state == NSControlStateValueOn && url.isFileURL)
			setxattr(url.fileSystemRepresentation, TSLineEndingNoticeAttribute, "1", 1, 0, 0);
	}];
}

// The window that shows the source on screen, where the notices about the opened file go: the
// combined window when the source is in it, otherwise the source window. Nil while it is not
// on screen or shows another sheet; the notices then wait.
- (NSWindow *)windowForOpeningNotices
{
	NSWindow *window = useFullSplitWindow ? fullSplitWindow : textWindow;
	return (window.isVisible && ! window.attachedSheet) ? window : nil;
}

- (void)tryOpeningNotices
{
	[self tryBadEncodingDialog: nil];
}

- (void)tryOpeningNoticesLater
{
	[NSObject cancelPreviousPerformRequestsWithTarget: self selector: @selector(tryOpeningNotices) object: nil];
	[self performSelector: @selector(tryOpeningNotices) withObject: nil afterDelay: 0.5];
}

// The window passed in is the one that asks; the notices go to windowForOpeningNotices.
- (void)tryBadEncodingDialog: (NSWindow *)theWindow
{
	if (! showBadEncodingDialog && ! _lineEndingNotice)
		return;
	NSWindow *window = [self windowForOpeningNotices];
	if (! window) {
		// Wait for the window while it is coming on screen (or, without a limit, while it
		// shows another sheet), for at most ten seconds otherwise.
		NSWindow *shown = useFullSplitWindow ? fullSplitWindow : textWindow;
		if ((shown.isVisible && shown.attachedSheet) || _openingNoticeAttempts++ < 20)
			[self tryOpeningNoticesLater];
		return;
	}
	_openingNoticeAttempts = 0;
	if (showBadEncodingDialog) {
		NSString *theEncoding = [[TSEncodingSupport sharedInstance] localizedNameForStringEncoding: _badEncoding];
		// The file is read again in another encoding with Reinterpret, from the encoding in the status bar (Issue #90).
		NSString *format = TSSourceStatusBar.shown ?
			NSLocalizedString(@"The file could not be opened with %@ encoding because it was not saved with that encoding. To read it again in another encoding, choose the encoding in the status bar and click “Reinterpret”.",
							  @"sheet after a file was read in Latin 9; %@ is the encoding that could not read it") :
			NSLocalizedString(@"The file could not be opened with %@ encoding because it was not saved with that encoding. To read it again in another encoding, choose the encoding in the status bar and click “Reinterpret”. You can show the status bar with Source > Show Status Bar.",
							  @"sheet after a file was read in Latin 9 while the status bar is hidden; %@ is the encoding that could not read it");
		NSString *message = [NSString stringWithFormat: format, theEncoding];
		NSBeginAlertSheet(NSLocalizedString(@"This file was opened with IsoLatin9 encoding.", @"This file was opened with IsoLatin9 encoding."),
						  nil, nil, nil, window, nil, nil, nil, nil, @"%@", message);
		showBadEncodingDialog = FALSE;
		// A line ending notice follows when this sheet is closed.
		if (_lineEndingNotice)
			[self tryOpeningNoticesLater];
	}
	else
		[self tryLineEndingNotice: window];

}


#pragma mark -


- (void)configureTypesetButton
{
	NSFileManager   *fm;
	NSString        *basePath, *path, *title;
    NSArray         *fileList, *sortedList;
	BOOL            isDirectory;
	NSUInteger        i;

	fm       = [NSFileManager defaultManager];
	basePath = [EnginePath stringByStandardizingPath];
	fileList = [fm contentsOfDirectoryAtPath: basePath error:NULL];
    
    
    sortedList = [fileList sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    
 //   [programButton addItemWithTitle: @"---"];
 //   [sprogramButton addItemWithTitle: @"---"];
 //   [programButtonEE addItemWithTitle: @"---"];
    
    
    
    
	for (i=0; i < [sortedList count]; i++) {
		title = [sortedList objectAtIndex: i];
		path  = [basePath stringByAppendingPathComponent: title];
		if ([fm fileExistsAtPath:path isDirectory: &isDirectory]) {
			if (!isDirectory && ( [ [[title pathExtension] lowercaseString] isEqualToString: @"engine"] )) {
				title = [title stringByDeletingPathExtension];
				[programButton addItemWithTitle: title];
                [sprogramButton addItemWithTitle: title];
				[programButtonEE addItemWithTitle: title];
			}
		}
	}
}

// forsplit

- (void) setTextView: (id)aView
{
	NSRange		theRange;
	BOOL		otherHalf = (aView != textView);
 	textView = aView;
	// The status bar follows the part being typed in.
	[self.sourceStatusBar selectionDidChange];
	if (textView == textView1) {
		theRange = [textView2 selectedRange];
		theRange.length = 0;
		[textView2 setSelectedRange: theRange];
	} else {
		theRange = [textView1 selectedRange];
		theRange.length = 0;
		[textView1 setSelectedRange: theRange];
	}
	// Typing moves to the other half of a split window: braces follow its selection
	// from here on, and the highlight of the other half ends.
	if (otherHalf) {
		lastCursorLocation = [textView selectedRange].location;
		[self matchBracesForSelectionInTextView:nil];
	}
	[self showActivePart];
	[self invalidateRestorableState];
}

- (void) splitPreviewWindow: sender
{
	[self.pdfKitWindow splitPdfKitWindow: sender];
    //[self.pdfKitWindow applyDarkModeInversionFilter: sender];
    //[self.pdfKitWindow.MyPdfKitView applyDarkModeInversionFilter: sender];
}


- (BOOL) isSplit
{
    return windowIsSplit;
}

// The two parts of the split source are side by side.
- (BOOL) isSplitSideBySide
{
    return windowIsSplit && [splitView isVertical];
}

- (void) splitWindow: sender
{
    BOOL vertical = ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;
    // A customized shortcut must retain the orientation of its menu command.
    if ([sender isKindOfClass:[NSMenuItem class]] &&
        [[sender identifier] hasPrefix:@"TSShortcut.splitWindow:."])
        vertical = [[sender identifier] isEqualToString:@"TSShortcut.splitWindow:.vertical"];
    [self splitSourceSideBySide: vertical];
}

// Split Window in the source: splits it, side by side or one part above the other, or ends the split.
- (void) splitSourceSideBySide: (BOOL)vertical
{
	NSSize		newSize;
	NSRect		theFrame;
	NSRange		selectedRange;

    [splitView setVertical:vertical];
    
     
	selectedRange = [textView selectedRange];
	newSize.width = 100;
	newSize.height = 100;
	if (windowIsSplit) {
//		[scrollView2 retain];	// FIXME: THis retain doesn't seem necessary and cause a leak, I believe...
		[scrollView2 removeFromSuperview];
		windowIsSplit = NO;
		textView = textView1;
		[textView scrollRangeToVisible: selectedRange];
		[textView setSelectedRange: selectedRange];
        if (useFullSplitWindow)
            [fullSplitWindow display];
        else
            [textWindow display];
	} else {
		theFrame = [scrollView frame];
		newSize.width = theFrame.size.width;
		newSize.height = 100;
        /*
        newSize.width = 100;
        newSize.height = theFrame.size.height;
        [splitView setVertical:YES];
        */
		[scrollView setFrameSize:newSize];
		[scrollView2 setFrameSize:newSize];
		[splitView addSubview: scrollView2];
		[splitView adjustSubviews];
		// After a part was dragged away, the parts come back as they were before the drag.
		NSArray<NSNumber *> *lengths = self.sourceSplitLengthsBeforeFold;
		if (lengths.count == 2 && self.sourceSplitFoldedSideBySide == [splitView isVertical])
			TSDocumentWindowSplitInShares(splitView, lengths[0].doubleValue, lengths[1].doubleValue);
		else
			TSDocumentWindowSplitEvenly(splitView);
		self.sourceSplitLengthsBeforeFold = nil;
		[textView1 scrollRangeToVisible: selectedRange];
		[textView2 scrollRangeToVisible: selectedRange];
		selectedRange.length = 0;
		[textView2 setSelectedRange: selectedRange];

		windowIsSplit = YES;
		textView = textView1;
        [self removeCurrentLineColor:textView2];
	}
	[self.sourceStatusBar selectionDidChange];
    [self showActivePart];
    TSSplitToggleItemsFollowSplit();
    [self invalidateRestorableState];
}

// The length of a part of the split source that shows the text, along the split.
static CGFloat TSSourcePartSeenLength(NSScrollView *part, BOOL sideBySide)
{
    NSClipView *clip = part.contentView;
    NSEdgeInsets insets = clip.contentInsets;
    if (sideBySide)
        return MAX(0, NSWidth(clip.frame) - insets.left - insets.right);
    return MAX(0, NSHeight(clip.frame) - insets.top - insets.bottom);
}

// Swap Views in the source. In a split source the two parts change places. Each part goes to the other
// place as it is, with the text at its top, its selection and the size that can be seen of it, and the
// keyboard and the current line stay in it, so typing goes on where it was. Its width along the text does
// not change, so its text is not laid out again. Swapping again gives back the first arrangement.
- (void) switchSplitViews: (id)sender
{
    // A source that is not split: it changes between two views (TSSourceOtherView.h).
    if (! windowIsSplit) {
        if (scrollView.window == nil || textView1.enclosingScrollView != scrollView)
            return;
        if (self.sourceOtherView == nil)
            self.sourceOtherView = [TSSourceOtherView new];
        [self.sourceOtherView switchTextView: textView1];
        [self.sourceStatusBar selectionDidChange];
        return;
    }
    if (scrollView.superview != splitView || scrollView2.superview != splitView || splitView.subviews.count != 2)
        return;
    NSScrollView *first = (NSScrollView *)splitView.subviews[0], *second = (NSScrollView *)splitView.subviews[1];
    NSTextView *firstText = first == scrollView ? textView1 : textView2, *secondText = first == scrollView ? textView2 : textView1;

    CGFloat firstOffset = 0, secondOffset = 0;
    NSUInteger firstTop = [TSPreviewSplitDivider topCharacterOfTextView: firstText offset: &firstOffset];
    NSUInteger secondTop = [TSPreviewSplitDivider topCharacterOfTextView: secondText offset: &secondOffset];
    CGFloat firstLeft = TSSourcePartSeenLeft(first), secondLeft = TSSourcePartSeenLeft(second);

    // The part that comes first gets, inside its frame and its insets, the length that can be seen of
    // it now; what the first place does not show of a part, as the band under the toolbar over parts
    // one above the other, stays with that place.
    BOOL sideBySide = splitView.isVertical;
    CGFloat firstFrame = sideBySide ? NSWidth(first.frame) : NSHeight(first.frame);
    CGFloat firstSeen = TSSourcePartSeenLength(first, sideBySide), secondSeen = TSSourcePartSeenLength(second, sideBySide);
    CGFloat start = sideBySide ? NSMinX(splitView.bounds) : NSMinY(splitView.bounds);
    // AppKit reorders the parts without taking them out of the window, so the keyboard stays where it is.
    [splitView setSubviews: @[second, first]];
    [splitView adjustSubviews];
    [splitView setPosition: start + secondSeen + (firstFrame - firstSeen) ofDividerAtIndex: 0];
    [splitView layoutSubtreeIfNeeded];

    // The insets of a part change with its place, as the band under the toolbar and the rounded corners
    // of the window: each shows again the text at its top and at its left.
    [TSPreviewSplitDivider scrollTextView: firstText toCharacter: firstTop offset: firstOffset];
    [TSPreviewSplitDivider scrollTextView: secondText toCharacter: secondTop offset: secondOffset];
    TSSourcePartScrollToSeenLeft(first, firstLeft);
    TSSourcePartScrollToSeenLeft(second, secondLeft);

    [self.sourceStatusBar selectionDidChange];
    [self invalidateRestorableState];
}

// A part of the split source was dragged away and let go there: it folds into the other part, and
// the source is no longer split, as after Split Window. The text that part showed stays where it is,
// with its selection.
- (void) sourceSplitPartFolded: (NSView *)part lengthsBefore: (NSArray<NSNumber *> *)lengths
{
    if (! windowIsSplit || (part != scrollView && part != scrollView2))
        return;
    // Split again, the parts come back as they were before the drag.
    self.sourceSplitLengthsBeforeFold = lengths.count == 2 ? lengths : nil;
    self.sourceSplitFoldedSideBySide = [splitView isVertical];
    NSTextView *kept = part == scrollView ? textView2 : textView1;
    BOOL hadKeyboard = [[textView1 window] firstResponder] == textView1 || [[textView2 window] firstResponder] == textView2;
    NSRange selectedRange = [kept selectedRange];
    // The first character at the top of the part that stays, where it can be read, and how far below
    // the top of its line that top is.
    CGFloat topOffset = 0;
    NSUInteger topIndex = [TSPreviewSplitDivider topCharacterOfTextView: kept offset: &topOffset];
    [scrollView2 removeFromSuperview];
    windowIsSplit = NO;
    textView = textView1;
    [splitView adjustSubviews];
    [textView1 setSelectedRange: selectedRange];
    [TSPreviewSplitDivider scrollTextView: textView1 toCharacter: topIndex offset: topOffset];
    if (hadKeyboard)
        [[textView1 window] makeFirstResponder: textView1];
    [self.sourceStatusBar selectionDidChange];
    [self showActivePart];
    TSSplitToggleItemsFollowSplit();
    [self invalidateRestorableState];
}

- (void)registerForNotifications
/*" This method registers all notifications that are necessary to work properly together with the other AppKit and TeXShop objects.
"*/
{
	// FIXME/TODO: A lot of these notifcations may become obsolete (or at least can be replaced by a better mechanism)
	// once we fix TSDocument to properly use multiple NSWindowController instances, one for each window associated
	// with the document.

	// register to learn when the document window becomes main so we can fix the Typeset script

	[[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(newMainWindow:)
		name:NSWindowDidBecomeMainNotification object:nil];
 //   [[NSNotificationCenter defaultCenter] addObserver: self selector:@selector(willTerminate:)
 //                                                name:NSApplicationWillTerminateNotification object:nil];


    
    
    // register for notifications when the document window becomes key so we can remember which window was
    // the frontmost. This is needed for the preferences.

   
if ( ! skipTextWindow) {
   // [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateLabelsAndTagsAtClick:) name:NSPopUpButtonWillPopUpNotification object:nil];
    // The Tags and Labels menus of the toolbars are filled each time they open: from the
    // toolbar item, from the item's label when the toolbar shows text only, and from the
    // overflow menu. AppKit asks the menu's delegate before showing it in each case.
    [[tags menu] setDelegate: self];
    [[stags menu] setDelegate: self];
    [[labels menu] setDelegate: self];
    [[slabels menu] setDelegate: self];
    
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:textWindow];
	[[TSLaTeXPanelController sharedInstance] observeSourceWindow:textWindow];
	[[TSLaTeXPanelController sharedInstance] observeSourceWindow:fullSplitWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSMatrixPanelController sharedInstance] selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:textWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(documentWindowWillClose:) name:NSWindowWillCloseNotification object:textWindow];
    
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(textSplitWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:fullSplitWindow];
	// The panels hidden for a separate Preview window come back with the single window as they do with the source window.
	[[NSNotificationCenter defaultCenter] addObserver:[TSMatrixPanelController sharedInstance] selector:@selector(textWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:fullSplitWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(documentSplitWindowWillClose:) name:NSWindowWillCloseNotification object:fullSplitWindow];
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(documentSplitWindowDidResignKey:) name:NSWindowDidResignKeyNotification object:fullSplitWindow];
    
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(HtmlWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:self.htmlWindow];
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(HtmlWindowWillClose:) name:NSWindowWillCloseNotification object:self.htmlWindow];
    [[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(HtmlWindowDidResignKey:) name:NSWindowDidResignKeyNotification object:self.htmlWindow];
    
// added by mitsu --(J+) check mark in "Typeset" menu
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(documentWindowDidResignKey:) name:NSWindowDidResignKeyNotification object:textWindow];
}
// end addition


	// A part of the Preview that gets another PDF drops the annotation text being edited for it.
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(annotationViewDocumentChanged:) name:PDFViewDocumentChangedNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(annotationNoteStyleChanged:) name:NoteFontChangedNotification object:nil];

	// register for notifications when the pdf window becomes key so we can remember which window was the frontmost.
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(pdfWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:self.pdfKitWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSLaTeXPanelController sharedInstance] selector:@selector(pdfWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:self.pdfKitWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSMatrixPanelController sharedInstance] selector:@selector(pdfWindowDidBecomeKey:) name:NSWindowDidBecomeKeyNotification object:self.pdfKitWindow];
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(pdfWindowWillClose:) name:NSWindowWillCloseNotification object:self.pdfKitWindow];
// added by mitsu --(J+) check mark in "Typeset" menu
	[[NSNotificationCenter defaultCenter] addObserver:[TSWindowManager sharedInstance] selector:@selector(pdfWindowDidResignKey:) name:NSWindowDidResignKeyNotification object:self.pdfKitWindow];
// end addition


	// register for notification when the document font changes in preference
    
if ( ! skipTextWindow)
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setDocumentFontBoth:) name:DocumentFontChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(findInterfacePreferencesChanged:) name:TSFindMethodChangedNotification object:nil];
	
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setConsoleFontFromPreferences:) name:ConsoleFontChangedNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateConsoleAbortTrash:) name:ConsoleAbortTrashChangedNotification object:nil];
	
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setConsoleBackgroundColorFromPreferences:) name:ConsoleBackgroundColorChangedNotification object:nil];
	
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setConsoleForegroundColorFromPreferences:) name:ConsoleForegroundColorChangedNotification object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setPreviewBackgroundColorFromPreferences:) name:PreviewBackgroundColorChangedNotification object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changeColorsFromNotification:)
          name:SourceColorChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeTitleChanged:)
          name:TSThemeTitleChangedNotification object:nil];
	


if ( ! skipTextWindow) {
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setBackgroundColorBoth:) name:SourceBackgroundColorChangedNotification object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setTextColorBoth:) name:SourceTextColorChangedNotification object:nil];
	



	
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(setCommandCompletionChar:) name:CommandCompletionCharNotification object:nil]; 

	// register for notification when the syntax coloring changes in preferences
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reColor:) name:DocumentSyntaxColorNotification object:nil];

	// register for notification when auto completion changes in preferences
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changePrefAutoComplete:) name:DocumentAutoCompleteNotification object:nil];
	
	// register for notification when bibdesk completion changes in preferences
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changePrefBibDeskComplete:) name:DocumentBibDeskCompleteNotification object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(doCompletion:)
                                                 name:@"completionpanel" object:nil];
    
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(doMatrix:)
												 name:@"matrixpanel" object:nil]; // Matrix addition by Jonas
    
    // added by mitsu --(D) reset tags when the encoding is switched
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(resetTagsMenu:)
                                                 name:@"ResetTagsMenuNotification" object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(resetTagsMenu:)
                                                 name:@"NSUndoManagerDidRedoChangeNotification" object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(resetTagsMenu:)
                                                 name:@"NSUndoManagerDidUndoChangeNotification" object:nil];
    
	// Register for notifcations when the text view(s) get scrolled, so that syntax highlighting can be updated.
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(viewBoundsDidChange:)
												 name:NSViewBoundsDidChangeNotification
											   object:[scrollView contentView]];
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(viewBoundsDidChange:)
												 name:NSViewBoundsDidChangeNotification
											   object:[scrollView2 contentView]];
	// The place of each part of the source and the divider between them are kept for the next launch (#71).
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(sourceStateChanged:)
												 name:NSViewBoundsDidChangeNotification
											   object:[scrollView contentView]];
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(sourceStateChanged:)
												 name:NSViewBoundsDidChangeNotification
											   object:[scrollView2 contentView]];
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(sourceStateChanged:)
												 name:NSSplitViewDidResizeSubviewsNotification
											   object:splitView];
    
	// Register for resizing
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(viewFrameDidChange:)
												 name:NSViewFrameDidChangeNotification
											   object:textView1];
	[[NSNotificationCenter defaultCenter] addObserver:self
											 selector:@selector(viewFrameDidChange:)
												 name:NSViewFrameDidChangeNotification
											   object:textView2];

}
	// externalEditChange
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(externalEditorChange:) name:ExternalEditorNotification object:nil];

	// notifications for pdftex and pdflatex
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(checkATaskStatus:)
		name:NSTaskDidTerminateNotification object:nil];
    
    // notification for scrap
	// [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(checkScrapTaskStatus:)
    //                                              name:NSTaskDidTerminateNotification object:nil];
		
//	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(writeTexOutput:)
//		name:NSFileHandleReadCompletionNotification object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(writeTexOutput:)
             name:NSFileHandleDataAvailableNotification object:nil];


	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(resetMacroButton:)
		name:@"ResetMacroButtonNotification" object:nil];


// end addition

}

// added by Terada (- (void)repositionWindow:(NSWindow*)targetWindow activeWindow:(NSWindow*)activeWindow )
// this was the original version, modified for 2.40 slightly
/*
- (void)repositionWindow:(NSWindow*)targetWindow activeWindow:(NSWindow*)activeWindow
{
	if(!activeWindow || ![activeWindow respondsToSelector:@selector(frame)]) return;
	NSRect activeWindowFrame = [activeWindow frame];
	NSRect newFrame;
	NSScreen *screen = [NSScreen mainScreen];
	if(NSMinY(activeWindowFrame) + NSHeight([screen visibleFrame]) - NSHeight([screen frame]) + 20 < 0){
		newFrame = NSMakeRect(NSMinX(activeWindowFrame) + 20, NSHeight([screen frame]), NSWidth(activeWindowFrame), NSHeight(activeWindowFrame));
	}else{
		newFrame = NSMakeRect(NSMinX(activeWindowFrame) + 20, NSMinY(activeWindowFrame) + 20, NSWidth(activeWindowFrame), NSHeight(activeWindowFrame) - 40);
	}
		
	[targetWindow setFrame:newFrame display:YES];
}
*/

// added by Terada (- (void)repositionWindow:(NSWindow*)targetWindow activeWindow:(NSWindow*)activeWindow )
- (void)repositionWindow:(NSWindow*)targetWindow activeWindow:(NSWindow*)activeWindow
{
	if(!activeWindow || ![activeWindow respondsToSelector:@selector(frame)]) return;
	NSRect activeWindowFrame = [activeWindow frame];
	NSScreen *screen = [NSScreen mainScreen];
	CGFloat minX = 20 + ((NSMinX(activeWindowFrame) + NSWidth(activeWindowFrame) + 20 > NSWidth([screen frame])) ? 0 : NSMinX(activeWindowFrame));
	CGFloat minY, height;
	if(NSMinY(activeWindowFrame) + NSHeight([screen visibleFrame]) - NSHeight([screen frame]) + 20 < 0) {
		minY = NSHeight([screen frame]);
		height = NSHeight(activeWindowFrame);
	}else {
		minY = NSMinY(activeWindowFrame) + 20;
		height = NSHeight(activeWindowFrame) - 40;
	}
	NSRect newFrame = NSMakeRect(minX, minY, NSWidth(activeWindowFrame), height);
	[targetWindow setFrame:newFrame display:YES];
}


// Offsets a new preview window from the frontmost open preview, if any.
- (void)cascadePdfKitWindowFromFrontPreview
{
    // Window numbers come front to back.
    for (NSNumber *number in [NSWindow windowNumbersWithOptions:0]) {
        NSWindow *aWindow = [NSApp windowWithWindowNumber:number.integerValue];
        if ([aWindow isKindOfClass:[TSPreviewWindow class]] && aWindow != self.pdfKitWindow) {
            [self repositionWindow:self.pdfKitWindow activeWindow:aWindow];
            break;
        }
    }
}

- (void)setupFromPreferencesUsingWindowController:(NSWindowController *)windowController
/*" This method reads the NSUserDefaults and restores the settings before the document will actually be displayed.
"*/
{
    NSScreen *mainScreen;
    NSRect   mainRect;
    float    floatValue, x, y, temp, LargeArea, LargePDFArea, SmallArea, SmallPDFArea, MainDisplayArea;
    NSString *docWindowString, *pdfWindowString, *portableDocWindowString, *portablePDFWindowString, *htmlWindowString;
    
    if ( HtmlWindowPosFixed == [SUD integerForKey:HtmlWindowPosModeKey] ) {
        htmlWindowString = [SUD stringForKey:HtmlWindowFixedPosKey];
        if (htmlWindowString) {
            NSScanner *htmlWindow = [NSScanner scannerWithString: htmlWindowString];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            [htmlWindow scanFloat: &floatValue];
            }
      }

    
   
    if ( DocumentWindowPosFixed == [SUD integerForKey:DocumentWindowPosModeKey] ) {
        docWindowString = [SUD stringForKey:DocumentWindowFixedPosKey];
        if (docWindowString) {
            NSScanner *docWindow = [NSScanner scannerWithString: docWindowString];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            [docWindow scanFloat: &floatValue];
            x = floatValue;
            [docWindow scanFloat: &floatValue];
            y = floatValue;
            LargeArea = x * y;
            }
        else
            LargeArea = 0;
        
        portableDocWindowString = [SUD stringForKey:PortableDocumentWindowFixedPosKey];
        if (portableDocWindowString) {
            NSScanner *portableDocWindow = [NSScanner scannerWithString: portableDocWindowString];
            [portableDocWindow scanFloat: &floatValue]; // origin.x for source
            [portableDocWindow scanFloat: &floatValue]; // origin.y for source
            [portableDocWindow scanFloat: &floatValue]; // size.width for source
            [portableDocWindow scanFloat: &floatValue]; // size.height for source
            [portableDocWindow scanFloat: &floatValue]; // origin.x for window where data defined
            [portableDocWindow scanFloat: &floatValue]; // origin.y for window where data defined
            [portableDocWindow scanFloat: &floatValue]; // size.width for window where data defined
            x = floatValue;
            [portableDocWindow scanFloat: &floatValue]; // size.height for window where data defined
            y = floatValue;
            SmallArea = x * y;
            if ((x < 800) || (y < 600))
                SmallArea = 0;
            }
        else   SmallArea = 0;
    }
                                    
    if ( PdfWindowPosFixed == [SUD integerForKey:PdfWindowPosModeKey] ) {
        pdfWindowString = [SUD stringForKey:PdfWindowFixedPosKey];
        if (pdfWindowString) {
            NSScanner *PDFWindow = [NSScanner scannerWithString: pdfWindowString];
            [PDFWindow scanFloat: &floatValue]; // origin.x for pdf
            [PDFWindow scanFloat: &floatValue]; // origin.y for pdf
            [PDFWindow scanFloat: &floatValue]; // size.width for pdf
            [PDFWindow scanFloat: &floatValue]; // size.height for pdf
            [PDFWindow scanFloat: &floatValue]; // origin.x for window where pdf defined
            [PDFWindow scanFloat: &floatValue]; // origin.y for window where pdf defined
            [PDFWindow scanFloat: &floatValue]; // size.width for window where pdf defined
                x = floatValue;
            [PDFWindow scanFloat: &floatValue]; // size.height for window where pdf defined
                y = floatValue;
            LargePDFArea = x * y;
            }
        else
            LargePDFArea = 0;
        
        portablePDFWindowString = [SUD stringForKey:PortablePdfWindowFixedPosKey];
        if (portablePDFWindowString) {
            NSScanner *portablePDFWindow = [NSScanner scannerWithString: portablePDFWindowString];
            [portablePDFWindow scanFloat: &floatValue]; // origin.x for pdf
            [portablePDFWindow scanFloat: &floatValue]; // origin.y for pdf
            [portablePDFWindow scanFloat: &floatValue]; // size.width for pdf
            [portablePDFWindow scanFloat: &floatValue]; // size.height for pdf
            [portablePDFWindow scanFloat: &floatValue]; // origin.x for window where pdf defined
            [portablePDFWindow scanFloat: &floatValue]; // origin.y for window where pdf defined
            [portablePDFWindow scanFloat: &floatValue]; // size.width for window where pdf defined
                x = floatValue;
            [portablePDFWindow scanFloat: &floatValue]; // size.height for window where pdf defined
                y = floatValue;
            SmallPDFArea = x * y;
            if ((x < 800) || (y < 600))
                SmallPDFArea = 0;
            }
        else
            SmallPDFArea = 0;
        }
            

    mainScreen = [NSScreen mainScreen];
    mainRect = [mainScreen frame];
    MainDisplayArea = mainRect.size.width * mainRect.size.height;
    
    
    // inhibit ordering of windows by windowController.
    [windowController setShouldCascadeWindows:NO];
    
    
    
    // restore window position for the html window
    NSWindow *activeHTMLWindow;
    
    // strangely, the "setFrameFromString" below causes a long delay is the file type is "pdf" but not for "tiff" or other types!
    if (! [[[[self fileURL] path] pathExtension] isEqualToString: @"html"])
        switch ([SUD integerForKey:HtmlWindowPosModeKey])
        {
            case HtmlWindowPosSave:
                [_htmlWindow setFrameAutosaveName:HtmlWindowNameKey];
                // added by Terada (from this line)
                activeHTMLWindow = [[TSWindowManager sharedInstance] activeHTMLWindow];
                if(activeHTMLWindow){
                    [self repositionWindow:_htmlWindow activeWindow:activeHTMLWindow];
                }
                // added by Terada (until this line)
                break;


            case HtmlWindowPosFixed:
                  
                [_htmlWindow setFrameFromString:[SUD stringForKey:HtmlWindowFixedPosKey]];
               
               break;
            
         }

    
    
    
    
    
    
    
    
    

    // restore window position for the document window
    NSWindow *activeTextWindow;
    
    // strangely, the "setFrameFromString" below causes a long delay is the file type is "pdf" but not for "tiff" or other types!
    // The document's kind is not known yet here: an Illustrator file is told by what was read.
    if (! [[[[[self fileURL] path] pathExtension] lowercaseString] isEqualToString: @"pdf"] && ! [self isIllustratorPreview])
        switch ([SUD integerForKey:DocumentWindowPosModeKey])
        {
            case DocumentWindowPosSave:
                // The frame of the nib is too narrow for the toolbar: a first window takes one of its own (#115).
                if (! TSHasSavedFrame(DocumentWindowNameKey) && NSScreen.mainScreen != nil)
                    TSWindowGiveFirstFrame(textWindow, TSFirstSourceFrame(NSScreen.mainScreen.visibleFrame));
                [textWindow setFrameAutosaveName:DocumentWindowNameKey];
                // added by Terada (from this line)
                activeTextWindow = [[TSWindowManager sharedInstance] activeTextWindow];
                if(activeTextWindow){
                    [self repositionWindow:textWindow activeWindow:activeTextWindow];
                }
                // added by Terada (until this line)
                break;


            case DocumentWindowPosFixed:
             //   NSLog(@"Main");
             //   NSLog([SUD stringForKey:DocumentWindowFixedPosKey]);
             //   NSLog([SUD stringForKey:PdfWindowFixedPosKey]);
             //   NSLog(@"Portable");
             //   NSLog([SUD stringForKey:PortableDocumentWindowFixedPosKey]);
             //   NSLog([SUD stringForKey:PortablePdfWindowFixedPosKey]);
                
                if (LargeArea < SmallArea) {
                    temp = LargeArea;
                    LargeArea = SmallArea;
                    SmallArea = temp;
                }
               
               if ((SmallArea < 10) || (MainDisplayArea > (LargeArea + SmallArea) / 2))
                   TSWindowTakeSavedFrame(textWindow, DocumentWindowFixedPosKey);
               else
                    TSWindowTakeSavedFrame(textWindow, PortableDocumentWindowFixedPosKey);
               break;
            
            /*
            case DocumentWindowPosFixed:
                [textWindow setFrameFromString:[SUD stringForKey:DocumentWindowFixedPosKey]];
                break;
            */
        }
    
    // restore window position for the pdf window
    switch ([SUD integerForKey:PdfWindowPosModeKey])
    {
        case PdfWindowPosSave:
            [pdfWindow setFrameAutosaveName:PdfWindowNameKey];
            // Beside the first source window (#115).
            if (! TSHasSavedFrame(PdfKitWindowNameKey) && NSScreen.mainScreen != nil)
                TSWindowGiveFirstFrame(self.pdfKitWindow, TSFirstPreviewFrame(NSScreen.mainScreen.visibleFrame));
            [self.pdfKitWindow setFrameAutosaveName:PdfKitWindowNameKey];
            [self cascadePdfKitWindowFromFrontPreview];
            break;


        case PdfWindowPosFixed:
            if (LargePDFArea < SmallPDFArea) {
                temp = LargePDFArea;
                LargePDFArea = SmallPDFArea;
                SmallPDFArea = temp;
            }
           
            if ((SmallPDFArea < 10) || (MainDisplayArea > (LargePDFArea + SmallPDFArea) / 2)) {
                TSWindowTakeSavedFrame(pdfWindow, PdfWindowFixedPosKey);
                TSWindowTakeSavedFrame(self.pdfKitWindow, PdfWindowFixedPosKey);
                }
            else {
                TSWindowTakeSavedFrame(pdfWindow, PortablePdfWindowFixedPosKey);
                TSWindowTakeSavedFrame(self.pdfKitWindow, PortablePdfWindowFixedPosKey);
                }
            // Several previews at the fixed position would hide one another completely.
            [self cascadePdfKitWindowFromFrontPreview];
/*
        case PdfWindowPosFixed:
            [pdfWindow setFrameFromString:[SUD stringForKey:PdfWindowFixedPosKey]];
            [self.pdfKitWindow setFrameFromString:[SUD stringForKey:PortablePdfWindowFixedPosKey]];
*/
            
        }


/*
    // setup the popUp with all of our template names
    [popupButton addItemsWithTitles:[[TSPreferences sharedInstance] allTemplateNames]];
*/

    // FIXME/TODO: Unify the following code snippet with makeMenuFromDirectory:

    // new template menu (by S. Zenitani, Jan 31, 2003)
    NSFileManager *fm;
    NSString      *basePath, *path, *title;
    NSArray       *fileListOld, *fileList;
    id       newItem;
    NSMenu       *submenu;
    BOOL       isDirectory;
    NSUInteger i;
    NSUInteger lv = 3;

    fm       = [ NSFileManager defaultManager ];
    basePath = [ TexTemplatePath stringByStandardizingPath ];
    fileListOld = [ fm contentsOfDirectoryAtPath: basePath error:NULL];
    fileList = [fileListOld sortedArrayUsingFunction: strSort context: NULL ];

    for (i = 0; i < [fileList count]; i++) {
        title = [ fileList objectAtIndex: i ];
        path  = [ basePath stringByAppendingPathComponent: title ];
        if ([fm fileExistsAtPath:path isDirectory: &isDirectory]) {
            if (isDirectory ){
                [popupButton addItemWithTitle: @""];
                [spopupButton addItemWithTitle: @""];
               newItem = [popupButton lastItem];
                [newItem setTitle: title];
                submenu = [[NSMenu alloc] init];
                [self makeMenuFromDirectory: submenu basePath: path
                                     action: @selector(doTemplate:) level: lv];
                [newItem setSubmenu: submenu];
                newItem = [spopupButton lastItem];
                [newItem setTitle: title];
                submenu = [[NSMenu alloc] init];
                [self makeMenuFromDirectory: submenu basePath: path
                                     action: @selector(doTemplate:) level: lv];
                [newItem setSubmenu: submenu];
            } else if (
                       ([ [[title pathExtension] lowercaseString] isEqualToString: @"tex"])
                       ||
                       ([ [[title pathExtension] lowercaseString] isEqualToString: @"typ"])
                       )
                {
                title = [title stringByDeletingPathExtension];
                [popupButton addItemWithTitle: @""];
                [spopupButton addItemWithTitle: @""];
                newItem = [popupButton lastItem];
                [newItem setTitle: title];
                [newItem setAction: @selector(doTemplate:)];
                [newItem setTarget: self];
                [newItem setRepresentedObject: path];
                newItem = [spopupButton lastItem];
                [newItem setTitle: title];
                [newItem setAction: @selector(doTemplate:)];
                [newItem setTarget: self];
                [newItem setRepresentedObject: path];
            }
        }
    }
    // end of addition
}

- (void) makeMenuFromDirectory: (NSMenu *)menu basePath: (NSString *)basePath action:(SEL)action level:(NSUInteger)level;
/* build a submenu from the specified directory (by S. Zenitani, Jan 31, 2003) */
{
	NSFileManager *fm;
	NSArray       *fileListOld, *fileList;
	NSString      *path, *title;
	id 	  newItem;
	NSMenu 	  *submenu;
	BOOL	   isDirectory;
	NSUInteger i;

	level--;
	fm       = [ NSFileManager defaultManager ];
	fileListOld = [ fm contentsOfDirectoryAtPath: basePath error:NULL];
    fileList = [fileListOld sortedArrayUsingFunction: strSort context: NULL ];

	for (i = 0; i < [fileList count]; i++) {
		title = [ fileList objectAtIndex: i ];
		path  = [ basePath stringByAppendingPathComponent: title ];
		if ([fm fileExistsAtPath:path isDirectory: &isDirectory]) {
			if (isDirectory) {
				newItem = [menu addItemWithTitle: title action: nil keyEquivalent: @""];
				if (level > 0) {
					submenu = [[NSMenu alloc] init] ;
					[self makeMenuFromDirectory: submenu basePath: path
										 action: action level: level];
					[newItem setSubmenu: submenu];
				}
			} else if (
                       ([[[title pathExtension] lowercaseString] isEqualToString: @"tex"])
                       ||
                       ([[[title pathExtension] lowercaseString] isEqualToString: @"typ"])
                    )
                {
				title = [title stringByDeletingPathExtension];
				newItem = [menu addItemWithTitle: title action: action keyEquivalent: @""];
				[newItem setTarget: self];
				[newItem setRepresentedObject: path];
			}
		}
	}
}


- (void)setDocumentFontBoth:(NSNotification *)notification
{
	[self setDocumentFontFromPreferences: notification];
	[self setLogWindowFontFromPreferences: notification];
}

- (void)setDocumentFontFromPreferences:(NSNotification *)notification
/*" Changes the font of %textView to the one saved in the NSUserDefaults. This method is also registered with NSNotificationCenter and a notifictaion will be send whenever the font changes in the preferences panel.
"*/
{
   
    
	// The default font when the settings have none, or one that cannot be used.
	NSFont *font = TSUsableDocumentFont([SUD objectForKey:DocumentFontKey]);
	[textView1 setFontSafely:font];
	[textView2 setFontSafely:font];

    [self fixUpTabs];
}




- (void)setLogWindowFontFromPreferences:(NSNotification *)notification
{
	NSFont 	*theFont;
    
    theFont = TSConsoleFontFromDefaults(SUD, ConsoleFontNameKey, ConsoleFontSizeKey);
     
    // change below requested by Claudio Beccari on Dec 25, 2020
    // [self.logTextView setFontSafely: [NSFont userFontOfSize:12.0]];
    [self.logTextView setFontSafely: theFont];
}


- (void)setConsoleFontFromPreferences:(NSNotification *)notification
{
    NSFont		*theFont;

	theFont = TSConsoleFontFromDefaults(SUD, ConsoleFontNameKey, ConsoleFontSizeKey);
    
    [outputText setFontSafely: theFont];
    
    [self setLogWindowFontFromPreferences:notification];
}

- (void)setConsoleBackgroundColorFromPreferences:(NSNotification *)notification
{
    /*
	NSColor		*backgroundColor;
		
	backgroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:ConsoleBackgroundColor_RKey]
												green: [SUD floatForKey:ConsoleBackgroundColor_GKey]
												blue: [SUD floatForKey:ConsoleBackgroundColor_BKey]
												alpha:([SUD floatForKey:ConsoleBackgroundAlphaKey] == 0 ) ? 1.0 : [SUD floatForKey:ConsoleBackgroundAlphaKey]]; // modified by Terada
	[outputText setBackgroundColor:backgroundColor];
    */
}

- (void)setConsoleForegroundColorFromPreferences:(NSNotification *)notification
{
    /*
	NSColor		*foregroundColor;
	
	foregroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:ConsoleForegroundColor_RKey]
												green: [SUD floatForKey:ConsoleForegroundColor_GKey]
												 blue: [SUD floatForKey:ConsoleForegroundColor_BKey]
												alpha:1.0];
	[outputText setTextColor:foregroundColor];
     */
}

- (void)setBackgroundColorBoth:(NSNotification *)notification
{
    /*
	[self setSourceBackgroundColorFromPreferences: notification];
	[self setLogWindowBackgroundColorFromPreferences: notification];
    */
}

- (void)setTextColorBoth:(NSNotification *)notification
{
    /*
	[self setSourceTextColorFromPreferences: notification];
 	[self setLogWindowForegroundColorFromPreferences: notification];
    */
}


- (void)setSourceBackgroundColorFromPreferences:(NSNotification *)notification
{
	/*
     NSColor	*backgroundColor;
	
	backgroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:background_RKey]
												green: [SUD floatForKey:background_GKey]
												blue: [SUD floatForKey:background_BKey]
												alpha:1.0];
	[textView1 setBackgroundColor: backgroundColor];
	[textView2 setBackgroundColor: backgroundColor];
     */
}

- (void)setSourceTextColorFromPreferences:(NSNotification *)notification
{
    /*
	NSColor	*textColor, *insertionpointColor;
	
	textColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:foreground_RKey]
												green: [SUD floatForKey:foreground_GKey]
                                                 blue: [SUD floatForKey:foreground_BKey]
												alpha:1.0];
    
    insertionpointColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:insertionpoint_RKey]
													green: [SUD floatForKey:insertionpoint_GKey]
													 blue: [SUD floatForKey:insertionpoint_BKey]
													alpha:1.0];
    
	[textView1 setTextColor: textColor];
	[textView2 setTextColor: textColor];
    [textView1 setInsertionPointColor: insertionpointColor];
	[textView2 setInsertionPointColor: insertionpointColor];
    [self setupColors];
    [self colorizeVisibleAreaInTextView:textView1];
	[self colorizeVisibleAreaInTextView:textView2];
     */
}


- (void)setLogWindowBackgroundColorFromPreferences:(NSNotification *)notification
{
    /*
	NSColor	*backgroundColor;
	
	backgroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:background_RKey]
												green: [SUD floatForKey:background_GKey]
												 blue: [SUD floatForKey:background_BKey]
												alpha:1.0];
	[self.logTextView setBackgroundColor: backgroundColor];
    */
}

- (void)setLogWindowForegroundColorFromPreferences:(NSNotification *)notification
{
    /*
	NSColor		*foregroundColor;
	
	foregroundColor = [NSColor colorWithCalibratedRed: [SUD floatForKey:foreground_RKey]
												green: [SUD floatForKey:foreground_GKey]
												 blue: [SUD floatForKey:foreground_BKey]
												alpha:1.0];
	
	[self.logTextView setTextColor: foregroundColor];
     */
}



- (void)setPreviewBackgroundColorFromPreferences:(NSNotification *)notification
{
    /*
	[self.myPDFKitView setNeedsDisplay: YES];
	[self.myPDFKitView2 setNeedsDisplay: YES];
    */
}


- (void)externalEditorChange:(NSNotification *)notification
{
	[(TSAppDelegate *)[[NSApplication sharedApplication] delegate] configureExternalEditor];
}


- (BOOL)externalEditor
{
	return _externalEditor;
}


	 
- (void)setCommandCompletionChar: (NSNotification *)notification
/*" Called when preferences changes the Command Completion Character "*/
	{
		g_commandCompletionChar = TSCommandCompletionCharacterForTrigger(TSCommandCompletionTriggerFromDefaults(SUD));
	}




- (void) doNothing: (id) theDictionary
{
	;
}

- (id) magnificationPanel
{
	if ([self fromKit])
		return magnificationKitPanel;
	else
		return magnificationPanel;
}

- (id) pagenumberPanel
{
	if ([self fromKit])
		return pagenumberKitPanel;
	else
		return pagenumberPanel;
}

- (void) doTextMagnify: sender
{
    id    thePanel;
    id    theWindow;

    thePanel = [self magnificationPanel];
    theWindow = [sender target];

    [NSApp beginSheet: thePanel
            modalForWindow: theWindow
            modalDelegate: self
            didEndSelector: @selector(magnificationDidEnd:returnCode:contextInfo:)
            contextInfo: nil];
}

- (void) doTextPage: sender
{
    id    thePanel;
    id    theWindow;

    thePanel = [self pagenumberPanel];
    theWindow = [sender target];

    [NSApp beginSheet: thePanel
            modalForWindow: theWindow
            modalDelegate: self
            didEndSelector:  @selector(pagenumberDidEnd:returnCode:contextInfo:)
            contextInfo: nil];
}

- (void)magnificationDidEnd:(NSWindow *)sheet returnCode: (NSInteger)returnCode contextInfo: (void *)contextInfo
{
    id    theWindow;

    theWindow = [sheet sheetParent];

    // [sheet close];
    [sheet orderOut: theWindow];
}

- (void)pagenumberDidEnd:(NSWindow *)sheet returnCode: (NSInteger)returnCode contextInfo: (void *)contextInfo
{
    id    theWindow;

    theWindow = [sheet sheetParent];

    // [sheet close];
    [sheet orderOut: theWindow];
}

- (void) quitMagnificationPanel: sender
{
	[NSApp endSheet: magnificationPanel returnCode: 0];
}

- (void) quitPagenumberPanel: sender
{
	[NSApp endSheet: pagenumberPanel returnCode: 0];
}

- (void) printSource: sender
{

	NSPrintOperation            *printOperation;
	NSPrintInfo                 *myPrintInfo;
	NSPrintingPaginationMode    originalPaginationMode;
	BOOL                        originalVerticallyCentered;
    NSPrintPanel                *printPanel;
    NSColor                     *oldTextColor, *oldBackgroundColor;

	myPrintInfo = [self printInfo];
	originalPaginationMode = [myPrintInfo horizontalPagination];
	originalVerticallyCentered = [myPrintInfo isVerticallyCentered];

	[myPrintInfo setHorizontalPagination: NSFitPagination];
	[myPrintInfo setVerticallyCentered:NO];
    [myPrintInfo setOrientation: (NSPaperOrientation)NSPortraitOrientation];
	
    oldTextColor = textView.textColor;
    oldBackgroundColor = textView.backgroundColor;
    [textView setBackgroundColor:[NSColor whiteColor]];
    [textView setTextColor: [NSColor blackColor]];
    
    printOperation = [NSPrintOperation printOperationWithView:textView printInfo: myPrintInfo];
    [printOperation setShowsPrintPanel:YES];
    [printOperation setShowsProgressPanel:YES];
    printPanel = [printOperation printPanel];
    [printPanel setOptions:([printPanel options] | NSPrintPanelShowsOrientation | NSPrintPanelShowsScaling)];
	[printOperation runOperation];
    
    [textView setBackgroundColor:oldBackgroundColor];
    [textView setTextColor: oldTextColor];

	[myPrintInfo setHorizontalPagination: originalPaginationMode];
	[myPrintInfo setVerticallyCentered:originalVerticallyCentered];

}

- (void) doChooseMethod: sender
{
	NSMenu *menu;
	
	 menu = [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Typeset", @"Typeset")] submenu];
	
	[[menu itemWithTag:kTypesetViaPDFTeX] setState:NSControlStateValueOff];
	[[menu itemWithTag:kTypesetViaGhostScript] setState:NSControlStateValueOff];
	[[menu itemWithTag:kTypesetViaPersonalScript] setState:NSControlStateValueOff];
	[sender setState:NSControlStateValueOn];
	whichScript = (DefaultTypesetMode)[sender tag];
}

- (void) fixTypesetMenu
{
    NSMenu				*menu;
    
    menu = [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Typeset", @"Typeset")] submenu];
    
    [[menu itemWithTag:kTypesetViaPDFTeX] setState:NSControlStateValueOff];
    [[menu itemWithTag:kTypesetViaGhostScript] setState:NSControlStateValueOff];
    [[menu itemWithTag:kTypesetViaPersonalScript] setState:NSControlStateValueOff];
    
    [[menu itemWithTag:whichScript] setState:NSControlStateValueOn];

  }

- (void) fixSyntaxColorMenu
{
    NSMenu				*menu;
    
    
    menu = [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Source", @"Source")] submenu];
    [[menu itemWithTag:14] setState:self.syntaxColor];

}


- (void)newMainWindow:(NSNotification *)notification
{
	id object = [notification object];
	if ((object == pdfWindow) || (object == textWindow) || (object == outputWindow) || (object == fullSplitWindow))
    {
      [self fixTypesetMenu];
      [self fixSyntaxColorMenu];
    }
}

- (BOOL)skipTextWindow
{
    return skipTextWindow;
}

/*
- (void)willTerminate:(NSNotification *)notification
{
    
    if (skipTextWindow) {
      //  NSLog(@"got to terminate");
        if ([pdfWindow isVisible]) 
            [pdfWindow performClose:self];
        else if ([self.pdfKitWindow isVisible]) 
            [self.pdfKitWindow performClose: self];
        [self close];
    }
        
    
    if (skipTextWindow) {
        if ([pdfWindow isVisible]) 
            [pdfWindow performClose:self];
        else if ([self.pdfKitWindow isVisible]) 
            [self.pdfKitWindow performClose: self];
        }
    
        
}
*/

- (void) chooseProgramEE: sender
{
	NSInteger i = [sender tag];
	[programButton selectItemAtIndex: i];
    [sprogramButton selectItemAtIndex: i];
	[programButtonEE selectItemAtIndex: i];

	// Deselect the previous typeset command, and select the new one.
	[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
	whichEngine = i + 1;  // remember it
	[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
	[self fixMacroMenu];
}


- (void) chooseProgram: sender
{
	id		theItem;
	NSInteger		which;

	theItem = [sender selectedItem];
	which = [sender indexOfItem: theItem] + 1;
	[programButton selectItemAtIndex: (which - 1)];
    [sprogramButton selectItemAtIndex: (which - 1)];
	[programButtonEE selectItemAtIndex: (which - 1)];

	// Deselect the previous typeset command, and select the new one.
	[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: NO];
	whichEngine = which;  // remember it
	[[TSWindowManager sharedInstance] checkProgramMenuItem: whichEngine checked: YES];
	[self fixMacroMenu];
}

- (void) okForPanel: sender
{
	[NSApp stopModalWithCode: 0];
}

- (void) cancelForPanel: sender
{
	[NSApp stopModalWithCode: 1];
}


- (void) setProjectFile: sender
{
	NSInteger		result;
	NSString		*project, *nameString; //, *anotherString;
    NSStringEncoding theEncoding;

	if (! [self fileURL]) {
		result = [TSAlertForNoticePanel(requestWindow) runModal];
	}
	else {

		project = [[[[self fileURL] path] stringByDeletingPathExtension]
			stringByAppendingString: @".texshop"];
		if ([[NSFileManager defaultManager] fileExistsAtPath: project]) {
			nameString = [NSString stringWithContentsOfFile: project usedEncoding: &theEncoding error:NULL]
				?: [NSString stringWithContentsOfFile: project encoding: NSISOLatin1StringEncoding error: NULL] // written in Latin 1 before
				?: [[[self fileURL] path] lastPathComponent] ?: @""; // a file that cannot be read
			[projectName setStringValue: nameString];
		}
		else
			[projectName setStringValue: [[[self fileURL] path] lastPathComponent]];
		[projectName selectText: self];
		result = [NSApp runModalForWindow: projectPanel];
		[projectPanel close];
		if (result == 0) {
			nameString = [projectName stringValue];
			//            if ([nameString isAbsolutePath])
			[nameString writeToFile: project atomically: YES encoding:NSUTF8StringEncoding error:NULL];
			//           else {
			//                anotherString = [[self fileName] stringByDeletingLastPathComponent];
			//                anotherString = [[anotherString stringByAppendingString:@"/"]
			//                        stringByAppendingString: nameString];
			//                nameString = [anotherString stringByStandardizingPath];
			//                [nameString writeToFile: project atomically: YES];
			//                }
		}
	}
}

- (void) doLine: sender
{
	NSInteger		result, line;

	// myPrefResult = 2;
	result = [NSApp runModalForWindow: linePanel];
	[linePanel close];
	if (result == 0) {
		line = [lineBox integerValue];
		[self toLine: line];
	}
}

- (void) changeEncoding: sender
{
    NSWindow *theWindow = [self encodingSheetWindow];
    if ([self encodingChoice].fixed || ! theWindow) {
        NSBeep();
        return;
    }
    // From the sheet to the end of the conversion, saving waits (Issue #90).
    [self performActivityWithSynchronousWaiting: YES usingBlock: ^(void (^activityDone)(void)) {
        self.encodingWindowController = [[CustomModalWindowController alloc] initWithWindowNibName:@"CustomModalWindowController"];
        [self.encodingWindowController initializeEncodingMatrix: self];
        [theWindow beginSheet:self.encodingWindowController.window completionHandler:^(NSModalResponse returnCode) {
            self.encodingWindowController = nil;
            // The sheet sets _tempencoding while an encoding is chosen in it; the document keeps its encoding
            // until it is converted.
            NSStringEncoding chosen = self->_tempencoding;
            self->_tempencoding = self->_encoding;
            void (^finish)(void) = ^{
                self->_tempencoding = self->_encoding;
                [self updateEncodingInStatusBar];
                activityDone();
            };
            TSEncodingChoice choice = [self encodingChoice];
            if (returnCode != NSModalResponseOK || choice.fixed || chosen == choice.encoding) {
                finish();
                return;
            }
            // This item only converts; it does not ask whether to reinterpret.
            [self convertToEncoding: chosen window: theWindow completion: finish];
        }];
    }];
}



#pragma mark Templates

- (void) fixTemplate: (id) theDictionary
{
	NSRange		oldRange;
	NSString		*oldString, *newString;
	NSUndoManager	*myManager;
	NSMutableDictionary	*myDictionary;
	NSNumber		*theLocation, *theLength;
	NSUInteger		from, to;

	oldRange.location = [[theDictionary objectForKey: @"oldLocation"] unsignedIntegerValue];
	oldRange.length = [[theDictionary objectForKey: @"oldLength"] unsignedIntegerValue];
	newString = [theDictionary objectForKey: @"oldString"];
	oldString = [[textView string] substringWithRange: oldRange];
	[textView replaceCharactersInRange: oldRange withString: newString];

	myManager = [textView undoManager];
	myDictionary = [NSMutableDictionary dictionaryWithCapacity: 3];
	theLocation = [NSNumber numberWithInt: (int)oldRange.location];
	theLength = [NSNumber numberWithInteger:[newString length]];
	[myDictionary setObject: oldString forKey: @"oldString"];
	[myDictionary setObject: theLocation forKey: @"oldLocation"];
	[myDictionary setObject: theLength forKey: @"oldLength"];
	[myManager registerUndoWithTarget:self selector:@selector(fixTemplate:) object: myDictionary];
	[myManager setActionName:NSLocalizedString(@"Template", @"Template")];
	from = oldRange.location;
	to = from + [newString length];
	[self fixColor: from :to];
	[self setupTags];

}


// Modified by Martin Heusse
// Modified by Seiji Zenitani (Jan 31, 2003)
//==================================================================
- (void) doTemplate: sender
{
	NSString		*nameString, *oldString;
	id			theItem;
	NSUInteger		from, to;
	NSRange		myRange;
	NSUndoManager	*myManager;
	NSMutableDictionary	*myDictionary;
	NSNumber		*theLocation, *theLength;
	NSData			*myData;
	NSStringEncoding	theEncoding;

	NSRange 		NewlineRange;
	NSInteger 		i, numTabs, numSpaces=0;
	NSMutableString	*templateString, *indentString = [NSMutableString stringWithString:@"\n"];

/*
	theItem = [sender selectedItem];
*/
	// for submenu items
	if ([sender isKindOfClass: [NSMenuItem class]])
	{
		nameString = [(NSMenuItem *)sender representedObject];
	}
	// for popup button
	else
	{
		theItem = [sender selectedItem];
		if ( theItem != nil ){
			nameString = [TexTemplatePath stringByStandardizingPath];
			nameString = [nameString stringByAppendingPathComponent:[theItem title]];
			nameString = [nameString stringByAppendingPathExtension:@"tex"];
		}else{
			return;
		}
	}

	// if ( theItem != nil )
	if ( [[NSFileManager defaultManager] fileExistsAtPath: nameString] )
	{
/*
		// The lines are moved (S. Zenitani, Jan 31, 2003)
		nameString = [TexTemplatePath stringByStandardizingPath];
		nameString = [nameString stringByAppendingPathComponent:[theItem title]];
		nameString = [nameString stringByAppendingPathExtension:@"tex"];
*/
		// theEncoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
		myData = [NSData dataWithContentsOfFile:nameString];
		theEncoding = [self dataEncoding: myData];
		templateString = [[NSMutableString alloc] initWithData:myData encoding:theEncoding] ;

		// check and rebuild the trailing string...
		numTabs = [self textViewCountTabs:textView andSpaces:(NSInteger *)&numSpaces];
		for (i = 0; i < numTabs; i++)
			[indentString appendString:@"\t"];
		for (i = 0; i < numSpaces; i++)
			[indentString appendString:@" "];

		// modify the template string and add the tabs & spaces...
		NewlineRange = [templateString rangeOfString: @"\n"
											 options: NSBackwardsSearch
											   range: NSMakeRange(0,[templateString length])];
		while(NewlineRange.location > 0 && NewlineRange.location != NSNotFound){
			// NSLog(@"%d", NewlineRange.location);
			[templateString replaceCharactersInRange: NewlineRange withString: indentString];
			NewlineRange = [templateString rangeOfString:@"\n"
												 options: NSBackwardsSearch
												   range: NSMakeRange(0,NewlineRange.location)];
		}

		if (templateString != nil)
		{
			myRange = [textView selectedRange];
			oldString = [[textView string] substringWithRange: myRange];
			[textView replaceCharactersInRange:myRange withString:templateString];

			myManager = [textView undoManager];
			myDictionary = [NSMutableDictionary dictionaryWithCapacity: 3];
			theLocation = [NSNumber numberWithUnsignedInt: (unsigned int)myRange.location];
			theLength = [NSNumber numberWithUnsignedInteger:[templateString length]];
			[myDictionary setObject: oldString forKey: @"oldString"];
			[myDictionary setObject: theLocation forKey: @"oldLocation"];
			[myDictionary setObject: theLength forKey: @"oldLength"];
			[myManager registerUndoWithTarget:self selector:@selector(fixTemplate:) object: myDictionary];
			 [myManager setActionName:NSLocalizedString(@"Template", @"Template")];

			from = myRange.location;
			to = from + [templateString length];
			[self fixColor:from :to];
			[self setupTags];
		}
	}
}

#pragma mark Labels menu

// Both tags and labels are filled with items in two different ways.
// The new method fills them when the user clicks in the toolbar item, which notifies us of this click
// The methods that fill are called "setupLabels1" and "setupTags1"
//
// The original methods filled these menus each time the user added text
// to the source. This is obviously very inefficient. Those methods are
// called "setupLabels2" and "setupTags"

- (void) updateLabelsAndTagsAtClick:(NSNotification *)notification
{
    if ( ! [SUD boolForKey:UseNewTagsAndLabelsKey])
        return;
    if ((notification.object == labels) || (notification.object == slabels))
        [self setupLabels1];
    else if ((notification.object == tags) || (notification.object == stags))
    [self setupTags1];
}

// Called by AppKit just before one of the toolbar's Tags and Labels menus opens.
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    if ( ! [SUD boolForKey:UseNewTagsAndLabelsKey])
        return;
    
    if ((menu == [tags menu]) || (menu == [stags menu]))
        [self setupTags1];
    else if ((menu == [labels menu]) || (menu == [slabels menu]))
        [self setupLabels1];
}

// The items of these menus have no key equivalents. Answering here keeps AppKit from
// filling the menus while it looks for a key equivalent.
- (BOOL)menuHasKeyEquivalent:(NSMenu *)menu forEvent:(NSEvent *)event target:(id *)target action:(SEL *)action
{
    return NO;
}

// Whether the window is one of this document's own windows: the source, preview and
// single windows, the console, the log, the HTML and full screen windows, and the
// Experiment windows.
- (BOOL)ownsWindow:(NSWindow *)window
{
    if (window == nil)
        return NO;
    return ((window == textWindow) || (window == pdfWindow) || (window == self.pdfKitWindow) ||
            (window == fullSplitWindow) || (window == outputWindow) || (window == self.logWindow) ||
            (window == self.htmlWindow) ||
            (window == scrapWindow) || (window == scrapPDFWindow) ||
            (self.experimentConsole.isWindowLoaded && (window == self.experimentConsole.window)));
}

// The document a window belongs to, also for a sheet on one of its windows.
+ (TSDocument *)documentOwningWindow:(NSWindow *)window
{
    while ([window sheetParent] != nil)
        window = [window sheetParent];
    for (NSDocument *document in [[NSDocumentController sharedDocumentController] documents])
        if ([document isKindOfClass:[TSDocument class]] && [(TSDocument *)document ownsWindow: window])
            return (TSDocument *)document;
    return nil;
}

// The Tags menu in the menu bar is filled each time it opens, with the tags of the
// frontmost document: the document of the key window, else of the main window, else of
// the frontmost visible window that belongs to a document. Windows of no document, such
// as Settings and the panels, are passed over. The menu is empty when that document is
// not a TeX source edited in TeXShop, and when there is no document.
+ (void)updateTagsMenuInMenuBar:(NSMenu *)menu
{
    TSDocument  *document = nil;
    
    if ( ! [SUD boolForKey:UseNewTagsAndLabelsKey])
        return;
    
    NSMutableArray *windows = [NSMutableArray array];
    NSWindow *keyWindow = [NSApp keyWindow];
    NSWindow *mainWindow = [NSApp mainWindow];
    if (keyWindow != nil)
        [windows addObject: keyWindow];
    if (mainWindow != nil)
        [windows addObject: mainWindow];
    [windows addObjectsFromArray: [NSApp orderedWindows]];
    for (NSWindow *window in windows) {
        if (! [window isVisible])
            continue;
        document = [self documentOwningWindow: window];
        if (document != nil)
            break;
    }
    
    if ((document != nil) && (! [document externalEditor]) && (! [document skipTextWindow]))
        [document setupTags1];
    else
        [menu removeAllItems];
}

// Fills the menus once the document has loaded.
- (void)setupTagsAndLabelsAfterLoading
{
    if ( ! [SUD boolForKey:UseNewTagsAndLabelsKey])
        return;
    
    [self setupTags2];
    [self setupLabels1];
}


// NDS edit start
- (void) doLabel: (id)sender
{
    NSString  *titleString;
    NSRange     nameRange;
    NSUInteger    destchar;
    
    titleString = [sender title];               //the label itself - also the popup string entry
    //matchString = [sender representedObject];
    destchar = [sender tag];                    //this should have been set as the character number of the entry
    nameRange.location=destchar-titleString.length; //select the start of the label
    nameRange.length=titleString.length;        //select the label text
    [textView setSelectedRange: nameRange];     //sets the range
    [textView scrollRangeToVisible: nameRange]; // makes it visible
    [self revealFullSplitSide: YES];
}

- (void) setupLabels1
{
    
    if (!fileIsTex)
        return;
    //NDS - update labels here, whenever tags are updated
    if ([SUD boolForKey:CreateLabelListKey])
        [self fixLabels];
}

- (void)fixUpLabels:(id)sender
{
    
    
//    NSLog(@"got here");
   [self fixLabels];
}


- (void) setupLabels2
{

    if (!fileIsTex)
        return;
    //NDS - update labels here, whenever tags are updated
    if ([SUD boolForKey:CreateLabelListKey]) {
        NSArray *myItems = [[[self textWindow] toolbar] items];
        NSArray *mySplitItems = [[[self fullSplitWindow] toolbar] items];
        
        if ( (([[self textWindow] toolbar].isVisible) && ([myItems containsObject: theLabels]))
            || ( ([[self fullSplitWindow] toolbar].isVisible) && ([mySplitItems containsObject: theSLabels])))
        {
           [self fixLabels];
        }
    }
 
}



// NDS added - generate label entries
- (void) fixLabels
{
    
    
    if (!fileIsTex) return;     //only for TeX docs
    NSString *text;             //the whole doc
    id newItem;                 //new popup entries
    
    text = [textView string];
    NSScanner *labelScanner = [[NSScanner alloc] initWithString:text];
    NSString *scanned = nil;
    NSString *scanFormat;
    
    [labelScanner setCharactersToBeSkipped:nil];
    scanFormat = @"\\label{";
    
    [labels removeAllItems];
    [labels addItemWithTitle:NSLocalizedString(@"Labels", @"Labels")];
    [slabels removeAllItems];
    [slabels addItemWithTitle:NSLocalizedString(@"Labels", @"Labels")];
    while(![labelScanner isAtEnd]){
        scanned=nil;
        [labelScanner scanUpToString:scanFormat intoString:nil]; // scan for strings with \label{ in them
        [labelScanner scanString:@"\\label{" intoString:nil];    // scan away the \label{
        [labelScanner scanUpToString:@"}" intoString:&scanned];  // scan up to the next brace
        if(scanned != nil) {
            //[setOfLabels addObject:scanned]; // add it to the set
            [labels addItemWithTitle:@""];
            [slabels addItemWithTitle:@""];
            newItem = [labels lastItem];
            [newItem setAction: @selector(doLabel:)];
            [newItem setTarget: self];
            [newItem setTitle: scanned];
            [newItem setTag: [labelScanner scanLocation]];
            newItem = [slabels lastItem];
            [newItem setAction: @selector(doLabel:)];
            [newItem setTarget: self];
            [newItem setTitle: scanned];
            [newItem setTag: [labelScanner scanLocation]];
        }
    }
    //    [labelScanner release]; No longer needed
}



/* Seems to be irrelevant; Koch
 // NDS added - label popup menu initialisation
 - (void) setupLabels
 {
 [labels removeAllItems];//start from scratch
 [labels addItemWithTitle:NSLocalizedString(@"Labels", @"Labels")];//add a title entry
 [slabels removeAllItems];//start from scratch
 [slabels addItemWithTitle:NSLocalizedString(@"Labels", @"Labels")];//add a title entry
 }
 */


// NDS Edit end





#pragma mark Tag menu

- (void)newTag: (id)sender
{
    
    NSString        *text;
    NSRange        myRange, tempRange;
    NSUInteger        start, end, end1, changeStart, changeEnd;
    
    text = [textView string];
    myRange = [textView selectedRange];
    // get old string for Undo
    [text getLineStart:&start end:&end contentsEnd:&end1 forRange:myRange];
    tempRange.location = start;
    tempRange.length = 0;
    [textView replaceCharactersInRange:tempRange withString:@"%:\n"];
    changeStart = tempRange.location;
    changeEnd = changeStart + 2;
    [self fixColor:changeStart :changeEnd];
    [self registerUndoWithString:@"" location:tempRange.location
                          length:3 key: NSLocalizedString(@"New Tag", @"New Tag")];
    tempRange.location = start+2;
    tempRange.length = 0;
    [textView setSelectedRange: tempRange];
}


- (void) doTag: (id)sender
{
    NSString    *text, *matchString;
    NSUInteger    start, end;
    NSRange    myRange, nameRange, gotoRange;
    NSUInteger    length;
    NSUInteger    lineNumber = 0;
    NSUInteger    destLineNumber;
    

    
    matchString = [sender representedObject];
    destLineNumber = [sender tag];
    
    if (!matchString)
        return;
    
    text = [textView string];
    length = [text length];
    myRange.location = 0;
    myRange.length = 1;
    
    // Search for the line with number 'destLineNumber'.
    while ((myRange.location < length) && (lineNumber < destLineNumber)) {
        [text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
        myRange.location = end;
        lineNumber++;
    }
    
    nameRange.location    = start;
    nameRange.length    = [matchString length];
    if ((lineNumber == destLineNumber) && (start + nameRange.length < length)) {
        if (NSOrderedSame == [text compare:matchString options:0 range:nameRange]) {
            gotoRange.location = start;
            gotoRange.length = (end - start);
            [textView setSelectedRange: gotoRange];
            [textView scrollRangeToVisible: gotoRange];
            [self revealFullSplitSide: YES];
        }
    }
}

- (NSString *) getNextLineForText: (NSString *)text ofLength: (NSUInteger)length fromLocation: (NSUInteger *)startLocation
{
    NSUInteger myStart, myEnd;
    NSRange myRange;
    NSString *nextLine;
    
    myRange.location = *startLocation;
    myRange.length = 1;
    if (myRange.location < length)
    {
        [text getLineStart: &myStart end: &myEnd contentsEnd: nil forRange: myRange];
        *startLocation = myEnd;
        myRange.location = myStart;
        myRange.length = myEnd - myStart;
        nextLine = [text substringWithRange: myRange];
        return nextLine;
    }
    else
        return nil;
}

- (void)setupTags2
{
    if ( ! [SUD boolForKey:UseNewTagsAndLabelsKey])
        return;
    
    NSToolbar *theToolbar =    [[self textWindow] toolbar];
    if ((! [SUD boolForKey:TagMenuInMenuBarKey]) && (! (theToolbar.displayMode == NSToolbarDisplayModeLabelOnly)))
        return;
    
    
    [self setupTags1];
}

// The number of spaces that begin the heading TeXShop puts before a tag, which shows its level.
static NSUInteger TSTagIndentOfHeading(NSString *heading)
{
    NSUInteger count = 0;
    while (count < heading.length && [heading characterAtIndex: count] == ' ')
        count++;
    return count;
}

// The tags are indented by level with spaces, the lines with "%:" the deepest. The spaces all the
// tags of the document begin with are left out, so that the menu starts at its left edge, also when
// it holds only "%:" lines or no chapter. Only the spaces TeXShop puts are counted, never those of
// the text of a tag.
- (void) setupTags1
{
    NSString    *text;
    NSUInteger    start, end;
    NSRange    myRange, nameRange, cutRange, startRange, endRange, tempRange;
    NSUInteger    length;
    NSUInteger    lineNumber;
    NSUInteger    tempLocation;  // this will be the start of the next line, but if we get that line, it will start the next line after that
    NSMenuItem  *anItem;
    id newItem;
    BOOL enableAutoTagSections;
    NSString    *commentTab = @"                ";
    NSInteger  xmlTag;
    NSString   *line, *titleString, *nextLine, *extraString, *aString;
    NSUInteger  indent;
    NSMutableArray<NSArray *> *found = [NSMutableArray array]; // title, indent, line number, line
    
    
    tagLocation = 0;
    tagLocationLine = 0;
    [tags removeAllItems];
    [stags removeAllItems];
    [tags addItemWithTitle:NSLocalizedString(@"Tags", @"Tags")];
    [stags addItemWithTitle:NSLocalizedString(@"Tags", @"Tags")];
    NSMenu *tagsMenu = [[[NSApp mainMenu] itemWithTitle:
                         NSLocalizedString(@"Tags", @"Tags")] submenu];
    [tagsMenu removeAllItems];
    
    if (!fileIsTex) return;
    if (! [SUD boolForKey:CreateTagListKey])
        return;
//self.tagTimer = [NSTimer scheduledTimerWithTimeInterval: .02 target:self selector:@selector(fixTags:) userInfo:nil repeats:YES] ;
    
    
    text = [textView string];
    length = [text length];
    lineNumber = tagLocationLine; // added
    myRange.location = tagLocation;
    myRange.length = 1;
    
    enableAutoTagSections = [SUD boolForKey: TagSectionsKey];
    
    // Iterate over all lines
    while (myRange.location < length) {
        [text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
        myRange.location = end;
        tempLocation = end;
        lineNumber++;
        
        // Only consider lines which aren't too short...
        if (end-start > 3) {
            // NSString *line, *titleString;
            nameRange.location = start;
            nameRange.length = end - start;
            line = [text substringWithRange: nameRange];
            titleString = 0;
            indent = 0;
          
            if (self.fileIsXML)
                
            {
                xmlTag = [self xmlTag: line];
                
                
                if ((xmlTag == 10) && (g_activeXMLTags[10]))
                {
                    
                    titleString = @"main: ";
                    startRange = [line rangeOfString:@"<!--!"];
                    endRange = [line rangeOfString: @"-->"];
                    if ((startRange.location != NSNotFound) && (endRange.location != NSNotFound) && ((startRange.location + 5) < endRange.location))
                    {
                        
                        tempRange.location = startRange.location + 5;
                        tempRange.length = endRange.location - tempRange.location;
                        aString = [line substringWithRange: tempRange];
                        titleString = [titleString stringByAppendingString: aString];
                        
                    }
                    
                }
                else
                
                 
                 if (xmlTag >= 0)
                {
                    titleString = [g_taggedXMLTagSections objectAtIndex:xmlTag];
                    indent = TSTagIndentOfHeading(titleString);
                    nextLine = [self getNextLineForText:text ofLength:length fromLocation: &tempLocation];
                    xmlNoParameter = false;
                    if (nextLine)
                        extraString = [self xmlGetTitle: nextLine];
                    else
                        extraString = @"";
                    if (([extraString length] == 0) && (xmlTag == 8))
                        
                    {
                        nextLine = [self getNextLineForText:text ofLength:length fromLocation: &tempLocation];
                        xmlNoParameter = false;
                        if (nextLine)
                            extraString = [self xmlGetImageSource: nextLine];
                        else
                            extraString = @"";
                    }
                    
                    if (extraString && [extraString length] > 40)
                    {
                        cutRange.location = 0;
                        cutRange.length = 40;
                        extraString = [extraString substringWithRange: cutRange];
                    }
                    if (extraString)
                    titleString = [titleString stringByAppendingString: extraString];
                }
            }
        
          
            else
           
            {
            
            // Lines starting with '%:' are added to the tags menu.
            if ([line hasPrefix:@"%:"]) {
                titleString = [commentTab stringByAppendingString: [line substringFromIndex:2]];
                indent = [commentTab length];
            }
            // Scan for lines containing a chapter/section/... command (any listed in g_taggedTeXSections).
            // To short-circuit the search, we only consider lines that start with a backslash (or yen) symbol.
            // TODO: Actually, that's kind of overly restrictive. After all, having spaces in front
            // of a \section command is valid. Might want to remove this limitation...
            else if (enableAutoTagSections && (([text characterAtIndex: start] == g_texChar) || ([text characterAtIndex: start] == g_commentChar)) ) {
                NSUInteger    i;
                for (i = 0; i < [g_taggedTeXSections count]; ++i) {
                    NSString* tag = [g_taggedTeXSections objectAtIndex:i];
                     
                    if ([line hasPrefix:tag]) {
                        // Extract the text after the 'section' command, then prefix it with a nice header
                        // text taken from g_taggedTagSections.
                        // This tries to only extract the text inside a matching pair of braces '{' and '}'.
                        // To see why, consider this example:
                        //   \section*{Section {\bf headers} are important} \label{a-section-label}
                        
                        // 2024 Koch
                        if ([tag isEqualToString: @"\\part{"])
                            tag = @"\\part";
                        if ([tag isEqualToString: @"% \\part{"])
                            tag = @"% \\part";
                        
                        NSInteger braceCount = 0;
                        unichar c;
                        
                        titleString = [line substringFromIndex: [tag length]];
                        tag = [g_taggedTagSections objectAtIndex:i];
                        indent = TSTagIndentOfHeading(tag);
                        
                        // Next we scan for braces. Note that a section command could
                        // span more than one line, have embedded comments etc.. We can't
                        // cope with all these cases in a sensible fashion, though. If
                        // the user really wants to shoot himself into the foot, let 'em
                        // do it, just make sure to act nicely and fail gracefully...
                        nameRange.location = 0;
                        nameRange.length = [titleString length];
                        for (i = 0; i < nameRange.length; ++i) {
                            c = [titleString characterAtIndex:i];
                            if (c == '{') {
                                if (braceCount == 0)
                                    nameRange.location = i + 1;
                                braceCount++;
                            } else if (c == '}') {
                                braceCount--;
                                if (braceCount == 0)
                                    break;
                            }
                        }
                        nameRange.length = i - nameRange.location;
                        
                        titleString = [titleString substringWithRange:nameRange];
                        titleString = [tag stringByAppendingString: titleString];
                        break;
                    }
                }
            }
                
            }
            
            
            // TODO: Hierarchical menus would be cool. This could be achieved
            // by assiging the tags a 'level', maybe based on their position
            // in the g_taggedTagSections array (and '%:' markers would have
            // level = infinity). Then, we keep a stack of items of a given
            // level, and append new items to a submenu on the last previous
            // item which had a lower level... So sections would be subitems
            // of chapters, etc.
            if (titleString)
                [found addObject: @[titleString, @(indent), @(lineNumber), line]];
        }
    }
    
    // The spaces all tags begin with are left out.
    NSUInteger common = NSUIntegerMax;
    for (NSArray *entry in found)
        common = MIN(common, [entry[1] unsignedIntegerValue]);
    for (NSArray *entry in found) {
        titleString = [entry[0] substringFromIndex: common];
        lineNumber = [entry[2] unsignedIntegerValue];
        line = entry[3];
        // Add new menu item. We do *not* use addItemWithTitle since that would
        // overwrite any existing item with the same title.
        [tags addItemWithTitle: @""];
        [stags addItemWithTitle: @""];
        newItem = [tags lastItem];
        [newItem setAction: @selector(doTag:)];
        [newItem setTarget: self];
        [newItem setTag: lineNumber];
        [newItem setTitle: titleString];
        [newItem setRepresentedObject: line];
        newItem = [stags lastItem];
        [newItem setAction: @selector(doTag:)];
        [newItem setTarget: self];
        [newItem setTag: lineNumber];
        [newItem setTitle: titleString];
        [newItem setRepresentedObject: line];

        anItem = [[NSMenuItem alloc] initWithTitle: titleString action: @selector(doTag:) keyEquivalent: @""];
        [anItem setTarget: self];
        [anItem setTag: lineNumber];
        [anItem setRepresentedObject: line];
        [tagsMenu addItem: anItem];
    }
}


// This is only present if the user wants to retreat to the old method
// Otherwise it does nothing
- (void) setupTags
{
    if (  [SUD boolForKey:UseNewTagsAndLabelsKey])
       return;
    
		[self.tagTimer invalidate];
	//	[self.tagTimer release];
		self.tagTimer = nil;

		tagLocation = 0;
		tagLocationLine = 0;
		[tags removeAllItems];
        [stags removeAllItems];
		[tags addItemWithTitle:NSLocalizedString(@"Tags", @"Tags")];
        [stags addItemWithTitle:NSLocalizedString(@"Tags", @"Tags")];
        NSMenu *tagsMenu = [[[NSApp mainMenu] itemWithTitle:
							NSLocalizedString(@"Tags", @"Tags")] submenu];
        [tagsMenu removeAllItems];
    
    [self setupLabels2];
 
    if ([SUD boolForKey:CreateTagListKey])
        self.tagTimer = [NSTimer scheduledTimerWithTimeInterval: .02 target:self selector:@selector(fixTags:) userInfo:nil repeats:YES] ;

}

- (void) fixTags:(NSTimer *)timer
{
	NSString	*text;
	NSUInteger	start, end;
	NSRange	myRange, nameRange;
	NSUInteger	length, idx;
	NSUInteger	lineNumber;
    NSMenuItem  *anItem;
	id newItem;
	BOOL enableAutoTagSections;
    NSString    *commentTab = @"                ";

	if (!fileIsTex) return;
    
 
	text = [textView string];
	length = [text length];
	idx = tagLocation + 10000;
	lineNumber = tagLocationLine; // added
	myRange.location = tagLocation;
	myRange.length = 1;

	enableAutoTagSections = [SUD boolForKey: TagSectionsKey];

	// Iterate over all lines
	while ((myRange.location < length) && (myRange.location < idx)) {
		[text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		lineNumber++;

		// Only consider lines which aren't too short...
		if (end-start > 3) {
			NSString *line, *titleString;
			nameRange.location = start;
			nameRange.length = end - start;
			line = [text substringWithRange: nameRange];
			titleString = 0;

			// Lines starting with '%:' are added to the tags menu.
			if ([line hasPrefix:@"%:"]) {
                titleString = [commentTab stringByAppendingString: [line substringFromIndex:2]];
			}
			// Scan for lines containing a chapter/section/... command (any listed in g_taggedTeXSections).
			// To short-circuit the search, we only consider lines that start with a backslash (or yen) symbol.
			// TODO: Actually, that's kind of overly restrictive. After all, having spaces in front
			// of a \section command is valid. Might want to remove this limitation...
			else if (enableAutoTagSections && (([text characterAtIndex: start] == g_texChar) || ([text characterAtIndex: start] == g_commentChar)) ) {
				NSUInteger	i;
				for (i = 0; i < [g_taggedTeXSections count]; ++i) {
					NSString* tag = [g_taggedTeXSections objectAtIndex:i];

					if ([line hasPrefix:tag]) {
						// Extract the text after the 'section' command, then prefix it with a nice header
						// text taken from g_taggedTagSections.
						// This tries to only extract the text inside a matching pair of braces '{' and '}'.
						// To see why, consider this example:
						//   \section*{Section {\bf headers} are important} \label{a-section-label}

						NSInteger braceCount = 0;
						unichar c;

						titleString = [line substringFromIndex: [tag length]];
						tag = [g_taggedTagSections objectAtIndex:i];

						// Next we scan for braces. Note that a section command could
						// span more than one line, have embedded comments etc.. We can't
						// cope with all these cases in a sensible fashion, though. If
						// the user really wants to shoot himself into the foot, let 'em
						// do it, just make sure to act nicely and fail gracefully...
						nameRange.location = 0;
						nameRange.length = [titleString length];
						for (i = 0; i < nameRange.length; ++i) {
							c = [titleString characterAtIndex:i];
							if (c == '{') {
								if (braceCount == 0)
									nameRange.location = i + 1;
								braceCount++;
							} else if (c == '}') {
								braceCount--;
								if (braceCount == 0)
									break;
							}
						}
						nameRange.length = i - nameRange.location;

						titleString = [titleString substringWithRange:nameRange];
						titleString = [tag stringByAppendingString: titleString];
						break;
					}
				}
			}
			// TODO: Hierarchical menus would be cool. This could be achieved
			// by assiging the tags a 'level', maybe based on their position
			// in the g_taggedTagSections array (and '%:' markers would have
			// level = infinity). Then, we keep a stack of items of a given
			// level, and append new items to a submenu on the last previous
			// item which had a lower level... So sections would be subitems
			// of chapters, etc.
			if (titleString) {
				// Add new menu item. We do *not* use addItemWithTitle since that would
				// overwrite any existing item with the same title.
				[tags addItemWithTitle: @""];
                [stags addItemWithTitle: @""];
				newItem = [tags lastItem];
				[newItem setAction: @selector(doTag:)];
				[newItem setTarget: self];
				[newItem setTag: lineNumber];
				[newItem setTitle: titleString];
				[newItem setRepresentedObject: line];
                newItem = [stags lastItem];
				[newItem setAction: @selector(doTag:)];
				[newItem setTarget: self];
				[newItem setTag: lineNumber];
				[newItem setTitle: titleString];
				[newItem setRepresentedObject: line];
          
                NSMenu *tagsMenu = [[[NSApp mainMenu] itemWithTitle:
                                     NSLocalizedString(@"Tags", @"Tags")] submenu];
                anItem = [[NSMenuItem alloc] initWithTitle: titleString action: @selector(doTag:) keyEquivalent: @""];
                [anItem setTarget: self];
                [anItem setTag: lineNumber];
                [anItem setRepresentedObject: line];
                [tagsMenu addItem: anItem];
  			}
		}
	}

	tagLocation = myRange.location;
	tagLocationLine = lineNumber;
	if (tagLocation >= length)
	{
		[self.tagTimer invalidate];
//		[self.tagTimer release];
		self.tagTimer = nil;
	}

}

// End of Tags


// added by Terada (- (void)resetHighlight:)
- (void)resetHighlight:(id)sender
{
    // The end of the flash of a pair (sender is its number) that a newer one has replaced.
    if ([sender isKindOfClass:[NSNumber class]] && [sender unsignedIntegerValue] != braceHighlightGeneration)
        return;

    // While text is composed, the brace highlight stays and nothing is colored. The
    // change of the selection that commits or removes the composed text schedules
    // this method again; the highlight is not given again before that.
    if ([self coloringWaitsForMarkedTextIn:textView]) {
        highlightedBraceLocations = nil;
        return;
    }
    
  // item added by Koch in August, 2018
    
    if (braceHighlighting)
    {
        
       NSRange theRange;
        
        braceHighlighting = NO;
        highlightedBraceLocations = nil;
        theRange.location = 0;
        theRange.length = [self.textStorage length];
        [[textView1 layoutManager] removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:theRange];
        [[textView2 layoutManager] removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:theRange];
        [self colorizeVisibleAreaInTextView:textView1];
        [self colorizeVisibleAreaInTextView:textView2];
    }
    
	if(windowIsSplit){
		[self colorizeVisibleAreaInTextView:textView1];
		[self colorizeVisibleAreaInTextView:textView2];
	}
	else {
		[self colorizeVisibleAreaInTextView:textView];
	}
}

// added by Terada ( - (void)showIndicator: )
- (void)showIndicator:(NSString*)range
{
	// Not for a brace being composed with an input method.
	if ([textView1 hasMarkedText] || [textView2 hasMarkedText])
		return;
	if (NSFoundationVersionNumber > LEOPARD) {
		if(windowIsSplit){
			[textView1 showFindIndicatorForRange:NSRangeFromString(range)];
			[textView2 showFindIndicatorForRange:NSRangeFromString(range)];
		}else{
			[textView showFindIndicatorForRange:NSRangeFromString(range)];
		}
	}
}

// added by Terada (- (void)resetBackgroundColor:)
- (void)resetBackgroundColor:(id)sender
{
	// The end, asked for by coloring (sender is the number of the highlight), of a
	// highlight that a newer one has replaced.
	if ([sender isKindOfClass:[NSNumber class]] && [sender unsignedIntegerValue] != braceHighlightGeneration)
		return;
	contentHighlighting = NO;
	highlightedContentRange = NSMakeRange(0, 0);
	// This removes the backgrounds that coloring gives too (fullwidth characters, the
	// active line); the visible text gets them again.
	if(windowIsSplit){
		[[textView1 layoutManager] removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0, [[textView1 textStorage] length])];
		[[textView2 layoutManager] removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0, [[textView2 textStorage] length])];
		[self colorizeVisibleAreaInTextView:textView1];
		[self colorizeVisibleAreaInTextView:textView2];
	}else{
		[[textView layoutManager] removeTemporaryAttribute:NSBackgroundColorAttributeName forCharacterRange:NSMakeRange(0, [[textView textStorage] length])];
		[self colorizeVisibleAreaInTextView:textView];
	}
	// Without syntax coloring, which draws the active line, it is drawn here.
	if (self.syntaxcolorEntry && (!fileIsTex || !self.syntaxColor)) {
		if (windowIsSplit) {
			[self cursorMoved:textView1];
			[self cursorMoved:textView2];
		} else
			[self cursorMoved:textView];
	}
}

// added by Terada (- (void)resetBackgroundColorOfTextView:)
- (void)resetBackgroundColorOfTextView:(id)sender
{
    // The end of a flash (sender is its number) that a newer one has replaced.
    if ([sender isKindOfClass:[NSNumber class]] && [sender unsignedIntegerValue] != braceFlashGeneration)
        return;

    // The background of the current theme, chosen and resolved as a change of theme does
    // (-changeColorsFromNotification:, -changeColorsUsingDictionary:), also when the theme lacks it.
    BOOL sourceDark = NO;
    BOOL withDarkColors = NO;
#ifdef MOJAVEORHIGHER
    sourceDark = (atLeastMojave) && (textView1.effectiveAppearance.name == NSAppearanceNameDarkAqua);
    withDarkColors = (atLeastMojave) && (textWindow.effectiveAppearance.name == NSAppearanceNameDarkAqua);
#endif
    NSDictionary *colorDictionary = [self themeColorsForDark: sourceDark];
    NSColor *backgroundColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
	if(windowIsSplit){
		[textView1 setBackgroundColor:backgroundColor];
		[textView2 setBackgroundColor:backgroundColor];
	}else{
		[textView setBackgroundColor:backgroundColor];
	}
}

// added by Terada (- (void)highlightContent:)
- (void)highlightContent:(NSString*)range
{
	// The text may have changed since the braces were matched (text composed in the
	// same keystroke, say); then nothing is highlighted.
	if (![self braceHighlightFits:NSRangeFromString(range) inTextView:textView1])
		return;
	contentHighlighting = YES;
	highlightedContentRange = NSRangeFromString(range);
	highlightedTextLength = [self.textStorage length];
	// The color of this document's theme: another document may have another theme.
	NSDictionary *contentHighlight = self.syntaxColorScheme.contentHighlightAttributes ?: @{};
	if(windowIsSplit){
		[[textView1 layoutManager] addTemporaryAttributes:contentHighlight
										forCharacterRange:NSRangeFromString(range)];
		[[textView2 layoutManager] addTemporaryAttributes:contentHighlight
										forCharacterRange:NSRangeFromString(range)];
	}else {
		[[textView layoutManager] addTemporaryAttributes:contentHighlight
									   forCharacterRange:NSRangeFromString(range)];
	}
	
}

// added by Terada (- (void)hilightBraceAt:)
- (void)highlightBracesAt:(NSArray*)locations
{
    
	NSInteger location1 = [[locations objectAtIndex:0] integerValue];
	NSInteger location2 = [[locations objectAtIndex:1] integerValue];
	// The text may have changed since the braces were matched (text composed in the
	// same keystroke, say); then nothing is highlighted.
	if (![self braceHighlightFits:NSMakeRange(MIN(location1, location2), ABS(location1 - location2) + 1) inTextView:textView1])
		return;
	highlightedBraceLocations = locations;
	highlightedTextLength = [self.textStorage length];
	highlightedGeneration = ([locations count] > 2) ? [[locations objectAtIndex:2] unsignedIntegerValue] : braceHighlightGeneration;
	NSDictionary *braceHighlight = self.syntaxColorScheme.braceHighlightAttributes ?: @{};

	if (windowIsSplit) {
		[[textView1 layoutManager] addTemporaryAttributes:braceHighlight
										forCharacterRange:NSMakeRange(location1, 1)];
		[[textView1 layoutManager] addTemporaryAttributes:braceHighlight
										forCharacterRange:NSMakeRange(location2, 1)];
		[[textView2 layoutManager] addTemporaryAttributes:braceHighlight
										forCharacterRange:NSMakeRange(location1, 1)];
		[[textView2 layoutManager] addTemporaryAttributes:braceHighlight
										forCharacterRange:NSMakeRange(location2, 1)];
	}else {
		[[textView layoutManager] addTemporaryAttributes:braceHighlight
							forCharacterRange:NSMakeRange(location1, 1)];
		[[textView layoutManager] addTemporaryAttributes:braceHighlight
							forCharacterRange:NSMakeRange(location2, 1)];
	}
	braceHighlighting = YES;
}

// TeX-aware spell checking. The system asks before it underlines a word;
// words in text that SpellingExclusions.txt says to ignore (maths, commands,
// arguments of \label and \cite, comments, ...) are not underlined.
- (NSInteger)textView:(NSTextView *)aTextView shouldSetSpellingState:(NSInteger)value range:(NSRange)affectedCharRange
{
    if (value == 0 || ![aTextView isKindOfClass:[TSTextView class]] ||
        ![(TSTextView *)aTextView usesTeXAwareSpellChecking])
        return value;
    // No mask while a long text that has just been edited is masked again: the
    // mark is then set as usual, and removed once the mask is there if need be.
    TSSpellMask *mask = [(TSTextView *)aTextView spellMaskForCheckingRange:affectedCharRange];
    if (mask && [TSSpellSupport mask:mask excludesSpellingInRange:affectedCharRange])
        return 0;
    return value;
}


// Searches from origin in direction inc (+1 or -1) for the partner of the brace
// at origin. Returns its index, kTSBraceSearchNotFound when the text ends first, or
// kTSBraceSearchGaveUp after limit characters, so that a far or missing partner
// does not stall cursor movement in long documents.
static const NSInteger kTSBraceSearchLimit = 2000000;
static const NSInteger kTSBraceSearchNotFound = -1;
static const NSInteger kTSBraceSearchGaveUp = -2;
static NSInteger TSFindMatchingBrace(NSString *text, NSInteger origin, unichar brace, unichar partner,
                                     NSInteger inc, unichar escape, NSInteger limit)
{
	NSInteger length = text.length, nesting = 0, location = origin;
	CFStringInlineBuffer buffer;
	CFStringInitInlineBuffer((__bridge CFStringRef)text, &buffer, CFRangeMake(0, length));
	while ((location += inc) >= 0 && location < length) {
		if (ABS(location - origin) > limit)
			return kTSBraceSearchGaveUp;
		unichar c = CFStringGetCharacterFromInlineBuffer(&buffer, location);
		if (c != partner && c != brace)
			continue;
		BOOL escaped = (location > 0) && (CFStringGetCharacterFromInlineBuffer(&buffer, location - 1) == escape);
		if (escaped)
			continue;
		if (c == partner) {
			if (nesting == 0)
				return location;
			nesting--;
		} else
			nesting++;
	}
	return kTSBraceSearchNotFound;
}

// added by Terada (- (void)textViewDidChangeSelection:(NSNotification *)inNotification)
- (void)textViewDidChangeSelection:(NSNotification *)inNotification
{
	[self colorAfterMarkedTextEnds];
	[self reverseSyncSelectionDidChangeIn: [inNotification object]];
	// The selection of each part of the source is kept for the next launch (#71).
	if ([inNotification object] == textView1 || [inNotification object] == textView2) {
		[self invalidateRestorableState];
		// Typed or selected in the source before the colors: its parts stay where they are.
		self.sourcePlacesAfterColors = nil;
	}
	// When the text changes, the other half of a split window reports its selection too.
	// Braces follow the half being edited; that report would only reset their highlight.
	if ([inNotification object] != nil && [inNotification object] != [self textView])
		return;
	[self matchBracesForSelectionInTextView:nil];
}

// aTextView is the source of the Experiment window, which keeps its own state,
// or nil for the document's source.
- (void)matchBracesForSelectionInTextView:(NSTextView *)aTextView
{
	BOOL experiment = (aTextView != nil && aTextView == scrapTextView);
	NSInteger *lastLocation = experiment ? &scrapLastCursorLocation : &lastCursorLocation;
	NSInteger *lastLength = experiment ? &scrapLastStringLength : &lastStringLength;
	BOOL *lastDelete = experiment ? &scrapLastInputIsDelete : &lastInputIsDelete;
	BOOL highlightingBraces = experiment ? scrapBraceHighlighting : braceHighlighting;
	BOOL highlightingContent = experiment ? scrapContentHighlighting : contentHighlighting;
	SEL resetBackgroundSelector = experiment ? @selector(resetExperimentBackgroundColor:) : @selector(resetBackgroundColor:);
	SEL resetHighlightSelector = experiment ? @selector(resetExperimentHighlight:) : @selector(resetHighlight:);
	SEL highlightBracesSelector = experiment ? @selector(highlightExperimentBracesAt:) : @selector(highlightBracesAt:);
	SEL highlightContentSelector = experiment ? @selector(highlightExperimentContent:) : @selector(highlightContent:);
	SEL showIndicatorSelector = experiment ? @selector(showExperimentIndicator:) : @selector(showIndicator:);
	SEL resetFlashSelector = experiment ? @selector(resetExperimentBackgroundColorOfTextView:) : @selector(resetBackgroundColorOfTextView:);
	NSTextView *flashView = experiment ? scrapTextView : textView;
	NSTextView *selectionView = experiment ? scrapTextView : [self textView];
	NSUInteger *highlightGeneration = experiment ? &scrapBraceHighlightGeneration : &braceHighlightGeneration;
	NSUInteger *flashGeneration = experiment ? &scrapBraceFlashGeneration : &braceFlashGeneration;

	BOOL alwaysHighlight  = [SUD boolForKey:AlwaysHighlightEnabledKey];
	BOOL highlightContent = [SUD boolForKey:HighlightContentEnabledKey];
	BOOL showIndicatorForMove = [SUD boolForKey:ShowIndicatorForMoveEnabledKey];
	BOOL beep = [SUD boolForKey:BeepEnabledKey];
	BOOL flashBackground = [SUD boolForKey:FlashBackgroundEnabledKey];
	
	BOOL checkBrace =  [SUD boolForKey:CheckBraceEnabledKey];
	BOOL checkBracket =  [SUD boolForKey:CheckBracketEnabledKey];
	BOOL checkSquareBracket = [SUD boolForKey:CheckSquareBracketEnabledKey];
	BOOL checkParen = [SUD boolForKey:CheckParenEnabledKey];
	
	// if (![SUD boolForKey:SyntaxColoringEnabledKey]
    if ((! self.syntaxColor)
		|| (!checkBrace && !checkBracket && !checkSquareBracket && !checkParen)) {
		// Matching was turned off while braces were highlighted: the highlight ends.
		if (highlightingContent)
			[self performSelector:resetBackgroundSelector withObject:nil afterDelay:0];
		if (highlightingBraces)
			[self performSelector:resetHighlightSelector withObject:nil afterDelay:0];
		return;
	}
	
	if(highlightingContent){
		[self performSelector:resetBackgroundSelector
				   withObject:nil afterDelay:0];
	}
	
	@try {
		if(alwaysHighlight || highlightingBraces){
			[self performSelector:resetHighlightSelector
					   withObject:nil afterDelay:0];
		}
	}
	@catch (NSException *e) {
	}
	@finally {
	}
	
	unichar k_braceCharList[] = {0x0028, 0x0029, 0x005B, 0x005D, 0x007B, 0x007D, 0x003C, 0x003E}; // ()[]{}<>
    
	NSString *theString = experiment ? [scrapTextView string] : [_textStorage string];
    NSInteger theStringLength = [theString length];
    if (theStringLength == 0) { return; }
    // A brace being composed with an input method is not highlighted. Where the composed
    // text begins is kept as the last place, so that a brace committed there is
    // highlighted as a typed one.
    if ([selectionView hasMarkedText]) {
        NSRange marked = [selectionView markedRange];
        if (marked.location != NSNotFound) {
            *lastLocation = marked.location;
            *lastLength = theStringLength - marked.length;
            *lastDelete = NO;
        }
        return;
    }
    NSRange theSelectedRange = [selectionView selectedRange];
    NSInteger theLocation = theSelectedRange.location;
    NSInteger theDifference = theLocation - *lastLocation;
    *lastLocation = theLocation;
	
	if (theStringLength - *lastLength == -1) {
		*lastLength = theStringLength;
		*lastDelete = YES;
		return;
	}
	*lastLength = theStringLength;
	if (*lastDelete){
		*lastDelete = NO;
		return;
	}
    
	if (theDifference != 1 && theDifference != -1) {
        return; // If the difference is more than one, they've moved the cursor with the mouse or it has been moved by resetSelectedRange below and we shouldn't check for matching braces then
    }
    
    if (theDifference == 1) { // Check if the cursor has moved forward
        theLocation--;
    }
	
    if (theLocation == theStringLength) {
        return;
    }
	
	NSInteger originalLocation = theLocation;
    unichar theUnichar = [theString characterAtIndex:theLocation];
    
//   unichar this = ((theLocation > 0) ? [theString characterAtIndex:theLocation-1] : nil);
//   BOOL notCS = (this != g_texChar);
	BOOL notCS = (((theLocation > 0) ? [theString characterAtIndex:theLocation-1] : 0) != g_texChar);
    unichar theCurChar, theBraceChar;
	NSInteger inc;
    if (theUnichar == ')' && checkParen && notCS) {
        theBraceChar = k_braceCharList[0];
		inc = -1;
    } else if (theUnichar == '(' && checkParen && notCS) {
        theBraceChar = k_braceCharList[1];
		inc = 1;
    } else if (theUnichar == ']' && checkSquareBracket && notCS) {
        theBraceChar = k_braceCharList[2];
		inc = -1;
    } else if (theUnichar == '[' && checkSquareBracket && notCS) {
        theBraceChar = k_braceCharList[3];
		inc = 1;
    } else if (theUnichar == '}' && checkBrace && notCS) {
        theBraceChar = k_braceCharList[4];
		inc = -1;
    } else if (theUnichar == '{' && checkBrace && notCS) {
        theBraceChar = k_braceCharList[5];
		inc = 1;
    } else if (theUnichar == '>' && checkBracket && notCS) {
        theBraceChar = k_braceCharList[6];
		inc = -1;
    } else if (theUnichar == '<' && checkBracket && notCS) {
        theBraceChar = k_braceCharList[7];
		inc = 1;
    } else {
        return;
    }
    theCurChar = theUnichar;
	
	NSInteger theMatch = TSFindMatchingBrace(theString, originalLocation, theCurChar, theBraceChar, inc, g_texChar, kTSBraceSearchLimit);
	if (theMatch == kTSBraceSearchGaveUp)
		return;
	if (theMatch >= 0) {
		theLocation = theMatch;
		NSUInteger generation = ++*highlightGeneration;
				[self performSelector:highlightBracesSelector
						   withObject:[NSArray arrayWithObjects:
									   [NSNumber numberWithInteger:theLocation],
									   [NSNumber numberWithInteger:originalLocation],
									   @(generation),
									   nil]
						   afterDelay:0];
				 
				
                if(highlightContent){
					[self performSelector:highlightContentSelector
							   withObject:NSStringFromRange(NSMakeRange(MIN(originalLocation, theLocation), ABS(originalLocation - theLocation)+1)) afterDelay:0];
				}
				
				if (NSFoundationVersionNumber > LEOPARD && !autoCompleting && showIndicatorForMove) {
					[self performSelector:showIndicatorSelector
							   withObject:NSStringFromRange(NSMakeRange(theLocation, 1)) 
							   afterDelay:0];
				}
				
				
				if(!alwaysHighlight){
					[self performSelector:resetHighlightSelector
							   withObject:@(generation) afterDelay:0.30];
				}
				
                return;
    }
	
    if(beep) NSBeep();
	if(flashBackground) {
        
        BOOL withDarkColors;
        NSDictionary *theDictionary;
        
        
#ifdef MOJAVEORHIGHER
        if ((atLeastMojave) && ((experiment ? scrapTextView : textView1).effectiveAppearance.name == NSAppearanceNameDarkAqua))
            withDarkColors = YES;
        else
#endif
            withDarkColors = NO;
        
        theDictionary = [self themeColorsForDark: withDarkColors];
        
        NSColor *flashColor =  [[TSColorSupport sharedInstance] colorFromDictionary:theDictionary andKey: @"EditorFlash"];
        

    // this Color should be set in Themes, but if so, we need to face the issue of adding colors and what
    // that does to the data structure. For now we offer a very rough fix. Dick Koch
        
        if (flashColor != nil)
            
            [flashView setBackgroundColor: flashColor];
        
        else {
        
        if (withDarkColors)
            // [textView setBackgroundColor:[NSColor colorWithDeviceRed:0.00 green:0.20 blue:0.20 alpha:1.00]];
            [flashView setBackgroundColor: [[TSColorSupport sharedInstance] darkColorWithKey: @"EditorFlash"]];
        else
            // [textView setBackgroundColor:[NSColor colorWithDeviceRed:1 green:0.95 blue:1 alpha:1]];
            [flashView setBackgroundColor: [[TSColorSupport sharedInstance] liteColorWithKey: @"EditorFlash"]];
        }
        
       
		[self performSelector:resetFlashSelector
				   withObject:@(++*flashGeneration) afterDelay:0.20];
	}
}


- (BOOL)textView:(NSTextView *)aTextView shouldChangeTextInRange:(NSRange)affectedCharRange replacementString:(NSString *)replacementString
{
	// FIXME/TODO: Implementing this delegate method but not its close relative
	// textView:shouldChangeTextInRanges:replacementStrings: (notice the plural-s)
	// effectively disables multi-selection mode on 10.4 (triggered by pressing Cmd),
	// and also the nifty block selection feature (which is triggererd by Alt). Of
	// course we already map Cmd-Clicking to something else anyway.
	// Still, at least block selections would be useful for our users. But until the rest
	// of the code is not aware of this possibility, we better keep this disabled.
	
	// Record the modified range (for the syntax coloring code).
	colorStart = affectedCharRange.location;
	colorEnd = colorStart + [replacementString length];
    
// Temporarily we leave the code below in case the user wants to return to the old method of handling tags
// This code always says to fix up tags using a given line
// The else statement would limit the lines which might contain tags
// In the new method, the first items causes all lines to "potentially" be searched, but that search is later turned off
	
#if 1
	// FIXME HACK: Always rebuild the tags menu when things change...
	tagLine = YES;
#else
	NSRange			tagRange, matchRange;
	NSString		*textString;
	NSInteger		i;
	NSUInteger 		start, end, end1;
	
	//
	// Trigger an update of the tags menu, if necessary
	//
	tagRange = [replacementString rangeOfString:@"%:"];
	if (tagRange.length != 0)
		tagLine = YES;
	
	// added by S. Zenitani -- "\n" increments tagLocationLine
	tagRange = [replacementString rangeOfString:@"\n"];
	if (tagRange.length != 0)
		tagLine = YES;
	// end
	
	
	textString = [textView string];
	[textString getLineStart:&start end:&end contentsEnd:&end1 forRange:affectedCharRange];
	tagRange.location = start;
	tagRange.length = end - start;
	matchRange = [textString rangeOfString:@"%:" options:0 range:tagRange];
	if (matchRange.length != 0)
		tagLine = YES;
	
	// FIXME: The following check is silly. *Every* line contains a newline, so the check will
	// *always* succeed! And thus we regenerate the tags menu after each key press...
	// OTOH, just removing this will cause lots of bugs related to tagging: For example,
	// if the user adds a ":" after an existing "%", this code wouldn't notice that there's
	// now a "%:" on the line. To catch all cases, it is necessary to check for a "%:" in the
	// textStorage both before the replacement and also after it. Checking replacementString
	// is rather pointless in most cases.
	
	// for tagLocationLine (2) Zenitani
	matchRange = [textString rangeOfString:@"\n" options:0 range:tagRange];
	if (matchRange.length != 0)
		tagLine = YES;
	
	//
	// Update the list of sections in the tag menu, if enabled
	//
	if ([SUD boolForKey: TagSectionsKey]) {
		
		for (i = 0; i < [g_taggedTeXSections count]; ++i) {
			tagRange = [replacementString rangeOfString:[g_taggedTeXSections objectAtIndex:i]];
			if (tagRange.length != 0) {
				tagLine = YES;
				break;
			}
		}
		
		if (!tagLine) {
			
			textString = [textView string];
			[textString getLineStart:&start end:&end
						 contentsEnd:&end1 forRange:affectedCharRange];
			tagRange.location	= start;
			tagRange.length		= end - start;
			
			for (i = 0; i < [g_taggedTeXSections count]; ++i) {
				matchRange = [textString rangeOfString: [g_taggedTeXSections objectAtIndex:i] options:0 range:tagRange];
				if (matchRange.length != 0) {
					tagLine = YES;
					break;
				}
			}
			
		}
	}
#endif
	
	[self flashMatchForCharacter:replacementString range:affectedCharRange inTextView:textView];
	return YES;
}

// Typing a closing brace briefly shows its partner, in the document's source or in
// the source of the Experiment window (aTextView).
- (void)flashMatchForCharacter:(NSString *)replacementString range:(NSRange)affectedCharRange inTextView:(NSTextView *)aTextView
{
	NSRange			matchRange;
	NSString		*textString;
	NSInteger				i, j, count, uchar, leftpar, rightpar;
	NSDate			*myDate;
	SEL showIndicatorSelector = (aTextView != nil && aTextView == scrapTextView) ? @selector(showExperimentIndicator:) : @selector(showIndicator:);

	if (replacementString == nil)
		return;
	
	
	if ([replacementString length] != 1)
		return;
	rightpar = [replacementString characterAtIndex:0];

	if ([SUD boolForKey:ParensMatchingEnabledKey]) {
 		if (!(   ((rightpar == '}') && [SUD boolForKey:CheckBraceEnabledKey]) 
			  || ((rightpar == ')') && [SUD boolForKey:CheckParenEnabledKey])
			  || ((rightpar == '>') && [SUD boolForKey:CheckBracketEnabledKey])
			  || ((rightpar == ']') && [SUD boolForKey:CheckSquareBracketEnabledKey]))) // modified by Terada
			return;
		
		if (rightpar == '}')
			leftpar = '{';
		else if (rightpar == ')')
			leftpar = '(';
		else if (rightpar == '>') // added by Terada
			leftpar = '<'; // added by Terada
		else
			leftpar = '[';
		
		textString = [aTextView string];
		i = affectedCharRange.location;
		j = 1;
		count = 1;
		
		if (((i > 0) ? [textString characterAtIndex:i-1] : 0) == g_texChar) return; // added by Terada
		
		// modified Jan 26, 2001, so we don't search entire text
		while ((i > 0) && (j < 5000)) {
			i--; j++;
			uchar = [textString characterAtIndex:i];
			BOOL notCS = (((i > 0) ? [textString characterAtIndex:i-1] : 0) != g_texChar); // added by Terada
			if (uchar == rightpar && notCS) // modified by Terada
				count++;
			else if (uchar == leftpar && notCS) // modified by Terada
				count--;
			if (count == 0) {
				matchRange.location = i;
				matchRange.length = 1;
				// modified by Terada (from this line)
				// For a brace being composed with an input method, the indicator is not shown
				// (see -showIndicator:) and the selection is not moved to the partner either.
				if ((NSFoundationVersionNumber > LEOPARD) && ([SUD boolForKey: brieflyFlashYellowForMatchKey])) {
					[self performSelector:showIndicatorSelector
							   withObject:NSStringFromRange(matchRange)
							   afterDelay:0.0];
				}
				else if (! [aTextView hasMarkedText]) {
					// koch: here 'affinity' and 'stillSelecting' are necessary, else the wrong range is selected.
					[aTextView setSelectedRange: matchRange
									  affinity: (NSSelectionAffinity)NSSelectByCharacter stillSelecting: YES];
					
					// TODO / FIXME: Replace the brace highlighting below with something better. See Smultron:
					//   [layoutManager addTemporaryAttributes:[self highlightColour] forCharacterRange:NSMakeRange(cursorLocation, 1)];
					//   [self performSelector:@selector(resetBackgroundColour:) withObject:NSStringFromRange(NSMakeRange(cursorLocation, 1)) afterDelay:0.12];
					
					[aTextView display];
					myDate = [NSDate date];
					// Koch: Jan 26, 2001: changed -0.15 to -0.075 to speed things up
					while ([myDate timeIntervalSinceNow] > - 0.075);
					[aTextView setSelectedRange: affectedCharRange];
					
				}
				// modified by Terada (until this line)

				break;
			}
		}
	}
}


#pragma mark Task errors

- (NSInteger) errorLineFor: (NSInteger)theError{
	if (theError < errorNumber)
		return errorLine[theError];
	else
		return -1;
}

- (NSString *) errorLinePathFor: (NSInteger)theError{
	if (theError < errorNumber)
		return errorLinePath[theError];
	else 
		return nil;
}

- (NSString *) errorTextFor: (NSInteger)theError{
	if (theError < errorNumber)
		return errorText[theError];
	else 
		return nil;
}



- (NSInteger) totalErrors{
	return errorNumber;
}


- (void) doError: sender
{
	NSDocument		*myRoot;
	NSArray 		*wlist;
	NSEnumerator	*en;
	id			obj;
	BOOL		doError;
	NSInteger			myErrorNumber;
	NSInteger			myErrorLine = -1;
	NSString	*myErrorPath;
	NSString	*myErrorText;
	TSDocument	*theDocument;
    
    myErrorPath = nil;
    myErrorText = nil;
	
	myRoot = nil;
	doError = NO;
    
if (! useFullSplitWindow) {
	
	if (self.rootDocument != nil) {
		wlist = [NSApp orderedDocuments];
		en = [wlist objectEnumerator];
		while ((obj = [en nextObject])) {
			if (obj == self.rootDocument)
				myRoot = self.rootDocument;
		}
	}
	
	if (self.rootDocument == nil) {
		if (errorNumber > 0) {
			doError = YES;
			if (whichError >= errorNumber)
				whichError = 0;			// warning; main.tex could be closed in the middle of error processing
			myErrorLine = errorLine[whichError];
			myErrorPath = errorLinePath[whichError];
			myErrorText = errorText[whichError];
			whichError++;
			if (whichError >= errorNumber)
				whichError = 0;
		}
	} else {
		myErrorNumber = [self.rootDocument totalErrors];
		if (myErrorNumber > 0) {
			doError = YES;
			if (whichError >= myErrorNumber)
				whichError = 0;
			myErrorLine = [self.rootDocument errorLineFor: whichError];
			myErrorPath = [self.rootDocument errorLinePathFor: whichError];
			myErrorText = [self.rootDocument errorTextFor: whichError];
			whichError++;
			if (whichError >= myErrorNumber)
				whichError = 0;
		}
	}
	
    if (_externalEditor && doError)
        {
            // An error line without a file name (an engine run without -file-line-error) is in this document.
            NSString *errorFile = myErrorPath != nil ? [myErrorPath stringByStandardizingPath] : [[[self fileURL] path] lastPathComponent];
            if ([self fileURL] == nil || errorFile == nil)
                return;
            NSString *fullPath = [[[[self fileURL] path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: errorFile];
            NSString *fullCorrectedPath = [fullPath stringByStandardizingPath];
            [self.myPDFKitView doErrorWithLine: myErrorLine andPath: fullCorrectedPath];
            return;
        }
    
	if (!_externalEditor && fileIsTex && doError) {
		if (myErrorPath == nil) {
            [textWindow makeKeyAndOrderFront: self];
			if (myErrorText == nil)
				[self toLine: myErrorLine];
			else 
				[self toLine: myErrorLine andSubstring: myErrorText];
			
		}
		else {
			NSString *thePath = [[[[self fileURL] path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: [myErrorPath stringByStandardizingPath]];
			NSString *theCorrectedPath = [thePath stringByStandardizingPath];
			NSDocumentController *myController = [NSDocumentController sharedDocumentController];
			theDocument = [myController openDocumentWithContentsOfURL: [NSURL fileURLWithPath: theCorrectedPath] display: YES error:NULL];
			if (myErrorText == nil) {
				if (theDocument) 
					[theDocument toLine: myErrorLine];
				else {
					[textWindow makeKeyAndOrderFront: self];
					[self toLine: myErrorLine];
				}
			}
			else {
				if (theDocument) 
					[theDocument toLine: myErrorLine andSubstring: myErrorText];
				else {
					[textWindow makeKeyAndOrderFront: self];
					[self toLine: myErrorLine andSubstring: myErrorText];
				}
			}
			
		}
		
	}
}
    else if (self.rootDocument == nil)
    {
        if (errorNumber > 0) {
			doError = YES;
			if (whichError >= errorNumber)
				whichError = 0;			// warning; main.tex could be closed in the middle of error processing
			myErrorLine = errorLine[whichError];
			myErrorPath = errorLinePath[whichError];
			myErrorText = errorText[whichError];
			whichError++;
			if (whichError >= errorNumber)
				whichError = 0;
            if (!_externalEditor && fileIsTex && doError) {
                [fullSplitWindow makeKeyAndOrderFront: self];
                [self revealFullSplitSide: YES];
                    if (myErrorText == nil)
                        [self toLine: myErrorLine];
                    else 
                        [self toLine: myErrorLine andSubstring: myErrorText];
                    
                }
		}
        
        
    }
}



- (void)addTabbedWindows
{
    NSInteger   numberOfIncludeFiles;
    NSInteger   numberOfLinesChecked;
    NSString    *thePath, *newPath;
    TSDocument  *theDocument;
    NSInteger   i, j;
    NSWindow    *theWindow;
    NSString    *content;
    NSUInteger  theLength, start, end;
    NSRange     myRange, theRange, includeRange, newIncludeRange, finalRange, shortStringRange, newShortRange;
    NSRange     finalShortRange;
    BOOL        done;
    NSString    *includeString, *newIncludeString, *newerIncludeString, *shortString, *finalShortString;
    BOOL        noShortString;
    NSInteger   aLength;
    NSWindow    *windowToTab;
    NSString    *theExtension;
    BOOL        directory;
    BOOL        found;
    
    if ((! self.useTabs) && (! self.useTabsWithFiles))
        return;
    
    theWindow = (NSWindow *)[self textWindow];
    j = [theWindow.tabbedWindows count];
    if (j > 1)
        return;
    
    
    content = [_textStorage string];
    
    if (! content)
        return;
    
    theLength = [content length];
    
    if (self.useTabs)
   // if ((theLength < 20000) && (self.useTabs))
        {
            myRange.location = 0;
            myRange.length = 1;
            done = NO;
           
            while ((myRange.location < theLength) && (! done)) {
                [content getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
                myRange.location = end;
                myRange.length = 1;
                
                theRange.location = start; theRange.length = (end - start);
                includeString = [content substringWithRange: theRange];
                includeString = [includeString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
                
                found = NO;
                includeRange = [includeString rangeOfString:@"\\include{"];
                if ((includeRange.location != NSNotFound) && (includeRange.location == 0))
                    {
                        // NSLog(@"found include");
                        found = YES;
                        includeRange.location = includeRange.location + 9;
                        includeRange.length = includeString.length - 9; // the trimmed line, as the substring is taken from it
                    }
                else if ([SUD boolForKey:tabsAlsoForInputFilesKey]) {
                    // NSLog(@"SUD found");
                    includeRange = [includeString rangeOfString:@"\\input{"];
                    if ((includeRange.location != NSNotFound) && (includeRange.location == 0))
                    {
                        found = YES;
                        // NSLog(@"got input");
                        includeRange.location = includeRange.location + 7;
                        includeRange.length = includeString.length - 7;
                    }
                }
                    if (found) {
                           if (includeRange.length > 0)
                        {
                            newIncludeString = [includeString substringWithRange: includeRange];
                             newIncludeRange = [includeString rangeOfString:@"}"];
                            if (newIncludeRange.location != NSNotFound)
                                {
                                    finalRange.location = 0;
                                    finalRange.length = newIncludeRange.location - includeRange.location;
                                    newIncludeString = [newIncludeString substringWithRange: finalRange];
                                    if ([[newIncludeString pathExtension] isEqualToString:@""])
                                       newIncludeString = [newIncludeString stringByAppendingPathExtension: @"tex"];
                                    newIncludeString = [newIncludeString stringByExpandingTildeInPath];
                                    
                                    self.numberOfTabs = self.numberOfTabs + 1;
                                    [self.includeFiles addObject: newIncludeString];
                                    // No more files than the short names made for them (MAXNUMOFTABS).
                                    if (self.numberOfTabs >= MAXNUMOFTABS)
                                        done = YES;
             
                                }
                        }
                    }
            }
         }
        
       if (self.useTabsWithFiles)
        {
            
            myRange.location = 0;
            myRange.length = 1;
            done = NO;
            numberOfLinesChecked = 0;
            
            while ((numberOfLinesChecked < 50) &&  (myRange.location < theLength) && (!done)) {
                
                [content getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
                myRange.location = end;
                myRange.length = 1;
                numberOfLinesChecked = numberOfLinesChecked + 1;
                
                theRange.location = start; theRange.length = (end - start);
                includeString = [content substringWithRange: theRange];
                includeString = [includeString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
                
                includeRange = [includeString rangeOfString:@"% !TEX tabbedFile{"];
                if ((includeRange.location != NSNotFound) && (includeRange.location == 0))
                {
                    
                    includeRange.location = includeRange.location + 18;
                    includeRange.length = includeString.length - 18;
                    if (includeRange.length > 0)
                    {
                        newIncludeString = [includeString substringWithRange: includeRange];
                        newIncludeRange = [includeString rangeOfString:@"}"];
                        if (newIncludeRange.location != NSNotFound)
                        {
                            finalRange.location = 0;
                            finalRange.length = newIncludeRange.location - includeRange.location;
                            newerIncludeString = [newIncludeString substringWithRange: finalRange];
                            newIncludeString = [newerIncludeString stringByExpandingTildeInPath];
                            
                            noShortString = YES;
                            shortStringRange = [includeString rangeOfString:@"("];
                            if (shortStringRange.location != NSNotFound)
                            {
                                newShortRange.location = shortStringRange.location + 1;
                                aLength = [includeString length] - newShortRange.location;
                                if (aLength > 0)
                                {
                                    newShortRange.length = aLength;
                                    shortString = [includeString substringWithRange:newShortRange];
                                     newShortRange = [shortString rangeOfString:@")"];
                                    if (newShortRange.location != NSNotFound)
                                    {
                                        finalShortRange.location = 0;
                                        aLength = newShortRange.location;
                                        if (aLength > 0)
                                        {
                                            finalShortRange.length = aLength;
                                            finalShortString = [shortString substringWithRange: finalShortRange];
                                            finalShortString = [finalShortString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceCharacterSet]];
                                            if (! [finalShortString isEqualTo: @""])
                                                noShortString = NO;
                                        }
                                    }
                                }
                            }
                            
                            self.numberOfTabs = self.numberOfTabs + 1;
                            [self.includeFiles addObject: newIncludeString];
                            if (noShortString)
                                [self.includeFileShortNames addObject:@""];
                            else
                                [self.includeFileShortNames addObject: finalShortString];
                            if (self.numberOfTabs >= MAXNUMOFTABS)
                                done = YES;
                            
                        }
                    }
                }
            }
         }

    
      numberOfIncludeFiles = self.numberOfTabs;
      if (numberOfIncludeFiles == 0)
          return;
    
     NSFileManager *fileManager = [NSFileManager defaultManager];
      NSDocumentController *myController = [NSDocumentController sharedDocumentController];
      
      for (i = (numberOfIncludeFiles - 1); i >= 0; i = i - 1)
          
      {
          
          thePath = self.includeFiles[i];
          theExtension = [thePath pathExtension];
          if (! [thePath isAbsolutePath])
          {
              newPath =[[[self.fileURL path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: thePath];
              thePath = [newPath stringByStandardizingPath];
          }
          
          if (([fileManager fileExistsAtPath: thePath isDirectory:&directory]) && (! directory))
              
          {
            theDocument = [myController openDocumentWithContentsOfURL: [NSURL fileURLWithPath: thePath] display: YES error:NULL];
             if (theDocument)
              {
                  if ((! [self.includeFileShortNames[i] isEqualToString: @""]) && (atLeastHighSierra))
                      {
                          if  (([theExtension isEqualToString: @"pdf"]) || (theDocument.documentType == isPDF))
                              windowToTab = (NSWindow *)[theDocument pdfKitWindow];
                          else if ((theDocument.documentType == isJPG) || (theDocument.documentType == isTIFF) || (theDocument.documentType == isJPG) || (theDocument.documentType == isEPS))
                              windowToTab = (NSWindow *)[theDocument pdfWindow];
                          else
                              windowToTab = (NSWindow *)[theDocument textWindow];
                          // the next line requires XCode on High Sierra; comment it out for XCode on Sierra
#ifdef HIGHSIERRAORHIGHER
                              windowToTab.tab.title = self.includeFileShortNames[i];
#endif
                      }
                 
                  if (([theExtension isEqualToString: @"pdf"]) || (theDocument.documentType == isPDF))
                      [[self textWindow] addTabbedWindow: [theDocument pdfKitWindow]  ordered: 1];
                  else if ((theDocument.documentType == isJPG) || (theDocument.documentType == isTIFF) || (theDocument.documentType == isJPG) || (theDocument.documentType == isEPS))
                      [[self textWindow] addTabbedWindow: [theDocument pdfWindow]  ordered: 1];
                  else
                      [[self textWindow] addTabbedWindow: [theDocument textWindow] ordered: 1];
           }
      }
    }
}
 


- (NSRange) lineRange: (NSInteger)line
{
	NSInteger			i;
	NSString	*text;
	NSUInteger	start, end, stringlength;
	NSRange		myRange, returnRange;
	
	returnRange.location = 0;
	returnRange.length = 0;
	
	if (line < 1) 
		return returnRange;
	text = [textView string];
	stringlength = [text length];
	myRange.location = 0;
	myRange.length = 1;
	i = 1;
	while ((i <= line) && (myRange.location < stringlength)) {
		[text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		i++;
	}
	if (i == (line + 1)) {
		returnRange.location = start;
		returnRange.length = (end - start);
	}
	
	return returnRange;
}


- (void) toLine: (NSInteger) line
{
	NSInteger		i;
	NSString	*text;
	NSUInteger	start, end, stringlength;
	NSRange	myRange;
	
	if (line < 1) return;
	text = [textView string];
	stringlength = [text length];
	myRange.location = 0;
	myRange.length = 1;
	i = 1;
	while ((i <= line) && (myRange.location < stringlength)) {
		[text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		i++;
	}
	if (i == (line + 1)) {
		myRange.location = start;
		myRange.length = (end - start);
		[textView setSelectedRange: myRange];
		[textView scrollRangeToVisible: myRange];
	}
	
}

- (void) toLine: (NSInteger) line andSubstring: theString
{
	NSInteger		i;
	NSString	*text, *lineText, *searchString;
	NSUInteger	start, end, stringlength;
	NSRange	myRange, subTextRange;
	
	if (theString == nil)
		searchString = nil;
	else
		searchString = [theString stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
		
	if (line < 1) return;
	text = [textView string];
	stringlength = [text length];
	myRange.location = 0;
	myRange.length = 1;
	i = 1;
	while ((i <= line) && (myRange.location < stringlength)) {
		[text getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		myRange.location = end;
		i++;
	}
	if (i == (line + 1)) {
		myRange.location = start;
		myRange.length = (end - start);
		if (searchString != nil) {
			lineText = [text substringWithRange: myRange];
			subTextRange =[lineText rangeOfString: searchString];
			if (subTextRange.location != NSNotFound) {
				if ([searchString length] >= 5) {
					myRange.location = myRange.location + subTextRange.location;
					myRange.length = [searchString length];
					}
				else if ((myRange.length - subTextRange.location) >= 5) {
					myRange.location = myRange.location + subTextRange.location;
					myRange.length = 5;
					}
				}
			}
		[textView setSelectedRange: myRange];
		[textView scrollRangeToVisible: myRange];
	}
	
}


#pragma mark -

- (id) pdfView
{
	return pdfView;
}

- (id) pdfKitView
{
	// return myPDFKitView;
	return  self.pdfKitWindow.activeView;
}

- (id) pdfWindow
{
	return pdfWindow;
}

- (id) fullSplitWindow
{
	return fullSplitWindow;
}

- (id) textWindow
{
	return textWindow;
}

- (id) textView
{
	return textView;
}


/*
- (TSDocumentType) documentType
{
	return self.documentType;
}
*/

- (NSPDFImageRep *) myTeXRep
{
	return self.texRep;
}

- (BOOL)fileIsTex
{
	return fileIsTex;
}

// Link Popups in the Preview menu and the preview's contextual menu, in separate and in
// single-window mode: both panes follow the document.
- (void)toggleLinkPopups:(id)sender
{
    self.linkPopups = !self.linkPopups;
    [self.myPDFKitView linkPopupsChanged];
    [self.myPDFKitView2 linkPopupsChanged];
}

- (BOOL)validateMenuItem:(NSMenuItem *)anItem
{
    // Open Combined Spreads, from the toolbar item of a window of this document.
    if (TSSpreadCombineKindOfAction(anItem.action) >= 0)
        return [self validateSpreadCombineItem:anItem];
    if (anItem.action == @selector(revertDocumentToSaved:) && [self isIllustratorPreview])
        return NO;
    if (anItem.action == @selector(doSharePreview:))
        return [self canSharePreview];
    if (anItem.action == @selector(showInFinder:))
        return [self sourceWindowIsKey] && [self canShowFilesInFinder: TSFinderFilesSource];
    // Window › Use One Window, checked while the source and the Preview are in one window.
    if (anItem.action == @selector(doMove:)) {
        anItem.state = useFullSplitWindow ? NSControlStateValueOn : NSControlStateValueOff;
        return useFullSplitWindow || [self canUseOneWindow];
    }
    // TeXShop's own text files are written in what TeXShop reads, and a magic comment decides the encoding of a
    // source; the encoding is then not chosen (Issue #90).
    if (anItem.action == @selector(changeEncoding:) && [self encodingChoice].fixed)
        return NO;
    if (anItem.action == @selector(toggleLinkPopups:)) {
        anItem.state = self.linkPopups ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if (anItem.action == @selector(changePreviewLayout:) ||
        anItem.action == @selector(changePreviewArrangement:))
        return [self validatePreviewLayoutItem:anItem];
    if ([self isPreviewPageBoxAction:anItem.action])
        return [self validatePreviewPageBoxItem:anItem];
// added by Terada (from this line)
    if (anItem.action == NSSelectorFromString(@"changePreviewAppearance:"))
        return TSValidatePreviewAppearanceChoice(anItem, [self previewAppearanceMode]);
// added by Terada (until this line)
    if (anItem.action == @selector(useDefaultTheme:) || anItem.action == @selector(chooseWindowTheme:))
        return [self validateWindowThemeItem:anItem];
    
    if ([anItem action] == @selector(toggleSyntaxColor:))
    {
        if (self.syntaxColor)
            [anItem setState:NSControlStateValueOn];
        else
            [anItem setState:NSControlStateValueOff];
    }
    
    if ([anItem action] == @selector(toggleSyntaxColorEntry:))
    {
        if (self.syntaxcolorEntry)
            [anItem setState:NSControlStateValueOn];
        else
            [anItem setState:NSControlStateValueOff];
    }
    
    if ([anItem action] == @selector(toggleExplColor:))
    {
        if (self.useExplColor)
            [anItem setState:NSControlStateValueOn];
        else
            [anItem setState:NSControlStateValueOff];
    }

    if ([anItem action] == @selector(toggleIndexColor:))
        [anItem setState: showIndexColor ? NSControlStateValueOn : NSControlStateValueOff];
    
    if ([anItem action] == @selector(toggleBlockCursor:))
    {
        if (self.blockCursor)
            [anItem setState:NSControlStateValueOn];
        else
            [anItem setState:NSControlStateValueOff];
    }
    
	if (!fileIsTex) {
		if ([anItem action] == @selector(saveDocument:) ||
			[anItem action] == @selector(printSource:))
			return (self.documentType == isOther);
		if ([anItem action] == @selector(doTex:) ||
			[anItem action] == @selector(doLatex:) ||
			[anItem action] == @selector(doBibtex:) ||
			[anItem action] == @selector(doIndex:) ||
			[anItem action] == @selector(doMetapost:))
//			[anItem action] == @selector(doContext:))
			return NO;
		if ([anItem action] == @selector(printDocument:))
			return ((self.documentType == isPDF) ||
					(self.documentType == isJPG) ||
					(self.documentType == isTIFF));
		if ([anItem action] == @selector(setProjectFile:))
			return NO;

	}

	// Swap Views swaps the parts of the split source, or the two views of a source that is not split, in
	// its own window, not from the console or another window in front of it.
	if ([anItem action] == @selector(switchSplitViews:)) {
		NSWindow *key = [NSApp keyWindow];
		return key != nil && (key == textWindow || key == fullSplitWindow);
	}
	// forsplit
	if ([anItem action] == @selector(splitWindow:)) {
		if (windowIsSplit)
			[anItem setState:NSControlStateValueOn];
		else
			[anItem setState:NSControlStateValueOff];
		return YES;
	}
	// end forsplit
	
	if ([anItem action] == @selector(showHideLineNumbers:)) {
		if (lineNumbersShowing)
			[anItem setState:NSControlStateValueOn];
		else
			[anItem setState:NSControlStateValueOff];
		return YES;
	}

	// added by Terada
	if ([anItem action] == @selector(showHideInvisibleCharacters:)) {
		if (invisibleCharactersShowing)
			[anItem setState:NSControlStateValueOn];
		else
			[anItem setState:NSControlStateValueOff];
		return YES;
	}
	
	// added by Koch
	if ([anItem action] == @selector(changeAutoComplete:)) {
		if (doAutoComplete)
			[anItem setState:NSControlStateValueOn];
		else 
			[anItem setState:NSControlStateValueOff];
		return YES;
	}
    
    if ([anItem action] == @selector(toggleXML:)) {
        if (self.fileIsXML)
            [anItem setState:NSControlStateValueOn];
        else
            [anItem setState:NSControlStateValueOff];
        return YES;
    }

	

	//Michael Witten: mfwitten@mit.edu
	if ([anItem action] == @selector(setLineBreakMode:)) {
		switch ([anItem tag]) {
			case 0: [anItem setState: (lineBreakMode == NSLineBreakByClipping)	   ? NSControlStateValueOn : NSControlStateValueOff]; break;
			case 1: [anItem setState: (lineBreakMode == NSLineBreakByWordWrapping) ? NSControlStateValueOn : NSControlStateValueOff]; break;
			case 2: [anItem setState: (lineBreakMode == NSLineBreakByCharWrapping) ? NSControlStateValueOn : NSControlStateValueOff]; break;
		}
	}
    
    if ([anItem action] == @selector(hardWrapSelection:)) {
		if (lineBreakMode == NSLineBreakByClipping)
			return NO;
		else
			return YES;
	}
	// end witten

	return [super validateMenuItem: anItem];
}


- (void)bringPdfWindowFront{
	NSString		*theSource;
	
	if (!_externalEditor) {
		
		theSource = [[self textView] string];
		if ([self checkMasterFile:theSource forTask:RootForSwitchWindow])
			return;
		if ([self checkRootFile_forTask:RootForSwitchWindow])
			return;
		//if ([self myTeXRep] != nil)
		if ([self fromKit]){
			if ([self.pdfKitWindow isVisible]) {
				// A PDF kept for its unsaved annotations after typesetting is replaced now, after asking (Issue #92).
				if (! self.annotationPDFUpdatePending || ! [self refreshPDFAndBringFront: YES interactive: YES])
					[self.pdfKitWindow makeKeyAndOrderFront: self];
			}
			else if ([self closedPreviewShowsPDFOnDisk]) {
				// The Preview comes back as it was closed: at its place, with its pinned popups (#70).
				[[NSApplication sharedApplication] activateIgnoringOtherApps: YES];
				[self.pdfKitWindow makeKeyAndOrderFront: self];
			} else
				// A PDF changed while the Preview was closed is read; the place is kept, as after
				// typesetting, and the pinned popups close, as on every reload (#70).
				[self refreshPDFAndBringFront: YES];
			}
		}
}

// Whether the closed Preview still shows the PDF on disk: the file has not changed since it was
// read (#70). The check made when the Preview becomes key compares the content as well. A locked
// PDF counts too: reading it again would not show it.
- (BOOL)closedPreviewShowsPDFOnDisk
{
	NSString *signature = TSExternalPDFSignature([self previewPDFPath]);
	return signature && !self.pdfKitWindow.noPdfFile && self.myPDFKitView.document != nil
		&& [signature isEqualToString: self.shownPDFSignature];
}

// The PDF the Preview shows: a PDF opened by itself is read again from the document's own file,
// whatever the case of its extension; a source is shown by the PDF beside it.
- (NSString *)previewPDFPath
{
	if ([self documentIsPDF])
		return [[self fileURL] path];
	return [[[[self fileURL] path] stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
}

// Explanation: When this document is the root document for a chapter of a project and the user switched to
// the document pdf window from the chapter window using Command-1, the Calling Window is that window. Thus
// command-1 will take us back to the calling text window. If the calling text window is closed, any document
// with that calling window will have its calling window reset to nil. When the calling window is nil, command-1
// takes us to the text window of the document, usually the Main source

- (NSWindow *)getCallingWindow
{
	return self.ourCallingWindow;
}

- (void)setCallingWindow: (NSWindow *)thisWindow
{
	self.ourCallingWindow = thisWindow;
}

- (void)setPdfSyncLine:(NSInteger)line
{
	pdfSyncLine = line;
}

- (void)setCharacterIndex:(NSUInteger)idx
{
	pdfCharacterIndex = idx;
}

- (void)doPreviewSyncWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView
{
	NSInteger             pdfPage;
	BOOL            found, synclineFound;
	NSUInteger        start, end, stringlength;
	NSRange         myRange;
	NSString        *syncInfo;
	NSFileManager   *fileManager;
	NSRange         searchResultRange, newRange;
	NSString        *keyLine;
	NSInteger             syncNumber, syncLine;
	BOOL            skipping;
	NSInteger             skipdepth;
	NSString        *expectedFileName, *expectedString;
	BOOL			result;
    NSStringEncoding theEncoding;
    
    // This is "search sync"

	// An Illustrator file shown as a PDF neither starts nor receives a sync.
	if ([self isIllustratorPreview])
		return;
	NSInteger syncMethod = [SUD integerForKey:SyncMethodKey];
    
	if (syncMethod == SYNCTEXFIRST) {
        [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: NO];
		result = [self doPreviewSyncTeXWithFilename: fileName andLine:line andCharacterIndex:idx andTextView:aTextView];
		return; // 3.53 change
			// syncMethod = SEARCHONLY;
		}
    
    // In the window that shows the source beside the Preview, search sync and pdfsync show the
    // place in that Preview, as SyncTeX does (#118).
    [(MyPDFKitView *)self.pdfKitWindow.activeView setOldSync: YES];
    
	if ((syncMethod == SEARCHONLY) || (syncMethod == SEARCHFIRST)) {
		result = [self doNewPreviewSyncWithFilename:fileName andLine:line andCharacterIndex:idx andTextView:aTextView];
		if (result)
			return;
	}
	if (syncMethod == SEARCHONLY)
		return;
	// get .sync file
	fileManager = [NSFileManager defaultManager];
	NSString *fileName1 = [[self fileURL] path];
	NSString *infoFile = [[fileName1 stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdfsync"];
	if (![fileManager fileExistsAtPath: infoFile])
		return;
	
/*
	// worry that the user has tex + ghostscript and the sync file is out of date
	// to do that, test the date of mydoc.pdf and mydoc.pdfsync
	NSString *pdfName = [[fileName stringByDeletingPathExtension] stringByAppendingString: @".pdf"];
	NSDictionary *fattrs = [fileManager fileAttributesAtPath: pdfName traverseLink:NO];
	pdfDate = [fattrs objectForKey:NSFileModificationDate];
	fattrs = [fileManager fileAttributesAtPath: infoFile traverseLink:NO];
	pdfsyncDate = [fattrs objectForKey:NSFileModificationDate];
	if ([pdfDate timeIntervalSince1970] > [pdfsyncDate timeIntervalSince1970])
		return;
*/

	// get the contents of the sync file as a string
	NS_DURING
    syncInfo = [NSString stringWithContentsOfFile:infoFile usedEncoding: &theEncoding error:NULL];
	NS_HANDLER
		return;
	NS_ENDHANDLER

	if (! syncInfo)
		return;

	// remove the first two lines
	myRange.location = 0;
	myRange.length = 1;
	NS_DURING
	[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
	NS_HANDLER
	return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	NS_DURING
	[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
	NS_HANDLER
	return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];

	 // if fileName != nil, then find "(filename" in syncInfo and replace syncInfo by everything
	// after this line until the matching ")"

	if (fileName != nil) {
		NSString *initialPart = [[[[self fileURL] path] stringByStandardizingPath] stringByDeletingLastPathComponent]; //get root complete path, minus root name
		initialPart = [initialPart stringByAppendingString:@"/"];
		// The source's path is written the same way as the root's, so /private/tmp and /tmp match.
		NSString *sourcePath = [fileName stringByStandardizingPath];
		myRange = [sourcePath rangeOfString: initialPart options:NSCaseInsensitiveSearch]; //see if this forms the first part of the source file's path
		if ((myRange.location == 0) && (myRange.length <= [sourcePath length])) {
			expectedFileName = [sourcePath substringFromIndex: myRange.length]; //and remove it, so we have a relative path from root
			expectedFileName = [expectedFileName stringByDeletingPathExtension];
			expectedString = @"(";
			expectedString = [expectedString stringByAppendingString:expectedFileName];
		} else
			return;
		
		myRange = [syncInfo rangeOfString: expectedString];
		
		if (myRange.location == NSNotFound) {
			expectedString = @"(./";
			expectedString = [expectedString stringByAppendingString:expectedFileName];
			myRange = [syncInfo rangeOfString: expectedString];
			if (myRange.location == NSNotFound)
				return;
		}
		
		NS_DURING
			[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
		syncInfo = [syncInfo substringFromIndex: end];
		
		// now search for matching ')'
		
		stringlength = [syncInfo length];
		myRange.location = 0;
		myRange.length = 1;
		skipping = NO;
		skipdepth = 0;
		found = NO;
		while (!found && (myRange.location < stringlength)) {
			NS_DURING
				[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			if (skipping) {
				if ([syncInfo characterAtIndex: start] == ')') {
					skipdepth--;
					if (skipdepth == 0)
						skipping = NO;
				}
			} else if ([syncInfo characterAtIndex: start] == '(') {
				skipping = YES;
				skipdepth++;
			} else if ([syncInfo characterAtIndex: start] == ')')
				found = YES;
			myRange.location = end;
		}
		
		if (!found)
			return;
		
		myRange.length = myRange.location;
		myRange.location = 0;
		syncInfo = [syncInfo substringWithRange: myRange];
	}


	// Search through syncInfo to find the first "l" line greater than or equal
	// to our line; set syncNumber to the "pdfsync"-number of this entry
	// In this search, ignore any "(" and all lines between that and the matching
	// ")"

	stringlength = [syncInfo length];

	myRange.location = 0;
	myRange.length = 1;
	synclineFound = NO;
	syncNumber = 0;
	skipping = NO;
	skipdepth = 0;
	while (myRange.location < stringlength) {
		NS_DURING
			[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
		NS_HANDLER
			return;
		NS_ENDHANDLER
		if (skipping) {
			if ([syncInfo characterAtIndex: start] == ')') {
				skipdepth--;
				if (skipdepth == 0)
					skipping = NO;
			}
		} else if ([syncInfo characterAtIndex: start] == '(') {
			skipping = YES;
			skipdepth++;
		} else if ([syncInfo characterAtIndex: start] == 'l') {
			newRange.location = start;
			newRange.length = end - start;
			keyLine = [syncInfo substringWithRange: newRange];
			// NSLog(keyLine);
			
			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			if (searchResultRange.location == NSNotFound)
				return;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			keyLine = [keyLine substringWithRange: newRange];
			//  NSLog(keyLine);
			// NSLog(@" ");
			syncNumber = [keyLine integerValue]; // number of entry
			
			searchResultRange = [keyLine rangeOfString: @" "];
			if (searchResultRange.location == NSNotFound)
				return;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			keyLine = [keyLine substringWithRange: newRange];
			searchResultRange = [keyLine rangeOfCharacterFromSet: [NSCharacterSet decimalDigitCharacterSet]];
			if (searchResultRange.location == NSNotFound)
				return;
			newRange.location = searchResultRange.location;
			newRange.length = [keyLine length] - newRange.location;
			keyLine = [keyLine substringWithRange: newRange];
			syncLine = [keyLine integerValue]; //line number of entry
			synclineFound = YES;
			if (syncLine >= line)
				break;
		}
		myRange.location = end;
	}

	
	if (!synclineFound)
		return;
	
	
	// now syncNumber is the entry number of the item we want. We must next find the
	// entry "p syncNumber * *". This number will follow a page number, "s pageNumber"
	// and this pageNumber is the number we want
	
	// the technique is to go through the .pdfsync file line by line. If a line starts with "s" we
	// record that page number. If a line starts with "p number *  *" or "p* number * *" we see if number = syncNumber.
	// If so, then the current page number is the one we want. If we don't find it, we just return
	
	// But if the entry comes at the start of the file, it will not follow a page number.
	// So we must search for the first page in the syncInfo file and then back up one page
	
	// Debugging has caused me to discover that some "l" lines in the pdfsync file have no matching
	// "p" lines. So this code starts with an "l" line with a given syncNumber, and then iterates
	// the search 20 times with higher and higher syncNumbers before giving up
	
	NS_DURING
    syncInfo = [NSString stringWithContentsOfFile:infoFile usedEncoding: &theEncoding error:NULL];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	
	// remove the first two lines
	myRange.location = 0;
	myRange.length = 1;
	NS_DURING
		[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	NS_DURING
		[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
	NS_HANDLER
		return;
	NS_ENDHANDLER
	syncInfo = [syncInfo substringFromIndex: end];
	
	
	found = NO;
	NSInteger i = 0;
	while (!found && (i < 20)) {
		i++;
		pdfPage = -1;
		stringlength = [syncInfo length];
		myRange.location = 0;
		myRange.length = 1;
		line = 0;
		found = NO;
		while ((! found) && (myRange.location < stringlength)) {
			NS_DURING
				[syncInfo getLineStart: &start end: &end contentsEnd: nil forRange: myRange];
			NS_HANDLER
				return;
			NS_ENDHANDLER
			if ([syncInfo characterAtIndex: start] == 's') {
				newRange.location = start + 1;
				newRange.length = end - start - 1;
				NS_DURING
					keyLine = [syncInfo substringWithRange: newRange];
				NS_HANDLER
					return;
				NS_ENDHANDLER
				pdfPage = [keyLine integerValue];
				pdfPage--;
			} else if ([syncInfo characterAtIndex:start] == 'p') {
				if ([syncInfo characterAtIndex:(start + 1)] == ' ') {
					newRange.location = start + 1;
					newRange.length = end - start - 1;
				} else {
					newRange.location = start + 2;
					newRange.length = end - start - 2;
				}
				NS_DURING
					keyLine = [syncInfo substringWithRange: newRange];
				NS_HANDLER
					return;
				NS_ENDHANDLER
				if ([keyLine integerValue] == syncNumber)
					found = YES;
			}
			myRange.location = end;
		}
		syncNumber++;
	}

	if (!found)
		return;

   // [pdfView displayPage:pdfPage];
   // [pdfWindow makeKeyAndOrderFront: self];
   pdfPage++;
  [(MyPDFKitView *)self.pdfKitWindow.activeView goToKitPageNumber: pdfPage];
    [self showPreviewAfterSourceSync];

}

// After a sync from the source, the Preview shows the place: its own window comes forward, or the
// window that shows both comes forward with the side of the Preview open. A file of this root in a
// window of its own may cover that window (#118).
- (void)showPreviewAfterSourceSync
{
    if (! useFullSplitWindow) {
        [self.pdfKitWindow makeKeyAndOrderFront: self];
        return;
    }
    [self revealFullSplitSide: NO];
    if (! [fullSplitWindow isKeyWindow])
        [fullSplitWindow makeKeyAndOrderFront: self];
}

// The piece of the source searched for in the PDF: up to window characters on each side of
// center, inside the text. An empty range when there is nothing to search (#118).
static NSRange TSSearchSyncRange(NSInteger center, NSUInteger window, NSUInteger length)
{
    if (length == 0 || center < 0 || (NSUInteger)center > length)
        return NSMakeRange(0, 0);
    NSUInteger middle = (NSUInteger)center;
    NSUInteger start = middle >= window ? middle - window : 0;
    NSUInteger end = MIN(middle + window, length - 1);
    if (end <= start)
        return NSMakeRange(start, 0);
    return NSMakeRange(start, end - start);
}

- (BOOL)doNewPreviewSyncWithFilename:(NSString *)fileName andLine:(NSInteger)line andCharacterIndex:(NSUInteger)idx andTextView:(id)aTextView
{
	NSString			*theText, *searchText;
	NSUInteger		theIndex;
	NSInteger					testIndex;
	NSRange				theRange;
	NSUInteger		searchWindow, length;
	NSInteger					numberOfTests;
	NSArray				*searchResults;
	PDFSelection		*mySelection;
	NSArray				*myPages;
	PDFPage				*thePage;
	NSRect				selectionBounds;
	
	 [self.myPDFKitView cancelSearch];

// I now try a new method. We will pick a string of length 10, first surrounding the text where
// the click occurred. If it isn't found, we'll back up 5 characters at a time for 20 times, repeating
// the search. If that fails, we'll go forward 5 characters at a time for 20 times, repeating the
// search. If we still get nothing, we'll declare a failure.

	searchWindow = 10;

	theText = [aTextView string];
	length = [theText length];

	theIndex = idx;
	testIndex = theIndex;
	numberOfTests = 1;

	while ((numberOfTests < 20) && (testIndex >= 0)) {

		// get surrounding letters back and forward
		theRange = TSSearchSyncRange(testIndex, searchWindow, length);
		testIndex = testIndex - 5;
		numberOfTests++;
		if (theRange.length == 0)
			continue;
		searchText = [theText substringWithRange: theRange];

	// search for this in the pdf
		[self.myPDFKitView setProtectFind: YES];
		searchResults = [[self.myPDFKitView document] findString: searchText withOptions: NSCaseInsensitiveSearch];
		[self.myPDFKitView setProtectFind: NO];
		if ([searchResults count] == 1) {
			mySelection = [searchResults objectAtIndex:0];
			myPages = [mySelection pages];
			if ([myPages count] == 0)
				return NO;
			thePage = [myPages objectAtIndex:0];
			selectionBounds = [mySelection boundsForPage: thePage];
			
			[(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark:selectionBounds];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
			[self.pdfKitWindow.activeView goToPage: thePage];
			[self.pdfKitWindow.activeView setCurrentSelection: mySelection];
			[(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
			[self.pdfKitWindow.activeView setCurrentSelection: nil];
			[self.pdfKitWindow.activeView display];
			[self showPreviewAfterSourceSync];
			
			/*
			[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];
			[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];
			[self.pdfKitWindow.activeView setDrawMark: YES];
			[self.pdfKitWindow.activeView goToPage: thePage];
			[self.pdfKitWindow.activeView display];
			[self.pdfKitWindow makeKeyAndOrderFront:self];
			*/
			return YES;
		}
	}

	testIndex = theIndex + 5;
	numberOfTests = 2;
	while ((numberOfTests < 20) && (testIndex < length)) {

		// get surrounding letters back and forward
		theRange = TSSearchSyncRange(testIndex, searchWindow, length);
		testIndex = testIndex + 5;
		numberOfTests++;
		if (theRange.length == 0)
			continue;
		searchText = [theText substringWithRange: theRange];

	// search for this in the pdf
		[self.myPDFKitView setProtectFind: YES];
		searchResults = [[self.myPDFKitView document] findString: searchText withOptions: NSCaseInsensitiveSearch];
		[self.myPDFKitView setProtectFind: NO];
		if ([searchResults count] == 1) {
			mySelection = [searchResults objectAtIndex:0];
			myPages = [mySelection pages];
			if ([myPages count] == 0)
				return NO;
			thePage = [myPages objectAtIndex:0];
			selectionBounds = [mySelection boundsForPage: thePage];
			// replace "myPDFKitView" below by "[myPDFKitWindow activeView]"
			
			[(MyPDFKitView *)self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setBoundsForMark:selectionBounds];
			[(MyPDFKitView *)self.pdfKitWindow.activeView setDrawMark: YES];
			[self.pdfKitWindow.activeView goToPage: thePage];
			[self.pdfKitWindow.activeView setCurrentSelection: mySelection];
			[(MyPDFKitView *)self.pdfKitWindow.activeView scrollSyncSelectionToVisible:self];
			[self.pdfKitWindow.activeView setCurrentSelection: nil];
			[self.pdfKitWindow.activeView display];
			[self showPreviewAfterSourceSync];
			
			/*
			[self.pdfKitWindow.activeView setIndexForMark: [[self.myPDFKitView document] indexForPage: thePage]];
			[self.pdfKitWindow.activeView setBoundsForMark: selectionBounds];
			[self.pdfKitWindow.activeView setDrawMark: YES];
			[self.pdfKitWindow.activeView goToPage: thePage];
			[self.pdfKitWindow.activeView display];
			*/
			
			return YES;
		}
	}

	return NO;

}

//=============================================================================
// nofification methods
//=============================================================================

// Poll the path rather than an inode, so atomic saves and recreation work.
- (NSString *)externalPDFPath
{
    NSString *path = self.fileURL.path;
    if ([path.pathExtension.lowercaseString isEqualToString:@"pdf"] || [self isIllustratorPreview]) return path;
    return [[path stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
}

// Whether the PDF on display may be checked against its file. It is checked when
// the user returns to the preview, and continuously while PdfRefresh is on;
// PDF-only documents additionally retain the PdfFileRefresh opt-out.
- (BOOL)externalPDFChecksAllowed
{
    if (self.externalPDFObservationClosed ||
        (self.documentType != isTeX && self.documentType != isPDF)) return NO;
    return self.documentType != isPDF || [SUD boolForKey:PdfFileRefreshKey];
}

// Continuous observation with a timer, for all editors.
- (BOOL)externalPDFObservationEnabled
{
    return [self externalPDFChecksAllowed] && [SUD boolForKey:PdfRefreshKey];
}

// Register only after the document kind and root are resolved.
- (void)configureExternalPDFObservation
{
    if (self.externalPDFObservationClosed ||
        (self.documentType != isTeX && self.documentType != isPDF)) return;
    [[NSNotificationCenter defaultCenter] removeObserver:self
        name:NSUserDefaultsDidChangeNotification object:SUD];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(externalPDFSettingsChanged:)
        name:NSUserDefaultsDidChangeNotification object:SUD];
    for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSWindowDidBecomeKeyNotification]) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:name object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(externalPDFPreviewActivated:)
            name:name object:nil];
    }
    [self startExternalPDFObservation];
}

- (void)stopExternalPDFObservation
{
    self.externalPDFObservationClosed = YES;
    self.externalPDFGeneration++;
    [[NSNotificationCenter defaultCenter] removeObserver:self
        name:NSUserDefaultsDidChangeNotification object:SUD];
    for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSWindowDidBecomeKeyNotification])
        [[NSNotificationCenter defaultCenter] removeObserver:self name:name object:nil];
    [self stopFollowingExternalPDF];
    [self.pdfRefreshTimer invalidate];
    self.pdfRefreshTimer = nil;
    if (self.pdfActivity) [[NSProcessInfo processInfo] endActivity:self.pdfActivity];
    self.pdfActivity = nil;
}

// Returning to TeXShop or to the preview brings a PDF rewritten by another
// application up to date, whether or not PdfRefresh watches it continuously.
- (void)externalPDFPreviewActivated:(NSNotification *)notification
{
    NSWindow *window = self.myPDFKitView.window;
    if (!window || (notification.object != NSApp && notification.object != window)) return;
    if (!window.isVisible || [self externalPDFReloadBlocked]) return;
    [self checkExternalPDF:YES];
}

// After a check started by returning to the preview finds a change, check every
// second until the file has matched the display for three seconds, for at most
// two minutes. Times are taken from the uptime clock, which the user cannot set. A PDF still being written is then shown once complete, even if
// its writer pauses between pages, and so is the output of later typesetting
// passes, as with latexmk. This follows one
// change; continuous watching is the PdfRefresh timer, which makes it unneeded.
- (void)followExternalPDFChange
{
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    self.externalPDFQuietSince = now;
    if (self.pdfRefreshTimer || self.externalPDFFollowTimer) return;
    self.externalPDFFollowDeadline = now + 120;
    __weak TSDocument *weakSelf = self;
    self.externalPDFFollowTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        TSDocument *document = weakSelf;
        if (!document) { [timer invalidate]; return; }
        if (NSProcessInfo.processInfo.systemUptime > document.externalPDFFollowDeadline ||
            [document externalPDFReloadBlocked]) [document stopFollowingExternalPDF];
        else [document checkExternalPDF:YES];
    }];
    self.externalPDFFollowTimer.tolerance = 0.1;
}

- (void)stopFollowingExternalPDF
{
    [self.externalPDFFollowTimer invalidate];
    self.externalPDFFollowTimer = nil;
}

- (void)externalPDFSettingsChanged:(NSNotification *)notification
{
    if (TSPreferenceProfileIsApplying()) return;
    NSTimeInterval interval = MAX(0.5, [SUD doubleForKey:RefreshTimeKey]);
    if ([self externalPDFObservationEnabled] != (self.pdfRefreshTimer != nil) ||
        (self.pdfRefreshTimer && self.pdfRefreshTimer.timeInterval != interval))
        [self startExternalPDFObservation];
}

- (void)startExternalPDFObservation
{
    [self.pdfRefreshTimer invalidate];
    self.pdfRefreshTimer = nil;
    if (self.pdfActivity) [[NSProcessInfo processInfo] endActivity:self.pdfActivity];
    self.pdfActivity = nil;
    [self stopFollowingExternalPDF];
    self.externalPDFGeneration++;
    self.externalPDFPendingSignature = nil;
    self.externalPDFFailedSignature = nil;
    if (![self externalPDFObservationEnabled]) return;
    // An Illustrator file read from a copy has not been compared with its file: the first check does.
    if (!self.externalPDFLoadedSignature && ![self illustratorShownUnconfirmed]) {
        NSString *path = [self externalPDFPath], *changeTime = nil;
        NSString *signature = TSExternalPDFState(path, &changeTime);
        // A file changed since the PDF on display was read, as one with a password that was not
        // taken because it showed no pages while locked, is not taken for it: it is read (#70).
        // A new change time alone may be an overwrite that kept the size and modification time.
        if (!self.shownPDFSignature || ([signature isEqualToString:self.shownPDFSignature] &&
            (!self.shownPDFChangeTime || [changeTime isEqualToString:self.shownPDFChangeTime])))
            [self acceptExternalPDFAtPath:path signature:signature changeTime:changeTime document:self.myPDFKitView.document];
    } else [self prepareExternalPDFContent];
    self.pdfActivity = [[NSProcessInfo processInfo] beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                                   reason:@"Watch externally updated PDF"];
    __weak TSDocument *weakSelf = self;
    NSTimeInterval interval = MAX(0.5, [SUD doubleForKey:RefreshTimeKey]);
    self.pdfRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        if (weakSelf) [weakSelf refreshPDFWindow:timer];
        else [timer invalidate];
    }];
    self.pdfRefreshTimer.tolerance = MIN(0.1, interval / 5);
}

// Do not repeat a reload already completed by TeXShop itself.
// The state is taken before loading, so a later overwrite is still noticed.
- (void)notePDFLoadedAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime
{
    // A PDF that could not be read leaves the Preview with no document.
    self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;
    BOOL unchanged = signature && [path isEqualToString:[self externalPDFPath]] &&
        [signature isEqualToString:TSExternalPDFSignature(path)];
    self.shownPDFSignature = unchanged ? signature : nil;
    self.shownPDFChangeTime = unchanged ? changeTime : nil;
    // A PDF with a password may show no pages until it is unlocked; it is the PDF shown all the
    // same, and a change of its file is told apart from one of its metadata as for any other (#70).
    if (unchanged && (self.myPDFKitView.document.pageCount || self.myPDFKitView.document.isLocked)) {
        [self acceptExternalPDFAtPath:path signature:signature changeTime:changeTime document:self.myPDFKitView.document];
        self.externalPDFPendingSignature = nil;
        self.externalPDFGeneration++;
    }
}

// Remember the displayed content together with the file state it was read in.
- (void)acceptExternalPDFAtPath:(NSString *)path signature:(NSString *)signature changeTime:(NSString *)changeTime
                        document:(PDFDocument *)document
{
    [self setIllustratorShownUnconfirmed:NO];
    self.externalPDFLoadedSignature = signature;
    self.externalPDFLoadedChangeTime = changeTime;
    self.externalPDFLoadedContent = signature && changeTime ?
        [[TSExternalPDFContent alloc] initWithDocument:document path:path signature:signature changeTime:changeTime] : nil;
    [self prepareExternalPDFContent];
}

// A file read in place must be digested before it can change; the serial queue
// runs this ahead of any later check. Never digest on the main thread.
- (void)prepareExternalPDFContent
{
    TSExternalPDFContent *content = self.externalPDFLoadedContent;
    if (!content || ![self externalPDFChecksAllowed]) return;
    if (!self.externalPDFQueue)
        self.externalPDFQueue = dispatch_queue_create("org.texshop.external-pdf", DISPATCH_QUEUE_SERIAL);
    dispatch_async(self.externalPDFQueue, ^{ [content prepareDigest]; });
}

// Do not compete with typesetting or discard locally edited PDF annotations.
// taskDone can stay NO after an AppleScript command that starts no job.
// Unsaved annotations, the question about them, or a typeset run that will replace the PDF.
- (BOOL)annotationsKeepPDF
{
    PDFDocument *model = self.annotationModel;
    [self checkAnnotationAutosaveFile];
    return TSAnnotationIsDirty(model) || !TSAnnotationEditingAllowed(model) || [self annotationTextPending];
}

- (BOOL)externalPDFReloadBlocked
{
    return ![self externalPDFChecksAllowed] || self.texTask.running ||
        [self annotationsKeepPDF] || self.myPDFKitView.document.isFinding ||
        self.myPDFKitView2.document.isFinding || (self.pdfKitWindow.previewClosed && !_externalEditor);
}

- (void)refreshPDFWindow:(NSTimer *)timer
{
    [self checkExternalPDF:NO];
}

// A timer check loads a changed PDF only after a second, unchanged observation,
// so that it does not load each chunk of a writer's output. An immediate check,
// made when the user returns to the preview, loads the PDF as soon as PDFKit can
// open it: TeX engines write the page tree and cross-reference table last, so a
// PDF still being written does not open, and the previous display stays.
- (void)checkExternalPDF:(BOOL)immediate
{
    if ([self externalPDFReloadBlocked]) {
        self.externalPDFPendingSignature = nil;
        self.externalPDFGeneration++;
        return;
    }
    // Skip ticks while a check is running, e.g. on a stalled volume, so checks
    // never pile up and observations stay at least one interval apart.
    if (self.externalPDFCheckRunning) return;
    if (!self.externalPDFQueue)
        self.externalPDFQueue = dispatch_queue_create("org.texshop.external-pdf", DISPATCH_QUEUE_SERIAL);
    self.externalPDFCheckRunning = YES;
    NSUInteger generation = ++self.externalPDFGeneration;
    NSString *path = [self externalPDFPath], *loaded = self.externalPDFLoadedSignature;
    NSString *loadedChangeTime = self.externalPDFLoadedChangeTime;
    TSExternalPDFContent *content = self.externalPDFLoadedContent;
    NSString *pending = self.externalPDFPendingSignature;
    NSString *failed = NSDate.timeIntervalSinceReferenceDate < self.externalPDFFailedRetryTime ?
        self.externalPDFFailedSignature : nil;
    // The worker never touches the document; only this main-queue block does.
    __weak TSDocument *weakSelf = self;
    void (^finish)(NSString *, NSString *, NSString *, BOOL, BOOL, PDFDocument *, NSDate *) =
        ^(NSString *key, NSString *signature, NSString *changeTime, BOOL matching, BOOL attempted, PDFDocument *replacement, NSDate *modified) {
            [weakSelf finishExternalPDFCheck:generation path:path key:key signature:signature changeTime:changeTime
                                    matching:matching attempted:attempted replacement:replacement modified:modified
                                   immediate:immediate];
        };
    dispatch_async(self.externalPDFQueue, ^{
        NSString *changeTime = nil;
        NSString *signature = TSExternalPDFState(path, &changeTime), *key = signature;
        if ([signature isEqualToString:loaded]) {
            key = nil;
            // Unchanged metadata with a new ctime is usually only new extended
            // attributes, but an in-place overwrite that restores the modification
            // time looks the same. Compare the content once per change time; a
            // difference already found for this state is not compared again.
            if (changeTime && loadedChangeTime && ![changeTime isEqualToString:loadedChangeTime]) {
                NSString *candidate = [NSString stringWithFormat:@"%@@%@", signature, changeTime];
                if ([candidate isEqualToString:pending] || [candidate isEqualToString:failed] ||
                    ![content matchesFileAtPath:path signature:signature changeTime:changeTime]) key = candidate;
            } else changeTime = nil;
        }
        // Without a key, a change time is reported only for content found to be the same.
        // A state turned down a moment ago is not tried again, but it does not match the
        // display; neither does a file that is missing for the moment.
        BOOL matching = signature && !key;
        if ([key isEqualToString:failed]) key = changeTime = nil;
        // Two unchanged observations avoid loading each chunk of a writer's output.
        BOOL attempted = key && (immediate || [key isEqualToString:pending]);
        PDFDocument *replacement = attempted ? TSExternalPDFSnapshot(path, signature) : nil;
        NSDate *modified = replacement ? [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL]
                                          objectForKey:NSFileModificationDate] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            finish(key, signature, changeTime, matching, attempted, replacement, modified);
        });
    });
}

// Apply a check only if nothing has superseded it and reloading is still allowed.
// A key identifies a changed file state for stability checks and back-off; it is
// nil when nothing needs reloading. Matching means the file was found to hold
// the displayed content.
- (void)finishExternalPDFCheck:(NSUInteger)generation path:(NSString *)path key:(NSString *)key
                     signature:(NSString *)signature changeTime:(NSString *)changeTime matching:(BOOL)matching
                     attempted:(BOOL)attempted replacement:(PDFDocument *)replacement modified:(NSDate *)modified
                     immediate:(BOOL)immediate
{
    self.externalPDFCheckRunning = NO;
    if (generation == self.externalPDFGeneration && [path isEqualToString:[self externalPDFPath]])
        [self applyExternalPDFPath:path key:key signature:signature changeTime:changeTime matching:matching
                         attempted:attempted replacement:replacement modified:modified immediate:immediate];
}

- (void)applyExternalPDFPath:(NSString *)path key:(NSString *)key signature:(NSString *)signature
                  changeTime:(NSString *)changeTime matching:(BOOL)matching attempted:(BOOL)attempted
                 replacement:(PDFDocument *)replacement modified:(NSDate *)modified immediate:(BOOL)immediate
{
    if (immediate) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (key) [self followExternalPDFChange];
        // A file that does not open yet is not quiet, however long it stays the same.
        else if (!matching) self.externalPDFQuietSince = now;
        // Quiet time is measured, not counted, so returning to the preview several
        // times in a row does not shorten it. The third check of the one-second
        // timer ends it, allowing for the timer's tolerance.
        else if (self.externalPDFFollowTimer && now - self.externalPDFQuietSince > 2.5) [self stopFollowingExternalPDF];
    }
    if (!key || [self externalPDFReloadBlocked]) {
        // The same content under a new change time: remember the time, so the
        // content is not compared again.
        if (!key && changeTime && [signature isEqualToString:self.externalPDFLoadedSignature])
            self.externalPDFLoadedChangeTime = changeTime;
        self.externalPDFPendingSignature = nil;
        return;
    }
    if (!attempted) {
        self.externalPDFPendingSignature = key;
        return;
    }
    if (!replacement) {
        // Back off repeated invalid files, but retry even when coarse filesystem
        // timestamps cannot distinguish a completed write from its partial file.
        self.externalPDFFailedSignature = key;
        self.externalPDFFailedRetryTime = NSDate.timeIntervalSinceReferenceDate + 30;
        return;
    }
    self.externalPDFFailedSignature = nil;

    PDFfromKit = YES;
    TSExternalPDFPosition first = TSExternalPDFCapture(self.myPDFKitView);
    BOOL split = self.pdfKitWindow.windowIsSplit;
    TSExternalPDFPosition second = TSExternalPDFCapture(self.myPDFKitView2);
    if (split)
        [self.myPDFKitView2 prepareSecond];
    [self.myPDFKitView reShowWithDocument:replacement];
    self.loadedPDFPath = self.myPDFKitView.document != nil ? path : nil;
    if (split) {
        [self.myPDFKitView2 setDocument:self.myPDFKitView.document];
        [self.myPDFKitView2 reShowForSecond];
    }
    TSExternalPDFRestore(self.myPDFKitView, first);
    if (split)
        TSExternalPDFRestore(self.myPDFKitView2, second);
    [self acceptExternalPDFAtPath:path signature:signature changeTime:changeTime document:replacement];
    self.shownPDFSignature = signature;
    self.shownPDFChangeTime = changeTime;
    self.externalPDFPendingSignature = nil;
    self.pdfLastModDate = modified;
    if (!_externalEditor && self.documentType != isPDF) {
        if (self.useOldSyncParser) [self allocateSyncScannerOld];
        else if (!self.useConTeXtSyncParser) [self allocateSyncScanner];
    }
    [self.pdfKitWindow setRepresentedFilename:path];
    [self showPreviewTitleForPath:path];
    [self fillLogWindowIfVisible];
    if (!immediate && _externalEditor && ([SUD boolForKey:BringPdfFrontOnAutomaticUpdateKey] || !self.pdfKitWindow.isVisible)) {
        [NSApp activateIgnoringOtherApps:YES];
        [self.pdfKitWindow makeKeyAndOrderFront:self];
    }
}


// the next routine is used by applescript; the previous routine should be
// rewritten to use this code
- (void)refreshPDFAndBringFront:(BOOL)front
{
	[self refreshPDFAndBringFront: front interactive: YES];
}

- (BOOL)refreshPDFAndBringFront:(BOOL)front interactive:(BOOL)interactive
{
	return [self refreshPDFAndBringFront: front interactive: interactive orderWindow: YES];
}

// NO: the PDF was not read again. Without orderWindow, the Preview window is left where it is.
- (BOOL)refreshPDFAndBringFront:(BOOL)front interactive:(BOOL)interactive orderWindow:(BOOL)orderWindow
{
	NSPDFImageRep	*tempRep;
	NSString		*pdfPath = [self previewPDFPath];
	BOOL			read = NO;

	[self setIllustratorRefreshError: 0];
	if (! [[NSFileManager defaultManager] fileExistsAtPath: pdfPath]) {
		if ([self isIllustratorPreview]) {
			[self setIllustratorRefreshError: fnfErr];
			if (interactive)
				NSBeep();
		}
		return NO;
	}
	// Typesetting that will replace the PDF runs: it is not read now, and it stays locked (Issue #92).
	if (TSAnnotationEditingLockOwner(self.annotationModel) != TSAnnotationTokenNone) {
		if (interactive)
			NSBeep();
		return NO;
	}
	// Unsaved annotations are asked about first (Issue #92).
	if (! TSAnnotationGuardGoesOn([self guardAnnotationsWithToken: TSAnnotationTokenRefresh interactive: interactive]))
		return NO;
	if ([self annotationModelMayBeDiscardedWithToken: TSAnnotationTokenRefresh]) {
		// An Illustrator file is read as the Preview reads its PDF, and the PDF checked is the one shown:
		// NSPDFImageRep reads a file named .pdf only. A file that does not read leaves the PDF shown.
		PDFDocument *checked = nil;
		NSString *checkedSignature = nil, *checkedChangeTime = nil;
		BOOL readable;
		if ([self isIllustratorPreview]) {
			checked = [self readIllustratorPDFAtPath: pdfPath signature: &checkedSignature changeTime: &checkedChangeTime];
			readable = checked != nil;
			if (! readable) {
				[self setIllustratorRefreshError: errAECorruptData];
				if (interactive)
					NSBeep();
			}
		} else {
			tempRep = (NSPDFImageRep *)[NSPDFImageRep imageRepWithContentsOfFile: pdfPath];
			readable = tempRep != nil && [tempRep pageCount] > 0;
		}
		if (! readable) {
			// Loading the PDF failed for some reason (e.g. maybe it is still being written),
			// so we should retry loading it a in a bit.
			_pdfRefreshTryAgain = YES;
		} else {
			PDFfromKit = YES;
			BOOL split = self.pdfKitWindow.windowIsSplit;
			if (split)
				[self.myPDFKitView2 prepareSecond];
			if (checked) {
				[self.myPDFKitView reShowWithDocument: checked];
				[self notePDFLoadedAtPath: pdfPath signature: checkedSignature changeTime: checkedChangeTime];
			} else
				[self.myPDFKitView reShowWithPath: pdfPath];
			// [[self.myPDFKitView document] retain];
			if (split) {
				[self.myPDFKitView2 setDocument: [self.myPDFKitView document]];
				[self.myPDFKitView2 reShowForSecond];
			}
			// SyncTeX follows the PDF read, as after typesetting.
			if (!_externalEditor && self.documentType != isPDF) {
				if (self.useOldSyncParser)
					[self allocateSyncScannerOld];
				else if (! self.useConTeXtSyncParser)
					[self allocateSyncScanner];
			}
			[self.pdfKitWindow setRepresentedFilename: pdfPath];
			[self showPreviewTitleForPath: pdfPath];
				[self fillLogWindowIfVisible];
			if (orderWindow && ((front) || (![self.pdfKitWindow isVisible]))) {
				[[NSApplication sharedApplication] activateIgnoringOtherApps: YES];
				[self.pdfKitWindow makeKeyAndOrderFront: self];
			}
			self.annotationPDFUpdatePending = NO;
			read = YES;
		}
	}
	[self revokeAnnotationDiscardWithToken: TSAnnotationTokenRefresh];
	return read;
}

// the next routine is used by applescript
// FIXME: This function appears to be nothing more than a glorified 'revert'.
// I.e. it just reloads the file from disk, which is exactly what 'revert' does.
// The only possible difference I can think of is the 'undo' behavior.
- (void)refreshTEXT
{
	NSString		*textPath;
	NSRange			myRange;

	textPath = [[self fileURL] path];

	if ([[NSFileManager defaultManager] fileExistsAtPath: textPath]) {

		NSData *myData = [NSData dataWithContentsOfFile:textPath];
		NSString *theString = [[NSString alloc] initWithData:myData encoding:_encoding];

		if (theString != nil) {
			theString = [[TSEncodingSupport sharedInstance] textForEditing: theString encoding: _encoding];
			[textView setString: theString];
	//		[theString release];
			if (fileIsTex) {
				if (windowIsSplit)
					[self splitWindow: self];
				[self setupTags];
				[self colorizeAll];
			}

			myRange.location = 0;
			myRange.length = 0;
			[textView setSelectedRange: myRange];
			[textWindow setInitialFirstResponder: textView];
			[textWindow makeFirstResponder: textView];
		}
	}
}

-(NSData *) availableDataOrError: (NSFileHandle *)file {
    for (;;)
    {
        @try {
            return [file availableData];
        } @catch (NSException *e) {
            if ([[e name] isEqualToString:NSFileHandleOperationException])
            {
                if ([[e reason] isEqualToString: @"*** -[NSConcreteFileHandle availableData]: Interrupted system call"])
                {
                    continue;
                }
                return nil;
            }
            @throw;
        }
    }  // for
}

- (void)checkLogFile
{
    NSStringEncoding    theEncoding = _encoding;
    NSRange             mainRange;
    NSString            *lineNumberString, *loopString;
    NSInteger           mainOffset;
    
    NSString    *myPath = [[self fileURL] path];
    NSString    *logPath = [[myPath stringByDeletingPathExtension] stringByAppendingPathExtension:@"log"];
    NSData      *logData = [NSData dataWithContentsOfFile:logPath];
    NSString    *logContents = logData ? [TSEncodingSupport displayStringForData:logData encoding:theEncoding] : nil;
    if (logContents == nil)
        return;
    
    /*
        mainRange = [logContents rangeOfString: @"Start of main material:"];
        if (mainRange.location != NSNotFound)
        {
            lineNumberString = [logContents substringFromIndex: mainRange.location + 23];
            mainOffset = [lineNumberString integerValue];
            if (mainOffset > 0)
                self.numberingCorrection = mainOffset - 1;
        }
     */
    
    loopString = logContents;

    if (self.automaticCorrection)
        do
        {
            mainRange = [loopString rangeOfString: @"Start of main material:"];
            if (mainRange.location != NSNotFound)
            {
                lineNumberString = [loopString substringFromIndex: mainRange.location + 23];
                mainOffset = [lineNumberString integerValue];
                if (mainOffset > 0)
                    self.numberingCorrection = mainOffset - 1;
                loopString = lineNumberString;
            }
        }
      while
          (mainRange.location != NSNotFound);
}
    
    
 

// Show a piece of TeX output in the console and look in it for errors.
- (void)showConsoleOutputData: (NSData *)myData
{
    // The run that wrote this output; a later run has a detector of its own.
    TSConsoleWaitDetector *detector = self.consoleWaitDetector;
    dispatch_async(process_queue, ^{
                NSString        *newOutput, *numberOutput, *searchString, *tempString, *loopString;
                NSRange        myRange, lineRange, searchRange, testRange, errorRange, pathRange, searchDotsRange, mainRange;
                NSInteger      error, mainOffset;
                NSUInteger    myLength;
                NSUInteger        start, end, start1, end1;
                NSStringEncoding    theEncoding;
                NSString    *thePath;
                NSNumber    *theNumber;
                NSString    *theNumberString, *theLine;
                NSString    *searchText, *lineNumberString;
                
                

                // theEncoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
            theEncoding = self->_encoding;
            // 1.35 (F) fix --- suggested by Kino-san: output that is not in the document's encoding
            newOutput = [TSEncodingSupport displayStringForData: myData encoding: theEncoding];
            
                loopString = newOutput;
            
          if (self.automaticCorrection)
             do
             {
                 mainRange = [loopString rangeOfString: @"Start of main material:"];
                 if (mainRange.location != NSNotFound)
                 {
                     lineNumberString = [loopString substringFromIndex: mainRange.location + 23];
                     mainOffset = [lineNumberString integerValue];
                     if (mainOffset > 0)
                         self.numberingCorrection = mainOffset - 1;
                     loopString = lineNumberString;
                 }
             }
            while
                 (mainRange.location != NSNotFound);
          
                
                
                
            
            myLength = [newOutput length];
            testRange.location = [newOutput length] - 2;
            testRange.length = 1;
            if ((self->makeError) && (myLength > 2) && (self->errorNumber < NUMBEROFERRORS)  &&
                    ([[newOutput substringWithRange: testRange] isEqualToString: @"?"])) {
                searchString = @"l.";
                lineRange.location = 0;
                lineRange.length = 1;
                while (lineRange.location < myLength) {
                    [newOutput getLineStart: &start end: &end contentsEnd: nil forRange: lineRange];
                    lineRange.location = end;
                    searchRange.location = start;
                    searchRange.length = end - start;
                    tempString = [newOutput substringWithRange: searchRange];
                    myRange = [tempString rangeOfString: searchString];
                    if ((myRange.location = 1) && (myRange.length > 0)) {
                        numberOutput = [tempString substringFromIndex:(myRange.location + 1)];
                        error = [numberOutput integerValue];
                        if ((error > 0) && (self->errorNumber < NUMBEROFERRORS)) {
                            self->errorLine[self->errorNumber] = error;
                            
                            // new code to find text just before error
                            if (self->errorText[self->errorNumber] != nil)
                //                [errorText[errorNumber] release];
                            self->errorText[self->errorNumber] = nil;
                            
                            searchDotsRange = [numberOutput rangeOfString: @"..."];
                            if (searchDotsRange.location == NSNotFound) {
                                searchDotsRange = [numberOutput rangeOfString: @" "];
                                if (searchDotsRange.location != NSNotFound) {
                                    searchText = [numberOutput substringFromIndex: (searchDotsRange.location + 1)];
                                    if (searchText != nil)
                                        self->errorText[self->errorNumber] = searchText ;
                                }
                            }
                            else {
                                searchText = [numberOutput substringFromIndex: (searchDotsRange.location + 3)];
                                if (searchText != nil)
                                    self->errorText[self->errorNumber]  = searchText ;
                            }
                                
                            
                            // new code to find file containing error
                            // ----------
                    //        if (errorLinePath[errorNumber] != nil)
                    //            [errorLinePath[errorNumber] release];
                            self->errorLinePath[self->errorNumber] = nil;
                            
                            theNumber = [NSNumber numberWithInteger:error];
                            theNumberString = [theNumber stringValue];
                            theLine = [[@":" stringByAppendingString: theNumberString] stringByAppendingString: @":"];
                            errorRange = [newOutput rangeOfString: theLine];
                            if (errorRange.location != NSNotFound) {
                                [newOutput getLineStart: &start1 end: &end1 contentsEnd: nil forRange: errorRange];
                                pathRange.location = start1;
                                pathRange.length = errorRange.location - pathRange.location;
                                thePath = [newOutput substringWithRange: pathRange];
                                self->errorLinePath[self->errorNumber] = thePath ;
                            }
                            // end of new code
                            // -----------
                            
                            // The console comes forward when TeX waits (TSConsoleWaitDetector).
                            self->errorNumber++;
                        }
                    }
                }
            }

            dispatch_sync(dispatch_get_main_queue(), ^{ // GUI stuff should happen on main thread
                self->typesetStart = YES;
                TSAppendConsoleOutput(self->outputText, newOutput,
                    self->consoleCleanStart ? nil : [NSColor redColor]);
                [detector receiveOutput: newOutput];
                });
    //        [newOutput release];
            });
}

- (void) writeTexOutput: (NSNotification *)aNotification
{
    NSString        *texloganalyserString;
    NSData        *texloganalyserData;

    NSFileHandle *myFileHandle = [aNotification object];
    if (myFileHandle == self.readHandle) {
        // NSData* myData = [[aNotification userInfo] objectForKey:@"NSFileHandleNotificationDataItem"];
        NSData* myData = [self availableDataOrError: myFileHandle];
//        myData = [myFileHandle availableData];
        // A character can be split between two pieces of output; keep its start for the next one.
        if (_consoleCarryHandle != myFileHandle)
            _consoleCarry = nil;
        _consoleCarryHandle = myFileHandle;
        BOOL atEnd = (myData.length == 0);
        if (_consoleCarry.length) {
            NSMutableData *joined = [_consoleCarry mutableCopy];
            if (myData)
                [joined appendData: myData];
            myData = joined;
        }
        _consoleCarry = nil;
        NSUInteger generation = ++_consoleCarryGeneration;
        NSUInteger incomplete = atEnd ? 0 : [TSEncodingSupport lengthOfIncompleteCharacterAtEndOfData: myData encoding: _encoding];
        if (incomplete) {
            _consoleCarry = [myData subdataWithRange: NSMakeRange(myData.length - incomplete, incomplete)];
            myData = [myData subdataWithRange: NSMakeRange(0, myData.length - incomplete)];
            // Show what is kept if nothing more comes soon, as when TeX waits for input, but go on
            // keeping the start of a character, so that it can still join the rest of it.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (generation == self->_consoleCarryGeneration && self->_consoleCarryHandle == myFileHandle
                    && self.readHandle == myFileHandle && self->_consoleCarry.length) {
                    NSData *kept = self->_consoleCarry;
                    NSUInteger unfinished = [TSEncodingSupport lengthOfUnfinishedCharacterAtEndOfData: kept encoding: self->_encoding];
                    self->_consoleCarry = unfinished ? [kept subdataWithRange: NSMakeRange(kept.length - unfinished, unfinished)] : nil;
                    if (kept.length > unfinished)
                        [self showConsoleOutputData: [kept subdataWithRange: NSMakeRange(0, kept.length - unfinished)]];
                }
            });
        }
        if ([myData length])
            [self showConsoleOutputData: myData];
        // Wait for more output even when all of this piece was kept for the next one.
        if (! atEnd)
            [self.readHandle waitForDataInBackgroundAndNotify];
    }
    else if (myFileHandle == self.texloganalyserHandle) {
        texloganalyserData = [self availableDataOrError: myFileHandle];
        // texloganalyserData = [[aNotification userInfo] objectForKey:@"NSFileHandleNotificationDataItem"];
        if ([texloganalyserData length]) {
            texloganalyserString = [TSEncodingSupport displayStringForData: texloganalyserData encoding: _encoding];
            // NSLog(texloganalyserString);
            
            // [self.logTextView insertText: texloganalyserString];
            
            NSRange theRange = [self.logTextView selectedRange];
            theRange.length = [texloganalyserString length];
            [self.logTextView replaceCharactersInRange: [self.logTextView selectedRange] withString: texloganalyserString];
            [self.logTextView scrollRangeToVisible: [self.logTextView selectedRange]];
             // [self.texloganalyserHandle readInBackgroundAndNotify];
            [self.texloganalyserHandle waitForDataInBackgroundAndNotify];
        }
        
        
        
        
        
        
        
    }
    
   
    
}
    
    



// Code by Nicolas Ojeda Bar, modified by Martin Heusse
- (NSInteger) textViewCountTabs: (NSTextView *) aTextView andSpaces: (NSInteger *) spaces
{
	NSInteger startLocation = [aTextView selectedRange].location - 1, tabCount = 0;
	unichar currentChar;

	if (startLocation < 0)
		return 0;

	while ((currentChar = [[aTextView string] characterAtIndex: startLocation]) != '\n') {

		if (currentChar != '\t' && currentChar != ' ') {
			tabCount = 0;
			*spaces = 0;
		} else {
			if (currentChar == '\t')
				++ tabCount;

			if (currentChar == ' ' && tabCount == 0)
				++ *spaces;
		}
		startLocation --;
		if (startLocation < 0)
			break;
	}

	return tabCount;
}

// Code by Nicolas Ojeda Bar, slightly modified by Martin Heusse
- (BOOL) textView: (NSTextView *) aTextView doCommandBySelector: (SEL)
	aSelector
{

	if (aSelector == @selector (insertNewline:)) {
		NSInteger n, indentTab, indentSpace = 0;

		indentTab = [self textViewCountTabs: textView andSpaces: &indentSpace];
		[aTextView insertNewline: self];

		for (n = 0; n < indentTab; ++ n)
			[aTextView insertText: @"\t" replacementRange: NSMakeRange(NSNotFound, 0)];
		for (n = 0; n < indentSpace; ++ n)
			[aTextView insertText: @" " replacementRange: NSMakeRange(NSNotFound, 0)];

		return YES;
	}

	return NO;
}

// The notice's object: a command (a template of one piece) or the pieces of a template; whether it was inserted is
// told back under TSSpecialInsertionOutcomeKey of its userInfo. The window it is for, under
// TSSpecialInsertionTargetWindowKey, else the main window, is this document's source window or one window.
- (void)insertFromNotification:(NSNotification *)notification undoKey:(NSString *)key
{
	id target = [notification userInfo][TSSpecialInsertionTargetWindowKey];
	if ([target isKindOfClass:[NSWindow class]]) {
		if (target != [self textWindow] && target != fullSplitWindow)
			return;
	} else if (!(([[self textWindow] isMainWindow]) || ([fullSplitWindow isMainWindow])))
		return;
	id object = [notification object];
	TSSpecialInsertionTemplate *insertion = [object isKindOfClass:[TSSpecialInsertionTemplate class]] ? object
		: [object isKindOfClass:[NSString class]] ? [TSSpecialInsertionTemplate templateWithString:object] : nil;
	if (insertion == nil)
		return;
	BOOL inserted = [self insertSpecialTemplate:insertion undoKey:key];
	TSSpecialInsertionOutcome *outcome = [notification userInfo][TSSpecialInsertionOutcomeKey];
	if (inserted && [outcome isKindOfClass:[TSSpecialInsertionOutcome class]])
		outcome.inserted = YES;
}

- (void)doCompletion:(NSNotification *)notification
{
	[self insertFromNotification:notification undoKey:NSLocalizedString(@"LaTeX Panel", @"LaTeX Panel")];
}

- (void)doMatrix:(NSNotification *)notification
{
	[self insertFromNotification:notification undoKey:NSLocalizedString(@"Matrix Panel", @"Matrix Panel")];
}


- (void) changeAutoComplete: sender
{
	doAutoComplete = ! doAutoComplete;
	[self fixAutoMenu];
}

// added by Terada (- (void) changeShowFullPath:)
- (void) changeShowFullPath: sender
{
    // This document's windows only, while it is open; Settings › General decides how documents open (Issue #117).
    showFullPath = ! showFullPath;
	[self fixShowFullPathButton];
	[self.standardController synchronizeWindowTitleWithDocumentName];
	if ([self.windowControllers containsObject: self.splitController])
		[self.splitController synchronizeWindowTitleWithDocumentName];
	[self refreshPreviewTitle];
	[self refreshConsoleTitle];
}


- (BOOL) showsFullPath
{
	return showFullPath;
}

// The single window's toolbar has its own Show Full Path button, made like the source window's.
- (NSButton *) showFullPathSplitButton
{
	if (self.fullPathSplitButton == nil) {
		NSButton *button = [NSButton checkboxWithTitle: (showFullPathButton ? [showFullPathButton title] : NSLocalizedStringFromTable(@"tiLabelShowFullPath", @"ToolbarItems", @"ShowFullPath"))
												target: self action: @selector(changeShowFullPath:)];
		if (showFullPathButton) {
			[button setFont: [showFullPathButton font]];
			[button setControlSize: [showFullPathButton controlSize]];
			[button setFrameSize: [showFullPathButton frame].size];
		}
		[button setState: showFullPath ? NSControlStateValueOn : NSControlStateValueOff];
		self.fullPathSplitButton = button;
	}
	return self.fullPathSplitButton;
}

// The Preview window and the console keep the path they show, so that their titles can follow
// Show Full Path at once, whenever and however they were named (TSWindowTitles.h).
- (void) showPreviewTitleForPath: (NSString *)path
{
	self.previewTitlePath = path;
	[self refreshPreviewTitle];
}

// The older image window shows a PDF converted into a temporary folder from a PostScript or
// DVI file; it is named after the PDF beside that file.
- (void) showImageTitleForPath: (NSString *)path
{
	self.imageTitlePath = path;
	[self refreshPreviewTitle];
}

// A document that is a PDF opened by itself, not a source or a PostScript or DVI file.
- (BOOL) documentIsPDF
{
	NSURL *url = [self fileURL];
	return !fileIsTex && url != nil && ([[[url pathExtension] lowercaseString] isEqualToString: @"pdf"] || [self isIllustratorPreview]);
}

- (BOOL) isIllustratorPreview
{
	return _illustratorPreview;
}

+ (BOOL) isIllustratorPath: (NSString *)path
{
	return TSIsIllustratorPath(path);
}

// An Illustrator file is read once, as a PDF; reading it again (a revert) leaves the preview, which follows
// its file as a PDF does. A document AppKit restores from another file has its own URL already: that file
// is read. YES when the file is an Illustrator file, with what reading it gave in result.
- (BOOL) readIllustratorFileOpenedAtURL: (NSURL *)absoluteURL result: (BOOL *)result error: (NSError **)outError
{
	NSURL *illustratorURL = [self fileURL] ?: absoluteURL;
	if (_illustratorPreview) {
		*result = YES;
		return YES;
	}
	if (! TSIsIllustratorPath(illustratorURL.path))
		return NO;
	// The name tells an Illustrator file; what is shown is the file read. Read from a copy (a restore),
	// the original is not taken for what is shown: the first observation compares it.
	NSStringEncoding unusedEncoding;
	if (! [illustratorURL isEqual: absoluteURL])
		[[TSDocumentController sharedDocumentController] takeEncoding: &unusedEncoding chosenForURL: illustratorURL];
	*result = [self readIllustratorFileAtURL: absoluteURL error: outError];
	if (*result && ! [illustratorURL isEqual: absoluteURL]) {
		_illustratorShownUnconfirmed = YES;
		_illustratorSignature = nil;
		_illustratorChangeTime = nil;
	}
	return YES;
}

// Why the PDF of an Illustrator file shown as a PDF was last not read again: fnfErr (missing),
// errAECorruptData (not a PDF with pages), or 0.
- (NSInteger) illustratorRefreshError
{
	return _illustratorRefreshError;
}

- (void) setIllustratorRefreshError: (NSInteger)error
{
	_illustratorRefreshError = error;
}

- (BOOL) illustratorShownUnconfirmed
{
	return _illustratorShownUnconfirmed;
}

- (void) setIllustratorShownUnconfirmed: (BOOL)unconfirmed
{
	_illustratorShownUnconfirmed = unconfirmed;
}

// An Illustrator file shown as a PDF follows its file when it moves: what was being checked at the former
// place is not taken.
- (void) illustratorFileURLWillChangeTo: (NSURL *)url
{
	if (_illustratorPreview && ! [url isEqual: self.fileURL]) {
		self.externalPDFGeneration = self.externalPDFGeneration + 1;
		self.externalPDFPendingSignature = nil;
	}
}

// An Illustrator file shown as a PDF has no source to write anywhere, and no document writes over the
// original of one, nor over a folder that holds one.
- (BOOL) illustratorAllowsWriteToURL: (NSURL *)url error: (NSError **)error
{
	if (! _illustratorPreview && ! [TSDocument illustratorProtectsURL: url])
		return YES;
	if (error) {
		// A document without a file (one made from stationery) has no URL to tell.
		NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject: _illustratorPreview
				? [NSString stringWithFormat: NSLocalizedString(@"“%@” is an Illustrator file shown as a PDF, and TeXShop does not save it.",
					@"Saving an Illustrator file shown as a PDF; %@ is its name"), self.displayName]
				: [NSString stringWithFormat: NSLocalizedString(@"“%@” is an Illustrator file open in TeXShop, or holds one. Choose another name.",
					@"A file chosen to be written is, or holds, the original of an Illustrator file shown as a PDF; %@ is its name"), url.lastPathComponent]
			forKey: NSLocalizedDescriptionKey];
		if (url)
			info[NSURLErrorKey] = url;
		*error = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileWriteNoPermissionError userInfo: info];
	}
	return NO;
}

// The PDF of an Illustrator file shown as a PDF, read again as the Preview reads a PDF opened by itself, with
// the file state it was read in; nil when it shows no pages and is not locked.
- (PDFDocument *) readIllustratorPDFAtPath: (NSString *)path signature: (NSString **)signature changeTime: (NSString **)changeTime
{
	*signature = TSExternalPDFState(path, changeTime);
	PDFDocument *pdf = [self externalPDFChecksAllowed] ? TSInitialPDFSnapshot(path, *signature) : nil;
	if (pdf == nil)
		pdf = [[TSLivePDFDocument alloc] initWithURL: [NSURL fileURLWithPath: path]];
	return (pdf != nil && (pdf.pageCount > 0 || pdf.isLocked)) ? pdf : nil;
}

+ (NSArray<NSURL *> *) illustratorProtectedURLs
{
	NSMutableArray<NSURL *> *urls = [NSMutableArray array];
	for (NSDocument *document in [[NSDocumentController sharedDocumentController] documents]) {
		if (! [document isKindOfClass: [TSDocument class]] || ! ((TSDocument *)document)->_illustratorPreview)
			continue;
		TSDocument *shown = (TSDocument *)document;
		if (shown.fileURL)
			[urls addObject: shown.fileURL];
		for (PDFDocument *model in @[shown.myPDFKitView.document ?: [NSNull null], shown->_illustratorModel ?: [NSNull null]]) {
			NSURL *clone = [model isKindOfClass: [PDFDocument class]] ? TSExternalPDFCloneURL(model) : nil;
			if (clone)
				[urls addObject: clone];
		}
	}
	return urls;
}

// The path as named, not following links: a link to a folder that holds an original is held too.
static NSArray<NSString *> *TSIllustratorNamedComponents(NSURL *url)
{
	return [NSURL fileURLWithPath: url.path].URLByStandardizingPath.pathComponents;
}

static BOOL TSIllustratorComponentsHold(NSArray<NSString *> *outer, NSArray<NSString *> *inner)
{
	if (outer.count > inner.count)
		return NO;
	for (NSUInteger i = 0; i < outer.count; i++)
		if ([outer[i] compare: inner[i] options: NSCaseInsensitiveSearch] != NSOrderedSame)
			return NO;
	return YES;
}

+ (BOOL) illustratorProtectsURL: (NSURL *)url
{
	if (url == nil)
		return NO;
	NSArray<NSString *> *named = TSIllustratorNamedComponents(url);
	for (NSURL *file in [self illustratorProtectedURLs]) {
		if (TSAnnotationSameFile(url, file) || TSAnnotationDirectoryHoldsFile(url, file))
			return YES;
		if (TSIllustratorComponentsHold(named, TSIllustratorNamedComponents(file)))
			return YES;
	}
	return NO;
}

+ (id<NSOpenSavePanelDelegate>) illustratorSavePanelGuard
{
	static TSIllustratorSavePanelGuard *guard;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ guard = [[TSIllustratorSavePanelGuard alloc] init]; });
	return guard;
}

// Data made for a file chosen in a save panel that was refused just before writing: another name is chosen
// for the same data, in the same format, until it is written or the panel is cancelled.
+ (void) saveIllustratorRefusedData: (NSData *)data extension: (NSString *)extension window: (NSWindow *)window
{
	NSSavePanel *savePanel = [NSSavePanel savePanel];
	UTType *type = extension.length > 0 ? [UTType typeWithFilenameExtension: extension] : nil;
	if (type)
		savePanel.allowedContentTypes = @[type];
	savePanel.canSelectHiddenExtension = YES;
	savePanel.delegate = [TSDocument illustratorSavePanelGuard];
	[savePanel beginSheetModalForWindow: window completionHandler: ^(NSInteger result) {
		if (result != NSModalResponseOK)
			return;
		NSURL *url = savePanel.URL;
		if ([TSDocument illustratorProtectsURL: url]) {
			[TSDocument reportIllustratorProtectedURL: url];
			dispatch_async(dispatch_get_main_queue(), ^{
				[TSDocument saveIllustratorRefusedData: data extension: extension window: window];
			});
		} else
			[data writeToURL: url atomically: YES];
	}];
}

+ (void) reportIllustratorProtectedURL: (NSURL *)url
{
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = [NSString stringWithFormat: NSLocalizedString(@"“%@” is an Illustrator file open in TeXShop, or holds one. Choose another name.",
		@"A file chosen to be written is, or holds, the original of an Illustrator file shown as a PDF; %@ is its name"),
		url.lastPathComponent];
	[alert addButtonWithTitle: NSLocalizedString(@"OK", @"OK")];
	[alert runModal];
}

// Decide whether an Illustrator file is shown as a PDF, from what it holds: it begins with %PDF- and PDFKit
// reads it. The PDF read is the one shown, also when AppKit restores the document from a copy. It is read as
// the Preview reads a PDF opened by itself, from a private clone when its file is checked against changes.
- (BOOL) readIllustratorFileAtURL: (NSURL *)url error: (NSError **)outError
{
	// An encoding chosen in the Open dialog is not used, nor kept for another document.
	NSStringEncoding unusedEncoding;
	[[TSDocumentController sharedDocumentController] takeEncoding: &unusedEncoding chosenForURL: url];
	NSString *path = url.path;
	char head[5];
	size_t length = 0;
	FILE *file = fopen(path.fileSystemRepresentation, "rb");
	if (file == NULL) {
		if (outError)
			*outError = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadUnknownError
										userInfo: @{NSURLErrorKey: url, NSUnderlyingErrorKey:
													[NSError errorWithDomain: NSPOSIXErrorDomain code: errno userInfo: nil]}];
		return NO;
	}
	length = fread(head, 1, sizeof(head), file);
	BOOL failed = ferror(file);
	fclose(file);
	if (failed) {
		if (outError)
			*outError = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadUnknownError userInfo: @{NSURLErrorKey: url}];
		return NO;
	}
	if (length < sizeof(head) || memcmp(head, "%PDF-", sizeof(head)) != 0) {
		if (outError)
			*outError = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadCorruptFileError userInfo: @{
				NSURLErrorKey: url,
				NSLocalizedDescriptionKey: [NSString stringWithFormat: NSLocalizedString(@"“%@” cannot be opened as a PDF.",
					@"An Illustrator file that does not begin as a PDF; %@ is its name"), url.lastPathComponent],
				NSLocalizedRecoverySuggestionErrorKey: NSLocalizedString(@"TeXShop shows Illustrator files that hold PDF content. In Illustrator, “Create PDF Compatible File” in the Illustrator Options when saving keeps it.",
					@"Told when an Illustrator file does not begin as a PDF")}];
		return NO;
	}
	NSString *changeTime = nil;
	NSString *signature = TSExternalPDFState(path, &changeTime);
	// As for a PDF opened by itself: a clone is tried when its file is checked against changes.
	PDFDocument *model = [SUD boolForKey: PdfFileRefreshKey] ? TSInitialPDFSnapshot(path, signature) : nil;
	if (model == nil)
		model = [[TSLivePDFDocument alloc] initWithURL: url];
	if (model == nil || ! (model.isLocked || model.pageCount > 0)) {
		if (outError)
			*outError = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileReadCorruptFileError userInfo: @{
				NSURLErrorKey: url,
				NSLocalizedDescriptionKey: [NSString stringWithFormat: NSLocalizedString(@"The PDF content of “%@” cannot be read.",
					@"An Illustrator file that begins as a PDF but cannot be read as one; %@ is its name"), url.lastPathComponent]}];
		return NO;
	}
	_illustratorPreview = YES;
	_illustratorModel = model;
	_illustratorSignature = signature;
	_illustratorChangeTime = changeTime;
	return YES;
}

// The PDF the Preview shows. A PDF opened by itself is the document's own file, also after a move or
// a rename; a PDF typeset or converted from a source keeps the path it was read from.
- (NSString *) shownPDFPath
{
	NSURL *url = [self fileURL];
	NSString *path = [self documentIsPDF] ? [url path] : self.previewTitlePath;
	if (path == nil && url != nil)
		path = [[[url path] stringByDeletingPathExtension] stringByAppendingPathExtension: @"pdf"];
	return path;
}

- (void) refreshPreviewTitle
{
	NSString *path = [self shownPDFPath];
	if (path != nil && self.pdfKitWindow != nil) {
		// Keep the title and path menu on the same PDF after moves and updates in the combined window.
		[self.pdfKitWindow setRepresentedURL:[NSURL fileURLWithPath:path]];
		[self.pdfKitWindow setTitle: TSPreviewWindowTitle(path, showFullPath)];
	}
	if (self.imageTitlePath != nil && pdfWindow != nil)
		[pdfWindow setTitle: TSPreviewWindowTitle(self.imageTitlePath, showFullPath)];
}

// File › Show in Finder and its toolbar item select in the Finder the files a window shows: the
// source window its source, the Preview its PDF, the single window both. Files not on disk, such as
// a PDF not typeset yet, are left out.
- (NSArray<NSURL *> *) finderURLsForFiles: (TSFinderFiles)files
{
	NSMutableArray<NSURL *> *urls = [NSMutableArray array];
	NSMutableSet<NSString *> *paths = [NSMutableSet set];
	NSMutableArray<NSString *> *candidates = [NSMutableArray array];
	NSString *sourcePath = [[self fileURL] path];
	// The PDF the Preview has read, not the one its title names before or without reading it.
	NSString *pdfPath = [self documentIsPDF] ? sourcePath : self.loadedPDFPath;
	if (files != TSFinderFilesPreview && sourcePath != nil)
		[candidates addObject: sourcePath];
	if (files != TSFinderFilesSource && pdfPath != nil)
		[candidates addObject: pdfPath];
	for (NSString *path in candidates) {
		NSString *standard = [path stringByStandardizingPath];
		BOOL folder = NO;
		if ([paths containsObject: standard] || ! [[NSFileManager defaultManager] fileExistsAtPath: standard isDirectory: &folder] || folder)
			continue;
		[paths addObject: standard];
		[urls addObject: [NSURL fileURLWithPath: standard]];
	}
	return urls;
}

- (BOOL) canShowFilesInFinder: (TSFinderFiles)files
{
	return [self finderURLsForFiles: files].count > 0;
}

- (void) showFilesInFinder: (TSFinderFiles)files
{
	NSArray<NSURL *> *urls = [self finderURLsForFiles: files];
	if (urls.count > 0)
		[[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs: urls];
}

// The source window; the Preview and the single window have their own. Panels that reach the
// document, such as the Experiment panel, show no file of it.
- (BOOL) sourceWindowIsKey
{
	return textWindow != nil && [NSApp keyWindow] == textWindow;
}

- (IBAction) showInFinder: (id)sender
{
	if ([self sourceWindowIsKey])
		[self showFilesInFinder: TSFinderFilesSource];
}

- (void) showConsoleTitleForPath: (NSString *)path
{
	self.consoleTitlePath = path;
	[self refreshConsoleTitle];
}

- (void) refreshConsoleTitle
{
	if (self.consoleTitlePath != nil && outputWindow != nil)
		[outputWindow setTitle: TSConsoleWindowTitle(self.consoleTitlePath, showFullPath)];
}

// added by Terada (- (NSString*) fileTitleName)
- (NSString*) fileTitleName
{
	return showFullPath ? [[self fileURL] path] : [[[self fileURL] path] lastPathComponent];
}

/*
// added by Terada (- (void) openStyleFile:)
- (void) openStyleFile: (id)sender
{
	
	NSSize dialogSize = NSMakeSize(340, 120);
	NSRect dialogRect = NSMakeRect(0, 0, dialogSize.width, dialogSize.height);
	
	NSWindow *dialog = [[[NSWindow alloc] initWithContentRect:dialogRect
													styleMask:(NSTitledWindowMask|NSResizableWindowMask)
													  backing:NSBackingStoreBuffered 
														defer:NO] autorelease];
	[dialog setFrame:dialogRect display:NO];
	[dialog setMinSize:NSMakeSize(250, dialogSize.height)];
	[dialog setMaxSize:NSMakeSize(10000, dialogSize.height)];
	[dialog setTitle:NSLocalizedString(@"Input Stylefile Name to Open", @"Input Stylefile Name to Open")];
	
	NSTextField *input = [[[NSTextField alloc] init] autorelease];
	[input setFrame:NSMakeRect(17, 54, dialogSize.width - 40, 25)];
	NSString *lastStyName = [SUD stringForKey:LastStyNameKey];
	lastStyName = (!lastStyName || [lastStyName isEqualToString:@""]) ? @"latex.ltx" : lastStyName;
	[input setStringValue:lastStyName];
	[input setAutoresizingMask:NSViewWidthSizable];
	[[dialog contentView] addSubview:input];
	
	NSButton* cancelButton = [[[NSButton alloc] init] autorelease];
	[cancelButton setTitle:NSLocalizedString(@"Cancel", @"Cancel")];
	[cancelButton setFrame:NSMakeRect(dialogSize.width - 206, 12, 96, 32)];
	[cancelButton setBezelStyle:NSRoundedBezelStyle];
	[cancelButton setAutoresizingMask:NSViewMinXMargin];
	[cancelButton setKeyEquivalent:@"\033"];
	[cancelButton setTarget:self];
	[cancelButton setAction:@selector(dialogCancel:)];
	[[dialog contentView] addSubview:cancelButton];
	
	NSButton* okButton = [[[NSButton alloc] init] autorelease];
	[okButton setTitle:@"OK"];
	[okButton setFrame:NSMakeRect(dialogSize.width - 110, 12, 96, 32)];
	[okButton setBezelStyle:NSRoundedBezelStyle];
	[okButton setAutoresizingMask:NSViewMinXMargin];
	[okButton setKeyEquivalent:@"\r"];
	[okButton setTarget:self];
	[okButton setAction:@selector(dialogOk:)];
	[[dialog contentView] addSubview:okButton];
	
	BOOL returnCode = [NSApp runModalForWindow:dialog];
    [dialog orderOut:self];
	
	if(returnCode){
		NSString* cd = [[self fileName] stringByDeletingLastPathComponent];
		cd = cd ? [NSString stringWithFormat:@"cd \"%@\";", cd] : @"";
		
		NSString* kpsetool = [SUD objectForKey:KpsetoolKey];
		if(!kpsetool || [kpsetool isEqualToString:@""]){
			kpsetool = @"kpsewhich -progname=latex";
		}
		NSString* target = [input stringValue];
		[SUD setObject:target forKey:LastStyNameKey];
		// The TeX folders, in the order of the setting (#119), come first, quoted; the path found is one argument.
		NSString* cmdLine = [NSString stringWithFormat:@"%@ %@open \"$(%@ \"%@\")\"", cd, TSShellPathAssignment(TSTeXFolders()), kpsetool, target];
		
		char str[1024];
		FILE *fp;
		
		if((fp=popen([[cmdLine stringByAppendingString:@" >/dev/null 2>&1"] UTF8String], "r")) == NULL){
			NSBeep();
			NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"), @"An error has occurred.", @"OK", nil, nil);
			return;
		}
		while(YES){
			if(fgets(str, 1024, fp) == NULL) break;
		}
		if(pclose(fp) != 0) {
			NSBeep();
			NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"), [NSString stringWithFormat:NSLocalizedString(@"%@ does not exist.", @"%@ does not exist."), target], @"OK", nil, nil);
		}
	}
}

// added by Terada (- (void) dialogOk:)
- (void)dialogOk:(id)sender
{
    [NSApp stopModalWithCode:YES];
}

// added by Terada (- (void) dialogCancel:)
- (void)dialogCancel:(id)sender
{
    [NSApp stopModalWithCode:NO];
}
*/

// added by Terada (- (void) setAutoCompleting:)
- (void) setAutoCompleting:(BOOL)flag 
{
	autoCompleting = flag;
}

// added by Terada
- (IBAction) showCharacterInfo:(id)sender
// ------------------------------------------------------
{
    TSTextView *aView = self.textView;
    NSRange selectedRange = [aView selectedRange];
    TSGlyphPopoverController *popoverController = [[TSGlyphPopoverController alloc] initWithText:[aView string] ranges:[aView selectedRanges]];
    
    if (!popoverController) { return; }
    
    @try {
    NSRange glyphRange = [[aView layoutManager] glyphRangeForCharacterRange:selectedRange actualCharacterRange:NULL];
    NSRect selectedRect = [[aView layoutManager] boundingRectForGlyphRange:glyphRange inTextContainer:[aView textContainer]];
    NSPoint containerOrigin = [aView textContainerOrigin];
    selectedRect.origin.x += containerOrigin.x;
    selectedRect.origin.y += containerOrigin.y - 6.0;
    selectedRect = [aView convertRectToLayer:selectedRect];
    
    [popoverController showPopoverRelativeToRect:selectedRect ofView:aView];
    [aView showFindIndicatorForRange:selectedRange];
    }
    @catch (NSException *exception) {
        ;
    }
    @finally {
            // optional block of clean-up code
            // executed whether or not an exception occurred'
        return;
        }
}




- (void) flipShowSync: sender
{
	NSInteger theState = [(NSCell *)self.syncBox state];
	NSInteger newState = 1 - theState;
	[self.syncBox setState: newState];
	if ( newState == 1 )
		showSync = YES;
	else
		showSync = NO;
	[self.myPDFKitView setShowSync: showSync];
	[self.myPDFKitView2 setShowSync: showSync];
	[self.myPDFKitView display];
	[self.myPDFKitView2 display];
}

- (IBAction)toggleSyntaxColor:sender {
    
     self.syntaxColor = ! self.syntaxColor;
    [sender setState: self.syntaxColor];
        
    [self reColor:nil];
    
}

- (IBAction)toggleExplColor:sender {
    
     self.useExplColor = ! self.useExplColor;
    [sender setState: self.useExplColor];
        
  if (self.syntaxColor)
      [self reColor:nil];
    
}

// Source > Highlight Index Entries: the arguments of \index and \esindex, for this document only.
- (IBAction)toggleIndexColor:sender {
    showIndexColor = ! showIndexColor;
    [sender setState: showIndexColor];
    if (self.syntaxColor)
        [self reColor:nil];
}

- (IBAction)toggleSyntaxColorEntry:sender {
    
     self.syntaxcolorEntry = ! self.syntaxcolorEntry;
    [sender setState: self.syntaxcolorEntry];
    if ((self.blockCursor) && (! self.syntaxcolorEntry))
       self.blockCursor = NO;
    [self refreshReverseSyncMark];
   
    if (self.syntaxcolorEntry)
        [self cursorMoved: textView];
    else
    {
        [self removeCurrentLineColor: textView1];
        [self removeCurrentLineColor: textView2];
    }
    [self refreshExperimentCurrentLine];
}

- (IBAction)toggleBlockCursor:sender {
    
    self.blockCursor = ! self.blockCursor;
    [sender setState: self.blockCursor];
    if ((self.blockCursor) && (! self.syntaxcolorEntry))
       self.syntaxcolorEntry = YES;
    [self refreshReverseSyncMark];
    [self cursorMoved: textView];
    [self refreshExperimentCurrentLine];
 }



- (void) fixMacroMenu
{
	g_macroType = whichEngine;
	[[TSMacroMenuController sharedInstance] reloadMacrosOnly];
	[self resetMacroButton: nil];
}

- (void) fixMacroMenuForWindowChange
{
	if (g_macroType != whichEngine) {
		g_macroType = whichEngine;
		[[TSMacroMenuController sharedInstance] reloadMacrosOnly];
	}
}

- (void) fixAutoMenu
{
	  [autoCompleteButton setState: doAutoComplete];
    [autoCompleteSplitButton setState: doAutoComplete];
	  NSEnumerator* enumerator = [[[textWindow toolbar] items] objectEnumerator];
	  id anObject;
	  while ((anObject = [enumerator nextObject])) {
		if ([[anObject itemIdentifier] isEqual: @"AutoComplete"]) {
			if (doAutoComplete)
//                [[[[anObject menuFormRepresentation] submenu] itemAtIndex:0] setTitle: NSLocalizedString(@"Turn off", @"Turn off")];
				  [[[[anObject menuFormRepresentation] submenu] itemAtIndex:0] setState: NSControlStateValueOn];
			else
//                [[[[anObject menuFormRepresentation] submenu] itemAtIndex:0] setTitle: NSLocalizedString(@"Turn on", @"Turn on")];
				  [[[[anObject menuFormRepresentation] submenu] itemAtIndex:0] setState: NSControlStateValueOff];
			}
		}
}

- (void)fixExplMenu
{
    NSMenu *sourceMenu;
    NSMenuItem *explMenu;
    
    sourceMenu = [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Source", @"Source")] submenu];
    if (sourceMenu) {
        explMenu = [sourceMenu itemWithTitle:NSLocalizedString(@"Highlight expl3 Code", @"The title of Source > Highlight expl3 Code")];
        if (explMenu)
            [explMenu setState: self.useExplColor];
    }
}

// added by Terada (- (void) fixShowFullPathButton)
- (void) fixShowFullPathButton
{
	[showFullPathButton setState: showFullPath];
	[self.fullPathSplitButton setState: showFullPath];
	NSMutableArray *items = [NSMutableArray arrayWithArray: [[textWindow toolbar] items] ?: @[]];
	[items addObjectsFromArray: [[fullSplitWindow toolbar] items] ?: @[]];
	for (NSToolbarItem *item in items) {
		if ([[item itemIdentifier] isEqual: @"ShowFullPath"] || [[item itemIdentifier] isEqual: @"ShowFullPathSplit"]) {
			if (showFullPath)
				[[[[item menuFormRepresentation] submenu] itemAtIndex:0] setState: NSControlStateValueOn];
			else
				[[[[item menuFormRepresentation] submenu] itemAtIndex:0] setState: NSControlStateValueOff];
		}
	}
}


- (void)changePrefAutoComplete:(NSNotification *)notification
{
	doAutoComplete = [SUD boolForKey:AutoCompleteEnabledKey];
	[autoCompleteButton setState: doAutoComplete];
    [autoCompleteSplitButton setState: doAutoComplete];
}

// BibDesk Completion; Adam Maxwell

/*
 - (NSConnection *)completionConnection{
 
	return self.completionConnection;
 }
 
 - (void)setCompletionConnection:(NSConnection *)completionConnection{
	
	self.completionConnection = completionConnection;
	}
 */

/*
 - (id)completionServer{
 
	return self.completionServer;
}


 - (void)setCompletionServer:(id)completionServer{
	
	self.completionServer = completionServer;
}
*/

- (void)invalidateCompletionConnection
{
    [[self.completionConnection sendPort] invalidate];
    [[self.completionConnection receivePort] invalidate];
    [self.completionConnection invalidate];
 //   [self.completionConnection release];
    self.completionConnection = nil;
 //   [self.completionServer release];
    self.completionServer = nil;
}

- (void)registerForConnectionDidDieNotification
{
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleConnectionDied:) name:NSConnectionDidDieNotification object:self.completionConnection];
}

- (void)handleConnectionDied:(NSNotification *)aNote
{
   if ([aNote object] == self.completionConnection) {
       [[NSNotificationCenter defaultCenter] removeObserver:self name:NSConnectionDidDieNotification object:self.completionConnection];
       [self invalidateCompletionConnection];
   }
}


- (void)changePrefBibDeskComplete:(NSNotification *)notification
{
	if (! [SUD boolForKey:BibDeskCompletionKey])
		[self invalidateCompletionConnection];
}

// End BibDesk Completion


// The code below is copied directly from Apple's TextEdit Example

static NSArray *tabStopArrayForFontAndTabWidth(NSFont *font, NSUInteger tabWidth) {
	static NSMutableArray *array = nil;
	static CGFloat currentWidthOfTab = -1;
	CGFloat charWidth;
	CGFloat widthOfTab;
	NSUInteger i;

	// The width of the space character; glyph number 32 is another glyph in most proportional fonts.
	charWidth = font ? [@" " sizeWithAttributes:@{NSFontAttributeName: font}].width : 0;
	if (charWidth <= 0)
		charWidth = [font maximumAdvancement].width;
	widthOfTab = (charWidth * tabWidth);

	if (!array) {
		array = [[NSMutableArray allocWithZone:NULL] initWithCapacity:100];
	}

	if (widthOfTab != currentWidthOfTab) {
		[array removeAllObjects];
		for (i = 1; i <= 100; i++) {
			NSTextTab *tab = [[NSTextTab alloc] initWithType:NSLeftTabStopType location:widthOfTab * i];
			[array addObject:tab];
//			[tab release];
		}
		currentWidthOfTab = widthOfTab;
	}

	return array;
}

// The code below is a modification of code from Apple's TextEdit example
//mfwitten@mit.edu: 22 June 2005 Cleaned up
- (void)fixUpTabs {

    NSFont		*	font		= nil;
    
    if ([SUD boolForKey:SaveDocumentFontKey] == NO) {
        font = TSDefaultDocumentFont(TSDefaultDocumentFontSize);
	} else {
        font = TSUsableDocumentFont([SUD objectForKey:DocumentFontKey]);
        [textView setFontSafely:font];
	}
    
    // The tabs are measured in the font the source shows; -setFontSafely: keeps the font it has
    // when the saved one is not among the fonts of the Font panel.
    [textView1 setFontSafely:font];
    font = [textView1 font] ?: font;
	
    CGFloat                     interlinespace      = TSStoredIntegerInRange(SUD, SourceInterlineSpaceKey, TSInterlineSpaceRange);
    CGFloat                     myFirstLineHeadIndent = TSStoredIntegerInRange(SUD, SourceFirstLineHeadIndentKey, TSParagraphIndentRange);
    CGFloat                     myHeadIndent          = TSStoredIntegerInRange(SUD, SourceHeadIndentKey, TSParagraphIndentRange);
    
	NSUInteger					tabWidth			= TSStoredIntegerInRange(SUD, tabsKey, TSTabWidthRange);
	NSUInteger					textStorageLength	= [_textStorage length];
    NSArray					*	desiredTabStops		= tabStopArrayForFontAndTabWidth(font, tabWidth);
	NSParagraphStyle 		*	paraStyle			= [NSParagraphStyle defaultParagraphStyle];
    NSMutableParagraphStyle	*	newStyle			= [paraStyle mutableCopy] ;
	
	[newStyle setTabStops:desiredTabStops];
	// Tabs after the last of these stops keep the same interval.
	newStyle.defaultTabInterval = [(NSTextTab *)desiredTabStops.firstObject location];
    [newStyle setLineSpacing: interlinespace];
    newStyle.firstLineHeadIndent = myFirstLineHeadIndent;
    newStyle.headIndent = myHeadIndent;
    
	if (textStorageLength)
		[_textStorage addAttribute:NSParagraphStyleAttributeName value:newStyle range:NSMakeRange(0, textStorageLength)];
		
	// The paragraph style has to stay on the attributes used for typing, or text added at
	// the start of a line goes back to the old tabs. The font and the theme text color stay
	// too. A dictionary with only the paragraph style leaves new characters without a
	// foreground, and they draw black until a later recolor.
	[textView1 setFontSafely:font];
	[textView1 setDefaultParagraphStyle: newStyle];
	[textView2 setFontSafely:font];
	[textView2 setDefaultParagraphStyle: newStyle];

	// Either view can be nil. An array literal cannot hold nil.
	NSTextView *typedViews[2] = { textView1, textView2 };
	for (int typedIndex = 0; typedIndex < 2; typedIndex++) {
		NSTextView *typedView = typedViews[typedIndex];
		if (!typedView)
			continue;
		NSMutableDictionary *typing = [[NSMutableDictionary alloc] initWithCapacity:3];
		[typing setObject:newStyle forKey:NSParagraphStyleAttributeName];
		NSFont *typedFont = [typedView font] ?: font;
		if (typedFont)
			[typing setObject:typedFont forKey:NSFontAttributeName];
		NSColor *typedColor = [typedView textColor];
		if (typedColor)
			[typing setObject:typedColor forKey:NSForegroundColorAttributeName];
		[typedView setTypingAttributes:typing];
	}
	[self applyExperimentTextLayout];
}


// added by mitsu --(J) Typeset command, (D) Tags and (H) Macro
- (NSInteger)whichEngine
{
	return whichEngine;
}

- (void)resetTagsMenu:(NSNotification *)notification
{
	[self setupTags];
}

- (void)resetMacroButton:(NSNotification *)notification
{
	if (g_macroType == whichEngine) {
		[[TSMacroMenuController sharedInstance] addItemsToPopupButton: macroButton];
        [[TSMacroMenuController sharedInstance] addItemsToPopupButton: smacroButton];
		[[TSMacroMenuController sharedInstance] addItemsToPopupButton: macroButtonEE];
	}
}
// end addition

- (IBAction) saveAnnotations: sender;
{
    
    [self.myPDFKitView saveAnnotations:sender];
}

- (IBAction) setEditMode: sender;
{
    [self.myPDFKitView setEditMode:sender];
}

- (IBAction) removeStreams: sender;
{
    [self.myPDFKitView removeStreams:sender];
}

- (IBAction) showColorPanel: sender;
{
    [self.myPDFKitView showColorPanel:sender];
}

- (IBAction) showFontPanel: sender;
{
    [self.myPDFKitView showFontPanel:sender];
}

// added by John A. Nairn
// check for linked files.
//	If %SourceDoc, typeset from there instead
//	If \input commands, save those documents if opened and changed

- (void)showInfo: (id)sender
{
	NSString *filePath, *fileInfo, *infoTitle, *infoText;
	NSDictionary *fileAttrs;
	NSNumber *fsize;
	NSDate *creationDate, *modificationDate;

	filePath = [[self fileURL] path];
	if (filePath &&
		(fileAttrs = [[NSFileManager defaultManager] attributesOfItemAtPath:filePath error:NULL])) {
		fsize = [fileAttrs objectForKey:NSFileSize];
		creationDate = [fileAttrs objectForKey:NSFileCreationDate];
		modificationDate = [fileAttrs objectForKey:NSFileModificationDate];
		fileInfo = [NSString stringWithFormat:
					NSLocalizedString(@"Path: %@\nFile size: %d bytes\nCreation date: %@\nModification date: %@", @"File Info"),
		filePath,
		fsize?(int)[fsize integerValue]:0,
		creationDate?[creationDate description]:@"",
		modificationDate?[modificationDate description]:@""];
	} else
		fileInfo = @"Not saved";

	infoTitle = [NSString stringWithFormat:
					NSLocalizedString(@"Info: %@", @"Info: %@"),
					[self displayName]];
	infoText = [NSString stringWithFormat:
					NSLocalizedString(@"%@\n\nCharacters: %d", @"InfoText"),
					fileInfo,
					(int)[[textView string] length]];
	NSRunAlertPanel(infoTitle, @"%@", nil, nil, nil, infoText);
}

- (BOOL)isDoAutoCompleteEnabled
{
	return doAutoComplete;
}

// to be used in LaTeX Panel/Macro/...: a template of one piece (TSSpecialInsertion.h).
- (BOOL)insertSpecial:(NSString *)theString undoKey:(NSString *)key
{
	return [self insertSpecialTemplate:[TSSpecialInsertionTemplate templateWithString:theString] undoKey:key];
}

// The template read once for its marks, the data put in as it is (TSSpecialInsertion.h); YES when it was inserted.
- (BOOL)insertSpecialTemplate:(TSSpecialInsertionTemplate *)insertion undoKey:(NSString *)key
{
	autoCompleting = YES; // added by Terada
	// Filtering for Japanese: all the text, the insertion point where the first #INS# is in the text filtered.
	BOOL inserted = TSInsertSpecialIntoTextView(textView, insertion, key, ^NSString *(NSString *text) {
		return [self filterBackslashes:text];
	});
	autoCompleting = NO; // added by Terada
	contentHighlighting = NO; // added by Terada
	braceHighlighting = NO; // added by Terada
	return inserted;
}


// to be used in AutoCompletion
- (void)insertSpecialNonStandard:(NSString *)theString undoKey:(NSString *)key
{
	NSRange		oldRange, searchRange;
	NSMutableString	*stringBuf;
	NSString *oldString, *newString;
	NSUInteger from, to;

	// mutably copy the replacement text
	stringBuf = [NSMutableString stringWithString: theString];

	// Determine the curent selection range and text
	oldRange = [textView selectedRange];
	oldString = [[textView string] substringWithRange: oldRange];

	// Substitute all occurances of #SEL# with the original text
	[stringBuf replaceOccurrencesOfString: @"#SEL#" withString: oldString
					options: 0 range: NSMakeRange(0, [stringBuf length])];

	// Substitute all occurances of #PASTE# with the text on the clipboard
	[stringBuf replacePasteMarkersWithClipboardText];

	// Now search for #INS#, remember its position, and remove it. We will
	// Later position the insertion mark there. Defaults to end of string.
	searchRange = [stringBuf rangeOfString:@"#INS#" options:NSLiteralSearch];
	if (searchRange.location != NSNotFound)
		[stringBuf replaceCharactersInRange:searchRange withString:@""];

	// Filtering for Japanese
	newString = [self filterBackslashes:stringBuf];

	// Insert the new text
	[textView replaceCharactersInRange:oldRange withString:newString];

	// register undo
	[self registerUndoWithString:oldString location:oldRange.location
						length:[newString length] key:key];
	//[textView registerUndoWithString:oldString location:oldRange.location
	//					length:[newString length] key:key];

	from = oldRange.location;
	to = from + [newString length];
	[self fixColor:from :to];
	[self setupTags];

	// Place insertion mark
	if (searchRange.location != NSNotFound) {
		searchRange.location += oldRange.location;
		searchRange.length = 0;
		[textView setSelectedRange:searchRange];
	}
}


- (void)registerUndoWithString:(NSString *)oldString location:(NSUInteger)oldLocation
	length: (NSUInteger)newLength key:(NSString *)key
{
	NSUndoManager	*myManager;
	NSMutableDictionary	*myDictionary;
	NSNumber		*theLocation, *theLength;

	// Create & register an undo action
	myManager = [textView undoManager];
	myDictionary = [NSMutableDictionary dictionaryWithCapacity: 4];
	theLocation = [NSNumber numberWithUnsignedInteger:oldLocation];
	theLength = [NSNumber numberWithUnsignedInteger:newLength];
	[myDictionary setObject: oldString forKey: @"oldString"];
	[myDictionary setObject: theLocation forKey: @"oldLocation"];
	[myDictionary setObject: theLength forKey: @"oldLength"];
	[myDictionary setObject: key forKey: @"undoKey"];
	[myManager registerUndoWithTarget:self selector:@selector(undoSpecial:) object: myDictionary];
	[myManager setActionName:key];
}

- (void)undoSpecial:(id)theDictionary
{
	NSRange		undoRange;
	NSString	*oldString, *newString, *undoKey;
	NSUInteger	from, to;

	// Retrieve undo info
	undoRange.location = [[theDictionary objectForKey: @"oldLocation"] unsignedIntegerValue];
	undoRange.length = [[theDictionary objectForKey: @"oldLength"] unsignedIntegerValue];
	newString = [theDictionary objectForKey: @"oldString"];
	undoKey = [theDictionary objectForKey: @"undoKey"];

	if (undoRange.location+undoRange.length > [[textView string] length])
		return; // something wrong happened

	oldString = [[textView string] substringWithRange: undoRange];

	// Replace the text
	[textView replaceCharactersInRange:undoRange withString:newString];
	[self registerUndoWithString:oldString location:undoRange.location
						length:[newString length] key:undoKey];

	from = undoRange.location;
	to = from + [newString length];
	[self fixColor:from :to];
	[self setupTags];
}

// end mitsu 1.29

// mitsu 1.29 (T3)
- (void) doCommentOrIndent: (id)sender
{
	[self doCommentOrIndentForTag: [sender tag]];
}

/*

- (void) doCommentOrIndentForTag: (int)tag
{
	NSString		*text, *oldString;
	NSRange		myRange, modifyRange, tempRange, oldRange;
	unsigned		start, end, end1, changeStart, changeEnd;
	int			theChar = 0;
	NSString	*theCommand = 0;
	
	text = [textView string];
	myRange = [textView selectedRange];
	// the next line fixes a bug where nothing is commented out if the cursor is at the start of a line
	if ((myRange.length == 0) && (myRange.location < [text length]))
		myRange.length = 1;

	// get old string for Undo
	[text getLineStart:&start end:&end contentsEnd:&end1 forRange:myRange];
	oldRange.location = start;
	oldRange.length = end1 - start;
	oldString = [[textView string] substringWithRange: oldRange];
	
	changeStart = start;
	changeEnd = start;
	end = start;
	while (end < (myRange.location + myRange.length)) {
		modifyRange.location = end;
		modifyRange.length = 0;
		[text getLineStart:&start end:&end contentsEnd:&end1 forRange:modifyRange];
		changeEnd = end1;
		if ((end1 - start) > 0)
			theChar = [text characterAtIndex: start];
		
		switch (tag) {
			case Mcomment:
				tempRange.location = start;
				tempRange.length = 0;
				[textView replaceCharactersInRange:tempRange withString:@"%"];
				myRange.length++;
				oldRange.length++;
				changeEnd++;
				end++;
				theCommand = NSLocalizedString(@"Comment", @"Comment");
				break;
				
			case Muncomment:
				if ((end1 != start) && (theChar == '%')) {
					tempRange.location = start;
					tempRange.length = 1;
					[textView replaceCharactersInRange:tempRange withString:@""];
					myRange.length--;
					oldRange.length--;
					changeEnd--;
					end--;
					theCommand = NSLocalizedString(@"Uncomment", @"Uncomment");
				}
				break;
				
			case Mindent:
				tempRange.location = start;
				tempRange.length = 0;
				[textView replaceCharactersInRange:tempRange withString:@"\t"];
				myRange.length++;
				oldRange.length++;
				changeEnd++;
				end++;
				theCommand = NSLocalizedString(@"Indent", @"Indent");
				break;
				
			case Munindent:
			 	if ((end1 != start) && (theChar == '\t')) {
					tempRange.location = start;
					tempRange.length = 1;
					[textView replaceCharactersInRange:tempRange withString:@""];
					myRange.length--;
					oldRange.length--;
					changeEnd--;
					end--;
					theCommand = NSLocalizedString(@"Unindent", @"Unindent");
				}
				break;
				
		}
		end++;
	}
	
	if (!theCommand)
		return;	// If no change was made, do nothing (see bug #1488597).

	[self fixColor:changeStart :changeEnd];
	tempRange.location = changeStart;
	tempRange.length = (changeEnd - changeStart);
	[textView setSelectedRange: tempRange];
	
	[self registerUndoWithString:oldString location:oldRange.location
						  length:oldRange.length key: theCommand];
}

// end mitsu 1.29
 
*/

// mitsu 1.29 (T3)//rewritten Scott Lambert 3/1/2010

/*
- (void) doCommentOrIndentForTag: (NSInteger)tag
{
	NSString	*text, *oldString;
	NSRange		modifyRange;
	NSUInteger	blockStart, blockEnd, lineStart, lineContentsEnd, lineEnd;
	NSInteger			theChar = 0;
	NSString	*theCommand = 0;
	
	
	text = [textView string];
    NSRange oldRange = [textView selectedRange]; // added by Terada
    NSInteger increment = 0; // added by Terada
    
	//Expand the selectedRange to include whole lines
	[text getLineStart:&blockStart end:&blockEnd contentsEnd:NULL forRange:[textView selectedRange]];
	
	//Save the oldString for undo
	modifyRange.location = blockStart;
	modifyRange.length = (blockEnd - blockStart);
	oldString = [[textView string] substringWithRange: modifyRange];
	
	lineStart=blockStart;
	//We want to make at least one attempt at modifying. 
	//This matters only the selection is empty and the cursor is on the last line of the file which happens to be blank.
	do {
		modifyRange.location=lineStart;
		modifyRange.length=0;
		//Find the end of the line (for the next iteration). Detect if line is blank: avoid characterAtIndex exception.
		[text getLineStart:NULL end:&lineEnd contentsEnd:&lineContentsEnd forRange:modifyRange];
		switch (tag) {
			case Mcomment:
				[textView replaceCharactersInRange:modifyRange withString:@"%"];
				blockEnd++;
				lineEnd++;
                increment++; // added by Terada
				theCommand = NSLocalizedString(@"Comment", @"Comment");
				break;
				
			case Muncomment:
				if (lineStart<lineContentsEnd)
					theChar=[text characterAtIndex:lineStart];
				else break; // added by Terada
				if (theChar == '%') {
					modifyRange.length = 1;
					[textView replaceCharactersInRange:modifyRange withString:@""];
					blockEnd--;
					lineEnd--;
                    increment--; // added by Terada
					theCommand = NSLocalizedString(@"Uncomment", @"Uncomment");
				}
				break;
				
			case Mindent:
				[textView replaceCharactersInRange:modifyRange withString:@"\t"];
				blockEnd++;
				lineEnd++;
                increment++; // added by Terada
				theCommand = NSLocalizedString(@"Indent", @"Indent");
				break;
				
			case Munindent:
				if (lineStart<lineContentsEnd)
					theChar=[text characterAtIndex:lineStart];
				if (theChar == '\t') {
					modifyRange.length = 1;
					[textView replaceCharactersInRange:modifyRange withString:@""];
					blockEnd--;
					lineEnd--;
                    increment--; // added by Terada
					theCommand = NSLocalizedString(@"Unindent", @"Unindent");
				}
				break;
		};
		lineStart=lineEnd;
	} while (lineStart<blockEnd);
	
	if (!theCommand)
		return;	// If no change was made, do nothing (see bug #1488597).
	
	[self fixColor:blockStart :blockEnd];
	modifyRange.location = blockStart;
	modifyRange.length = (blockEnd - blockStart);
	[textView setSelectedRange: modifyRange];
	
	[self registerUndoWithString:oldString location:modifyRange.location
						  length:modifyRange.length key: theCommand];

    // added by Terada (for selecting original range)
    oldRange.location += (increment > 0) ? 1 : -1;
    oldRange.length += increment + ((increment > 0) ? (-1) : 1);
	[textView setSelectedRange: oldRange];
}

// end mitsu 1.29 //end rewritten Scott Lambert 3/1/2010
*/


//// TSDocument.m

// mitsu 1.29 (T3) // rewritten Scott Lambert 3/1/2010 // rewritten Terada 2012
/*
- (void) doCommentOrIndentForTag: (NSInteger)tag
{
    NSString    *text, *oldString;
    NSRange     modifyRange;
    NSUInteger  blockStart, blockEnd, lineStart, lineContentsEnd, lineEnd;
    NSInteger   theChar = 0, increment = 0, rangeIncrement;
    NSString    *theCommand = 0;
    NSUInteger  tabWidth, i;
    NSString    *indentString;
    
    text = [textView string];
    NSRange oldRange = [textView selectedRange];
    
    
    //Expand the selectedRange to include whole lines
    [text getLineStart:&blockStart end:&blockEnd contentsEnd:NULL forRange:[textView selectedRange]];
    tabWidth = [SUD integerForKey: tabsKey];
    
    //Save the oldString for undo
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    oldString = [[textView string] substringWithRange: modifyRange];
    
    lineStart = blockStart;
    BOOL firstLine = YES;
    BOOL fixRangeStart = NO;
    //We want to make at least one attempt at modifying.
    //This matters only the selection is empty and the cursor is on the last line of the file which happens to be blank.
    do {
        modifyRange.location = lineStart;
        modifyRange.length = 0;
        //Find the end of the line (for the next iteration). Detect if line is blank: avoid characterAtIndex exception.
        [text getLineStart:NULL end:&lineEnd contentsEnd:&lineContentsEnd forRange:modifyRange];
        switch (tag) {
            case Mcomment:
                [textView replaceCharactersInRange:modifyRange withString:@"%"];
                blockEnd++;
                lineEnd++;
                increment++;
                theCommand = NSLocalizedString(@"Comment", @"Comment");
                break;
                
            case Muncomment:
                if (lineStart<lineContentsEnd)
                    theChar = [text characterAtIndex:lineStart];
                else if(firstLine){
                    fixRangeStart = YES;
                    break;
                }
                else break;
                if (theChar == '%') {
                    modifyRange.length = 1;
                    [textView replaceCharactersInRange:modifyRange withString:@""];
                    blockEnd--;
                    lineEnd--;
                    increment--;
                    if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
                    theCommand = NSLocalizedString(@"Uncomment", @"Uncomment");
                }else if(firstLine){
                    fixRangeStart = YES;
                }
                break;
                
            // The routine below was modified to use spaces rather than tabs.
            case Mindent:
                indentString = @"";
                if (tabWidth > 0)
                    for (i = 1; i <= tabWidth; i++)
                        indentString = [indentString stringByAppendingString: @" "];
//                [textView replaceCharactersInRange:modifyRange withString:@"\t"];
//                blockEnd++;
//                lineEnd++;
//                increment++;
                [textView replaceCharactersInRange:modifyRange withString:indentString];
                blockEnd = blockEnd + tabWidth;
                lineEnd = lineEnd + tabWidth;
                increment = increment + tabWidth;
                
                theCommand = NSLocalizedString(@"Indent", @"Indent");
                break;
                
            // The routine below was modified to use spaces rather than tabs.
            // When reading the code, notice that "text" is OUR COPY of the original text
            // while "[textView ...]" affects the actual source text; these objects are not
            // in sync as the routine continues to make changes
            case Munindent:
                if (lineStart < lineContentsEnd)
                    theChar = [text characterAtIndex:lineStart];
                else if(firstLine){
                    fixRangeStart = YES;
                    break;
                }
                else break;
                
                if (theChar == ' ') {
                    modifyRange.location = lineStart;
                    modifyRange.length = 1;
                    [textView replaceCharactersInRange:modifyRange withString:@""];
                    blockEnd--;
                    lineEnd--;
                    increment--;
                    i = 1;
                    theChar = [text characterAtIndex:(lineStart + 1)];
                    while (((lineStart + i) < lineContentsEnd) && (i < tabWidth) && (theChar == ' '))
                        {
                            modifyRange.location = lineStart;
                            modifyRange.length = 1;
                            [textView replaceCharactersInRange:modifyRange withString:@""];
                            blockEnd--;
                            lineEnd--;
                            increment--;
                            i++;
                        }
                    if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
                    theCommand = NSLocalizedString(@"Unindent", @"Unindent");
                }
  //              if (theChar == '\t') {
  //                  modifyRange.length = 1;
  //                  [textView replaceCharactersInRange:modifyRange withString:@""];
  //                  blockEnd--;
  //                  lineEnd--;
  //                  increment--;
  //                  if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
  //                  theCommand = NSLocalizedString(@"Unindent", @"Unindent");
  //              }
                else if(firstLine){
                    fixRangeStart = YES;
                }
                break;
        };
        lineStart = lineEnd;
        firstLine = NO;
    } while (lineStart < blockEnd);
    
    if (!theCommand)
        return; // If no change was made, do nothing (see bug #1488597).
    
    [self fixColor:blockStart :blockEnd];
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    [textView setSelectedRange: modifyRange];
    
    [self registerUndoWithString:oldString location:modifyRange.location
                          length:modifyRange.length key: theCommand];
    
    rangeIncrement = increment + ((increment > 0) ? (-1) : 1);
    if(fixRangeStart){
        rangeIncrement--;
    }else{
        oldRange.location += (increment > 0) ? 1 : -1;
    }
    if(!(oldRange.length == 0 && rangeIncrement < 0)) oldRange.length += rangeIncrement;
    
    [textView setSelectedRange: oldRange];
    
    // we now fix the selected range, which was sometimes one or two of
    text = [textView string];
    [text getLineStart:&blockStart end:&blockEnd contentsEnd:NULL forRange:[textView selectedRange]];
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    [textView setSelectedRange: modifyRange];
}
*/

// end mitsu 1.29 // end rewritten Scott Lambert 3/1/2010 // end rewritten Terada 2012

// mitsu 1.29 (T3) // rewritten Scott Lambert 3/1/2010 // rewritten Terada 2012
- (void) doCommentOrIndentForTag: (NSInteger)tag
{
    NSString    *text, *oldString;
    NSRange     modifyRange;
    NSUInteger  blockStart, blockEnd, lineStart, lineContentsEnd, lineEnd;
    NSInteger   theChar = 0, increment = 0, rangeIncrement;
    NSString    *theCommand = 0;
    NSUInteger  tabWidth, i;
    NSString    *indentString;
    
    text = [textView string];
    NSRange oldRange = [textView selectedRange];
    
 
    //Expand the selectedRange to include whole lines
    [text getLineStart:&blockStart end:&blockEnd contentsEnd:NULL forRange:[textView selectedRange]];
    tabWidth = TSStoredIntegerInRange(SUD, tabsKey, TSTabWidthRange);
    
 
 
    //Save the oldString for undo
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    oldString = [[textView string] substringWithRange: modifyRange];

    
    lineStart = blockStart;
    BOOL firstLine = YES;
    BOOL fixRangeStart = NO;
    //We want to make at least one attempt at modifying.
    //This matters only the selection is empty and the cursor is on the last line of the file which happens to be blank.
    do {
        modifyRange.location = lineStart;
        modifyRange.length = 0;
        //Find the end of the line (for the next iteration). Detect if line is blank: avoid characterAtIndex exception.
        [text getLineStart:NULL end:&lineEnd contentsEnd:&lineContentsEnd forRange:modifyRange];
        switch (tag) {
            case Mcomment:
                [textView replaceCharactersInRange:modifyRange withString:@"%"];
                blockEnd++;
                lineEnd++;
                increment++;
                theCommand = NSLocalizedString(@"Comment", @"Comment");
                break;
                
            case Muncomment:
                if (lineStart<lineContentsEnd)
                    theChar = [text characterAtIndex:lineStart];
                else if(firstLine){
                    fixRangeStart = YES;
                    break;
                }
                else break;
                if (theChar == '%') {
                    modifyRange.length = 1;
                    [textView replaceCharactersInRange:modifyRange withString:@""];
                    blockEnd--;
                    lineEnd--;
                    increment--;
                    if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
                    theCommand = NSLocalizedString(@"Uncomment", @"Uncomment");
                }else if(firstLine){
                    fixRangeStart = YES;
                }
                break;
                
            case Mindent:
                indentString = @"";
                if (tabWidth > 0)
                    for (i = 1; i <= tabWidth; i++)
                        indentString = [indentString stringByAppendingString: @" "];
                
                if([SUD boolForKey:TabIndentKey]){
                    [textView replaceCharactersInRange:modifyRange withString:@"\t"];
                    blockEnd++;
                    lineEnd++;
                    increment++;
                }else{
                    [textView replaceCharactersInRange:modifyRange withString:indentString];
                    blockEnd = blockEnd + tabWidth;
                    lineEnd = lineEnd + tabWidth;
                    increment = increment + tabWidth;
                }
                
                theCommand = NSLocalizedString(@"Indent", @"Indent");
                break;
                
             case Munindent:
                if (lineStart < lineContentsEnd)
                    theChar = [text characterAtIndex:lineStart];
                else if(firstLine){
                    fixRangeStart = YES;
                    break;
                }
                else break;
                
                if (![SUD boolForKey:TabIndentKey] && theChar == ' ') {
                    // remove leading spaces -- at most "tabWidth" of them
                    modifyRange.location = lineStart;
                    modifyRange.length = 1;
                    for (i = 0; ((lineStart + i) < lineContentsEnd) && (i < tabWidth) && ([text characterAtIndex:lineStart] == ' '); i++)
                    {
                        [textView replaceCharactersInRange:modifyRange withString:@""];
                        blockEnd--;
                        lineEnd--;
                        increment--;
                    }
                    if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
                    theCommand = NSLocalizedString(@"Unindent", @"Unindent");
                }
                else if ([SUD boolForKey:TabIndentKey] && theChar == '\t') {
                    modifyRange.length = 1;
                    [textView replaceCharactersInRange:modifyRange withString:@""];
                    blockEnd--;
                    lineEnd--;
                    increment--;
                    if(oldRange.location == blockStart && firstLine) fixRangeStart = YES;
                    theCommand = NSLocalizedString(@"Unindent", @"Unindent");
                }
                else if(firstLine){
                    fixRangeStart = YES;
                }
                break;
        };
        lineStart = lineEnd;
        firstLine = NO;
    } while (lineStart < blockEnd);
    
    if (!theCommand)
        return; // If no change was made, do nothing (see bug #1488597).
    
    [self fixColor:blockStart :blockEnd];
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    [textView setSelectedRange: modifyRange];
    
    [self registerUndoWithString:oldString location:modifyRange.location
                          length:modifyRange.length key: theCommand];

    
    rangeIncrement = increment + ((increment > 0) ? (-1) : 1);
    if(fixRangeStart){
        rangeIncrement--;
    }else{
        oldRange.location += (increment > 0) ? 1 : -1;
    }
    if(!(oldRange.length == 0 && rangeIncrement < 0))
        oldRange.length += rangeIncrement;
    
    
    [textView setSelectedRange: oldRange];
    
    // we now fix the selected range, which was sometimes one or two of
    text = [textView string];
    [text getLineStart:&blockStart end:&blockEnd contentsEnd:NULL forRange:[textView selectedRange]];
    modifyRange.location = blockStart;
    modifyRange.length = (blockEnd - blockStart);
    [textView setSelectedRange: modifyRange];
    
}

// end mitsu 1.29 // end rewritten Scott Lambert 3/1/2010 // end rewritten Terada 2012




- (void)trashAUXFiles: sender
{
	// Option trashes the files of the whole folder tree.
	[self trashAUXFilesAggressively:((GetCurrentKeyModifiers() & optionKey) != 0)];
}

// Trash Aux & Typeset is chosen with Option held (Option-Command-T), so it asks for the
// files of the document alone instead of reading the keys.
// NO: nothing was trashed, because files the annotations were saved to could not be told apart.
- (BOOL)trashAUXFilesAggressively:(BOOL)aggressive
{
	NSString        *theSource;
    
	aggressiveTrash = aggressive;
	if ([SUD boolForKey:AggressiveTrashAUXKey])
		aggressiveTrash = YES;
	
	if (! fileIsTex)
		return YES;
	
	theSource = [[self textView] string];
	if ([self checkMasterFile:theSource forTask:RootForTrashAUX])
		return YES;
	if ([self fileURL] == nil)
		return YES;
	if ([self checkRootFile_forTask:RootForTrashAUX])
		return YES;
	return [self trashAUX];
}

- (BOOL)trashAUXWithAggressiveness:(BOOL)aggressive
{
	aggressiveTrash = aggressive;
	return [self trashAUX];
}

/*
- (void)trashAUX
{
	NSString		*path, *path1, *path2;
	NSString		*extension;
	NSString        *fileName, *objectFileName, *objectName;
	NSMutableArray  *pathsToBeMoved, *fileToBeMoved = 0;
	id              anObject, stringObject;
	int             myTag;
	BOOL            doMove, isOneOfOther;
	NSEnumerator    *enumerator;
	NSArray         *otherExtensions;
	NSEnumerator    *arrayEnumerator;
	
	if (! fileIsTex)
		return;
	
	if ([self fileName] == nil)
		return;
	
	path = [[self fileName] stringByDeletingLastPathComponent];
	fileName = [[[self fileName] lastPathComponent] stringByDeletingPathExtension];
	NSFileManager *myFileManager = [NSFileManager defaultManager];
	
	if (aggressiveTrash) {
		enumerator = [myFileManager enumeratorAtPath: path];
		fileToBeMoved = [NSMutableArray arrayWithCapacity: 1];
		[fileToBeMoved addObject:@""];
	} else
		enumerator = [[myFileManager directoryContentsAtPath: path] objectEnumerator];
	
	pathsToBeMoved = [NSMutableArray arrayWithCapacity: 20];
	
	
	
	while ((anObject = [enumerator nextObject])) {
		doMove = YES;
		extension = [anObject pathExtension];
		if (! aggressiveTrash) {
			objectFileName = [anObject stringByDeletingPathExtension];
			if (! [objectFileName isEqualToString:fileName])
				doMove = NO;
		}
		
		isOneOfOther = NO;
		otherExtensions = [SUD stringArrayForKey: OtherTrashExtensionsKey];
		arrayEnumerator = [otherExtensions objectEnumerator];
		while ((stringObject = [arrayEnumerator nextObject])) {
			if ([extension isEqualToString:stringObject])
				isOneOfOther = YES;
		}
		
		if ([extension isEqualToString:@"gz"]) {
			objectName = [anObject stringByDeletingPathExtension];
			if ([[objectName pathExtension] isEqualToString:@"synctex"]) {
				doMove = YES;
				isOneOfOther = YES;
				if (! aggressiveTrash) {
					objectName = [objectName stringByDeletingPathExtension];
					if (! [objectName isEqualToString:fileName])
						doMove = NO;
				}
			}
		}
			
		if (doMove && (isOneOfOther ||
					   ([extension isEqualToString:@"aux"] ||
						[extension isEqualToString:@"blg"] ||
						[extension isEqualToString:@"brf"] ||
						[extension isEqualToString:@"glo"] ||
						[extension isEqualToString:@"idx"] ||
						[extension isEqualToString:@"ilg"] ||
						[extension isEqualToString:@"ind"] ||
						[extension isEqualToString:@"loa"] ||
						[extension isEqualToString:@"lof"] ||
						[extension isEqualToString:@"log"] ||
						[extension isEqualToString:@"lot"] ||
						[extension isEqualToString:@"mtc"] ||
						[extension isEqualToString:@"mlf"] ||
						[extension isEqualToString:@"out"] ||
						[extension isEqualToString:@"ttt"] ||
						[extension isEqualToString:@"fff"] ||
						[extension isEqualToString:@"ent"] ||
						[extension isEqualToString:@"css"] ||
						[extension isEqualToString:@"idv"] ||
						[extension isEqualToString:@"wrm"] ||
						[extension isEqualToString:@"4ct"] ||
						[extension isEqualToString:@"4tc"] ||
						[extension isEqualToString:@"lg"] ||
						[extension isEqualToString:@"xref"] ||
						[extension isEqualToString:@"pdfsync"] ||
						[extension isEqualToString:@"synctex"] ||
						[extension isEqualToString:@"toc"])))
			[pathsToBeMoved addObject: anObject];
		
	}
	
	if (aggressiveTrash) {
		
		enumerator = [pathsToBeMoved objectEnumerator];
		while ((anObject = [enumerator nextObject])) {
			path1 = [path stringByAppendingPathComponent: anObject];
			path2 = [path1 stringByDeletingLastPathComponent];
			[fileToBeMoved replaceObjectAtIndex:0 withObject: [anObject lastPathComponent]];
			[[NSWorkspace sharedWorkspace]
					performFileOperation:NSWorkspaceRecycleOperation source:path2 destination:nil files:fileToBeMoved tag:&myTag];
		}
		
	} else {
		[[NSWorkspace sharedWorkspace]
			performFileOperation:NSWorkspaceRecycleOperation source:path destination:nil files:pathsToBeMoved tag:&myTag];
	}
	
}
*/

// Whether the item the error was given for is not there, rather than unreadable.
static BOOL TSTrashAuxItemIsGone(NSError *error)
{
    if ([error.domain isEqualToString: NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError)
        return YES;
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    for (NSError *e in @[error ?: [NSError new], underlying ?: [NSError new]])
        if ([e.domain isEqualToString: NSPOSIXErrorDomain] && (e.code == ENOENT || e.code == ENOTDIR))
            return YES;
    return NO;
}

// The error of a failure that macOS gave no reason for.
static NSError *TSTrashAuxUnknownError(void)
{
    return [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileWriteUnknownError userInfo: @{
        NSLocalizedFailureReasonErrorKey: NSLocalizedString(@"The reason is not known.", @"in the alert of Trash Aux Files, after a file macOS gave no reason for")}];
}

// Moves each file to the Trash. A file in a folder without a Trash (some cloud folders) is removed
// instead. A file that protects says must stay is left, and so is one that is gone already. The
// files that are still there afterwards come back with the error that kept each one (Issue #105).
static NSArray<NSDictionary *> *TSTrashAuxFiles(NSArray<NSString *> *paths, NSFileManager *manager, BOOL (^protects)(NSString *file))
{
    NSMutableArray<NSDictionary *> *failures = [NSMutableArray array];
    for (NSString *file in paths) {
        if (protects(file))
            continue;
        NSError *error = nil;
        if ([manager trashItemAtURL: [NSURL fileURLWithPath: file] resultingItemURL: nil error: &error])
            continue;
        // Removed for good only if it has not become such an original meanwhile.
        if (error.code == NSFeatureUnsupportedError && [error.domain isEqualToString: NSCocoaErrorDomain]) {
            if (protects(file))
                continue;
            NSError *removeError = nil;
            if ([manager removeItemAtPath: file error: &removeError])
                continue;
            error = removeError ?: error;
        }
        // Gone already, as far as the item itself is concerned: a link is looked at, not what it points to.
        NSError *lookError = nil;
        if ([manager attributesOfItemAtPath: file error: &lookError] == nil && TSTrashAuxItemIsGone(lookError))
            continue;
        [failures addObject: @{@"path": file, @"error": error ?: TSTrashAuxUnknownError()}];
    }
    return failures;
}

// The name of a file or folder in the alert: its path below the document's folder, compared with the
// links of the folders resolved, since macOS may give either form; otherwise its whole path.
static NSString *TSTrashAuxShownName(NSString *path, NSString *folder)
{
    NSString *(^below)(NSString *, NSString *) = ^NSString *(NSString *item, NSString *top) {
        NSString *prefix = [top hasSuffix: @"/"] ? top : [top stringByAppendingString: @"/"];
        return [item hasPrefix: prefix] && item.length > prefix.length ? [item substringFromIndex: prefix.length] : nil;
    };
    NSString *name = below(path, folder);
    if (name)
        return name;
    // The item itself may be a link: only the folders above it are resolved.
    NSString *resolved = [path.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath stringByAppendingPathComponent: path.lastPathComponent];
    name = below(resolved, folder.stringByResolvingSymlinksInPath);
    if (name)
        return name;
    // The document's own folder goes by its name.
    if ([path.stringByStandardizingPath isEqualToString: folder.stringByStandardizingPath]
        || [path.stringByResolvingSymlinksInPath isEqualToString: folder.stringByResolvingSymlinksInPath])
        return folder.lastPathComponent;
    return path.stringByAbbreviatingWithTildeInPath;
}

// The alert that names the files Trash Aux Files left, each with the reason macOS gave.
static NSAlert *TSTrashAuxFailureAlert(NSArray<NSDictionary *> *failures, NSString *folder)
{
    const NSUInteger shown = 10;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *failure in failures) {
        if (lines.count == shown)
            break;
        BOOL isFolder = [failure[@"folder"] boolValue];
        NSString *name = TSTrashAuxShownName(failure[@"path"], folder);
        // The description of macOS names the file again, so its reason is enough after the name.
        NSError *error = failure[@"error"];
        NSString *reason = error.localizedFailureReason ?: error.localizedDescription;
        // A folder that could not be listed ends with a slash, as it is not a file, and says what failed.
        NSString *line = isFolder
            ? [NSString stringWithFormat: NSLocalizedString(@"%@: could not look inside. %@", @"in the alert of Trash Aux Files, a folder that could not be listed; the first %@ is the folder, the second the reason of macOS"),
               [name stringByAppendingString: @"/"], reason]
            : [NSString stringWithFormat: @"%@: %@", name, reason];
        // A line break in a name would look like another entry.
        line = [[line componentsSeparatedByCharactersInSet: NSCharacterSet.newlineCharacterSet] componentsJoinedByString: @" "];
        [lines addObject: line];
    }
    if (failures.count > shown)
        [lines addObject: [NSString stringWithFormat: NSLocalizedString(@"And %ld more.", @"after the list of files Trash Aux Files could not trash; %ld is how many more"),
                           (long)(failures.count - shown)]];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    // Said of the whole command, since what was left may be files or folders that could not be looked into.
    alert.messageText = NSLocalizedString(@"Trash Aux Files could not finish.", @"alert after Trash Aux Files when files could not be trashed or folders could not be looked into");
    alert.informativeText = [lines componentsJoinedByString: @"\n"];
    [alert addButtonWithTitle: NSLocalizedString(@"OK", @"OK")];
    return alert;
}

- (BOOL)trashAUX
{
	NSString                *path;
	NSString                *extension;
	NSString                *fileName, *objectFileName, *objectName;
	NSMutableArray          *pathsToBeMoved;
	id                      anObject, stringObject;
	BOOL                    doMove, isOneOfOther, trashPDF;
    NSDirectoryEnumerator   *dirEnumerator;
	NSArray                 *otherExtensions;
	NSEnumerator            *arrayEnumerator;
    NSURL                   *pathURL, *theURL;
    
	if (! fileIsTex)
		return YES;
	
	if ([self fileURL] == nil)
		return YES;
    
	
	path = [[[self fileURL] path] stringByDeletingLastPathComponent];
 //    pathURL = [NSURL URLWithString: path];
    pathURL = [NSURL fileURLWithPath: path isDirectory: YES];
	// fileName = [[[[self fileURL] path] lastPathComponent] stringByDeletingPathExtension];
    // Yusuke Terada Fix, 5/10/2024
    fileName = [[[[[self fileURL] path] lastPathComponent] stringByDeletingPathExtension] normalizedStringWithModifiedNFC];
	NSFileManager *myFileManager = [NSFileManager defaultManager];
	
	// Folders that cannot be listed are told with the files that could not be trashed; the others are still gone through.
	NSMutableArray<NSDictionary *> *unlisted = [NSMutableArray array];
	BOOL (^unreadable)(NSURL *, NSError *) = ^BOOL(NSURL *url, NSError *error) {
		[unlisted addObject: @{@"path": url.path ?: url.absoluteString ?: @"", @"error": error ?: TSTrashAuxUnknownError(), @"folder": @YES}];
		return YES;
	};
	if (aggressiveTrash) {
        dirEnumerator = [myFileManager enumeratorAtURL: pathURL includingPropertiesForKeys: [NSArray arrayWithObjects:NSURLNameKey, NSURLIsDirectoryKey,nil]
            options:NSDirectoryEnumerationSkipsHiddenFiles
            errorHandler: unreadable];
	} else
        dirEnumerator = [myFileManager enumeratorAtURL: pathURL includingPropertiesForKeys: [NSArray arrayWithObjects:NSURLNameKey, NSURLIsDirectoryKey,nil]
                    options: NSDirectoryEnumerationSkipsSubdirectoryDescendants errorHandler: unreadable];
	
	pathsToBeMoved = [NSMutableArray arrayWithCapacity: 20];
	
	// Trash Aux & Typeset decided when it was chosen (Issue #92).
	if (_trashAUXPDFOverride >= 0)
		trashPDF = _trashAUXPDFOverride != 0;
	else if ((GetCurrentKeyModifiers() & shiftKey) != 0)
		trashPDF = YES;
	else
		trashPDF = NO;
	
	while ((theURL = [dirEnumerator nextObject])) {
        /*
        [theURL getResourceValue:&dirName forKey:NSURLNameKey error:NULL];
        [theURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:NULL];
        if (([dirName caseInsensitiveCompare:@".git"]==NSOrderedSame) &&
            ([isDirectory boolValue]==YES))
        {
             [dirEnumerator skipDescendants];
        }
        */
        
        anObject = [theURL path];
		doMove = YES;
		extension = [anObject pathExtension];
        // objectFileName = [[anObject lastPathComponent] stringByDeletingPathExtension];
        // Fix by Yusuke Terada, May 10,2024
        objectFileName = [[[anObject lastPathComponent] stringByDeletingPathExtension] normalizedStringWithModifiedNFC];
		if ((! aggressiveTrash) || [extension isEqualToString:@"pdf"]) {
			if (! [objectFileName isEqualToString:fileName])
				doMove = NO;
		}
        
		isOneOfOther = NO;
		otherExtensions = [SUD stringArrayForKey: OtherTrashExtensionsKey];
		arrayEnumerator = [otherExtensions objectEnumerator];
		while ((stringObject = [arrayEnumerator nextObject])) {
			if ([extension isEqualToString:stringObject])
				isOneOfOther = YES;
		}
		
		// SyncTeX writes name.synctex.gz(busy) while TeX runs; an interrupted run leaves it behind.
		if ([extension isEqualToString:@"gz"] || [extension isEqualToString:@"gz(busy)"]) {
 			if ([[objectFileName pathExtension] isEqualToString:@"synctex"]) {
				doMove = YES;
				isOneOfOther = YES;
 				if (! aggressiveTrash) {
  					objectName = [objectFileName stringByDeletingPathExtension];
					if (! [objectName isEqualToString:fileName])
						doMove = NO;
				}
			}
		}
		
		if ([extension isEqualToString:@"xml"]) {
			if ([[objectFileName pathExtension] isEqualToString:@"run"]) {
				doMove = YES;
				isOneOfOther = YES;
				if (! aggressiveTrash) {
					objectName = [objectFileName stringByDeletingPathExtension];
					if (! [objectName isEqualToString:fileName])
						doMove = NO;
				}
			}
		}
		
 		if (doMove && (isOneOfOther ||
					   ([extension isEqualToString:@"aux"] ||
						[extension isEqualToString:@"blg"] ||
						[extension isEqualToString:@"brf"] ||
                        [extension isEqualToString:@"glo"] ||
						[extension isEqualToString:@"idx"] ||
						[extension isEqualToString:@"ilg"] ||
						[extension isEqualToString:@"ind"] ||
						[extension isEqualToString:@"loa"] ||
						[extension isEqualToString:@"lof"] ||
						[extension isEqualToString:@"log"] ||
						[extension isEqualToString:@"lot"] ||
						[extension isEqualToString:@"mtc"] ||
						[extension isEqualToString:@"mlf"] ||
						[extension isEqualToString:@"out"] ||
						[extension isEqualToString:@"ttt"] ||
						[extension isEqualToString:@"fff"] ||
						[extension isEqualToString:@"ent"] ||
						[extension isEqualToString:@"css"] ||
						[extension isEqualToString:@"idv"] ||
						[extension isEqualToString:@"wrm"] ||
						[extension isEqualToString:@"4ct"] ||
						[extension isEqualToString:@"4tc"] ||
						[extension isEqualToString:@"lg"] ||
						[extension isEqualToString:@"xref"] ||
						[extension isEqualToString:@"bcf"] ||
                        [extension isEqualToString:@"gtex"] ||
                        [extension isEqualToString:@"gaux"] ||
                        [extension isEqualToString:@"glog"] ||
						[extension isEqualToString:@"pdfsync"] ||
						[extension isEqualToString:@"synctex"] ||
                        [extension isEqualToString:@"synctex(busy)"] ||
						[extension isEqualToString:@"fdb_latexmk"] ||
                        [extension isEqualToString:@"fls"] ||
						([extension isEqualToString:@"pdf"] && trashPDF) ||
						[extension isEqualToString:@"toc"])))
			[pathsToBeMoved addObject: anObject];
		
	}
    
    // Files the annotations were saved to stay, and so do the folders that hold them; when one of
    // them cannot be told apart from the others, nothing is trashed (Issue #92).
    NSArray<NSString *> *kept = nil;
    // So do the originals of the Illustrator files shown as PDFs, and the copies they are read from.
    NSArray<NSURL *> *protectedFiles = [[TSDocument annotationProtectedFiles] arrayByAddingObjectsFromArray: [TSDocument illustratorProtectedURLs]];
    if (! TSAnnotationFilterProtected(pathsToBeMoved, protectedFiles, &kept)) {
        NSBeep();
        return NO;
    }
    pathsToBeMoved = [NSMutableArray array];
    for (NSString *keptPath in kept)
        if (! [TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: keptPath]])
            [pathsToBeMoved addObject: keptPath];

    NSArray<NSDictionary *> *failures = TSTrashAuxFiles(pathsToBeMoved, NSFileManager.defaultManager, ^BOOL(NSString *file) {
        // An original of an Illustrator file shown as a PDF, or a folder holding one, may be one now.
        return [TSDocument illustratorProtectsURL: [NSURL fileURLWithPath: file]];
    });
    failures = [unlisted arrayByAddingObjectsFromArray: failures];
    if (failures.count) {
        NSAlert *alert = TSTrashAuxFailureAlert(failures, path);
        NSWindow *window = [self windowForSheet];
        if (window)
            [alert beginSheetModalForWindow: window completionHandler: nil];
        else
            [alert runModal];
    }
	return YES;
}

- (void) showSyncMarks: sender
{
	if ([(NSCell *)self.syncBox state] == 1)
		showSync = YES;
	else
		showSync = NO;
	[self.myPDFKitView setShowSync: showSync];
	[self.myPDFKitView2 setShowSync: showSync];
	[self.myPDFKitView display];
	[self.myPDFKitView2 display];
}

- (BOOL)indexColorState // can be called after close, when the windows are gone
{
	return showIndexColor;
}

- (BOOL)fromKit
{
	return PDFfromKit;
}

- (void)doBackForward:(id)sender
{	
	switch ([sender selectedSegment]) {
		// case 0:	[[self pdfKitView] goBack:sender];
		case 0: [self.pdfKitWindow.activeView goBack:sender];
			break;

		// case 1: [[self pdfKitView] goForward:sender];
			case 1: [self.pdfKitWindow.activeView goForward:sender];
			break;
	}
}

- (void)doForward:(id)sender
{

	// [[self pdfKitView] goForward:sender];
	 [self.pdfKitWindow.activeView goForward:sender];
}

- (void)doBack:(id)sender
{
	// [[self pdfKitView] goBack:sender];
	[self.pdfKitWindow.activeView goBack:sender];
}

- (id) mousemodeMenu
{
	return mouseModeMenuKit;
}

- (id) mousemodeMatrix
{
    if (useFullSplitWindow)
        return mouseModeMatrixFull;
    else
        return mouseModeMatrixKK;
}

- (BOOL) textSelectionYellow
{
	return textSelectionYellow;
}

- (void) setTextSelectionYellow:(BOOL)value
{
	// A part of a split marked before and not cleared yet (the split was closed and opened again since) gets the
	// theme's selection back when another part is marked.
	NSTextView *marked = _reverseSyncTextView;
	if (value && marked != nil && marked != textView)
		[self applySourceSelectionColorToTextView: marked];
	textSelectionYellow = value;
	_reverseSyncTextView = value ? textView : nil;
	self.reverseSyncRange = NSMakeRange(NSNotFound, 0);
	// The sync selects after it starts the mark, perhaps more than once; the selection it ends with is taken on the next
	// turn of the run loop.
	if (value) {
		__weak typeof(self) marking = self;
		dispatch_async(dispatch_get_main_queue(), ^{ [marking settleReverseSyncRange]; });
	}
}


- (NSString *)filterBackslashes:(NSString *)aString
{
	if (g_shouldFilter == kMacJapaneseFilterMode)
		return filterBackslashToYen(aString);
	else
		return aString;
}



// The code below to handle line break algorithms and hard wrapping was written by
// Michael Witten: mfwitten@mit.edu; May, June, 2005


- (void)setLineBreakMode:(id)sender
{
	//choose the mode
	NSInteger modeNew = [sender tag];
	switch (modeNew)
	{
		case 0: lineBreakMode = NSLineBreakByClipping;          break;
		case 1: lineBreakMode = NSLineBreakByWordWrapping;		break;
		case 2: lineBreakMode = NSLineBreakByCharWrapping;		break;
	}
		
	//Setup the stuff
	switch (lineBreakMode)
	{
		case NSLineBreakByClipping:
        {
			
			// modified by Terada
			NSTextContainer *container;
			NSSize maximumSize = NSMakeSize(FLT_MAX, FLT_MAX);
			
			[scrollView setAutoresizingMask:NSViewWidthSizable];
			[[scrollView contentView] setAutoresizesSubviews:YES];
			[scrollView setHasHorizontalScroller:YES];
			
			container = [textView textContainer];
			[container setContainerSize:maximumSize];
			[container setWidthTracksTextView:NO];
			
			[textView setMaxSize:maximumSize];
			[textView setHorizontallyResizable:YES];
			
			//Do the same for the second textView:
			[scrollView2 setAutoresizingMask:NSViewWidthSizable];
			[[scrollView2 contentView] setAutoresizesSubviews:YES];
			[scrollView2 setHasHorizontalScroller:YES];
			
			container = [textView2 textContainer];
			[container setContainerSize:maximumSize];
			[container setWidthTracksTextView:NO];
			
			[textView2 setMaxSize:maximumSize];
			[textView2 setHorizontallyResizable:YES];
			
			/*
            NSTextContainer *   container       = [textView textContainer];
            NSSize              containerSize   = [container containerSize];
                                containerSize.width = FLT_MAX;
            
			[scrollView setHasHorizontalScroller:  YES];
			[textView setHorizontallyResizable: YES];
            [container setWidthTracksTextView: NO];
			[container setContainerSize: containerSize];
            
			//Apparently, the frame must be made the largest possible so as to make the scroll bars correct.
			[textView setFrameSize: containerSize];
			
			//The above code causes the text to be incorrectly drawn. This fixes that.
			[textView setFrameSize: [scrollView contentSize]];
			
			//Do the same for the second textView:
            container       = [textView2 textContainer];
            containerSize   = [container containerSize];
            containerSize.width = FLT_MAX;
            
			[scrollView2 setHasHorizontalScroller:  YES];
			[textView2 setHorizontallyResizable: YES];
            [container setWidthTracksTextView: NO];
			[container setContainerSize: containerSize];
			[textView2 setFrameSize: containerSize];
            [textView2 setFrameSize: [scrollView contentSize]];
			*/
            
			break;
		}
		//case NSLineBreakByWordWrapping:
		//case NSLineBreakByCharWrapping:
		default:
            [scrollView setHasHorizontalScroller: NO];
			[textView setHorizontallyResizable: NO];
			[textView setAutoresizingMask: NSViewWidthSizable];
			[[textView textContainer] setWidthTracksTextView: YES];
			[textView setFrameSize: [scrollView contentSize]];
			
			//Do the same for the second textView:
            [scrollView2 setHasHorizontalScroller: NO];
			[textView2 setHorizontallyResizable: NO];
			[textView2 setAutoresizingMask: NSViewWidthSizable];
			[[textView2 textContainer] setWidthTracksTextView: YES];
			[textView2 setFrameSize: [scrollView contentSize]];
            
			break;
	}
        	
	//Reformat the text
	NSUInteger						textStorageLength	= [_textStorage length];
    NSMutableParagraphStyle		*	styleNew;
    if (textStorageLength)
    {
        styleNew = [[_textStorage attribute: NSParagraphStyleAttributeName atIndex: 0 effectiveRange: nil] mutableCopy] ;
        [styleNew setLineBreakMode: lineBreakMode];
        [_textStorage addAttribute: NSParagraphStyleAttributeName value: styleNew range: NSMakeRange(0, textStorageLength)];
    }
    
	//This is so that the when everything is deleted, the format remains the same.
    styleNew = [[textView defaultParagraphStyle] mutableCopy];
    [styleNew setLineBreakMode: lineBreakMode];
    
	[textView  setDefaultParagraphStyle: styleNew];
	[textView2 setDefaultParagraphStyle: styleNew];
	[self applyExperimentTextLayout];
}


- (void)setLineBreakModeNew
{
    
    if (lineBreakMode == NSLineBreakByWordWrapping)
        return;
    
    
    //Setup the stuff
    switch (lineBreakMode)
    {
        case NSLineBreakByClipping:
        {
            
            // modified by Terada
            NSTextContainer *container;
            NSSize maximumSize = NSMakeSize(FLT_MAX, FLT_MAX);
            
            [scrollView setAutoresizingMask:NSViewWidthSizable];
            [[scrollView contentView] setAutoresizesSubviews:YES];
            [scrollView setHasHorizontalScroller:YES];
            
            container = [textView textContainer];
            [container setContainerSize:maximumSize];
            [container setWidthTracksTextView:NO];
            
            [textView setMaxSize:maximumSize];
            [textView setHorizontallyResizable:YES];
            
            //Do the same for the second textView:
            [scrollView2 setAutoresizingMask:NSViewWidthSizable];
            [[scrollView2 contentView] setAutoresizesSubviews:YES];
            [scrollView2 setHasHorizontalScroller:YES];
            
            container = [textView2 textContainer];
            [container setContainerSize:maximumSize];
            [container setWidthTracksTextView:NO];
            
            [textView2 setMaxSize:maximumSize];
            [textView2 setHorizontallyResizable:YES];
            
            /*
             NSTextContainer *   container       = [textView textContainer];
             NSSize              containerSize   = [container containerSize];
             containerSize.width = FLT_MAX;
             
             [scrollView setHasHorizontalScroller:  YES];
             [textView setHorizontallyResizable: YES];
             [container setWidthTracksTextView: NO];
             [container setContainerSize: containerSize];
             
             //Apparently, the frame must be made the largest possible so as to make the scroll bars correct.
             [textView setFrameSize: containerSize];
             
             //The above code causes the text to be incorrectly drawn. This fixes that.
             [textView setFrameSize: [scrollView contentSize]];
             
             //Do the same for the second textView:
             container       = [textView2 textContainer];
             containerSize   = [container containerSize];
             containerSize.width = FLT_MAX;
             
             [scrollView2 setHasHorizontalScroller:  YES];
             [textView2 setHorizontallyResizable: YES];
             [container setWidthTracksTextView: NO];
             [container setContainerSize: containerSize];
             [textView2 setFrameSize: containerSize];
             [textView2 setFrameSize: [scrollView contentSize]];
             */
            
            break;
        }
            //case NSLineBreakByWordWrapping:
            //case NSLineBreakByCharWrapping:
        default:
            [scrollView setHasHorizontalScroller: NO];
            [textView setHorizontallyResizable: NO];
            [textView setAutoresizingMask: NSViewWidthSizable];
            [[textView textContainer] setWidthTracksTextView: YES];
            [textView setFrameSize: [scrollView contentSize]];
            
            //Do the same for the second textView:
            [scrollView2 setHasHorizontalScroller: NO];
            [textView2 setHorizontallyResizable: NO];
            [textView2 setAutoresizingMask: NSViewWidthSizable];
            [[textView2 textContainer] setWidthTracksTextView: YES];
            [textView2 setFrameSize: [scrollView contentSize]];
            
            break;
    }
    
    //Reformat the text
    NSUInteger                        textStorageLength    = [_textStorage length];
    NSMutableParagraphStyle        *    styleNew;
    if (textStorageLength)
    {
        styleNew = [[_textStorage attribute: NSParagraphStyleAttributeName atIndex: 0 effectiveRange: nil] mutableCopy] ;
        [styleNew setLineBreakMode: lineBreakMode];
        [_textStorage addAttribute: NSParagraphStyleAttributeName value: styleNew range: NSMakeRange(0, textStorageLength)];
    }
    
    //This is so that the when everything is deleted, the format remains the same.
    styleNew = [[textView defaultParagraphStyle] mutableCopy];
    [styleNew setLineBreakMode: lineBreakMode];
    
    [textView  setDefaultParagraphStyle: styleNew];
    [textView2 setDefaultParagraphStyle: styleNew];
}


/*
- (void)hardWrapSelection: (id)sender
{
	NSRange				charRange			= [textView selectedRange];
    NSUInteger            textStorageIndexLast= [_textStorage length] - 1;
	NSString		*	textStorageString	= [_textStorage string];
	NSMutableArray	*	newlineIndexes		= [[NSMutableArray alloc] init] ;
	NSLayoutManager	*	layoutManager   	= [textView layoutManager];
	
	if ((charRange.length == 0) && ((charRange = [textView2 selectedRange]).length == 0))
        charRange = NSMakeRange(0, [_textStorage length]);
	
	NSUInteger    charRangeLocationLast   = charRange.location + charRange.length - 1;
    
    //extend the range to the previous line
    [layoutManager lineFragmentRectForGlyphAtIndex: charRange.location effectiveRange: &charRange];
    if (charRange.location != 0)
        charRange.location--;
	
	while (true)
	{
		[layoutManager lineFragmentRectForGlyphAtIndex: charRange.location effectiveRange: &charRange];
		
		charRange.location += charRange.length - 1;
		charRange.length	= 1;
		
        if (charRange.location >= textStorageIndexLast)
			break;
        
        if (![[textStorageString substringWithRange: charRange] isEqualToString: @"\n"])
            [newlineIndexes insertObject: [NSNumber numberWithUnsignedInt: ++charRange.location] atIndex: 0];
        else
            charRange.location++;
        
        if (charRange.location >= charRangeLocationLast)
			break;
	}
    
	if ([newlineIndexes count])
		[self insertNewlinesFromSelectionUsingIndexes: newlineIndexes withActionName: NSLocalizedString(@"Hard Wrap", @"Hard Wrap")];
}

- (void)removeNewLinesFromSelection: (id)sender
{
	NSString		*	textStorageString	= [_textStorage string];
	NSMutableArray	*	newlineIndexes		= [[NSMutableArray alloc] init] ;
	NSRange				charRange			= [textView selectedRange];
	
	if (charRange.length == 0)
    {
		charRange = [textView2 selectedRange];
        
        if (charRange.length == 0)
            charRange = NSMakeRange(0, [_textStorage length]);
    }
	
	NSUInteger charRangeStart = charRange.location;
	
	for (charRange.location = (charRange.location + charRange.length - 1), charRange.length = 1; charRange.location > charRangeStart; charRange.location--)
	{
		if ([[textStorageString substringWithRange: charRange] isEqualToString: @"\n"])		
			[newlineIndexes addObject: [NSNumber numberWithUnsignedInt: charRange.location]];
	}
	
	if ([newlineIndexes count])
		[self removeNewlinesUsingIndexes: newlineIndexes withActionName: NSLocalizedString(@"Newline Removal", @"Newline Removal")];
}

- (void)insertNewlinesFromSelectionUsingIndexes: (NSArray*)indexes withActionName: (NSString*)actionName //added by mfwitten@mit.edu
{	
	NSUndoManager	*	undoManager			= [textView undoManager];
	NSMutableArray	*	indexesReversed		= [[NSMutableArray alloc] init] ;
	NSEnumerator	*	indexesEnumerator	= [indexes objectEnumerator];
	NSNumber		*	idx;
    
    NSRange				selectedRange		= [textView selectedRange];
    BOOL                selected            = YES;
    NSTextView      *   textViewSelected    = textView;
	
	if ((selectedRange.length == 0) && ((selectedRange = [textView2 selectedRange]).length == 0))
        selected = NO;
	
	while ((idx = (NSNumber*)[indexesEnumerator nextObject]))
	{
		[_textStorage insertAttributedString: [[NSAttributedString alloc] initWithString: @"\n"]  atIndex: [idx unsignedIntegerValue]];
		[indexesReversed insertObject: idx atIndex: 0];
	}
    
    if (selected)
    {
        NSUInteger offset         = 0;
        NSUInteger indexesCount   = [indexes count];
                
        if ([(NSNumber*)[indexes objectAtIndex: indexesCount - 1] unsignedIntegerValue] <= selectedRange.location)
        {
            selectedRange.location++;
            offset = 1;
        }
        
        selectedRange.length += indexesCount - offset;
        
        [textViewSelected setSelectedRange: selectedRange];
    }
    
	[undoManager setActionName: actionName];
	[[undoManager prepareWithInvocationTarget: self]
			removeNewlinesUsingIndexes: indexesReversed withActionName: actionName];
}

- (void)removeNewlinesUsingIndexes: (NSArray*)indexes withActionName: (NSString*)actionName //added by mfwitten@mit.edu
{	
	NSUndoManager	*	undoManager					= [textView undoManager];
	NSMutableArray	*	indexesReversed				= [[NSMutableArray alloc] init] ;
	NSEnumerator	*	indexesEnumerator			= [indexes objectEnumerator];
	NSNumber		*	idx;
	
    NSRange				selectedRange		= [textView selectedRange];
    BOOL                selected            = YES;
    NSTextView      *   textViewSelected    = textView;
	
	if ((selectedRange.length == 0) && ((selectedRange = [textView2 selectedRange]).length == 0))
        selected = NO;
    
	while ((idx = (NSNumber*)[indexesEnumerator nextObject]))
	{
		[_textStorage deleteCharactersInRange: NSMakeRange([idx unsignedIntegerValue], 1)];
		[indexesReversed insertObject: idx atIndex: 0];
	}
    
    if (selected)
    {
        NSUInteger offset         = 0;
        NSUInteger indexesCount   = [indexes count];
                
        if ([(NSNumber*)[indexes objectAtIndex: 0] unsignedIntegerValue] <= selectedRange.location)
        {
            selectedRange.location--;
            offset = 1;
        }
        
        selectedRange.length -= indexesCount - offset;
        
        [textViewSelected setSelectedRange: selectedRange];
    }
	
	[undoManager setActionName: actionName];
	[[undoManager prepareWithInvocationTarget: self]
			insertNewlinesFromSelectionUsingIndexes: indexesReversed withActionName: actionName];
}
 
*/

- (bool)isTextSelected {
    bool selectedInTextView = [textView selectedRange].length != 0;
    bool selectedInTextView2 = [textView2 selectedRange].length != 0;
    return selectedInTextView || selectedInTextView2;
}

- (NSRange)getTextSelectionOrWholeDocument {
    
    // Get selected text
    NSRange charRange = [textView selectedRange];
    
    // If no text is selected, select whole document
    if (![self isTextSelected])
    {
        charRange = NSMakeRange(0, [_textStorage length]);
    }
    
    return charRange;
}

- (NSUInteger)getStartOfWord: (NSUInteger)at {
    NSUInteger startOfWord = at;
    while (![self lastCharacterOfRange:NSMakeRange(startOfWord, 1) equals:@" "]) {
        startOfWord--;
    }
    
    // select the first letter, not the space before the word
    startOfWord++;
    
    return startOfWord;
}

- (NSUInteger)getEndOfWord: (NSUInteger)at {
    NSUInteger endOfWord = at;
    while (![self lastCharacterOfRange:NSMakeRange(endOfWord, 1) equals:@" "]) {
        endOfWord++;
    }
    return endOfWord;
}

- (void)hardWrapSelection: (id)sender
{
    NSRange                    charRange        = [self getTextSelectionOrWholeDocument];
    NSUInteger        textStorageIndexLast      = [_textStorage length] - 1;
    NSMutableArray    *    insertedCharactersIndexes    = [[NSMutableArray alloc] init];
    NSMutableArray  * insertedCharacters        = [[NSMutableArray alloc] init];
    NSLayoutManager    *layoutManager           = [textView layoutManager];
    
    NSUInteger charRangeLocationLast = charRange.location + charRange.length - 1;
  
    bool lastLineWasHardWrappedAndCommented = false;
    NSUInteger charsLastWordUsedInNextLine = 0;
    NSString* oldPrefix = [[NSString alloc] init];
    
    // While end of selection or end of document is not reached, hard wrap
    while (charRange.location < charRangeLocationLast &&
           charRange.location < textStorageIndexLast)
    {
        NSRange currentLine;
        [layoutManager lineFragmentRectForGlyphAtIndex: charRange.location effectiveRange: &currentLine];
        currentLine.location += charsLastWordUsedInNextLine;
        currentLine.length -= charsLastWordUsedInNextLine;
        
        // Here we handle words that for some reason are wrapped (e.g. because they include a colon)
        // Wrapping such words could break commands like \cite{abc:def}
        // Hence, these words get their own line
        NSMutableArray *currentLineParts = [[NSMutableArray alloc] init];
        if (![self lastCharacterOfRange:currentLine equals:@" "] && ![self lastCharacterOfRangeIsLinebreak:currentLine]) {
            NSUInteger startOfWordAtEndOfLine = [self getStartOfWord:currentLine.location+currentLine.length];
            NSUInteger endOfWordAtEndOfLine = [self getEndOfWord:currentLine.location+currentLine.length];
            // Also include the space after the word
            endOfWordAtEndOfLine++;
            [currentLineParts addObject:[NSValue valueWithRange:NSMakeRange(currentLine.location,
                                                                            startOfWordAtEndOfLine - currentLine.location)]];
            [currentLineParts addObject:[NSValue valueWithRange:NSMakeRange(startOfWordAtEndOfLine,
                                                                            endOfWordAtEndOfLine - startOfWordAtEndOfLine)]];
            charsLastWordUsedInNextLine = endOfWordAtEndOfLine - (currentLine.location+currentLine.length);
        } else {
            [currentLineParts addObject:[NSValue valueWithRange:currentLine]];
            charsLastWordUsedInNextLine = 0;
        }
        
        for (int i = 0; i < [currentLineParts count]; i++) {
            currentLine = [currentLineParts[i] rangeValue];
        // If last character of line does not break the line, add a line break
        if (![self lastCharacterOfRangeIsLinebreak:currentLine])
        {
            NSString *currentLineText = [[_textStorage string] substringWithRange:currentLine];
            
            if (!([self textContainsComment:currentLineText] || lastLineWasHardWrappedAndCommented)) {
                // This line contains no comment: Just add a newline at the end
                [insertedCharactersIndexes insertObject: [NSNumber numberWithUnsignedInt: (unsigned int)(currentLine.location+currentLine.length)] atIndex: 0];
                [insertedCharacters insertObject:@"\n" atIndex:0];
                lastLineWasHardWrappedAndCommented = false;
            } else {
                // This line contains a comment. If we break the line we need to comment out the newly created line
                [insertedCharactersIndexes insertObject: [NSNumber numberWithUnsignedInt: (unsigned int)(currentLine.location+currentLine.length)] atIndex: 0];
                [insertedCharacters insertObject:@"\n" atIndex:0];
                
                // Add comment symbol to new line
                [insertedCharactersIndexes insertObject: [NSNumber numberWithUnsignedInt: (unsigned int)(currentLine.location+currentLine.length)] atIndex: 0];
                [insertedCharacters insertObject:@"%" atIndex:0];
                
                // Add optional prefix after comment (to cover cases where all lines begin with, e.g., '%%  ')
                NSString* prefix = [[NSString alloc] init];
                if (lastLineWasHardWrappedAndCommented) {
                    prefix = [oldPrefix copy];
                } else {
                    [self textContainsComment:currentLineText withPrefix:&prefix];
                    oldPrefix = [prefix copy];
                }
                for (int i = 0; i < prefix.length; i++)
                {
                    [insertedCharactersIndexes insertObject: [NSNumber numberWithUnsignedInt: (unsigned int)(currentLine.location+currentLine.length)] atIndex: 0];
                    unichar nextPrefixChar = [prefix characterAtIndex:i];
                    [insertedCharacters insertObject:[NSString stringWithCharacters:&nextPrefixChar length:1]
                                             atIndex:0];
                }
                lastLineWasHardWrappedAndCommented = true;
            }
        } else {
          lastLineWasHardWrappedAndCommented = false;
        }
        }
        
        [layoutManager lineFragmentRectForGlyphAtIndex: charRange.location effectiveRange: &currentLine];
        // Proceed to next line
        charRange.location += currentLine.length;
    }
    
    // Apply newly created line breaks
    if ([insertedCharactersIndexes count])
    {
        [self insertCharactersFromSelectionUsingIndexes:insertedCharactersIndexes
                                             characters:insertedCharacters
                                         withActionName:NSLocalizedString(@"Hard Wrap", @"Hard Wrap")];
    }
}

- (bool)textContainsComment: (NSString*)inspectedText
                 withPrefix: (NSString**)prefix {
    NSInteger         commentSymbol   = '%';
    NSInteger         spaceSymbol     = ' ';
    NSUInteger        location        = 0;
    unichar           currentCharacter;
    bool              foundComment    = false;
    
    // Go over the text character by character and search for the beginning of a comment
    while (location < inspectedText.length) {
        currentCharacter = [inspectedText characterAtIndex: location];
        
        if (currentCharacter == commentSymbol) {
            // Comment found
            foundComment = true;
            location++;
            currentCharacter = [inspectedText characterAtIndex: location];
            
            // Get prefix consisting of multiple % followed by (multiple) blanks
            while (prefix != NULL &&
                   location < inspectedText.length &&
                   (currentCharacter == commentSymbol || currentCharacter == spaceSymbol)) {
                *prefix = [*prefix stringByAppendingString:[NSString stringWithCharacters:&currentCharacter length:1]];
                
                // Get next char
                location++;
                currentCharacter = [inspectedText characterAtIndex: location];
            }
            
            // We're done searching
            break;
        }
        else if (currentCharacter == g_texChar) {
            // A backslash (or a yen): a new TeX command starts here.
            // Skip a character to not interpret \% as comment
            location++;
        }
        location++;
    }
    
    return foundComment;
}

- (bool)textContainsComment: (NSString*)inspectedText {
    return [self textContainsComment:inspectedText withPrefix:NULL];
}

- (bool)lastCharacterOfRangeIsLinebreak:(NSRange)currentLine {
    return [self lastCharacterOfRange:currentLine equals:@"\n"];
}

- (bool)lastCharacterOfRange: (NSRange)currentLine
                      equals: (NSString*)character
{
    NSString* textStorageString  = [_textStorage string];
    
    // Get range of last character
    NSRange lastCharacterOfCurrentLine;
    lastCharacterOfCurrentLine.location = currentLine.location + currentLine.length - 1;
    lastCharacterOfCurrentLine.length  = 1;
    
    // Check if last character matches
    return [[textStorageString substringWithRange: lastCharacterOfCurrentLine]
            isEqualToString: character];
}

- (void)removeNewLinesFromSelection: (id)sender
{
    NSString            *    textStorageString    = [_textStorage string];
    NSMutableArray    *    newlineIndexes        = [[NSMutableArray alloc] init] ;
    NSRange                    charRange                = [self getTextSelectionOrWholeDocument];
    
    NSUInteger charRangeStart = charRange.location;
    
    for (charRange.location = (charRange.location + charRange.length - 1), charRange.length = 1; charRange.location > charRangeStart; charRange.location--)
    {
        if ([[textStorageString substringWithRange: charRange] isEqualToString: @"\n"])
            [newlineIndexes addObject: [NSNumber numberWithUnsignedInt: (unsigned int)charRange.location]];
    }
    
    if ([newlineIndexes count])
    {
        [self removeCharactersUsingIndexes: newlineIndexes
                            withActionName: NSLocalizedString(@"Newline Removal", @"Newline Removal")];
    }
}

- (void)insertNewlinesFromSelectionUsingIndexes: (NSArray*)indexes
                                 withActionName: (NSString*)actionName
{
    // Create necessary array of newline characters
    NSMutableArray *newlines = [[NSMutableArray alloc] init];
    for (int i = 0; i < indexes.count; i++)
    {
        [newlines addObject:@"\n"];
    }
    
    // Insert newlines
    [self insertCharactersFromSelectionUsingIndexes:indexes
                                         characters:newlines
                                     withActionName:actionName];
}

- (void)insertCharactersFromSelectionUsingIndexes: (NSArray*)indexes
                                       characters: (NSArray*)characters
                                   withActionName: (NSString*)actionName //added by mfwitten@mit.edu
{
    NSUndoManager      *    undoManager             = [textView undoManager];
    NSMutableArray    *    indexesReversed        = [[NSMutableArray alloc] init];
    NSEnumerator      *    indexesEnumerator    = [indexes objectEnumerator];
    NSNumber            *    idx;
    NSUInteger        idxCount          = 0;
    
    // Save selection state as it will be outdated after inserting characters
    bool              isTextSelected    = [self isTextSelected];
    NSRange           selectedRange     = [textView selectedRange];
    
    // Insert given characters
    while ((idx = (NSNumber*)[indexesEnumerator nextObject]))
    {
        [textView replaceCharactersInRange:NSMakeRange([idx unsignedIntegerValue], 0) withString:characters[idxCount++]];
        [indexesReversed insertObject: idx atIndex: 0];
    }
    
    // Update selection to include the characters just added
    if (isTextSelected)
    {
        NSUInteger offset         = 0;
        NSUInteger indexesCount   = [indexes count];
        
        if ([(NSNumber*)[indexes objectAtIndex: indexesCount - 1] unsignedIntegerValue] <= selectedRange.location)
        {
            selectedRange.location++;
            offset = 1;
        }
        
        selectedRange.length += indexesCount - offset;
        [textView setSelectedRange: selectedRange];
    }
    
    [undoManager setActionName: actionName];
    [[undoManager prepareWithInvocationTarget: self]
     removeCharactersUsingIndexes: indexesReversed withActionName: actionName];
    [self colorizeAll];
}

- (void)removeCharactersUsingIndexes: (NSArray*)indexes withActionName: (NSString*)actionName //added by mfwitten@mit.edu
{
    NSUndoManager      *    undoManager                    = [textView undoManager];
    NSMutableArray    *    indexesReversed            = [[NSMutableArray alloc] init];
    NSMutableArray  * removedCharacters   = [[NSMutableArray alloc] init];
    NSEnumerator      *    indexesEnumerator        = [indexes objectEnumerator];
    NSNumber            *    idx;
    
    // Save selection state as it will be outdated after inserting characters
    bool              isTextSelected    = [self isTextSelected];
    NSRange           selectedRange     = [textView selectedRange];
    
    // Remove characters at given idices
    while ((idx = (NSNumber*)[indexesEnumerator nextObject]))
    {
        NSRange rangeToDelete = NSMakeRange([idx unsignedIntegerValue], 1);
        [removedCharacters insertObject:[[_textStorage string] substringWithRange: rangeToDelete] atIndex: 0];
        [_textStorage deleteCharactersInRange: rangeToDelete];
        [indexesReversed insertObject: idx atIndex: 0];
    }
    
    // Update selection range to match with removed characters
    if (isTextSelected)
    {
        
        NSUInteger offset         = 0;
        NSUInteger indexesCount   = [indexes count];
        
        if ([(NSNumber*)[indexes objectAtIndex: 0] unsignedIntegerValue] <= selectedRange.location)
        {
            selectedRange.location--;
            offset = 1;
        }
        
        selectedRange.length -= indexesCount - offset;
        [textView setSelectedRange: selectedRange];
    }
    
    [undoManager setActionName: actionName];
    [[undoManager prepareWithInvocationTarget: self]
     insertCharactersFromSelectionUsingIndexes: indexesReversed characters:removedCharacters withActionName: actionName];
    [self colorizeAll];
}

// end witten

// end witten

// the next routine is needed because otherwise the following two routines do nothing when TeXShop
// is started with no TeXShop.plist file present
- (void) fixPreferences
{
	[SUD synchronize];
}

- (void) saveSourcePosition
{
	NSWindow	*activeWindow;
	activeWindow = [[TSWindowManager sharedInstance] activeTextWindow];

    if (useFullSplitWindow)
        {
            [self fixPreferences];
            [SUD setObject:[fullSplitWindow stringWithSavedFrame] forKey:DocumentSplitWindowPositionKey];
            [SUD synchronize];
        }
        
    else if (activeWindow != nil) {
		[self fixPreferences];
		[SUD setInteger:DocumentWindowPosFixed forKey:DocumentWindowPosModeKey];
		[SUD setObject:[activeWindow stringWithSavedFrame] forKey:DocumentWindowFixedPosKey];
		TSNoteSavedFrame(DocumentWindowFixedPosKey, activeWindow);
		[SUD synchronize];
		}
}

- (void) savePreviewPosition
{ 
	NSWindow	*activeWindow;
	activeWindow = [[TSWindowManager sharedInstance] activePDFWindow];

	if (activeWindow != nil) {
		[self fixPreferences];
		[SUD setInteger:DocumentWindowPosFixed forKey:PdfWindowPosModeKey];
		[SUD setObject:[activeWindow stringWithSavedFrame] forKey:PdfWindowFixedPosKey];
		TSNoteSavedFrame(PdfWindowFixedPosKey, activeWindow);
		[SUD synchronize];
		}

}

- (void) savePortableSourcePosition
{
	NSWindow	*activeWindow;
	activeWindow = [[TSWindowManager sharedInstance] activeTextWindow];
    
	if (activeWindow != nil) {
		[self fixPreferences];
		[SUD setInteger:DocumentWindowPosFixed forKey:DocumentWindowPosModeKey];
		[SUD setObject:[activeWindow stringWithSavedFrame] forKey:PortableDocumentWindowFixedPosKey];
		TSNoteSavedFrame(PortableDocumentWindowFixedPosKey, activeWindow);
		[SUD synchronize];
    }
}

- (void) savePortablePreviewPosition
{
	NSWindow	*activeWindow;
	activeWindow = [[TSWindowManager sharedInstance] activePDFWindow];
    
	if (activeWindow != nil) {
		[self fixPreferences];
		[SUD setInteger:DocumentWindowPosFixed forKey:PdfWindowPosModeKey];
		[SUD setObject:[activeWindow stringWithSavedFrame] forKey:PortablePdfWindowFixedPosKey];
		TSNoteSavedFrame(PortablePdfWindowFixedPosKey, activeWindow);
		[SUD synchronize];
    }
    
}

/*
- (void) saveHtmlPosition
{
    NSWindow    *activeWindow;
    activeWindow = [[TSWindowManager sharedInstance] activeHTMLWindow];
    
    if (activeWindow != nil) {
        [self fixPreferences];
        [SUD setInteger:HtmlWindowPosFixed forKey:HtmlWindowPosModeKey];
        [SUD setObject:[activeWindow stringWithSavedFrame] forKey:HtmlWindowFixedPosKey];
        [SUD synchronize];
    }
    
}
*/



- (void)displayConsole: (id)sender
{
    if ([self experimentHasKeyWindow]) {
        [self showExperimentConsole];
        return;
    }
	NSString	*theSource;
	
	// Show Console in the console itself returns to the window it was shown from.
	if ([outputWindow isKeyWindow]) {
		[self returnFromConsole];
		return;
	}
	theSource = [_textStorage string];
	if ([self checkMasterFile: theSource forTask:RootForConsole])
		return;
	if ([self checkRootFile_forTask: RootForConsole])
		return;	
	[self makeConsoleKeyReturningTo: [NSApp keyWindow]];
}

- (void)returnFromConsole
{
	NSWindow *target = self.consoleReturnWindow;
	self.consoleReturnWindow = nil;
	if (!target || !(target.isVisible || target.isMiniaturized)) {
		// Without a window to return to, use the source window.
		target = (useFullSplitWindow && fullSplitWindow) ? fullSplitWindow : textWindow;
		if (!target.isVisible && self.pdfKitWindow.isVisible)
			target = self.pdfKitWindow;
	}
	[target makeKeyAndOrderFront: self];
}

- (void)consoleDidResignKey
{
	// The return target is only meaningful while the console stays key.
	self.consoleReturnWindow = nil;
}

- (void)fillLogWindowIfVisible
{
	
	if ([self.logWindow  isVisible])
		[self fillLogWindow];
}


- (BOOL)fillLogWindow
{
	NSString			*logPath;
	NSString			*content;
	NSData				*logData;
	NSStringEncoding	theEncoding;
    NSString            *flags;
    BOOL                errorFlag;
    NSDate              *myDate;
    NSString            *enginePath, *tetexBinPath;
    NSMutableArray      *args;
    
 

	// theEncoding = NSISOLatin9StringEncoding;
    theEncoding = _encoding;
	// logPath = [[[self fileName] stringByDeletingPathExtension] stringByAppendingPathExtension:@"log"];
	if (self.logExtension == nil)
		return NO;
	logPath = [[[[self fileURL] path]stringByDeletingPathExtension] stringByAppendingPathExtension:self.logExtension];

	if ([[NSFileManager defaultManager] fileExistsAtPath: logPath] && [[NSFileManager defaultManager] isReadableFileAtPath: logPath]) 
		{
			logData = [[NSFileManager defaultManager] contentsAtPath:logPath];
			if (!logData)
				return NO;
			content = [TSEncodingSupport displayStringForData:logData encoding:theEncoding] ;
            if (!content) 
                return NO;
            
            
            errorFlag = NO;
            if ([errorLog intValue] != 0)
                errorFlag = YES;
            
            if (errorFlag)
            {
                 
                NSUInteger  myLength, lineLength;
                NSRange     lineRange, searchRange, errorRange;
                NSString    *lineString, *previousLine, *searchString;
                NSUInteger  start, end;
                NSString    *numberOutput;
                NSInteger   errorLineNumber;
                
                
                // NSLog(@"got here");
                // The error lines are put in at once, as the whole log is below: typing (insertText:) would be refused
                // while the Advanced Find panel searches the log, which is read-only meanwhile.
                NSMutableString *errorLines = [NSMutableString string];
                
                myLength = [content length];
                lineRange.location = 0;
                lineRange.length = 1;
                searchString = @"l.";
                
                previousLine = @"\r";
                
                while (lineRange.location < myLength) {
                    [content getLineStart: &start end: &end contentsEnd: nil forRange: lineRange];
                    lineRange.location = end;
                    
                    searchRange.location = start;
                    searchRange.length = end - start;
                    lineString = [content substringWithRange: searchRange];
                    lineLength = [lineString length];
                    
                    errorRange = [lineString rangeOfString: searchString];
                    
                     if (errorRange.location != NSNotFound)
                     //    [self.logTextView insertText: lineString];
                    {
                        // NSLog(@"there is an error");
                        if ((errorRange.location + 2) < lineLength)  {
                            numberOutput = [lineString substringFromIndex:(errorRange.location + 2)];
                            // [self.logTextView insertText: numberOutput];
                            errorLineNumber = [numberOutput integerValue];
                            if (errorLineNumber > 0)
                            {
                                [errorLines appendString: previousLine];
                                [errorLines appendString: lineString];
                                [errorLines appendString: @"\r"];
                            }
                            
                        }
                       
                    }
                    previousLine = lineString;
                    
                   // [self.logTextView insertText: lineString];
                }
                [self.logTextView setString: errorLines];
                [self.logTextView setSelectedRange: NSMakeRange(errorLines.length, 0)];
                            
                    
                
             //   [self.logWindow setRepresentedFilename: logPath];
             //   [self.logWindow setTitle:[logPath lastPathComponent]];
             //   return YES;
                
            }
            
            flags = @"-";
            if ([eLog intValue] != 0)
                flags = [flags stringByAppendingString: @"s"];
            if ([fLog intValue] != 0)
                flags = [flags stringByAppendingString: @"f"];
            if ([hLog intValue] != 0)
                flags = [flags stringByAppendingString: @"h"];
            if ([iLog intValue] != 0)
                flags = [flags stringByAppendingString: @"i"];
            if ([oLog intValue] != 0)
                flags = [flags stringByAppendingString: @"o"];
            if ([pLog intValue] != 0)
                flags = [flags stringByAppendingString: @"p"];
            if ([rLog intValue] != 0)
                flags = [flags stringByAppendingString: @"r"];
            if ([sLog intValue] != 0)
                flags = [flags stringByAppendingString: @"s"];
            if ([tLog intValue] != 0)
                flags = [flags stringByAppendingString: @"t"];
            if ([uLog intValue] != 0)
                flags = [flags stringByAppendingString: @"u"];
            if ([vLog intValue] != 0)
                flags = [flags stringByAppendingString: @"v"];
            if ([wLog intValue] != 0)
                flags = [flags stringByAppendingString: @"w"];
            
            if ((([flags length] == 1) && (!errorFlag)) || (! [self.logExtension isEqualToString:@"log"]))
                [self.logTextView setString: content];
            else {
                if (!errorFlag)
                    [self.logTextView setString:@""];
                if (self.texloganalyserTask != nil) {
                    if ([self.texloganalyserTask isRunning])
                        [self.texloganalyserTask terminate];
                    myDate = [NSDate date];
                    while (([self.texloganalyserTask isRunning]) && ([myDate timeIntervalSinceNow] > -0.5)) ;
                    if (([self.texloganalyserTask isRunning]) && ([self.texloganalyserTask processIdentifier] > 0))
                        kill([self.texloganalyserTask processIdentifier], SIGKILL);
                    self.texloganalyserTask = nil;
                    self.texloganalyserPipe = nil;
                    }

                self.texloganalyserTask = [[NSTask alloc] init];
                [self.texloganalyserTask setCurrentDirectoryPath: [logPath stringByDeletingLastPathComponent]];
                [self.texloganalyserTask setEnvironment: [self environmentForSubTask]];
                enginePath = [[NSBundle mainBundle] pathForResource:@"texloganalyserwrap" ofType:nil inDirectory:@"Shellscripts"];
                tetexBinPath = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
                args = [NSMutableArray array];
                [args addObject:tetexBinPath];
                [args addObject: [logPath  stringByStandardizingPath]];
                [args addObject: flags];
                self.texloganalyserPipe = [NSPipe pipe];
                self.texloganalyserHandle = [self.texloganalyserPipe fileHandleForReading];
                // [self.texloganalyserHandle readInBackgroundAndNotify];
                [self.texloganalyserHandle waitForDataInBackgroundAndNotify];
                [self.texloganalyserTask setStandardOutput: self.texloganalyserPipe];
                if ((enginePath != nil) && ([[NSFileManager defaultManager] fileExistsAtPath: enginePath])) {
                    [self.texloganalyserTask setLaunchPath:enginePath];
                    [self.texloganalyserTask setArguments:args];
                    [self.texloganalyserTask launch];
                    }
                else {
                    self.texloganalyserTask = nil;
                    }
                
                
                
                
                
                
                
                
                
                
                
                
                
                
                
            }
            
			[self.logWindow setRepresentedFilename: logPath];
			[self.logWindow setTitle:[logPath lastPathComponent]];
			return YES;
		}
	else
		return NO;
}



- (IBAction)reFillLog: sender
{
    [self reDisplayLog];
}

-(void)reDisplayLog
{
    NSString *theSource;
    
    self.logExtension = @"log";
    
    theSource = [_textStorage string];
	if ([self checkMasterFile: theSource forTask:RootForRedisplayLog])
		return;
	if ([self checkRootFile_forTask: RootForRedisplayLog])
		return;
	[self fillLogWindow];
}


- (void)displayLog: (id)sender
{
	NSString	*newLogExtension, *theSource;
	NSString	*tempResult;
	NSInteger			result;
	BOOL		askForExtension;
		
	if (GetCurrentKeyModifiers() & cmdKey)
		askForExtension = YES;
	else
		askForExtension = NO;
	
	if (askForExtension) {
		result = [NSApp runModalForWindow: extensionPanel];
		[extensionPanel close];
		if (result == 0) {
			tempResult = [extensionResult stringValue];
			if (tempResult == nil)
				return;
			tempResult = [tempResult stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			newLogExtension = [tempResult stringByTrimmingCharactersInSet: [NSCharacterSet punctuationCharacterSet]];
			}
		else
			return;
		}
	else
	//	newLogExtension = [NSString stringWithString:@"log"];
        newLogExtension = @"log";
	
//	[newLogExtension retain];
//	if (self.logExtension != nil)
//		[self.logExtension release];
	self.logExtension = newLogExtension;
	
	theSource = [_textStorage string];
	if ([self checkMasterFile: theSource forTask:RootForLogFile])
		return;
	if ([self checkRootFile_forTask: RootForLogFile])
		return;	
	if ([self fillLogWindow])
		[self.logWindow makeKeyAndOrderFront: self];
}

// // // // // // // //begin BULLET (H. Neary) (modified by (HS))
// These search forward/backward for a Mark (by default the • character) which acts as a placeholder.
// The latest versions then look for a ``comment start'' ( "•‹" be default) starting at the Mark (i.e., the • must also be part
// of the ``comment start'' sequence and then look for the ``comment end'' ("›"). All the text between the Mark and the ``comment
// end'' is selected 9only the Mark is selected if no comment is found. There are versions that delete the Mark (but not the
// comment if it's there). Finally there are two commands for inserting Marks (since this differs on different keyboards) and
// ``comment strings'' to make it fairly easy to build CommandCompletion files with comments.
//
// There is a new Format->Completion->Marks submenu (see the MainMenu.nib file --- English.lproj only for now) and these
// selectors are used there.
//

// NSString *placeholderString = @"•", *startcommentString = @"•‹", *endcommentString = @"›";

- (void) doNextBullet: (id)sender // modified by (HS)
{
    NSRange tempRange, forwardRange, markerRange, commentRange;
    NSString *text;
    
    text = [textView string];
    tempRange = [textView selectedRange];
    tempRange.location += tempRange.length; // move the range to after the selection (a la Find) to avoid re-finding (HS)
    //set up a search range from here to eof
    forwardRange.length = [text length] - tempRange.location;
    forwardRange.location = tempRange.location;
    markerRange = [text rangeOfString:placeholderString options:NSLiteralSearch range:forwardRange];
    //if marker found - set commentRange there and look for end of comment
    if (markerRange.location != NSNotFound){ // marker found
	commentRange.location = markerRange.location;
	commentRange.length = [text length] - commentRange.location;
	commentRange = [text rangeOfString:startcommentString options:NSLiteralSearch range:commentRange];
	if ((commentRange.location != NSNotFound) && (commentRange.location == markerRange.location)){
	    // found comment start right after marker --- there is a comment
	    commentRange.location = markerRange.location;
	    commentRange.length = [text length] - markerRange.location;
	    commentRange = [text rangeOfString:endcommentString options:NSLiteralSearch range:commentRange];
	    if (commentRange.location != NSNotFound){
		markerRange.length = commentRange.location - markerRange.location + commentRange.length;
	    }
	}
	[textView setSelectedRange:markerRange];
	[textView scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) doPreviousBullet: (id)sender // modified by (HS)
{
    NSRange tempRange, backwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [textView string];
    tempRange = [textView selectedRange];
    //set up a search range from string start to beginning of selection
    backwardRange.length = tempRange.location;
    backwardRange.location = 0;
    markerRange = [text rangeOfString:placeholderString options:NSBackwardsSearch range:backwardRange];
    //if marker found - set commentRange there and look for end of comment
    if (markerRange.location != NSNotFound){ // marker found
	commentRange.location = markerRange.location;
	commentRange.length = [text length] - commentRange.location;
	commentRange = [text rangeOfString:startcommentString options:NSLiteralSearch range:commentRange];
	if ((commentRange.location != NSNotFound) && (commentRange.location == markerRange.location)){
	    // found comment start right after marker --- there is a comment
	    commentRange.location = markerRange.location;
	    commentRange.length = [text length] - markerRange.location;
	    commentRange = [text rangeOfString:endcommentString options:NSLiteralSearch range:commentRange];
	    if (commentRange.location != NSNotFound){
		markerRange.length = commentRange.location - markerRange.location + commentRange.length;
	    }
	}
	[textView setSelectedRange:markerRange];
	[textView scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

// The marks change the text as typing does: Undo puts it back, and the document counts as edited.
- (BOOL)replaceMarkTextInRange:(NSRange)range withString:(NSString *)string actionName:(NSString *)actionName
{
    if (![textView shouldChangeTextInRange:range replacementString:string])
        return NO;
    [textView replaceCharactersInRange:range withString:string];
    [textView didChangeText];
    [[textView undoManager] setActionName:actionName];
    return YES;
}

- (void) doNextBulletAndDelete: (id)sender // modified by (HS)
{
    NSRange tempRange, forwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [textView string];
    tempRange = [textView selectedRange];
    tempRange.location += tempRange.length; // move the range to after the selection (a la Find) to avoid re-finding (HS)
    //set up a search range from here to eof
    forwardRange.length = [text length] - tempRange.location;
    forwardRange.location = tempRange.location;
    markerRange = [text rangeOfString:placeholderString options:NSLiteralSearch range:forwardRange];
    //if marker found - set commentRange there and look for end of comment
    if (markerRange.location != NSNotFound){ // marker found
	commentRange.location = markerRange.location;
	commentRange.length = [text length] - commentRange.location;
	commentRange = [text rangeOfString:startcommentString options:NSLiteralSearch range:commentRange];
	if ((commentRange.location != NSNotFound) && (commentRange.location == markerRange.location)){
	    // found comment start right after marker --- there is a comment
	    commentRange.location = markerRange.location;
	    commentRange.length = [text length] - markerRange.location;
	    commentRange = [text rangeOfString:endcommentString options:NSLiteralSearch range:commentRange];
	    if (commentRange.location != NSNotFound){
		markerRange.length = commentRange.location - markerRange.location + commentRange.length;
	    }
	}
	// delete bullet (marker)
	tempRange.location = markerRange.location;
	tempRange.length = [placeholderString length];
	markerRange.length -= tempRange.length; // deleting the bullet so selection is shorter
	if (![self replaceMarkTextInRange:tempRange withString:@"" actionName:NSLocalizedString(@"Delete Mark", @"Edit › Mark")])
	    return;
	// end delete bullet (marker)
	[textView setSelectedRange:markerRange];
	[textView scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) doPreviousBulletAndDelete: (id)sender // modified by (HS)
{
    NSRange tempRange, backwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [textView string];
    tempRange = [textView selectedRange];
    //set up a search range from string start to beginning of selection
    backwardRange.length = tempRange.location;
    backwardRange.location = 0;
    markerRange = [text rangeOfString:placeholderString options:NSBackwardsSearch range:backwardRange];
    //if marker found - set commentRange there and look for end of comment
    if (markerRange.location != NSNotFound){ // marker found
	commentRange.location = markerRange.location;
	commentRange.length = [text length] - commentRange.location;
	commentRange = [text rangeOfString:startcommentString options:NSLiteralSearch range:commentRange];
	if ((commentRange.location != NSNotFound) && (commentRange.location == markerRange.location)){
	    // found comment start right after marker --- there is a comment
	    commentRange.location = markerRange.location;
	    commentRange.length = [text length] - markerRange.location;
	    commentRange = [text rangeOfString:endcommentString options:NSLiteralSearch range:commentRange];
	    if (commentRange.location != NSNotFound){
		markerRange.length = commentRange.location - markerRange.location + commentRange.length;
	    }
	}
	// delete bullet (marker)
	tempRange.location = markerRange.location;
	tempRange.length = [placeholderString length];
	markerRange.length -= tempRange.length; // deleting the bullet so selection is shorter
	if (![self replaceMarkTextInRange:tempRange withString:@"" actionName:NSLocalizedString(@"Delete Mark", @"Edit › Mark")])
	    return;
	// end delete bullet (marker)
	[textView setSelectedRange:markerRange];
	[textView scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) placeBullet: (id)sender // modified by (HS) to be a simple insertion (replacing the selection)
{
    NSRange		myRange;

   //  text = [textView string];
    myRange = [textView selectedRange];
    if (![self replaceMarkTextInRange:myRange withString:placeholderString actionName:NSLocalizedString(@"Insert Mark", @"Edit › Mark")]) //" •\n" puts • on previous line
        return;
    myRange.location += [placeholderString length];//= end+2;//start puts • on previous line
    myRange.length = 0;
    [textView setSelectedRange: myRange];
    //NSLog(@"Place • hit");
}

// Edit › Mark › Insert Mark with Note: •‹› with the insertion point inside, or the
// selected text as the note, •‹selection›, with the insertion point after it. Undoable.
- (void) placeComment: (id)sender
{
    NSRange selection = [textView selectedRange];
    NSString *note = [[textView string] substringWithRange:selection];
    NSString *mark = [NSString stringWithFormat:@"%@%@%@", startcommentString, note, endcommentString];
    if (![textView shouldChangeTextInRange:selection replacementString:mark])
        return;
    [textView replaceCharactersInRange:selection withString:mark];
    [textView didChangeText];
    [[textView undoManager] setActionName:NSLocalizedString(@"Insert Mark with Note", @"Edit › Mark")];
    NSUInteger caret = note.length ? selection.location + mark.length : selection.location + startcommentString.length;
    [textView setSelectedRange:NSMakeRange(caret, 0)];
}

// end BULLET (H. Neary) (modified by (HS))

/* First version; see just below for revised version for ConTeXt 
- (void)closeCurrentEnvironment:(id)sender
{
	NSRange  oldRange;
	NSString *newString = nil;
	
	autoCompleting = YES;
	
	oldRange = [textView selectedRange];
	
	NSString *regex = @"(begin|end)\\{(.*?)\\}";
	if(g_texChar == YEN){
		regex = [NSString stringWithFormat:@"%c%@", YEN, regex];
	}else{
		regex = [@"\\\\" stringByAppendingString:regex];
	}
	
	NSEnumerator* enumerator = [[[OGRegularExpression regularExpressionWithString:regex]
								 allMatchesInString:[[[textView textStorage] string] substringToIndex:oldRange.location]]
								reverseObjectEnumerator];
	
	OGRegularExpressionMatch *match;
	NSString *environment;
	NSInteger increment, count_value;
	NSNumber *count;
	NSMutableDictionary *environmentStack = [NSMutableDictionary dictionaryWithCapacity:0];
	
	while((match = [enumerator nextObject])) {
		increment = [[match substringAtIndex:1] isEqualToString:@"end"] ? 1 : -1;
		environment = [match substringAtIndex:2];
		count = [environmentStack objectForKey:environment];
		if (count) {
			count_value = [count integerValue];
			if(increment == 1){
				[environmentStack setObject:[NSNumber numberWithInteger:count_value+1] forKey:environment];
			}else if(count_value > 0){
				[environmentStack setObject:[NSNumber numberWithInteger:count_value-1] forKey:environment];
			}else {
				newString = environment;
				break;
			}
		}else {
			if(increment == 1){
				[environmentStack setObject:[NSNumber numberWithInteger:1] forKey:environment];
			}else {
				newString = environment;
				break;
			}
		}
	}
	
	if(newString){
		newString = [NSString stringWithFormat:@"%cend{%@}", g_texChar, newString];
		if ([textView shouldChangeTextInRange:oldRange replacementString:newString]) {
			[textView replaceCharactersInRange:oldRange withString:newString];
			[textView didChangeText];
			
			[[textView undoManager] setActionName:NSLocalizedString(@"Close Current Environment", @"Close Current Environment")];
		}
	}else {
		NSBeep();
	}
	
	autoCompleting = NO;
}
*/


/*
 
// Second version; this version has a subtle error discovered by Alan Munn.

- (void)closeCurrentEnvironment:(id)sender
{
	NSRange  oldRange;
	NSString *newString = nil;
	
	autoCompleting = YES;
	
	oldRange = [textView selectedRange];
	
	NSString *regex = @"(begin|end)\\{(.*?)\\}|(start|stop)([a-zA-Z]+)";
	if(g_texChar == YEN){
		regex = [NSString stringWithFormat:@"%c%@", YEN, regex];
	}else{
		regex = [@"\\\\" stringByAppendingString:regex];
	}
	
	NSEnumerator* enumerator = [[[OGRegularExpression regularExpressionWithString:regex]
								 allMatchesInString:[[[textView textStorage] string] substringToIndex:oldRange.location]]
								reverseObjectEnumerator];
	
	OGRegularExpressionMatch *match;
	NSString *environment, *prefix, *stackKey;
	int increment, count_value;
	NSNumber *count;
	NSMutableDictionary *environmentStack = [NSMutableDictionary dictionaryWithCapacity:0];
	
	while((match = [enumerator nextObject])) {
		if(!(prefix = [match substringAtIndex:1])) prefix =  [match substringAtIndex:3];
		if(!(environment = [match substringAtIndex:2])) environment = [match substringAtIndex:4];
		increment = ([[match substringAtIndex:1] isEqualToString:@"end"] || [[match substringAtIndex:3] isEqualToString:@"stop"]) ? 1 : -1;
		stackKey = [(([prefix isEqualToString:@"begin"] || [prefix isEqualToString:@"end"] ) ? @"A" : @"B") stringByAppendingString:environment];
		
		count = [environmentStack objectForKey:stackKey];
		if (count) {
			count_value = [count intValue];
			if(increment == 1){
				[environmentStack setObject:[NSNumber numberWithInt:count_value+1] forKey:stackKey];
			}else if(count_value > 0){
				[environmentStack setObject:[NSNumber numberWithInt:count_value-1] forKey:stackKey];
			}else {
				newString = environment;
				break;
			}
		}else {
			if(increment == 1){
				[environmentStack setObject:[NSNumber numberWithInt:1] forKey:stackKey];
			}else {
				newString = environment;
				break;
			}
		}
	}
	
	if(newString){
		if ([prefix isEqualToString:@"begin"]) {
			newString = [NSString stringWithFormat:@"%cend{%@}", g_texChar, newString];
		}else{
			newString = [NSString stringWithFormat:@"%cstop%@", g_texChar, newString];
		}
        
		if ([textView shouldChangeTextInRange:oldRange replacementString:newString]) {
			[textView replaceCharactersInRange:oldRange withString:newString];
			[textView didChangeText];
			
			[[textView undoManager] setActionName:NSLocalizedString(@"Close Current Environment", @"Close Current Environment")];
		}
	}else {
		NSBeep();
	}
	
	autoCompleting = NO;
}
*/

// The routine below is created by glueing the two earlier procedures together. We run the ConTeXt
// case only when the original routine cannot find a match

// Here is Munn's bug

/*
 
  
*/

- (void)closeCurrentEnvironment:(id)sender
{
    NSRange  oldRange;
    NSString *newString = nil;
    
    autoCompleting = YES;
    
    oldRange = [textView selectedRange];
    
    NSString *regex = @"(begin|end)\\{(.*?)\\}";
    NSString *regexcontext =  @"(begin|end)\\{(.*?)\\}|(start|stop)([a-zA-Z]+)";
    if(g_texChar == YEN){
        regex = [NSString stringWithFormat:@"%c%@", YEN, regex];
        regexcontext = [NSString stringWithFormat:@"%c%@", YEN, regexcontext];
    }else{
        regex = [@"\\\\" stringByAppendingString:regex];
        regexcontext = [@"\\\\" stringByAppendingString:regexcontext];
    }
    
    NSEnumerator* enumerator = [[[OGRegularExpression regularExpressionWithString:regex]
                                 allMatchesInString:[[[textView textStorage] string] substringToIndex:oldRange.location]]
                                reverseObjectEnumerator];
    
    OGRegularExpressionMatch *match;
    NSString *environment, *prefix, *stackKey;
    NSInteger increment, count_value;
    NSNumber *count;
    prefix = @"begin";
    NSMutableDictionary *environmentStack = [NSMutableDictionary dictionaryWithCapacity:0];
    
    while((match = [enumerator nextObject])) {
        increment = [[match substringAtIndex:1] isEqualToString:@"end"] ? 1 : -1;
        environment = [match substringAtIndex:2];
        count = [environmentStack objectForKey:environment];
        if (count) {
            count_value = [count integerValue];
            if(increment == 1){
                [environmentStack setObject:[NSNumber numberWithInteger:count_value+1] forKey:environment];
            }else if(count_value > 0){
                [environmentStack setObject:[NSNumber numberWithInteger:count_value-1] forKey:environment];
            }else {
                newString = environment;
                break;
            }
        }else {
            if(increment == 1){
                [environmentStack setObject:[NSNumber numberWithInteger:1] forKey:environment];
            }else {
                newString = environment;
                break;
            }
        }
    }
    
    if (!newString)
    {
        
        NSEnumerator* enumerator = [[[OGRegularExpression regularExpressionWithString:regexcontext]
                                     allMatchesInString:[[[textView textStorage] string] substringToIndex:oldRange.location]]
                                    reverseObjectEnumerator];
        
        while((match = [enumerator nextObject])) {
        if(!(prefix = [match substringAtIndex:1])) prefix =  [match substringAtIndex:3];
        if(!(environment = [match substringAtIndex:2])) environment = [match substringAtIndex:4];
        increment = ([[match substringAtIndex:1] isEqualToString:@"end"] || [[match substringAtIndex:3] isEqualToString:@"stop"]) ? 1 : -1;
        stackKey = [(([prefix isEqualToString:@"begin"] || [prefix isEqualToString:@"end"] ) ? @"A" : @"B") stringByAppendingString:environment];
        
        count = [environmentStack objectForKey:stackKey];
        if (count) {
            count_value = [count intValue];
            if(increment == 1){
                [environmentStack setObject:[NSNumber numberWithInteger:count_value+1] forKey:stackKey];
            }else if(count_value > 0){
                [environmentStack setObject:[NSNumber numberWithInteger:count_value-1] forKey:stackKey];
            }else {
                newString = environment;
                break;
            }
        }else {
            if(increment == 1){
                [environmentStack setObject:[NSNumber numberWithInt:1] forKey:stackKey];
            }else {
                newString = environment;
                break;
            }
        }
    }
    }
        
    
    if(newString){
        if ([prefix isEqualToString:@"begin"]) {
            newString = [NSString stringWithFormat:@"%cend{%@}", (int)g_texChar, newString];
        }else{
            newString = [NSString stringWithFormat:@"%cstop%@", (int)g_texChar, newString];
        }
        if ([textView shouldChangeTextInRange:oldRange replacementString:newString]) {
            [textView replaceCharactersInRange:oldRange withString:newString];
            [textView didChangeText];
            
            [[textView undoManager] setActionName:NSLocalizedString(@"Close Current Environment", @"Close Current Environment")];
        }
    }else {
        NSBeep();
    }
    
    autoCompleting = NO;
}

- (void)enterFullScreen: (NSNotification *)notification
{
    // With Keep magnification, display format and split when entering full screen, the window
    // keeps its split, and each part its magnification and display format (#63).
    fullscreenKeptDisplay = [SUD boolForKey: KeepPreviewDisplayInFullScreenKey];
    if (fullscreenKeptDisplay)
        return;
    oldPageStyle = [self.myPDFKitView pageStyle];
    oldResizeOption = [self.myPDFKitView resizeOption];
    fullscreenPageStyle = [SUD integerForKey: fullscreenPageStyleKey];
    fullscreenResizeOption = [SUD integerForKey: fullscreenResizeOptionKey];
    // if (fullscreenPageStyle == 0)
    //     fullscreenPageStyle = 2;
    // if (fullscreenResizeOption == 0)
    //     fullscreenResizeOption = 3;
    if ([self.pdfKitWindow windowIsSplit])
        {
        [self.pdfKitWindow splitPdfKitWindow:self]; 
        }
    [self.myPDFKitView changePDFViewSizeTo:fullscreenResizeOption];
    [self.myPDFKitView changePageStyleTo: fullscreenPageStyle];
    [self.myPDFKitView2 changePDFViewSizeTo:fullscreenResizeOption];
    [self.myPDFKitView2 changePageStyleTo: fullscreenPageStyle];
   
}
- (void)exitFullScreen: (NSNotification *)notification
{
    NSInteger fullscreenPageStyleNew, fullscreenResizeOptionNew;
    
    if (fullscreenKeptDisplay) {
        fullscreenKeptDisplay = NO;
        return;
    }
    fullscreenPageStyleNew = [self.myPDFKitView pageStyle];
    fullscreenResizeOptionNew = [self.myPDFKitView resizeOption];
    if (fullscreenPageStyleNew != fullscreenPageStyle)
        [SUD setInteger: fullscreenPageStyleNew forKey: fullscreenPageStyleKey];
    if (fullscreenResizeOptionNew != fullscreenResizeOption)
        [SUD setInteger: fullscreenResizeOptionNew forKey: fullscreenResizeOptionKey];
    if ([self.pdfKitWindow windowIsSplit])
        {
        [self.pdfKitWindow splitPdfKitWindow:self]; 
        }
    [self.myPDFKitView changePDFViewSizeTo: oldResizeOption];
    [self.myPDFKitView changePageStyleTo:oldPageStyle];
    [self.myPDFKitView2 changePDFViewSizeTo: oldResizeOption];
    [self.myPDFKitView2 changePageStyleTo:oldPageStyle];
}

// added by Terada
- (NSString *)fileNameExtensionForType:(NSString *)typeName saveOperation:(NSSaveOperationType)saveOperation
{
    // added by Terada: Use standard extension handling for untitled documents to support macOS 27 filename suggestions.
    if (@available(macOS 27.0, *)) {
        if (self.fileURL == nil)
            return [super fileNameExtensionForType:typeName saveOperation:saveOperation];
    }
    return [[[self fileURL] path] pathExtension];
}



- (void)doShareSource:(id)sender
{
    NSUInteger      count = 0;
    NSRange         theRange;
    NSString        *theString;
    
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:10];
    
    theRange = [textView1 selectedRange];
    if (theRange.length > 0) {
        theString = [[textView1 string] substringWithRange: theRange];
        count++;
        [items addObject: theString];
    }
    else {
        theRange = [textView2 selectedRange];
        if (theRange.length > 0) {
            theString = [[textView2 string] substringWithRange: theRange];
            count++;
            [items addObject: theString];
        }
    }
    
    if (count == 0) {
        NSURL *documentURL = [self fileURL];
        if (documentURL) {
            count++;
            [items addObject:documentURL];
            }
    }
    
     if (count > 0) {
         NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems: TSShareableItems(items)];
        if ([sender isKindOfClass: [NSMenuItem class]])
             [picker showRelativeToRect: [textView1 bounds] ofView:textView1 preferredEdge: NSMaxXEdge];
         else
             [picker showRelativeToRect: NSZeroRect ofView:sender preferredEdge: NSMinYEdge];
  //       [picker release];
     }
}

// The document whose Preview is shared: the root document, or this one.
- (TSDocument *)sharedPreviewDocument
{
    return self.rootDocument ?: self;
}

// Whether the Preview has something to share. An Illustrator file shown as a PDF shares the selection, or
// its own file when nothing is selected; a missing file is not shared. Others share as they always have.
// It does not change the selection, so it may be asked any time.
- (BOOL)canSharePreview
{
    TSDocument *shared = [self sharedPreviewDocument];
    if (! [shared isIllustratorPreview])
        return YES;
    if ([[shared pdfKitView] hasSelectionToShare])
        return YES;
    return TSIllustratorIsFile(shared.fileURL);
}

// What the Preview of an Illustrator file shown as a PDF shares: an image of the selection, or the file
// itself, never a PDF of the same name beside it nor the private clone the Preview reads. Nil when there
// is nothing to share: the selection gives no image, or the file is missing.
+ (NSArray *)illustratorShareItemsOfDocument:(TSDocument *)shared view:(MyPDFKitView *)view
{
    if ([view hasSelectionToShare]) {
        NSData *data = [view PDFImageDataFromSelection];
        NSPDFImageRep *rep = data ? [NSPDFImageRep imageRepWithData: data] : nil;
        if (rep == nil)
            return nil;
        NSImage *image = [[NSImage alloc] init];
        [image addRepresentation: rep];
        return @[image];
    }
    NSURL *url = shared.fileURL;
    if (! TSIllustratorIsFile(url))
        return nil;
    return @[url];
}

- (void)showSharingPickerForItems:(NSArray *)items view:(MyPDFKitView *)view sender:(id)sender
{
    NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems: TSShareableItems(items)];
    if ([sender isKindOfClass: [NSMenuItem class]])
        [picker showRelativeToRect: [view bounds] ofView: view preferredEdge: NSMaxXEdge];
    else
        [picker showRelativeToRect: NSZeroRect ofView: sender preferredEdge: NSMinYEdge];
}

- (void)doSharePreview:(id)sender
{
    TSDocument *shared = [self sharedPreviewDocument];
    if ([shared isIllustratorPreview]) {
        MyPDFKitView *view = [shared pdfKitView];
        NSArray *items = [TSDocument illustratorShareItemsOfDocument: shared view: view];
        if (items == nil) {
            NSBeep();
            return;
        }
        [self showSharingPickerForItems: items view: view sender: sender];
        return;
    }
    [self shareOrdinaryPreview: sender];
}

- (void)shareOrdinaryPreview:(id)sender
{
    NSURL           *previewURL;
    NSUInteger      count = 0;
    NSString        *path, *previewPath;
    MyPDFKitView    *thePDFKitView;
    NSData          *data;
    NSImage         *theImage;
    NSPDFImageRep   *thePDFImageRep;
    
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:10];

    if (self.rootDocument)
        thePDFKitView = [self.rootDocument pdfKitView];
    else
        thePDFKitView = [self pdfKitView];
    
    if (thePDFKitView) {
        
        // [thePDFKitView lockFocus];
        // theImage = [thePDFKitView imageFromSelection];
        
        if (atLeastMavericks) {
            data = [thePDFKitView PDFImageDataFromSelection];
            if (data != nil) {
                thePDFImageRep = [NSPDFImageRep imageRepWithData: data];
                theImage = [[NSImage alloc] init] ;
                [theImage addRepresentation:thePDFImageRep];
                count++;
                [items addObject: theImage];
                }
            }
        
        else {
         
           //  NOTE: PDF data would be preferable, but experiments show that the code sometimes works
           //  and sometimes fails. When it fails, the error message is about drawing when the drawing context
           //  is nil. This error MIGHT come from the mail widget in the sharing system.
            // data = [thePDFKitView imageDataFromSelectionType: [SUD integerForKey: [SUD integerForKey: PdfExportTypeKey]]];
        
            data = [thePDFKitView imageDataFromSelectionType: IMAGE_TYPE_PNG];
            if (data != nil) {
                theImage = [[NSImage alloc] initWithData:data];
                count++;
                [items addObject: theImage];
                }
            }
        
         // data = [thePDFKitView imageDataFromSelectionType: [SUD integerForKey: [SUD integerForKey: PdfExportTypeKey]]];
     
/*
        // data = [thePDFKitView imageDataFromSelectionType: [SUD integerForKey: PdfExportTypeKey]];
        data = [thePDFKitView imageDataFromSelectionType: IMAGE_TYPE_PDF];
        if (data == nil) NSLog(@"bad stuff");
        // data = [thePDFKitView imageDataFromSelectionType: [SUD integerForKey: PdfExportTypeKey]];
        if (data != nil)
        theImage = [[NSImage alloc]initWithData:data];
        
        // NSImage *theImage = [self.myPDFKitView imageFromSelection];
        if (theImage) {
            count++;
            [items addObject: theImage];
        }
        [theImage release];
    }
*/
    
    if (count == 0) {
        NSURL *documentURL = [self fileURL];
        if (documentURL) {
            NSURL *rootURL = [self.rootDocument fileURL];
            if (rootURL) {
                path = [rootURL path];
                previewPath = [[path stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
                previewURL = [NSURL fileURLWithPath: previewPath];
                }
            else {
                path = [documentURL path];
                previewPath = [[path stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
                if (previewPath)
                    previewURL = [NSURL fileURLWithPath: previewPath];
                }
            
            if (previewURL) {
                count++;
                [items addObject: previewURL];
                }
            }

        }


    if (count > 0) {
        NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems: TSShareableItems(items)];
        if ([sender isKindOfClass: [NSMenuItem class]])
            [picker showRelativeToRect: [thePDFKitView bounds] ofView:thePDFKitView preferredEdge: NSMaxXEdge];
        else
            [picker showRelativeToRect: NSZeroRect ofView:sender preferredEdge: NSMinYEdge];
 //       [picker release];
    }
}
}

/*

+ (NSArray *)writeableTypes
{
    return @[@"edu.uo.texshop.tex",
             @"edu.uo.texshop.ltx",
             @"edu.uo.texshop.ctx",
             @"edu.uo.texshop,texi"];
    
}
*/

// Window › Use One Window: whether the source and the Preview of this document can go into one
// window, as doMove: requires. A chapter that names its root in its first 20 lines, as typesetting
// reads it, stays in separate windows; the root file itself can use one window.
- (BOOL) canUseOneWindow
{
    if (useFullSplitWindow || self.rootDocument || ! fileIsTex || _externalEditor)
        return NO;
    NSString *theFileName = [[self fileURL] path];
    if (theFileName == nil)
        return NO;
    NSString *thePDFName = [[theFileName stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
    if (! [[NSFileManager defaultManager] fileExistsAtPath: thePDFName])
        return NO;
    return [TSRootFileResolver specifierInSource:[textView1 string] allowingSourceDoc:NO] == nil;
}

- (void) doMove: (id)sender;
{
    NSString        *theFileName, *thePDFName;
    BOOL            interchange;
    
    // Window › Use One Window turns the one window on and off; it is checked while it is on.
    if ([sender isKindOfClass: [NSMenuItem class]] && useFullSplitWindow) {
        [self doSeparateWindows: sender];
        return;
    }

    interchange = [SUD boolForKey: SwitchSidesKey];
    
    if ((! useFullSplitWindow) && (! self.rootDocument) && (fileIsTex) && (! _externalEditor))
        {
            
            theFileName = [[self fileURL] path];
           if  (theFileName == nil)
                return;
            
            thePDFName = [[theFileName stringByDeletingPathExtension] stringByAppendingPathExtension:@"pdf"];
            if (! [[NSFileManager defaultManager] fileExistsAtPath: thePDFName])
                return;

            // A chapter that names its root stays in separate windows, as Use One Window says.
            if ([TSRootFileResolver specifierInSource:[textView1 string] allowingSourceDoc:NO] != nil)
                return;
        
            if ([myDrawer state] == NSDrawerOpenState)
                [myDrawer toggle: self];
            [myDrawer close];
            [splitView removeFromSuperview];
            if (interchange) {
                [rightView addSubview: splitView];
                [splitView setFrame: [rightView bounds]];
                }
            else {
                [leftView addSubview: splitView];
                [splitView setFrame: [leftView bounds]];
                }
            [self.sourceStatusBar placeBelowView: splitView];
            // In the combined window the split view takes the frame of its side again.
            [self.pdfKitWindow releaseSplitViewPlacement];
            [self.pdfKitWindow.pdfKitSplitView removeFromSuperview];
            if (interchange) {
                [leftView addSubview: self.pdfKitWindow.pdfKitSplitView];
                [self.pdfKitWindow.pdfKitSplitView setFrame: [leftView bounds]];
                }
            else {
                [rightView addSubview: self.pdfKitWindow.pdfKitSplitView];
                [self.pdfKitWindow.pdfKitSplitView setFrame: [rightView bounds]];
                }
            
            
              
            
            [self.splitController setWindow: fullSplitWindow];
            [self addWindowController: self.splitController];
            // The source and the Preview run under the band of the toolbar, which follows the divider
            // between them (#74). Parts of the Preview side by side start below the band.
            [self keepSidesInFullSplitToolbar];
            [self.pdfKitWindow placeSplitViewForToolbar];
            NSString *splitPosition = [SUD stringForKey:DocumentSplitWindowPositionKey];
            if ([splitPosition length] > 5)
               [fullSplitWindow setFrameFromString:splitPosition];
            [self restoreFullSplitDivider];
            
         //   [fullSplitWindow mergeAllWindows:self]; // WOW this line makes all split windows load as tabs
            
            [self.splitController showWindow: nil];
            // [fullSplitWindow makeKeyAndOrderFront:self];
            [textWindow orderOut:self];
            [self.pdfKitWindow orderOut:self];
            useFullSplitWindow = YES;
            // The PDF is visible in the combined window even though its own
            // window remains hidden. Preserve its position on the next reload.
            self.pdfKitWindow.previewClosed = NO;
            [myDrawer setParentWindow: fullSplitWindow];
            // The single window came to the front before it had the drawer (#102).
            TSDrawerSideRefresh(myDrawer);
            [self annotationBarFollowWindowChange];
            // The parts of both sides now count together.
            [self fullSplitKeyboardMovedTo: fullSplitWindow.firstResponder];
            [self showActivePart];
            // [self setWindow: fullSplitWindow];
            
            
        }
}

// Settings › General › Source position in the combined window: an open combined window puts the
// source and the Preview on their sides at once, with the toolbar items over them. The source keeps
// its width; the field with the keyboard keeps it.
- (void) followSourceSideInFullSplitWindow
{
    if (! useFullSplitWindow || fullSplitWindow == nil)
        return;
    BOOL interchange = [SUD boolForKey: SwitchSidesKey];
    NSView *sourceSide = interchange ? rightView : leftView;
    NSView *previewSide = interchange ? leftView : rightView;
    NSView *preview = self.pdfKitWindow.pdfKitSplitView;
    if (splitView.superview == sourceSide || preview == nil)
        return;
    NSSplitView *sides = (NSSplitView *)leftView.superview;
    BOOL keepWidth = [sides isKindOfClass: [NSSplitView class]] && sides.isVertical && sides.subviews.count == 2
        && ! [sides isSubviewCollapsed: leftView] && ! [sides isSubviewCollapsed: rightView];
    CGFloat sourceWidth = NSWidth(splitView.superview.frame);
    // A side folded away stays folded on its new side.
    BOOL sourceFolded = [self.fullSplitDivider isFolded: YES], previewFolded = [self.fullSplitDivider isFolded: NO];
    NSResponder *focus = fullSplitWindow.firstResponder;
    if ([focus isKindOfClass: [NSText class]] && [(NSText *)focus isFieldEditor])
        focus = (NSResponder *)[(NSText *)focus delegate];
    [self.pdfKitWindow releaseSplitViewPlacement];
    [splitView removeFromSuperview];
    [preview removeFromSuperview];
    // The divider first, so that each side has its new width when its view comes.
    if (keepWidth) {
        CGFloat shared = NSWidth(sides.bounds) - sides.dividerThickness;
        [sides setPosition: round(interchange ? shared - sourceWidth : sourceWidth) ofDividerAtIndex: 0];
    }
    [sourceSide addSubview: splitView];
    [splitView setFrame: [sourceSide bounds]];
    [self.sourceStatusBar placeBelowView: splitView];
    [previewSide addSubview: preview];
    [preview setFrame: [previewSide bounds]];
    if (sourceFolded || previewFolded)
        [self.fullSplitDivider fold: sourceFolded];
    [self keepSidesInFullSplitToolbar];
    [self.pdfKitWindow placeSplitViewForToolbar];
    [self annotationBarFollowWindowChange];
    if ([focus isKindOfClass: [NSView class]] && [(NSView *)focus window] == fullSplitWindow)
        [fullSplitWindow makeFirstResponder: focus];
}

// The divider between the source and the Preview goes back to where the user last left it.
- (void) restoreFullSplitDivider
{
    NSSplitView *sides = (NSSplitView *)leftView.superview;
    if (! [sides isKindOfClass: [NSSplitView class]])
        return;
    if (self.fullSplitDivider == nil) {
        self.fullSplitDivider = [[TSFullSplitDivider alloc] initWithSplitView: sides sourceView: splitView];
        __weak TSDocument *weakSelf = self;
        self.fullSplitDivider.focusSide = ^(BOOL source) { [weakSelf focusFullSplitSide: source]; };
        // A side folded away comes back folded on the next launch.
        self.fullSplitDivider.foldChanged = ^{ [weakSelf invalidateRestorableState]; [weakSelf showActivePart]; };
    }
    [self.fullSplitDivider restore];
}

// The keyboard goes to the side of the source (YES) or of the Preview (NO) of the single window,
// when the side that had it folds away.
- (void) focusFullSplitSide: (BOOL)source
{
    if (! useFullSplitWindow || fullSplitWindow == nil)
        return;
    [fullSplitWindow makeFirstResponder: source ? (NSResponder *)textView : (NSResponder *)[self fullSplitPreviewPart]];
}

// The single window: the part of the Preview that takes the keyboard on its side. In a split
// Preview it is the part used last, as in a split source; the other part takes it only when
// the part used last has been dragged out of sight and the other part has not (#88).
- (NSView *) fullSplitPreviewPart
{
    MyPDFKitView *first = self.myPDFKitView, *second = self.myPDFKitView2;
    if (! self.pdfKitWindow.windowIsSplit || second == nil || second.window != first.window)
        return first;
    MyPDFKitView *used = self.pdfKitWindow.activeView == second ? second : first;
    MyPDFKitView *other = used == first ? second : first;
    if (! TSPreviewPaneCapture(used).valid && TSPreviewPaneCapture(other).valid)
        return other;
    return used;
}

- (void) revealFullSplitSide: (BOOL)source
{
    if (useFullSplitWindow)
        [self.fullSplitDivider reveal: source];
}

// The single window: opens the side that holds a view, when it is folded away.
- (void) revealFullSplitSideOfView: (NSView *)view
{
    if (! useFullSplitWindow || ! [view isKindOfClass: [NSView class]])
        return;
    NSView *preview = self.pdfKitWindow.pdfKitSplitView;
    if ([view isDescendantOf: splitView])
        [self revealFullSplitSide: YES];
    else if (preview != nil && [view isDescendantOf: preview])
        [self revealFullSplitSide: NO];
}

// The single window: the keyboard never goes into a side folded away; it goes to the other side.
- (NSResponder *) fullSplitResponderFor: (NSResponder *)responder
{
    if (! useFullSplitWindow || ! [responder isKindOfClass: [NSView class]])
        return responder;
    NSView *view = (NSView *)responder, *preview = self.pdfKitWindow.pdfKitSplitView;
    if ([self.fullSplitDivider isFolded: YES] && [view isDescendantOf: splitView])
        return (NSResponder *)[self fullSplitPreviewPart] ?: responder;
    if ([self.fullSplitDivider isFolded: NO] && preview != nil && [view isDescendantOf: preview])
        return textView ?: responder;
    return responder;
}

// The single window: the keyboard is on the side of the Preview, in one of its parts, below the
// toolbar over them or in an item of the toolbar that belongs to the Preview, and not in the source.
- (BOOL) fullSplitFocusIsInPreview
{
    if (! useFullSplitWindow || fullSplitWindow == nil)
        return NO;
    NSResponder *focus = fullSplitWindow.firstResponder;
    NSView *preview = self.pdfKitWindow.pdfKitSplitView;
    if (! [focus isKindOfClass: [NSView class]])
        return NO;
    NSView *view = (NSView *)focus;
    if ([self fullSplitToolbarItemOfPreviewHoldsView: view])
        return YES;
    NSView *previewSide = preview.superview;
    if (previewSide == leftView || previewSide == rightView)
        return [view isDescendantOf: previewSide];
    return [view isDescendantOf: preview];
}

// The single window: the side whose part now has the keyboard, kept while the keyboard is
// outside the parts, as in the drawer or in a field of the toolbar (#89).
- (void) fullSplitKeyboardMovedTo: (NSResponder *)responder
{
    if (! useFullSplitWindow || fullSplitWindow == nil || ! [responder isKindOfClass: [NSView class]])
        return;
    NSView *view = (NSView *)responder, *preview = self.pdfKitWindow.pdfKitSplitView;
    if (preview != nil && [view isDescendantOf: preview])
        self.fullSplitKeyboardInPreview = YES;
    else if ([view isDescendantOf: splitView])
        self.fullSplitKeyboardInPreview = NO;
    else
        return;
    [self showActivePart];
    [self invalidateRestorableState];
}

// The line along the part that last had the keyboard, in each window of the document with a
// split part: the source window, the Preview window (#14), and the single window, where the parts
// of the source and of the Preview count together and a side folded away has none (#89).
- (void) showActivePart
{
    TSPreviewWindow *preview = self.pdfKitWindow;
    NSMutableArray<NSView *> *sourceParts = [NSMutableArray array];
    NSMutableArray<NSTextView *> *sourceViews = [NSMutableArray array];
    if (textView1) [sourceViews addObject: textView1];
    if (textView2) [sourceViews addObject: textView2];
    for (NSTextView *part in sourceViews) {
        NSScrollView *scroll = part.enclosingScrollView;
        if (scroll != nil)
            [sourceParts addObject: scroll];
    }
    NSView *sourceActive = textView.enclosingScrollView;
    if (! useFullSplitWindow || fullSplitWindow == nil) {
        [preview showActivePartOfPreview];
        TSShowActivePartLines(sourceParts, sourceActive, windowIsSplit, self);
        return;
    }
    BOOL sourceShown = ! [self.fullSplitDivider isFolded: YES], previewShown = ! [self.fullSplitDivider isFolded: NO];
    BOOL split = (sourceShown && windowIsSplit) || (previewShown && preview.windowIsSplit);
    BOOL inPreview = self.fullSplitKeyboardInPreview;
    if (inPreview && ! previewShown)
        inPreview = NO;
    else if (! inPreview && ! sourceShown)
        inPreview = YES;
    NSMutableArray<NSView *> *parts = [sourceParts mutableCopy];
    PDFView *firstPart = preview.myPDFKitView, *secondPart = preview.myPDFKitView2;
    if (firstPart) [parts addObject: firstPart];
    if (secondPart) [parts addObject: secondPart];
    NSView *active = inPreview ? (preview.activeView ?: preview.myPDFKitView) : sourceActive;
    TSShowActivePartLines(parts, active, split, self);
}

- (void) doSeparateWindows: (id)sender;
{

    if (useFullSplitWindow)
        {
            if ([myDrawer state] == NSDrawerOpenState)
                [myDrawer toggle: self];
            useFullSplitWindow = NO;
            [splitView removeFromSuperview];
            [[textWindow contentView] addSubview: splitView];
            [splitView setFrame: [[textWindow contentView] bounds]];
            [self.sourceStatusBar placeBelowView: splitView];
            // The placement below the band in the single window goes with the split view.
            [self.pdfKitWindow releaseSplitViewPlacement];
            [self.pdfKitWindow.pdfKitSplitView removeFromSuperview];
            [[self.pdfKitWindow contentView] addSubview: self.pdfKitWindow.pdfKitSplitView];
            [self.pdfKitWindow.pdfKitSplitView setFrame: [[self.pdfKitWindow contentView] bounds]];
            // Parts side by side start below the toolbar of the Preview window again.
            [self.pdfKitWindow placeSplitViewForToolbar];
            [self.pdfKitWindow orderFront:self];
            [textWindow makeKeyAndOrderFront:self];
            [fullSplitWindow orderOut:self];
            [myDrawer setParentWindow: self.pdfKitWindow];
            // The Preview window came to the front before it had the drawer again (#102).
            TSDrawerSideRefresh(myDrawer);
            [self removeWindowController: self.splitController];
            [self annotationBarFollowWindowChange];
            [self showActivePart];
            // [self setWindow: textWindow];
        }
}

- (void) doAssociatedWindow
{
    // A side folded away opens again first, wherever the keyboard is.
    BOOL toPreview = [fullSplitWindow firstResponder] == textView;
    if ([self.fullSplitDivider isFolded: NO])
        toPreview = YES;
    else if ([self.fullSplitDivider isFolded: YES])
        toPreview = NO;
    // A PDF kept for its unsaved annotations after typesetting is replaced now, after asking (Issue #92).
    if (toPreview)
        [self readPendingAnnotatedPDF];
    [self revealFullSplitSide: ! toPreview];
    if (toPreview)
        [fullSplitWindow makeFirstResponder: [self fullSplitPreviewPart]];
    else
        [fullSplitWindow makeFirstResponder: textView];
        
}


- (BOOL) useFullSplitWindow
{
    return useFullSplitWindow;
}

// The single window; for the Preview window, its delegate MyPDFKitView does this.
- (void)windowDidFailToExitFullScreen:(NSWindow *)window
{
    TSDocumentWindowDidFailToExitFullScreen(window);
}

// Combined window only. The source editor is not a field editor, so this does not change its Find commands.
// A search field of the source, the console or the separate source window keeps the ordinary editor.
- (id)windowWillReturnFieldEditor:(NSWindow *)sender toObject:(id)client
{
    if (sender != fullSplitWindow)
        return nil;
    return [(MyPDFKitView *)self.myPDFKitView previewFindFieldEditorForWindow:sender client:client];
}

- (IBAction) doPDFSearch: sender
{
    [[self pdfKitView] doFindOne:sender];
}

- (IBAction) doHtmlSearch: sender
{
    ;
}

- (IBAction) doPDFSearchFullWindow: sender
{
    [[self pdfKitView] doFindOneFullWindow:sender];
}

- (IBAction)changeMouseMode: sender
{
    if (useFullSplitWindow)
        [self.pdfKitWindow changeMouseMode: sender]; // seems to work!!
    else
        [self.pdfKitWindow changeMouseMode: sender];
}

- (void) runPageLayout:sender;
{
    if (useFullSplitWindow)
       return;
    else
        [super runPageLayout: sender];
}

- (NSSearchField *) pdfKitSearchField
{
    return mySearchField;
}

- (NSSearchField *) mySearchField
{
    return mySearchField;
}

- (NSSearchField *) myFullSearchField
{
    return myFullSearchField;
}


- (NSTextView *)textView1
{
    return textView1;
}

- (NSTextView *)textView2
{
    return textView2;
}

- (IBAction)endTheSheetWithOK:(id)sender
{
    [self.myPDFKitView endTheSheetWithOK: sender];
}

- (IBAction)endTheSheetWithCancel:(id)sender
{
    [self.myPDFKitView endTheSheetWithCancel: sender];
}


@end

@implementation TSIllustratorSavePanelGuard

- (BOOL)panel:(id)sender validateURL:(NSURL *)url error:(NSError **)outError
{
	if (! [TSDocument illustratorProtectsURL: url])
		return YES;
	if (outError)
		*outError = [NSError errorWithDomain: NSCocoaErrorDomain code: NSFileWriteNoPermissionError userInfo: @{
			NSURLErrorKey: url,
			NSLocalizedDescriptionKey: [NSString stringWithFormat: NSLocalizedString(@"“%@” is an Illustrator file open in TeXShop, or holds one. Choose another name.",
				@"A file chosen to be written is, or holds, the original of an Illustrator file shown as a PDF; %@ is its name"),
				url.lastPathComponent]}];
	return NO;
}

@end
