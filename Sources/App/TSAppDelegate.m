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
 * $Id: TSAppDelegate.m 262 2007-08-17 01:33:24Z richard_koch $
 *
 * Created by dirk on Tue Jan 23 2001.
 *
 */
#import "TSPreviewPageBox.h"
#import "TSWindowTheme.h"
#import "TSTeXRootDocumentApplier.h"
#import "TSFontSupport.h"
#import "TSShortcutPaneController.h"
#import "TSMacroEditor.h"
#import "TSKeyboardShortcuts.h"


#import "TSAppDelegate.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "TSDockIconController.h"
#import "TSMarkMenu.h"

#import "globals.h"

#import "TSDocumentController.h"
#import "TSEncodingSupport.h"
#import "MyPDFView.h"
#import "TSLaTeXPanelController.h"
#import "TSLaTeXPanelStore.h"
#import "TSMacroMenuController.h"
#import "TSPreferenceProfile.h"
#import "TSMatrixPanelController.h"
#import "TSPreferences+LiveSettings.h"
#import "TSEnginePathDiscovery.h"
#import "TSWindowManager.h"
#import "TSTextEditorWindow.h"
#import "TSFullSplitWindow.h"
#import "GlobalData.h"
#import "TSColorSupport.h"
#import "TSExternalPDFReload.h"
#import "TSSpellExclusions.h"
#import "TSSpellSupport.h"
#import "TSDocument.h"
#import "TSPreferenceKey.h"




#import "OgreKit/OgreTextFinder.h"
#import "TSSettingsChangeNote.h"
#import "TSSettingsQuitWindows.h"
#import "TSSettingsNothingOpen.h"
#import "TSSystemShortcuts.h"
#import "TextFinder.h"
#import "TSApplication.h"
#import "TSPreferenceLaunch.h"
#import "TSMultipleReplaceMenu.h"
#import "TSTeXRootSearchEntry.h"
#import "TSHelpAnchor.h"
#import "TSAdvancedFindMenu.h"
#import "TSSourceStatusBar.h"
#import "TSAdvancedFindFieldStyle.h"
#import "TSLaTeXPanelPaneController.h"
#import "TSSyntaxHighlighter.h"
#import "TSSyntaxTeXScanner.h"
#import "TSThemeSystemColor.h"
#import <objc/runtime.h>
#import "TSSourceScannerOptions.h"
#import "TSPreferenceEffects.h"
#import "TSLibraryVersion.h"
#import "TSLibraryRepair.h"
#import "TSBundledMacroUpdate.h"
#import "TSExperimentConsoleController.h"
#import "TSDrawerSide.h"

/*
#define NSAppKitVersionNumber10_8 1187
#define NSAppKitVersionNumber10_9 1265
#define NSAppKitVersionNumber10_10 1343
#define NSAppKitVersionNumber10_12 1504
#define NSAppKitVersionNumber10_12_4 1504.90
#define NSAppKitVersionNumber10_13 1561
// #define NSAppKitVersionNumber10_13 ???  This is in the Mojave app kit, so use it
*/

@class TSTextEditorWindow;


// The field of what a shape of the LaTeX Panel inserts, in Settings › LaTeX Panel, as the source is shown: the
// theme's text, background, insertion point and selection colors, and the source's syntax coloring, following the
// theme, the settings of syntax coloring and the appearance as the Advanced Find panel's fields do.
@interface TSLaTeXPanelCommandColoring : NSObject
@property (weak) NSTextView *textView;
@property (strong) TSSyntaxHighlighter *highlighter;
@end

static void *TSCommandColoringAppearance = &TSCommandColoringAppearance;

@implementation TSLaTeXPanelCommandColoring

+ (void)colorTextView:(NSTextView *)textView
{
    TSLaTeXPanelCommandColoring *coloring = [[TSLaTeXPanelCommandColoring alloc] init];
    coloring.textView = textView;
    coloring.highlighter = [[TSSyntaxHighlighter alloc] initWithTextView:textView scanner:nil scheme:nil];
    [coloring.highlighter followEdits];
    // Kept as long as the field is.
    objc_setAssociatedObject(textView, @selector(colorTextView:), coloring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [coloring apply];
    [NSNotificationCenter.defaultCenter addObserver:coloring selector:@selector(styleDidChange:) name:TSAdvancedFindFieldStyleDidChangeNotification object:nil];
    [NSApp addObserver:coloring forKeyPath:@"effectiveAppearance" options:0 context:TSCommandColoringAppearance];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:TSCommandColoringAppearance];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context
{
    if (context == TSCommandColoringAppearance)
        [self apply];
    else
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)styleDidChange:(NSNotification *)notification
{
    [self apply];
}

- (void)apply
{
    NSTextView *view = self.textView;
    if (view == nil)
        return;
    TSAdvancedFindFieldStyle *style = [TSAdvancedFindFieldStyle styleForWindow:view.window];
    NSColor *text = style.textColor ?: NSColor.textColor, *background = style.backgroundColor ?: NSColor.textBackgroundColor;
    view.textColor = text;
    view.drawsBackground = YES;
    view.backgroundColor = background;
    view.enclosingScrollView.backgroundColor = background;
    view.insertionPointColor = style.insertionPointColor ?: NSColor.textColor;
    TSThemeSetSelectionColor(view, style.selectionColor);
    NSMutableDictionary<NSAttributedStringKey, id> *typing = [view.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
    typing[NSForegroundColorAttributeName] = text;
    view.typingAttributes = typing;
    // The theme's colors of TeX, none while syntax coloring is off.
    self.highlighter.scheme = style.scheme;
    TSSyntaxTeXScanner *old = (TSSyntaxTeXScanner *)self.highlighter.scanner;
    if (![old isKindOfClass:[TSSyntaxTeXScanner class]] || ![old.options isEqual:style.texOptions])
        self.highlighter.scanner = [[TSSyntaxTeXScanner alloc] initWithOptions:style.texOptions];
}

@end

static void TSInstallLaTeXPanelCommandColoring(void)
{
    TSLaTeXPanelPaneController.commandTextDecorator = ^(NSTextView *textView) {
        [TSLaTeXPanelCommandColoring colorTextView:textView];
    };
}

// BEGIN Advanced Find field style
// The Advanced Find panel's find and replace fields and the rules of Multiple Replace look like the macro editor's
// contents: the opaque text, background and insertion point colors of the theme of a light or a dark window, the
// source font, and syntax coloring as the source does it, in the theme's colors (none when it is off).
static TSAdvancedFindFieldStyle *TSAdvancedFindFieldStyleForTheme(NSDictionary *theme, BOOL dark)
{
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    NSColor *(^opaque)(NSString *) = ^NSColor *(NSString *key) {
        return [colors colorFromDictionary:theme andKey:key] ?: [[colors colorForKey:key fromDictionary:theme isWindowDark:dark] colorWithAlphaComponent:1];
    };
    TSSyntaxColorScheme *scheme = [SUD boolForKey:SyntaxColoringEnabledKey] ? [[TSSyntaxColorScheme alloc] initWithTheme:theme ?: @{} dark:dark] : nil;
    TSMutableSyntaxTeXOptions *options = [TSMutableSyntaxTeXOptions new];
    options.texCharacter = (unichar)g_texChar;
    options.colorsExpl3 = [SUD boolForKey:expl3SyntaxColoringKey];
    options.makesAtLetter = [SUD boolForKey:MakeatletterEnabledKey];
    options.colorsIndex = [SUD boolForKey:IndexColorStartKey];
    options.colorsFootnote = [SUD boolForKey:SyntaxColorFootnoteKey];
    options.marksFullwidthSymbols = [SUD boolForKey:HighlightFullwidthSymbolsKey] && [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol].count > 0;
    NSFont *font = TSUsableDocumentFont([SUD objectForKey:DocumentFontKey]);
    return [[TSAdvancedFindFieldStyle alloc] initWithScheme:scheme texOptions:options font:font
                                                  textColor:opaque(@"EditorText") backgroundColor:opaque(@"EditorBackground")
                                        insertionPointColor:[colors insertionPointColorFromDictionary:theme isWindowDark:dark]
                                             selectionColor:[colors selectionColorFromDictionary:theme isWindowDark:dark]];
}

// The sample of a theme in Settings shows all the theme's colors: it is a source that has just been made, with every
// coloring on whatever the settings (syntax coloring, expl3 names, the arguments of \index and \footnote, the
// fullwidth characters the theme has a color for), and the other scanner options of such a source
// (TSSourceScannerOptions), the spelling settings among them.
static TSAdvancedFindFieldStyle *TSSourceSampleStyleForTheme(NSDictionary<NSString *, id> *theme, BOOL dark)
{
    TSAdvancedFindFieldStyle *style = TSAdvancedFindFieldStyleForTheme(theme, dark);
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:theme dark:dark];
    // TeX-aware spelling is for sources whose commands begin with a backslash (-[TSTextView usesTeXAwareSpellChecking]).
    BOOL texAwareSpelling = [SUD boolForKey:TSTeXAwareSpellCheckingKey] && g_texChar == '\\';
    TSMutableSyntaxTeXOptions *sourceOptions = TSSourceScannerOptions(scheme, YES, YES, NO, texAwareSpelling);
    sourceOptions.colorsFootnote = YES;
    sourceOptions.marksFullwidthSymbols = [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol].count > 0;
    return [[TSAdvancedFindFieldStyle alloc] initWithScheme:scheme texOptions:sourceOptions font:style.font textColor:style.textColor
                                            backgroundColor:style.backgroundColor insertionPointColor:style.insertionPointColor
                                             selectionColor:style.selectionColor];
}

static void TSInstallAdvancedFindFieldStyle(void)
{
    TSAdvancedFindFieldStyle.provider = ^TSAdvancedFindFieldStyle *(BOOL dark) {
        return TSAdvancedFindFieldStyleForTheme(dark ? darkColors : liteColors, dark);
    };
    // Settings shows the sample of any theme of the list as a source (TSSettingsThemePreview).
    TSAdvancedFindFieldStyle.themeProvider = ^TSAdvancedFindFieldStyle *(NSDictionary<NSString *, id> *theme, BOOL dark) {
        return TSSourceSampleStyleForTheme(theme, dark);
    };
    // The themes, syntax coloring on or off, expl3 and \makeatletter, the source font, and the accent color, which
    // the system's selection color follows.
    for (NSNotificationName name in @[SourceColorChangedNotification, DocumentSyntaxColorNotification, TSPreferenceNeedsRecolorNotification,
                                      DocumentFontChangedNotification, NSSystemColorsDidChangeNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) {
            [TSAdvancedFindFieldStyle styleDidChange];
        }];
}
// END Advanced Find field style

@interface TSAppDelegate (Private)

- (void)mirrorPath:(NSString *)srcPath toPath:(NSString *)dstPath;

@end


/*" This class is registered as the delegate of the TeXShop NSApplication object. We do various stuff here, e.g. registering factory defaults, dealing with keyboard shortcuts etc.
"*/
@interface TSAppDelegate () <NSMenuDelegate>
@property BOOL shouldDiscoverEnginePaths;
@end

#include "TSLegacyMenuKeyEquivalents.inc"

@implementation TSAppDelegate

/*
- (void)dealloc
{
	[g_autocompletionDictionary release];
	[defaultLanguage release];
	[super dealloc];
}
*/

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    return YES;
}

/*
- (BOOL)application:(NSApplication *)theApplication openFile:(NSString *)filename
{
 //   NSLog(@"called");
    return NO;
}
*/


// A Replace All of "Find in TeX Sources with the Same Root File" that is putting its replacements in an open document finishes first, without
// holding the main thread; the answer is given when it ends, however it ends (Issue #45, spec §2.5.3a).
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
    // The same question as closing the macro editor. Return to Editing cancels quitting.
    TSDocumentController *controller = [TSDocumentController sharedDocumentController];
    if (![[TSMacroEditor sharedInstance] prepareMacrosBeforeTermination]) {
        [controller revokeAnnotationDiscardsForQuit];
        return NSTerminateCancel;
    }
    // Annotations changed after they were asked about, or never asked about (Issue #92).
    if (![controller annotationsMayBeDiscardedOnQuit]) {
        NSBeep();
        [controller revokeAnnotationDiscardsForQuit];
        return NSTerminateCancel;
    }
    if (![TSTeXRootReplaceGuard isApplying])
        return NSTerminateNow;
    [TSTeXRootReplaceGuard performWhenNotApplying:^{
        BOOL quit = [controller annotationsMayBeDiscardedOnQuit];
        if (!quit)
            [controller revokeAnnotationDiscardsForQuit];
        [NSApp replyToApplicationShouldTerminate:quit];
    }];
    return NSTerminateLater;
}

- (void)applicationWillTerminate:(NSNotification *)aNotification
{
    [[TSPreferences sharedInstance] finishPreferencesForTermination];
  
/*
    // Remember spell checker setting, but don't want to do this if a "% !TEX" language is in place
    if (! specialWindowOpened)
    {
        NSString *spellingLanguage = [[NSSpellChecker sharedSpellChecker] language];
        BOOL    spellingAutomatic = [[NSSpellChecker sharedSpellChecker] automaticallyIdentifiesLanguages];
        [SUD setBool: spellingAutomatic forKey: SpellingAutomaticLanguageKey];
        [SUD setObject: spellingLanguage forKey: SpellingLanguageKey];
        [SUD synchronize];
    }
 */
    
    NSArray *myDocuments = [[TSDocumentController sharedDocumentController]  documents];
    TSDocument  *aDocument;
    NSInteger i = 0;
    while (i < [myDocuments count]) {
        aDocument = [myDocuments objectAtIndex:i];
        // Typesetting jobs do not outlive TeXShop: they are stopped as Abort stops them, those of
        // the Experiment too (closing a document stops them in closeExperiment).
        if ([aDocument respondsToSelector:@selector(killRunningTasks)])
            [aDocument killRunningTasks];
        if ([aDocument respondsToSelector:@selector(experimentConsole)])
            [aDocument.experimentConsole abort:nil];

        i++;
        }

    
    NSString *folderPath, *filename;
	NSFileManager *fileManager = [NSFileManager defaultManager];
	folderPath = [[DraggedImagePath stringByStandardizingPath]
								stringByDeletingLastPathComponent];
	NSEnumerator *enumerator = [[fileManager contentsOfDirectoryAtPath: folderPath error:NULL]
								objectEnumerator];
	while ((filename = [enumerator nextObject])) {
		if ([filename characterAtIndex: 0] != '.')
			[fileManager removeItemAtPath:[folderPath stringByAppendingPathComponent:
                                           filename] error: NULL];
	}
}


// A dictionary chosen in Settings while no document's source window is main.
- (void)spellingLanguageDefaultChanged:(NSNotification *)notification
{
    [TSDocument applySpellingDefaultUnlessDocumentIsMain];
}

// TeX-aware spell checking: read the exclusion rules (installing the default
// file the first time) and add the extra items to Edit > Spelling and Grammar.
- (void)applicationDidFinishLaunching:(NSNotification *)aNotification
{
    // With the hidden setting RestoreWindows NO, macOS keeps none of the windows, also panels of AppKit.
    TSApplyRestoreWindowsToAllWindows();
    if ([SUD boolForKey:@"TeXAwareSpellChecking"]) {
        [TSSpellExclusions sharedExclusions];
    }
    // Rule editing and spelling help remain accessible in either spelling mode.
    [TSSpellSupport installMenuItems];
    // Marks work without command completion; their commands belong in Edit.
    [TSMarkMenu installInMenu:NSApp.mainMenu];
    // OgreKit replaces the Find submenu during the launch notification.
    // Multiple Replace joins the Find submenu after that, and before the shortcuts are read from the menu.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *directory = [[TeXShopPath stringByStandardizingPath] stringByAppendingPathComponent:@"MultipleReplace"];
        NSMenu *mainMenu = NSApp.mainMenu;
        if (mainMenu) {
            [TSMultipleReplaceMenu installInMainMenu:mainMenu directory:[NSURL fileURLWithPath:directory isDirectory:YES]];
            // Find in the TeX sources of the main window's root, after the Multiple Replace items.
            TSMultipleReplaceMenu *multipleReplace = TSMultipleReplaceMenu.sharedMenu;
            if (multipleReplace)
                [TSTeXRootSearchEntry installInMainMenu:mainMenu findController:multipleReplace.findController library:multipleReplace.library];
        }
        // The commands of the Advanced Find panel join AppKit's Find submenu while it is the find method.
        [TSAdvancedFindMenu startFollowingFindMethod];
    });
    // A key that a turned-on shortcut of macOS has never reaches TeXShop's menus (TSSystemShortcuts).
    [TSSystemShortcuts useSystemShortcuts];
    [[TSKeyboardShortcuts sharedController] startAfterLaunchWithConfiguration:^(TSKeyboardShortcuts *shortcuts) {
        shortcuts.showSettings = ^{ [[TSPreferences sharedInstance] showKeyboardSettings:nil]; };
        shortcuts.macroProvider = ^{ return [[TSMacroMenuController sharedInstance] shortcutEntries]; };
        shortcuts.showMacro = ^(TSShortcutMacro *macro) {
            [[TSMacroEditor sharedInstance] openMacroEditorSelectingMacroAtIndexPath:macro.indexPath name:macro.name key:macro.serializedKey];
        };
    }];
    if (self.shouldDiscoverEnginePaths) {
        [[TSPreferences sharedInstance] discoverInitialEnginePaths];
    }
    // helpd needs a moment for the help books of a version it has not seen, before their sections open.
    dispatch_async(dispatch_get_main_queue(), ^{ [TSHelpAnchor registerHelpBooks]; });
}


// When Nothing Else Is Open (Settings > General): asked at launch without documents and when the Dock icon is clicked
// while no window is open.
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender
{
    return TSNothingOpenShouldOpenUntitled(TSNothingOpenActionInDefaults(SUD), ^{
        // Not a second Open dialog, nor one over a modal dialog (NSApp.modalWindow; sheets are not counted).
        if (NSApp.modalWindow == nil)
            [[NSDocumentController sharedDocumentController] openDocument:nil];
    });
}


- (void)applicationWillFinishLaunching:(NSNotification *)aNotification
{
    // Remove PDF snapshots of earlier processes that ended without cleanup.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        TSRemoveStalePDFSnapshots(NSTemporaryDirectory());
    });
    [[TSDockIconController sharedController] restoreSavedIcon];
    
    // NSLog(@"the system is %f", NSAppKitVersionNumber);
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_8)
        atLeastMavericks = YES;
    else
        atLeastMavericks = NO;
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_10)
        atLeastElCapitan = YES;
    else
        atLeastElCapitan = NO;
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_11)
        atLeastSierra = YES;
    else
        atLeastSierra = NO;
    
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_12)
        atLeastHighSierra = YES;
    else
        atLeastHighSierra = NO;
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_13)
        atLeastMojave = YES;
    else
        atLeastMojave = NO;
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_14)
        atLeastCatalina = YES;
    else
        atLeastCatalina = NO;
    
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_15) // maybe also Big Sur with this definition
        atLeastMonterey = YES;
    else
        atLeastMonterey = NO;
    
    if (floor(NSAppKitVersionNumber) >= 2299.0)
        atLeastVentura = YES;
    else
        atLeastVentura = NO;

    if (floor(NSAppKitVersionNumber) >= 2487.0)
        atLeastSonoma = YES;
    else
        atLeastSonoma = NO;
    
   // double value;
   // value = NSAppKitVersionNumber;
   // NSLog(@"The value is %f", value);
    
    if (floor(NSAppKitVersionNumber) >= 2575.0)
        atLeastSequoia = YES;
    else
        atLeastSequoia = NO;
    
    
     
/*
#ifdef MOJAVEORHIGHER
    if (@available(macOS 10.14, *))
        // Code for macOS 10.14 or later
        atLeastMojave = YES;
    else
        // Code for versions earlier than 10.14.
        atLeastMojave = NO;
#else
    if (floor(NSAppKitVersionNumber) > NSAppKitVersionNumber10_13)
        atLeastMojave = YES;
    else
        atLeastMojave = NO;
#endif
*/

    // NSLog(@"The app kit version number is %lf", NSAppKitVersionNumber);
    
    
	NSString *fileName, *currentVersion;
	NSDictionary *factoryDefaults;
//	OgreTextFinder *theFinder;
//	id theFinder;
	BOOL needsUpdating;
    id item;


	g_macroType = LatexEngine;

	
		
    NSDictionary *savedSettings = [SUD persistentDomainForName:NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop"] ?: @{};
    self.shouldDiscoverEnginePaths = [TSEnginePathDiscovery shouldSearchOnFirstLaunch:savedSettings];

	// if this is the first time the app is used, register a set of defaults to make sure
	// that the app is useable.
	if (TSPreferencesNeedFactoryReset(SUD)) {
        // then no defaults have ever been set, so we need to set them on disk
		[[TSPreferences sharedInstance] registerFactoryDefaults];
        // ApplePersistence written for every application, as for earlier users.
        TSPreferencesMoveApplePersistence(SUD, @{});
        [SUD synchronize];
        // The source keeps the font it had (an earlier user whose TeX path was lost).
        TSPreferencesKeepDocumentFont(SUD, savedSettings);
	} else {
		// after the decision above, and only for those whose settings were kept
		TSPreferencesMigrateEarlierUser(SUD, savedSettings);
	}
	// register defaults; this does not interfere with values previously set by the user, but provides default values for all other defaults,
	// also for a setting removed later, such as a field emptied in Settings
	fileName = [[NSBundle mainBundle] pathForResource:@"FactoryDefaults" ofType:@"plist" inDirectory:@"Defaults"];
	NSParameterAssert(fileName != nil);
	factoryDefaults = [[NSString stringWithContentsOfFile:fileName encoding:NSUTF8StringEncoding error:NULL] propertyList];
	[SUD registerDefaults:factoryDefaults];
    
    editorCanAddBrackets = [SUD boolForKey:EditorCanAddBracketsKey];
    
    // Until a document's source window is main, the Spelling panel shows the dictionary chosen in Settings.
    [TSDocument applySpellingDefaultUnlessDocumentIsMain];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(spellingLanguageDefaultChanged:)
        name:TSSpellingLanguageChangedNotification object:nil];
    
    
    //Set value of NSISOLatin9StringEncoding   NSMacOSRomanStringEncoding
    NSISOLatin9StringEncoding = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingISOLatin9);
	
	// Make sure the ~/Library/TeXShop/ directory exists and is populated.
	// To do this, we walk recursively through our private 'TeXShop' folder contained
	// in the .app bundle, and mirrors all files and folders found there which aren't
	// present inside ~/Library/TeXShop.
	//
	// This must come before dealing with TSEncodingSupport and MacoMenuController below
	
	// First see if we already updated.;
    
    // Set spell checker's dictionary = remember setting by user
    
    /*
    BOOL spellingAutomatic = [[NSUserDefaults standardUserDefaults] boolForKey:SpellingAutomaticLanguageKey];
    NSString *spellingLanguage = [[NSUserDefaults standardUserDefaults] objectForKey:SpellingLanguageKey];
    [[NSSpellChecker sharedSpellChecker] setAutomaticallyIdentifiesLanguages: spellingAutomatic];
    if (! spellingAutomatic)
        [[NSSpellChecker sharedSpellChecker] setLanguage: spellingLanguage];
    [GlobalData sharedGlobalData].g_defaultLanguage = spellingLanguage;
    automaticLanguage = spellingAutomatic;
    specialWindowOpened = NO;
    */
    
    [GlobalData sharedGlobalData].tempAppleScriptPath = nil;
    
 	NSFileManager *fileManager = [NSFileManager defaultManager];
	
	// Compare display versions (6.00 beta-1), not build numbers, so a new build of the same version copies nothing.
	currentVersion = [[[NSBundle bundleForClass:[self class]]
					   infoDictionary] objectForKey:@"CFBundleShortVersionString"];
	NSString *libraryVersion = TSLibraryVersionInFolder(NewPath);
	needsUpdating = TSLibraryNeedsUpdating(libraryVersion, currentVersion);

		
	if (! [fileManager fileExistsAtPath: [TeXShopPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop"]
			  toPath:[TeXShopPath stringByStandardizingPath]];
		}
		
	if (! [fileManager fileExistsAtPath: [CommandCompletionFolderPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/CommandCompletion"]
			  toPath:[CommandCompletionFolderPath stringByStandardizingPath]];
		}
    
    if (! [fileManager fileExistsAtPath: [DocumentsPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Documents"]
                  toPath:[DocumentsPath stringByStandardizingPath]];
    }
    else if (needsUpdating) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Documents"]
				  toPath:[DocumentsPath stringByStandardizingPath]];
	}
		
	if (! [fileManager fileExistsAtPath: [DraggedImageFolderPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/DraggedImages"]
			  toPath:[DraggedImageFolderPath stringByStandardizingPath]];
		}
		
	if (! [fileManager fileExistsAtPath: [EnginePath stringByStandardizingPath]] ){
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Engines"]
			  toPath:[EnginePath stringByStandardizingPath]];
		}
    
    else if (! [fileManager fileExistsAtPath: [EngineInactivePath stringByStandardizingPath]] ){
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Engines/Inactive"]
              toPath:[EngineInactivePath stringByStandardizingPath]];
        }
    
 	else if (needsUpdating) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Engines/Inactive"]
				  toPath:[EngineInactivePath stringByStandardizingPath]];
	}
    
    // Help > HTML Commands typesets with html.engine. Earlier versions kept it among the inactive
    // engines, so users of those versions get a copy among the active ones, once: a copy they
    // remove later stays removed, and an engine of their own with that name is kept.
    if (needsUpdating && TSLibraryNeedsUpdating(libraryVersion, @"6.00 beta-10")) {
        NSString *htmlEngine = [[EnginePath stringByStandardizingPath] stringByAppendingPathComponent:@"html.engine"];
        NSString *bundledEngine = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Engines/html.engine"];
        if (bundledEngine && ![fileManager fileExistsAtPath:htmlEngine] && [fileManager fileExistsAtPath:bundledEngine])
            [fileManager copyItemAtPath:bundledEngine toPath:htmlEngine error:NULL];
    }

    if (! [fileManager fileExistsAtPath: [HTMLHelpPath stringByStandardizingPath]] ){
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/HTML"]
              toPath:[HTMLHelpPath stringByStandardizingPath]];
        }
    else if (needsUpdating) {
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/HTML/Inactive"]
                  toPath:[HTMLInactivePath stringByStandardizingPath]];
        // Help.html is TeXShop's own page, shown by Help > HTML Commands; a new version replaces it.
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/HTML/Help.html"]
                  toPath:[[HTMLHelpPath stringByStandardizingPath] stringByAppendingPathComponent:@"Help.html"]];
    }
    
    if (! [fileManager fileExistsAtPath: [ExternalEditorScriptsPath stringByStandardizingPath]] ){
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/ExternalEditorScripts"]
              toPath:[ExternalEditorScriptsPath stringByStandardizingPath]];
        }
    else if (needsUpdating) {
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/ExternalEditorScripts"]
                  toPath:[ExternalEditorScriptsPath stringByStandardizingPath]];
    }
		
	if (! [fileManager fileExistsAtPath: [AutoCompletionPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Keyboard"]
			  toPath:[AutoCompletionPath stringByStandardizingPath]];
		}
		
	if (! [fileManager fileExistsAtPath: [MacrosPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Macros"]
			  toPath:[MacrosPath stringByStandardizingPath]];
		}
	else if (needsUpdating) {
		// Bundled macros that still open the former web site, unedited, open texshop.app.
		NSString *resources = [[NSBundle mainBundle] resourcePath];
		if (resources) {
			NSString *bundledMacros = [resources stringByAppendingPathComponent:@"TeXShop/Macros"];
			for (NSString *name in @[@"Macros_Latex.plist", @"Macros_Context.plist"])
				TSUpdateUnchangedBundledMacros([[MacrosPath stringByStandardizingPath] stringByAppendingPathComponent:name],
					[bundledMacros stringByAppendingPathComponent:name]);
		}
	}
		
	if (! [fileManager fileExistsAtPath: [MatrixPanelPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/MatrixPanel"]
			  toPath:[MatrixPanelPath stringByStandardizingPath]];
		}
		
	if (! [fileManager fileExistsAtPath: [MenuShortcutsPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Menus"]
			  toPath:[MenuShortcutsPath stringByStandardizingPath]];
		}
		
	if ((! [fileManager fileExistsAtPath: [ScriptsPath stringByStandardizingPath]] ) || needsUpdating) { 
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Scripts"]
			  toPath:[ScriptsPath stringByStandardizingPath]];
		}
		
	if (! [fileManager fileExistsAtPath: [TexTemplatePath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Templates"]
			  toPath:[TexTemplatePath stringByStandardizingPath]];
		}
    
    if (! [fileManager fileExistsAtPath: [ColorPath stringByStandardizingPath]] ) {
        [self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Themes"]
                  toPath:[ColorPath stringByStandardizingPath]];
    }
	
	if (! [fileManager fileExistsAtPath: [StationeryPath stringByStandardizingPath]] ) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/Stationery"]
				  toPath:[StationeryPath stringByStandardizingPath]];
	}
		
	if ((! [fileManager fileExistsAtPath: [BinaryPath stringByStandardizingPath]] ) || needsUpdating) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/bin"]
			  toPath:[BinaryPath stringByStandardizingPath]];
		}
		
	if (([fileManager fileExistsAtPath: [NewPath stringByStandardizingPath]]) && needsUpdating)
        [fileManager removeItemAtPath: [NewPath stringByStandardizingPath] error: NULL];
	
	if (needsUpdating) {
		[self mirrorPath:[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"TeXShop/New"]
				  toPath:[NewPath stringByStandardizingPath]];
		TSLibraryRecordVersion(NewPath, currentVersion);
	}

	// Themes added to TeXShop since the Themes folder was made; first, so that the repair below knows which names
	// stand for themes of the user's own.
	TSDeliverBundledThemesAtLaunch();
	// Each settings file TeXShop needs, restored from its own copy when it is missing or damaged.
	TSLibraryRepairAll();
	// completion.plist of the former versions and the shapes they kept as chosen, taken into the LaTeX Panel's buttons
	// once, before the panel or the settings can change them.
	[[TSLaTeXPanelStore sharedStore] migrateIfNeeded];

	
// Finish configuration of various pieces
    
    
    // WARNING: g_taggedTeXSections may be reset in EncodingSupport
	
    if ([SUD boolForKey: ConTeXtTagsKey]) {
        
        g_taggedTeXSections = [[NSArray alloc] initWithObjects:@"\\chapter",
                               @"\\section",
                               @"\\subsection",
                               @"\\subsubsection",
                               @"\\subsubsubsection",
                               @"\\subsubsubsubsection",
                               @"\\part",
                               @"\\title",
                               @"\\subject",
                               @"\\subsubject",
                               @"\\subsubsubject",
                               @"\\subsubsubsubject",
                               @"\\subsubsubsubsubject",
                               nil];
        
        g_taggedTagSections = [[NSArray alloc] initWithObjects:@"chapter: ",
                               @"section: ",
                               @"    subsection: ",
                               @"        subsubsection: ",
                               @"            subsubsubsection: ",
                               @"            subsubsubsubsection: ",
                               @"part: ",
                               @"    title: ",
                               @"        subject: ",
                               @"            subsubject: ",
                               @"            subsubsubject: ",
                               @"            subsubsubsubject: ",
                               @"            subsubsubsubsubject: ",
                               nil];
        
    }
    
  else {
		
        /*
         g_taggedTeXSections = [[NSArray alloc] initWithObjects:@"\\chapter",
         @"\\section",
         @"\\subsection",
         @"\\subsubsection",
         nil];
         
         g_taggedTagSections = [[NSArray alloc] initWithObjects:@"chapter: ",
         @"section: ",
         @"subsection: ",
         @"subsubsection: ",
         nil];
         */
        
        g_taggedTeXSections = [[NSArray alloc] initWithObjects:@"\\chapter",
                               @"\\part{",
                               @"\\section",
                               @"\\subsection",
                               @"\\subsubsection",
                               @"\\paragraph",
                               @"\\subparagraph",
                               @"\\frametitle",
                               @"% \\chapter",
                               @"% \\part{",
                               @"% \\section",
                               @"% \\subsection",
                               @"% \\subsubsection",
                               @"% \\paragraph",
                               @"% \\subparagraph",
                               @"% \\begin{macro}",
                               @"% \\begin{environment}",
                               // NDS - add powerdot support here
                               @"\\begin{slide}",
                               @"\\begin{wideslide}",
                               @"\\begin{notes}",
                               @"\\begin{frame}",
                               // NDS end
                               nil];
        
		g_taggedTagSections = [[NSArray alloc] initWithObjects:@"chapter: ",
                               @"part: ",
                               @"    section: ",
                               @"        subsection: ",
                               @"            subsubsection: ",
                               @"            paragraph: ",
                               @"            subparagraph: ",
                               @"        frametitle: ",
                               @"chapter: ",
                               @"part: ",
                               @"    section: ",
                               @"        subsection: ",
                               @"            subsubsection: ",
                               @"            paragraph: ",
                               @"            subparagraph: ",
                               @"                macro: ",
                               @"                environment: ",
                               // NDS - add powerdot support here
                               @"      slide: ",
                               @"      wideslide: ",
                               @"      notes: ",
                               @"      frame: ",
                               // NDS end
                               
                               nil];
	}
    
    
    
    g_taggedXMLSections = [[NSArray alloc] initWithObjects:
                           @"<chapter",
                           @"<section",
                           @"<subsection",
                           @"<subsubsection",
                           @"<introduction",
                           @"<conclusion",
                           @"<exercises",
                           @"<project",
                           @"<figure",
                           @"<table",
                           @"<!--!",
                           nil];
    
    [self updateXMLTabs];
    
    /*
    
    g_activeXMLTags[0] = [SUD boolForKey: XMLChapterTagKey];
    g_activeXMLTags[1] = [SUD boolForKey: XMLSectionTagKey];
    g_activeXMLTags[2] = [SUD boolForKey: XMLSubsectionTagKey];
    g_activeXMLTags[3] = [SUD boolForKey: XMLSubsubsectionTagKey];
    g_activeXMLTags[4] = [SUD boolForKey: XMLIntroductionTagKey];
    g_activeXMLTags[5] = [SUD boolForKey: XMLConclusionTagKey];
    g_activeXMLTags[6] = [SUD boolForKey: XMLExercisesTagKey];
    g_activeXMLTags[7] = [SUD boolForKey: XMLProjectTagKey];
    g_activeXMLTags[8] = [SUD boolForKey: XMLFigureTagKey];
    g_activeXMLTags[9] = [SUD boolForKey: XMLTableTagKey];
    g_activeXMLTags[10] = [SUD boolForKey: XMLMarkTagKey];
    
    */
        
    g_taggedXMLTagSections = [[NSArray alloc] initWithObjects:
                            @"chapter: ",
                            @" section: ",
                            @"   subsection: ",
                            @"     subsubsection: ",
                            @" introduction: ",
                            @" conclusion: ",
                            @"   exercises: ",
                            @"project: ",
                            @"   figure: ",
                            @"   table: ",
                            @"mark: ",
                            nil];

    
    fileExtensions = [[NSArray alloc] initWithObjects:
                      @"tex",
                      @"ltx",
                      @"ctx",
                      @"html",
                      @"texi",
                      @"mp",
                      @"sty",
                      @"cls",
                      @"mf",
                      @"bst",
                      @"bib",
                      @"comment",
                      @"engine",
                      @"htx",
                      @"sk",
                      @"ins",
                      @"dtx",
                      @"drv",
                      @"def",
                      @"fd",
                      @"clo",
                      @"dn",
                      @"abc",
                      @"ly",
                      @"Rnw",
                      @"asy",
                      @"Stex",
                      @"lytex",
                      @"cbx",
                      @"lbx",
                      @"bbx",
                      @"skt",
                      @"utf8",
                      @"md",
                      @"txt",
                      @"fdd",
                      @"lhs",
                      @"lua",
                      @"gabc",
                      @"gtex",
                      @"glog",
                      @"gaux",
                      @"sh",
                      @"xml",
                      @"ptx",
                      @"py",
                      @"typ",
                      @"adoc",
                       nil];
    
    commandsToSpellCheck = [[NSArray alloc] initWithObjects:
                    @"\\emph",
                    @"\\verbatim",
                    nil];
    
    commandsNotToSpellCheck = [[NSArray alloc] initWithObjects:
                    @"\\addtocounter", @"\\addtolength", @"\\alpha", @"\\arabic", @"\\fnsymbol", @"\\roman", @"\\stepcounter", @"\\setcounter",
                               @"\\usecounter", @"\\value", @"\\newcounter", @"\\label", @"\\pageref", @"\\ref", @"\\newcommand", @"\\renewcommand",
                               @"\\newenvironment", @"\\renewenvironment", @"\\newtheorem", @"\\newfont", @"\\documentclass", @"\\usepackage",
                               @"\\begin", @"\\end", @"\\setlength", @"\\setwidth", @"\\settodepth", @"\\settoheight", @"\\enlargethispage",
                               @"\\hyphenation", @"\\pagenumbering", @"\\pagestyle", @"\\addvspace", @"\\framebox", @"\\hspace", @"\\vspace",
                               @"\\makebox", @"\\parbox", @"\\raisebox", @"\\rule", @"\\sbox", @"\\savebox",
                               @"\\usebox", @"\\include", @"\\includeonly",
                               @"\\input", @"\\addcontentsline", @"\\\\addtocontents", @"fontencoding", @"\\fontfamily", @"\\fontseries",
                               @"\\fontshape", @"\\fontsize", @"\\usefont", @"\\documentstyle", @"\\cite", @"\\nocite",
                               @"\\psfig", @"\\selectlanguage",
                               @"\\includegraphics", @"\\bibitem", @"\\geometry",
                    nil];
                               
    
    userCommandsToSpellCheck = [SUD stringArrayForKey: ExtraCommandsToCheckParametersKey];
    
    userCommandsNotToSpellCheck = [SUD stringArrayForKey: ExtraCommandsNotToCheckParametersKey];

    doAutoSave = [SUD boolForKey:AutoSaveEnabledKey];
    TSSettingsRememberLaunchValue(AutoSaveEnabledKey, @(doAutoSave));
    
    // As when the hidden setting was ApplePersistence: with RestoreWindows NO, the source files are not watched either.
    activateBauerPatch = doAutoSave && [SUD boolForKey: WatchServerKey] && TSRestoresWindows();
    TSSettingsRememberLaunchValue(RestoreWindowsKey, @(TSRestoresWindows()));
    // Windows When Quitting counts from the next launch: Settings compares with the choice made before this one.
    TSSettingsRememberLaunchValue(TSQuitAlwaysKeepsWindowsKey,
        @(TSQuitWindowsChoiceInDomain([SUD persistentDomainForName:NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop"])));
    
	[[TSMacroMenuController sharedInstance] loadMacros];
	[self finishAutoCompletionConfigure];
	[self configureExternalEditor];
    [[TSColorSupport sharedInstance] updateBundledThemeColors];
    [[TSColorSupport sharedInstance]  initializeColors];
    TSInstallAdvancedFindFieldStyle();
    TSInstallLaTeXPanelCommandColoring();
    TSWindowThemeInstallInMainMenu(NSApp.mainMenu);
    TSPageBoxInstallInMainMenu(NSApp.mainMenu);
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        TSWindowThemesAfterActivation(NSDocumentController.sharedDocumentController.documents);
    }];
    
    if ( ![[NSUserDefaults standardUserDefaults] boolForKey:TagMenuInMenuBarKey])
    {   
       [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Tags", @"Tags")] setHidden:YES];
        
    }
    // The Tags menu in the menu bar is filled each time it opens.
    [[[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Tags", @"Tags")] submenu] setDelegate: self];
	

    
    
    
    

	if ([[SUD stringForKey:EncodingKey] isEqualToString:@"MacJapanese"])
		g_texChar = YEN;
	else
		g_texChar = BACKSLASH;
    g_commentChar = COMMENT; 
	
// Configure Spelling
    
/*
	spellLanguageChanged = NO;
	NSSpellChecker *theChecker = [NSSpellChecker sharedSpellChecker];
	defaultLanguage = [theChecker language];
	// NSLog(defaultLanguage);
	if ([theChecker respondsToSelector:@selector(automaticallyIdentifiesLanguages)])
		automaticLanguage = [theChecker automaticallyIdentifiesLanguages];
	else
		automaticLanguage = NO;
 */
	

// added by mitsu --(H) Macro menu and (G) TSEncodingSupport
	[[TSEncodingSupport sharedInstance] setupForEncoding];        // this must come after
	[[TSMacroMenuController sharedInstance] setupMainMacroMenu];
   // NSLog(@"one");
   // TSDocumentController *myController = [TSDocumentController sharedDocumentController];
   //  NSLog(@"two");
    
 	[[TSDocumentController sharedDocumentController] initializeEncoding];  // so when first document is created, it has correct default
// end addition

	[self finishCommandCompletionConfigure]; // mitsu 1.29 (P) need to call after setupForEncoding

#ifdef MITSU_PDF
	// mitsu 1.29b check menu item for image format for copying and exporting
	NSInteger imageCopyType = [SUD integerForKey:PdfCopyTypeKey];
    if (imageCopyType == IMAGE_TYPE_PICT)
    {
        imageCopyType = IMAGE_TYPE_TIFF_LZW;
        [SUD setInteger:imageCopyType forKey:PdfCopyTypeKey];
        [SUD synchronize];
    }
	if (!imageCopyType)
		imageCopyType = IMAGE_TYPE_JPEG_MEDIUM; // default PdfCopyTypeKey
	NSMenu *previewMenu = [[[NSApp mainMenu] itemWithTitle:
							NSLocalizedString(@"Preview", @"Preview")] submenu];
	item = [previewMenu itemWithTitle:
							NSLocalizedString(@"Copy Format", @"format")];
	if (item) {
		NSMenu *formatMenu = [item submenu];
		item = [formatMenu itemWithTag: imageCopyType];
		[item setState: NSControlStateValueOn];
	}

	[NSColor setIgnoresAlpha:NO]; // it seesm necessary to call this to activate alpha
	// end mitsu 1.29b
#endif
    


    TSSettingsRememberLaunchValue(FindMethodKey, @([SUD integerForKey:FindMethodKey]));
	if ([SUD integerForKey:FindMethodKey] == 2) 
		[OgreTextFinder sharedTextFinder];  //this line modifies menus and hooks up the OgreTextFinder
	else 
        [TextFinder sharedInstance];
    
    if ([SUD integerForKey:DefaultCommandKey] == 3)
    {
        [SUD setInteger: 2 forKey: DefaultCommandKey];
        [SUD synchronize];
    }
    NSDictionary *storedSettings = [SUD persistentDomainForName:NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop"] ?: @{};
    TSKeepEarlierFactoryEngineFile(SUD, storedSettings);
    TSMoveViaDVIOptionsIntoCommands(SUD, storedSettings);
    // The commands as they are now, after the options moved into them, tell the profile the settings follow.
    TSWriteKpsewhichOfEngineProfile(SUD, [SUD persistentDomainForName:NSBundle.mainBundle.bundleIdentifier ?: @"TeXShop"] ?: @{});
  
	    
	[self finishMenuKeyEquivalentsConfigure];
    // Window › Enter Full Screen has Globe-F; Control-Command-F is Next Mark's.
    TSGiveFullScreenGlobeKey(NSApp.mainMenu);

}

- (void)updateXMLTabs
{
    g_activeXMLTags[0] = [SUD boolForKey: XMLChapterTagKey];
    g_activeXMLTags[1] = [SUD boolForKey: XMLSectionTagKey];
    g_activeXMLTags[2] = [SUD boolForKey: XMLSubsectionTagKey];
    g_activeXMLTags[3] = [SUD boolForKey: XMLSubsubsectionTagKey];
    g_activeXMLTags[4] = [SUD boolForKey: XMLIntroductionTagKey];
    g_activeXMLTags[5] = [SUD boolForKey: XMLConclusionTagKey];
    g_activeXMLTags[6] = [SUD boolForKey: XMLExercisesTagKey];
    g_activeXMLTags[7] = [SUD boolForKey: XMLProjectTagKey];
    g_activeXMLTags[8] = [SUD boolForKey: XMLFigureTagKey];
    g_activeXMLTags[9] = [SUD boolForKey: XMLTableTagKey];
    g_activeXMLTags[10] = [SUD boolForKey: XMLMarkTagKey];
}

/*

- (void)setForPreview: (BOOL)value
{
	self.forPreview = value;
}

- (BOOL)forPreview
{
	return self.forPreview;
}
*/

// Added by Greg Landweber to load the autocompletion dictionary
// This code is modified from the code to load the LaTeX panel
- (void) finishAutoCompletionConfigure
{
	NSString	*autocompletionPath;
	
	autocompletionPath = [AutoCompletionPath stringByStandardizingPath];
	autocompletionPath = [autocompletionPath stringByAppendingPathComponent:@"autocompletion"];
	autocompletionPath = [autocompletionPath stringByAppendingPathExtension:@"plist"];
	if (TSLibraryRestoreMissingFile(autocompletionPath, TSLibraryBundledPath(@"Keyboard/autocompletion.plist"), TSLibraryStringDictionaryCheck()))
		[GlobalData sharedGlobalData].g_autocompletionDictionary = [NSDictionary dictionaryWithContentsOfFile:autocompletionPath];
	else
		[GlobalData sharedGlobalData].g_autocompletionDictionary = [NSDictionary dictionaryWithContentsOfFile:
			TSLibraryBundledPath(@"Keyboard/autocompletion.plist") ?: @""];
//	[g_autocompletionDictionary retain];
	// end of code added by Greg Landweber
	
	// added by Terada
	autocompletionPath = [[[AutoCompletionPath stringByStandardizingPath] stringByAppendingPathComponent:@"autocompletionDisplayOrder"] stringByAppendingPathExtension:@"plist"];
	if ([[NSFileManager defaultManager] fileExistsAtPath: autocompletionPath]){
		[GlobalData sharedGlobalData].g_autocompletionKeys = [NSArray arrayWithContentsOfFile:autocompletionPath];
//		[g_autocompletionKeys retain];
	}
	// The rows also applied to pasted text; with no file, none. autocompletion.plist
	// keeps its format, so earlier versions read the key bindings as before.
	autocompletionPath = [[[AutoCompletionPath stringByStandardizingPath] stringByAppendingPathComponent:@"autocompletionPaste"] stringByAppendingPathExtension:@"plist"];
	NSArray *pasteKeys = [NSArray arrayWithContentsOfFile:autocompletionPath];
	[GlobalData sharedGlobalData].g_autocompletionPasteKeys = [pasteKeys isKindOfClass:NSArray.class] ? pasteKeys : @[];

}


// This is further menuKey configuration assuming folder already created
- (void)finishMenuKeyEquivalentsConfigure
{
    NSString *path = [[[MenuShortcutsPath stringByStandardizingPath] stringByAppendingPathComponent:@"KeyEquivalents"] stringByAppendingPathExtension:@"plist"];
    TSLibraryRestoreMissingFile(path, TSLibraryBundledPath(@"Menus/KeyEquivalents.plist"), TSLibraryDictionaryCheck());
    NSDictionary *shortcuts = [NSDictionary dictionaryWithContentsOfFile:path];
    TSApplyLegacyMenuKeys(NSApp.mainMenu, shortcuts);
}

// mitsu 1.29 (P)
- (void) finishCommandCompletionConfigure
{
	NSString            *small;
    
    unichar bullet = 0x2022;
    unichar smallless = 0x2039;
    unichar smallgreater = 0x203A;
    
    /*
    NSString *placeholderString = @"•";
    NSString *startcommentString = @"•‹";
    NSString *endcommentString = @"›";
    */

    
    placeholderString = [NSString stringWithCharacters: &bullet length: 1];
    small = [NSString stringWithCharacters: &smallless length: 1];
    startcommentString= [placeholderString stringByAppendingString: small];
    endcommentString = [NSString stringWithCharacters: &smallgreater length: 1];

    
	// The trigger key chosen in Settings, or nil when command completion is off.
	g_commandCompletionChar = TSCommandCompletionCharacterForTrigger(TSCommandCompletionTriggerFromDefaults(SUD));

  [GlobalData sharedGlobalData].CommandCompletionPath = CommandCompletionPathRegular;
  [self reReadCommandCompletionData];
    
 
    /*
     
	// [g_commandCompletionList release];
	g_commandCompletionList = nil;
	g_canRegisterCommandCompletion = NO;
	completionPath = [CommandCompletionPath stringByStandardizingPath];
 	if ([[NSFileManager defaultManager] fileExistsAtPath: completionPath])
		myData = [NSData dataWithContentsOfFile:completionPath];
	else
		myData = [NSData dataWithContentsOfFile:
			[[NSBundle mainBundle] pathForResource:@"CommandCompletion" ofType:@"txt"]];
	if (!myData)
		return;
    
	NSStringEncoding myEncoding = NSUTF8StringEncoding;
	g_commandCompletionList = [[NSMutableString alloc] initWithData:myData encoding: myEncoding];
	if (! g_commandCompletionList) {
		myEncoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
		g_commandCompletionList = [[NSMutableString alloc] initWithData:myData encoding: myEncoding];
	}

	if (!g_commandCompletionList)
		return;
    
	[g_commandCompletionList insertString: @"\n" atIndex: 0];
	if ([g_commandCompletionList characterAtIndex: [g_commandCompletionList length]-1] != '\n')
		[g_commandCompletionList appendString: @"\n"];
	g_canRegisterCommandCompletion = YES;
     */
}
// end mitsu 1.29

- (void)reReadCommandCompletionData // CommandCompletionPathRegular or CommandCompletionPathXML
{
    
    NSString            *completionPath, *completionFileName;
    NSData              *myData;

    g_commandCompletionList = nil;
    g_canRegisterCommandCompletion = NO;
    completionPath = [[GlobalData sharedGlobalData].CommandCompletionPath stringByStandardizingPath];
    completionFileName = [[completionPath lastPathComponent] stringByDeletingPathExtension];
    NSString *bundledCompletion = TSLibraryBundledPath([[@"CommandCompletion" stringByAppendingPathComponent:completionFileName] stringByAppendingPathExtension:@"txt"]);
    if (TSLibraryRestoreMissingFile(completionPath, bundledCompletion, TSLibraryReadableCheck()))
        myData = [NSData dataWithContentsOfFile:completionPath];
    else
        myData = bundledCompletion ? [NSData dataWithContentsOfFile:bundledCompletion] : nil;
    if (!myData)
        return;
    
    NSStringEncoding myEncoding = NSUTF8StringEncoding;
    g_commandCompletionList = [[NSMutableString alloc] initWithData:myData encoding: myEncoding];
    if (! g_commandCompletionList) {
        myEncoding = [[TSEncodingSupport sharedInstance] defaultEncoding];
        g_commandCompletionList = [[NSMutableString alloc] initWithData:myData encoding: myEncoding];
    }
    
    if (!g_commandCompletionList)
        return;
    
    [g_commandCompletionList insertString: @"\n" atIndex: 0];
    if ([g_commandCompletionList characterAtIndex: [g_commandCompletionList length]-1] != '\n')
        [g_commandCompletionList appendString: @"\n"];
    // While the file is open for editing, nothing else writes to it; closing it allows that again.
    g_canRegisterCommandCompletion = ! [self commandCompletionFileIsOpen];

}

// Whether a command completion file is open in a document, under whatever name it was opened.
- (BOOL)commandCompletionFileIsOpen
{
    for (NSDocument *document in [[NSDocumentController sharedDocumentController] documents])
        if ([document isKindOfClass: [TSDocument class]] && [(TSDocument *)document isCommandCompletionFile])
            return YES;
    return NO;
}


- (void)configureExternalEditor
{
	NSString	*menuTitle;

	_forPreview =  [SUD boolForKey:UseExternalEditorKey];
	if (_forPreview)
		menuTitle = NSLocalizedString(@"Open for Editing...", @"Open for Editing...");
	else
		menuTitle = NSLocalizedString(@"Open for Preview...", @"Open for Preview...");
	[[[[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"File", @"File")] submenu]
		itemWithTag:110] setTitle:menuTitle];
}


- (IBAction)openForPreview:(id)sender
{
	NSInteger				i;
	NSArray			*myArray, *fileArray;
	NSDocumentController	*myController;
	BOOL			externalEditor;
	NSOpenPanel			*myPanel;
    NSURL               *myURL;
	
	externalEditor = [SUD boolForKey:UseExternalEditorKey];
	myController = [NSDocumentController sharedDocumentController];
	myPanel = [NSOpenPanel openPanel];
	
	if (externalEditor)
		_forPreview = NO;
	else
		_forPreview = YES;
	
	/* This code restricts files to tex files */
	myArray = [NSArray arrayWithObjects:
		@"tex",
		@"TEX",
		@"txt",
		@"TXT",
        @"html",
        @"HTML",
		@"bib",
		@"mp",
		@"ins",
		@"dtx",
		@"mf",
		nil];
	[myController runModalOpenPanel: myPanel forTypes: myArray];
	fileArray = [myPanel URLs];
	if (fileArray) {
		for(i = 0; i < [fileArray count]; ++i) {
	//	NSString*  myName = [fileArray objectAtIndex:i];
    //  [myController openDocumentWithContentsOfURL: [NSURL fileURLWithPath:myName] display: YES error:NULL];
            
            myURL = [fileArray objectAtIndex:i];
    		[myController openDocumentWithContentsOfURL: myURL display: YES error:NULL];
		}
	}
	
	if (externalEditor)
		_forPreview = YES;
	else
		_forPreview = NO;
}


// Source › Theme › Edit Themes…: Settings › Themes.
- (IBAction)editThemes:(id)sender
{
    [[TSPreferences sharedInstance] showThemeSettings:sender];
}

- (IBAction)displayLatexPanel:(id)sender
{
	if ([sender tag] == 0) {
		[[TSLaTeXPanelController sharedInstance] showWindow:self];
		[sender setTitle:NSLocalizedString(@"Close LaTeX Panel", @"Close LaTeX Panel")];
		[sender setTag:1];
	} else {
		[[TSLaTeXPanelController sharedInstance] hideWindow:self];
		[sender setTitle:NSLocalizedString(@"LaTeX Panel...", @"LaTeX Panel...")];
		[sender setTag:0];
	}
}

// Show LaTeX Panel in Settings › LaTeX Panel: the panel shown, as with Window › LaTeX Panel…, and the Window menu
// saying so.
- (void)showLaTeXPanelFromSettings:(id)sender
{
	[[TSLaTeXPanelController sharedInstance] showFromSettings];
	for (NSMenuItem *item in [[NSApp windowsMenu] itemArray])
		if ([item action] == @selector(displayLatexPanel:)) {
			[item setTitle:NSLocalizedString(@"Close LaTeX Panel", @"Close LaTeX Panel")];
			[item setTag:1];
		}
}

// The panel's Edit Button…, Add Button… and its gear: Settings › LaTeX Panel at a group and button, or an empty place.
- (void)showLaTeXPanelSettings:(TSLaTeXPanelSettingsRequest *)request
{
	if (request.emptyTag != NSNotFound && request.group != nil)
		request.chosen = [[TSPreferences sharedInstance] showLaTeXPanelSettingsWithGroup:request.group emptyTag:request.emptyTag];
	else
		request.chosen = [[TSPreferences sharedInstance] showLaTeXPanelSettingsWithGroup:request.group button:request.button];
}

- (IBAction)displayMatrixPanel:(id)sender
{
	if ([sender tag] == 0) {
		[[TSMatrixPanelController sharedInstance] showWindow:self];
		[sender setTitle:NSLocalizedString(@"Close Matrix Panel", @"Close Matrix Panel")];
		[sender setTag:1];
	} else {
		[[TSMatrixPanelController sharedInstance] hideWindow:self];
		[sender setTitle:NSLocalizedString(@"Matrix Panel...", @"Matrix Panel...")];
		[sender setTag:0];
	}
}

// Called by AppKit just before the Tags menu in the menu bar opens.
- (void)menuNeedsUpdate:(NSMenu *)menu
{
    if (menu == [[[NSApp mainMenu] itemWithTitle:NSLocalizedString(@"Tags", @"Tags")] submenu])
        [TSDocument updateTagsMenuInMenuBar: menu];
}

// The items of the Tags menu have no key equivalents. Answering here keeps AppKit from
// filling the menu while it looks for a key equivalent.
- (BOOL)menuHasKeyEquivalent:(NSMenu *)menu forEvent:(NSEvent *)event target:(id *)target action:(SEL *)action
{
    return NO;
}

// Preview › Drawer when no Preview takes it: off and unchecked, so that a check it had for a
// document does not stay (#102).
- (IBAction)toggleDrawer:(id)sender
{
}

// Source > Show Status Bar: the bars of all documents, also those opened later.
- (IBAction)toggleStatusBar:(id)sender
{
    TSSourceStatusBar.shown = !TSSourceStatusBar.shown;
}

- (BOOL)validateMenuItem:(NSMenuItem *)anItem
{
    BOOL value1, value2;
    
    if ([anItem action] == @selector(toggleDrawer:)) {
        TSCheckDrawerItem(anItem, nil);
        return NO;
    }
    if ([anItem action] == @selector(toggleStatusBar:)) {
        [anItem setState:TSSourceStatusBar.shown ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    }
    value1 = [[NSApp mainWindow] isKindOfClass:[TSTextEditorWindow class]];
    value2 = [[NSApp mainWindow] isKindOfClass:[TSFullSplitWindow class]];
	// The LaTeX Panel can be shown with no source window (what it inserts goes to the source window last in front).
	if ([anItem action] == @selector(displayLatexPanel:)) {
		return YES;
	} else if ([anItem action] == @selector(displayMatrixPanel:)) {
		return (value1 || value2);
	} else
		return YES;
}

// added by Terada (- (NSArray*)searchTeXWindows:)
- (NSArray*)searchTeXWindows:(NSInteger*)ptrToCurrentIndexInReturnedArray
{
	NSArray* windows = [NSApp windows];
	NSUInteger currentIndex = [windows indexOfObject:[NSApp keyWindow]];
	NSMutableArray *matchIndexes = [NSMutableArray arrayWithCapacity:0];
	*ptrToCurrentIndexInReturnedArray = -1;
	NSInteger count = 0;
	NSUInteger i;
    TSTextEditorWindow *theWindow;
    TSFullSplitWindow *theFullWindow;
	
	for(i=0; i<[windows count]; i++){
		if ([[windows objectAtIndex:i] isKindOfClass:[TSTextEditorWindow class]])
        {
            theWindow = [windows objectAtIndex:i];
            if ((! theWindow.wasClosed) && (! [theWindow.myDocument useFullSplitWindow]))
                {
                    [matchIndexes addObject:[NSNumber numberWithInteger:i]];
                    if (currentIndex == i) *ptrToCurrentIndexInReturnedArray = count;
                    count++;
                }
		}
        else if ([[windows objectAtIndex:i] isKindOfClass:[TSFullSplitWindow class]])
        {
            theFullWindow = [windows objectAtIndex:i];
            if ((! theFullWindow.wasClosed) && ( [theFullWindow.myDocument useFullSplitWindow]))
            {
                [matchIndexes addObject:[NSNumber numberWithInteger:i]];
                if (currentIndex == i) *ptrToCurrentIndexInReturnedArray = count;
                count++;
            }
		}
	}
	
	return (count == 0) ? nil : matchIndexes;
}

// added by Terada (- (IBAction)nextTeXWindow:)
- (IBAction)nextTeXWindow:(id)sender 
{
	NSInteger currentIndexInReturnedArray;
	NSArray* matchIndexes = [self searchTeXWindows:&currentIndexInReturnedArray];
	if (matchIndexes) {
		NSInteger nextIndex = (currentIndexInReturnedArray == -1 || currentIndexInReturnedArray == 0) ? [[matchIndexes objectAtIndex:[matchIndexes count]-1] integerValue] : [[matchIndexes objectAtIndex:currentIndexInReturnedArray-1] integerValue];
		[[[NSApp windows] objectAtIndex:nextIndex] makeKeyAndOrderFront:nil];
	}
//	[matchIndexes release];
}

// added by Terada (- (IBAction)previousTeXWindow:)
- (IBAction)previousTeXWindow:(id)sender 
{
	NSInteger currentIndexInReturnedArray;
	NSArray* matchIndexes = [self searchTeXWindows:&currentIndexInReturnedArray];
	if (matchIndexes) {
		NSInteger nextIndex = (currentIndexInReturnedArray == -1 || currentIndexInReturnedArray == [matchIndexes count]-1) ? [[matchIndexes objectAtIndex:0] integerValue] : [[matchIndexes objectAtIndex:currentIndexInReturnedArray+1] integerValue];
		[[[NSApp windows] objectAtIndex:nextIndex] makeKeyAndOrderFront:nil];
	}
//	[matchIndexes release];
}


// mitsu 1.29 (P)
- (void)openCommandCompletionList: (id)sender
{
      
	 [[TSDocumentController sharedTeXShopController] openOwnTextFileAtURL:
       [NSURL fileURLWithPath:[[GlobalData sharedGlobalData].CommandCompletionPath stringByStandardizingPath]]
                                                                   completionHandler: ^(NSDocument *document) {
                                                                       if (document != nil) {
                                                                           g_canRegisterCommandCompletion = NO;
                                                                       }
                                                                   }];
	  // g_canRegisterCommandCompletion = NO;
}
// end mitsu 1.29

#ifdef MITSU_PDF
// mitsu 1.29 (O)
- (void)syncImageCopyTypeMenu
{
    NSInteger selected = [SUD integerForKey:PdfCopyTypeKey];
    NSMutableArray<NSMenu *> *pending = [NSMutableArray array];
    if (NSApp.mainMenu != nil) [pending addObject:NSApp.mainMenu];
    while (pending.count > 0) {
        NSMenu *menu = pending.lastObject;
        [pending removeLastObject];
        for (NSMenuItem *item in menu.itemArray) {
            if (item.action == @selector(changeImageCopyType:))
                item.state = item.tag == selected ? NSControlStateValueOn : NSControlStateValueOff;
            if (item.submenu != nil) [pending addObject:item.submenu];
        }
    }
}

- (void)changeImageCopyType: (id)sender
{
	id  item;

	if ([sender isKindOfClass: [NSMenuItem class]]) {
		NSInteger imageCopyType;

		imageCopyType = [SUD integerForKey:PdfCopyTypeKey]; // mitsu 1.29b
		item = [[sender menu] itemWithTag: imageCopyType];
		[item setState: NSControlStateValueOff];

		imageCopyType = [sender tag];
		item = [[sender menu] itemWithTag: imageCopyType];
		[item setState: NSControlStateValueOn];

		// mitsu 1.29b
		NSPopUpButton *popup = [[TSPreferences sharedInstance] imageCopyTypePopup];
		if (popup)
		{
			NSInteger idx = [popup indexOfItemWithTag: imageCopyType];
			if (idx != -1)
				[popup selectItemAtIndex: idx];
		}
		// end mitsu 1.29b
		// save this to User Defaults
		[SUD setInteger:imageCopyType forKey:PdfCopyTypeKey];
	}
}
// end mitsu 1.29
#endif

- (void)ogreKitWillHackFindMenu:(OgreTextFinder*)textFinder
{
    if ([SUD integerForKey:FindMethodKey] == 2)
        [textFinder setShouldHackFindMenu:YES];
    else
        [textFinder setShouldHackFindMenu:NO];
}

- (void)makeDefaultEditor:(id)sender;
{
    // Make this application the default for the content type that the system gives
    // .tex files. macOS asks the user to confirm each content type, and other types
    // that merely list the .tex extension (those of other editors, for example) do
    // not decide which application opens a .tex file, so only this one is asked for.
    // TeXShop does not declare a type of its own for .tex files, so the type depends
    // on what is installed.
    UTType *type = [UTType typeWithFilenameExtension: @"tex"];
    if (!type)
        return;
    NSURL *application = [[NSBundle mainBundle] bundleURL];
    [[NSWorkspace sharedWorkspace] setDefaultApplicationAtURL: application toOpenContentType: type completionHandler: ^(NSError *error) {
        // The user declined the system's confirmation.
        if (!error || ([error.domain isEqualToString: NSCocoaErrorDomain] && error.code == NSUserCancelledError))
            return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp presentError: error];
        });
    }];
}


- (NSMenu *)applicationDockMenu:(NSApplication *)sender
{
    NSMenu *theMenu = [[NSMenu alloc] initWithTitle:@"New"];
    [theMenu insertItemWithTitle:NSLocalizedString(@"New Document", @"New Document") action:@selector(newDocument:) keyEquivalent:@"" atIndex:0];
    return theMenu;
}


@end


@implementation TSAppDelegate (Private)

// Recursively copy the file/folder at srcPath to dstPath.
// This creates target folders as needed, and will not overwrite
// existing files.
- (void)mirrorPath:(NSString *)srcPath toPath:(NSString *)dstPath
{
	NSFileManager	*fileManager;
	BOOL			srcExists, srcIsDir;
	BOOL			dstExists, dstIsDir;
	BOOL			result;
	NSString		*reason = 0;

	fileManager = [NSFileManager defaultManager];
	
	srcExists = [fileManager fileExistsAtPath:srcPath isDirectory:&srcIsDir];
	dstExists = [fileManager fileExistsAtPath:dstPath isDirectory:&dstIsDir];
	
	if (!srcExists)
		return;	// Source doesn't exist, abort (this shouldn't happen)
	
	if (dstExists && (srcIsDir != dstIsDir))
		return; // Both source and destination exist, but one is a file and the other a folder: abort!
	
	if (srcIsDir) {
		// Create destination directory if missing (and abort if this fails)
		if (!dstExists) {
			NSError *createError = nil;
			NS_DURING
				// create the missing directory, and its parents (~/Library may not exist yet)
            result = [fileManager createDirectoryAtPath:dstPath withIntermediateDirectories:YES attributes:nil error:&createError];
			NS_HANDLER
				result = NO;
				reason = [localException reason];
			NS_ENDHANDLER
			if (!result) {
				NSString *message = [NSString stringWithFormat: NSLocalizedString(@"Couldn't create folder:\n%@", @"Message when creating a directory failed"), dstPath];
				NSString *cause = reason ?: createError.localizedDescription;
				if (cause) message = [message stringByAppendingFormat:@"\n\n%@", cause];
				NSRunAlertPanel(NSLocalizedString(@"Error", @"Error"), @"%@", nil, nil, nil, message);
				return;
			}
		}
		
		// Iterate over the content of the source dir and copy it recursively
		NSEnumerator 	*fileEnumerator;
		NSString		*fileName;
		fileEnumerator = [[fileManager contentsOfDirectoryAtPath:srcPath error: NULL] objectEnumerator];
		while ((fileName = [fileEnumerator nextObject])) {
			[self mirrorPath:[srcPath stringByAppendingPathComponent:fileName]
					  toPath:[dstPath stringByAppendingPathComponent:fileName]];
		}
	} else {
		// Copy source to destination
		if (dstExists) {
			NS_DURING
			result = [fileManager removeItemAtPath: dstPath error: NULL];
			NS_HANDLER
				result = NO;
				reason = [localException reason];
			NS_ENDHANDLER
			if (!result) {
			}
		}
			
			
		
			NS_DURING
				// file doesn't exist -> copy it
        result = [fileManager copyItemAtPath:srcPath toPath:dstPath error:NULL];
			NS_HANDLER
				result = NO;
				reason = [localException reason];
			NS_ENDHANDLER
			if (!result) {
				// Copying the file failed for some reason.
				// We might want to show an error alert here, but then the main
				// reason why this would fail is a write protected Library; and in that
				// case it doesn't seem clever to pop up a dozen or more error alerts.
				// Hence we only do so for directory creation failures for now.
				// Might want to revise this decision at a later point...
				// Like maybe just record the fact that an error occurred, and at the
				// end of the mirroring process, pop up a single error dialog 
				// stating something like "TeXShop failed to copy one or multiple files
				// from FOO to BAR, etc.".
			
		}
	}
}



@end

