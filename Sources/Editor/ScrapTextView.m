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
 * $Id: TSTextView.m 261 2014-07-01 20:10:11Z richard_koch $
 *
 */

#import "ScrapTextView.h"
#import "TSCompletionKeys.h"
#import "NSMutableString-Extras.h"
#import "globals.h"
#import "GlobalData.h"
#import <OgreKit/OgreKit.h>
#import "TSEncodingSupport.h"
#import "TSColorSupport.h"
#import "TSThemeSystemColor.h"
#import "TSExperimentTheme.h"
#import "TSExperimentPanelResponder.h"
#import "TSDrawerSide.h"
#import "TSTextView.h"
#import "TSSpellSupport.h"
#import "TSStyledCopy.h"

// The source panel shows no PDF, so the commands of the Preview menu are off there, as in the
// source window of a document, and do not go on to the document window behind the panel
// (TSExperimentPanelResponder.h). This responder comes after the panel.
@interface TSExperimentSourceResponder : NSResponder <NSMenuItemValidation>
@end

@implementation TSExperimentSourceResponder
+ (BOOL)resolveInstanceMethod:(SEL)action
{
    return TSResolvePreviewMenuAction(self, action) || [super resolveInstanceMethod:action];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    // Drawer is not checked: the panel has no drawer (#102).
    if (item.action == @selector(toggleDrawer:))
        TSCheckDrawerItem(item, nil);
    return ! TSIsPreviewMenuAction(item.action);
}
@end

// TeX-aware spelling follows the source (see -usesTeXAwareSpellChecking).
@interface ScrapTextView () <TSTeXAwareTextView>
@property (nonatomic, strong, nullable) TSExperimentSourceResponder *sourceResponder;
@end

@implementation ScrapTextView

- (void)updateExperimentColors:(NSNotification *)notification
{
    if (!self.window) return;
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSDictionary *theme = notification.userInfo ?: (self.themeColors ? self.themeColors(dark) : (dark ? darkColors : liteColors));
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    self.backgroundColor = [colors opaqueColorForKey:@"EditorBackground" fromDictionary:theme isWindowDark:dark];
    self.textColor = [colors opaqueColorForKey:@"EditorText" fromDictionary:theme isWindowDark:dark];
    self.insertionPointColor = [colors insertionPointColorFromDictionary:theme isWindowDark:dark];
    TSThemeSetSelectionColor(self, [colors selectionColorFromDictionary:theme isWindowDark:dark]);
    self.window.alphaValue = TSThemeWindowAlpha(theme, TSThemeSourceAlphaKey);
}

// The responder after the panel goes with this view, as in ScrapPDFKitView.
- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow
{
    if (newWindow != self.window)
        TSLeaveWindowResponder(self.window, self.sourceResponder);
    [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow
{
    [super viewDidMoveToWindow];
    if (self.window != nil) {
        if (self.sourceResponder == nil)
            self.sourceResponder = [TSExperimentSourceResponder new];
        TSFollowWindowWithResponder(self.window, self.sourceResponder);
    }
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:SourceColorChangedNotification object:nil];
    if (self.window) {
        [center addObserver:self selector:@selector(updateExperimentColors:)
            name:SourceColorChangedNotification object:nil];
        [self updateExperimentColors:nil];
    }
}

- (void)viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self updateExperimentColors:nil];
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    TSLeaveWindowResponder(self.window, self.sourceResponder);
}

- (void)awakeFromNib
{
/*
    if ([self respondsToSelector:@selector(setMathExpressionCompletionType:)])
    {   if ([SUD integerForKey:MathExpressionCompletionKey] == 0)
            [self setMathExpressionCompletionType: NSTextInputTraitTypeNo];
    }
 */
    
    if (atLeastSequoia)
    {
        if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
                    ([SUD integerForKey:MathExpressionCompletionKey] == 0))
                    
                {
                    if (@available(macOS 15.0, *))
                        [self setMathExpressionCompletionType: NSTextInputTraitTypeNo];
                }
        
        else if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
                 ([SUD integerForKey:MathExpressionCompletionKey] == 1))
                 
             {
                 if (@available(macOS 15.0, *))
                     [self setMathExpressionCompletionType: NSTextInputTraitTypeYes];
             }
     
       else if (([self respondsToSelector:@selector(setMathExpressionCompletionType:)]) &&
              ([SUD integerForKey:MathExpressionCompletionKey] == 2))
              
          {
              if (@available(macOS 15.0, *))
                  [self setMathExpressionCompletionType: NSTextInputTraitTypeDefault];
          }
    }

    // The Experiment's source: Replace All holds its clip still (#72). This method does not call super.
    TSAdvancedFindHoldScrollsOf(self);
}

- (id)initWithFrame:(NSRect)frameRect
{

    latexSpecial = NO;
    wasCompleted = NO; // was completed on last keyDown
    replaceLocation = NSNotFound; // completion started here
	completionListLocation = 0; // location to start search in the list
	textLocation = NSNotFound; // location of insertion point

    
    return self;
}

// As in TSTextView: the active line and the block cursor follow the insertion point.
- (void)updateInsertionPointStateAndRestartTimer:(BOOL)restartFlag
{
    [super updateInsertionPointStateAndRestartTimer:restartFlag];
    if (self.document)
        [self.document performSelector:@selector(cursorMoved:) withObject:self afterDelay:0];
}

// As the document does for its source, which has the document as its delegate:
// typing a closing brace briefly shows its partner.
- (BOOL)shouldChangeTextInRange:(NSRange)affectedCharRange replacementString:(NSString *)replacementString
{
    BOOL change = [super shouldChangeTextInRange:affectedCharRange replacementString:replacementString];
    if (change)
        [self.document flashMatchForCharacter:replacementString range:affectedCharRange inTextView:self];
    return change;
}

// The Experiment source always shows the document's font, so a font chosen here
// (Font panel, Bigger, Smaller) becomes the font of the document's source too.
- (void)changeFont:(id)sender
{
    [super changeFont:sender];
    [self.document applyExperimentFontToSource:self.font];
}

// ---- TeX-aware spell checking -------------------------------------------------
// The Experiment source is a piece of the document's LaTeX, so its spelling is
// checked as in the document's source: with the rules of SpellingExclusions.txt
// whenever the source uses them (see -[TSTextView usesTeXAwareSpellChecking]).
// The source has the document as its delegate, which keeps the check while typing
// from marking excluded text; the Experiment source has no delegate and does that
// itself. The Spelling and Grammar panel works as in TSTextView.

- (BOOL)usesTeXAwareSpellChecking
{
    TSTextView *source = self.document.textView;
    return [source usesTeXAwareSpellChecking];
}

// As -[TSDocument textView:shouldSetSpellingState:range:] for the source: the
// check while typing does not mark words in text that the rules exclude.
- (void)setSpellingState:(NSInteger)value range:(NSRange)charRange
{
    if (value != 0 && [self usesTeXAwareSpellChecking]) {
        // No mask while a long text that has just been edited is masked again: the
        // mark is then set as usual, and removed once the mask is there if need be.
        TSSpellMask *mask = [self spellMaskForCheckingRange:charRange];
        if (mask && [TSSpellSupport mask:mask excludesSpellingInRange:charRange])
            value = 0;
    }
    [super setSpellingState:value range:charRange];
}

- (TSSpellMask *)spellMaskForCheckingRange:(NSRange)range
{
    return [[TSSpellMaskCache cacheForTextStorage:self.textStorage] maskForCheckingRange:range];
}

- (TSSpellMask *)freshSpellMask
{
    return [[TSSpellMaskCache cacheForTextStorage:self.textStorage] freshMask];
}

- (void)changeSpelling:(id)sender
{
    if ([TSSpellSupport refuseStaleChangeInTextView:self]) return;
    [super changeSpelling:sender];
}

- (void)checkSpelling:(id)sender
{
    if ([TSSpellSupport skipsSearchAfterRefusedChange]) return;
    if (![self usesTeXAwareSpellChecking] || ([NSEvent modifierFlags] & NSEventModifierFlagOption)) {
        [TSSpellSupport endReview];
        [super checkSpelling:sender];
        return;
    }
    [TSSpellSupport findNextMisspellingInTextView:self mask:[self freshSpellMask]];
}

- (void)showGuessPanel:(id)sender
{
    if (![self usesTeXAwareSpellChecking] || ([NSEvent modifierFlags] & NSEventModifierFlagOption)) {
        [TSSpellSupport endReview];
        [super showGuessPanel:sender];
        return;
    }
    [TSSpellSupport showSpellingPanelForTextView:self mask:[self freshSpellMask] hidePanel:^{
        [super showGuessPanel:sender];
    }];
}


- (void)undoSpecial:(id)theDictionary
{
	NSRange		undoRange;
	NSString	*oldString, *newString, *undoKey;
    
	// Retrieve undo info
	undoRange.location = [[theDictionary objectForKey: @"oldLocation"] unsignedIntegerValue];
	undoRange.length = [[theDictionary objectForKey: @"oldLength"] unsignedIntegerValue];
	newString = [theDictionary objectForKey: @"oldString"];
	undoKey = [theDictionary objectForKey: @"undoKey"];
    
	if (undoRange.location+undoRange.length > [[self string] length])
		return; // something wrong happened
    
	oldString = [[self string] substringWithRange: undoRange];
    
	// Replace the text
	[self replaceCharactersInRange:undoRange withString:newString];
	[self registerUndoWithString:oldString location:undoRange.location
                          length:[newString length] key:undoKey];
    
//	[self fixColor:from :to];
//	[self setupTags];
}




// NSString *placeholderString = @"•", *startcommentString = @"•‹", *endcommentString = @"›";




- (void)mouseDown:(NSEvent *)theEvent
{
	if ([theEvent modifierFlags] & NSEventModifierFlagOption)
		_alternateDown = YES;
	else
		_alternateDown = NO;
	[super mouseDown:theEvent];
}

- (void)mouseUp:(NSEvent *)theEvent
{
	_alternateDown = NO;
	[super mouseUp:theEvent];
}



- (void)registerUndoWithString:(NSString *)oldString location:(NSUInteger)oldLocation
                        length: (NSUInteger)newLength key:(NSString *)key
{
	NSUndoManager	*myManager;
	NSMutableDictionary	*myDictionary;
	NSNumber		*theLocation, *theLength;
    
	// Create & register an undo action
	myManager = [self undoManager];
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


// to be used in AutoCompletion
- (void)insertSpecialNonStandard:(NSString *)theString undoKey:(NSString *)key
{
	NSRange		oldRange, searchRange;
	NSMutableString	*stringBuf;
	NSString *oldString, *newString;
    
	// mutably copy the replacement text
	stringBuf = [NSMutableString stringWithString: theString];
    
	// Determine the curent selection range and text
	oldRange = [self selectedRange];
	oldString = [[self string] substringWithRange: oldRange];
    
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
	newString = [self.document filterBackslashes:stringBuf];
    
	// Insert the new text
	[self replaceCharactersInRange:oldRange withString:newString];
    
	// register undo
	[self registerUndoWithString:oldString location:oldRange.location
                          length:[newString length] key:key];
	//[textView registerUndoWithString:oldString location:oldRange.location
	//					length:[newString length] key:key];
    
    
	// Place insertion mark
	if (searchRange.location != NSNotFound) {
		searchRange.location += oldRange.location;
		searchRange.length = 0;
		[self setSelectedRange:searchRange];
	}
}


// New version by David Reitter selects beginning backslash with words as in "\int"
- (NSRange)selectionRangeForProposedRange:(NSRange)proposedSelRange granularity:(NSSelectionGranularity)granularity
{
	NSRange	replacementRange = { 0, 0 };
	NSString	*textString;
	NSInteger		length, i, j;
	BOOL	done;
	NSInteger		leftpar, rightpar, nestingLevel, uchar;
    
	textString = [self string];
	if (textString == nil)
		return replacementRange;
    
	replacementRange = [super selectionRangeForProposedRange: proposedSelRange granularity: granularity];
    
	// Extend word selection to cover an initial backslash (TeX command)
	if (granularity == NSSelectByWord)
	{
        // added by Terada (from this line)
        BOOL flag;
        unichar c;
        
        
        if(replacementRange.location < [textString length]){
            c = [textString characterAtIndex:replacementRange.location];
            if((c != '{') && (c != '(') && (c != '[') && (c != '<') && (c != ' ')){  // Koch, July 19, 2013, double click on space selects space
                do {
                    if (replacementRange.location >= 1){
                        c = [textString characterAtIndex: replacementRange.location-1];
                     //   if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])){
                        // Terada, 2/5/2024
                        //    if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                        //         || (((c == '@') || (c == '_') || (c == ':')) && [SUD boolForKey:expl3SyntaxColoringKey]) ){
                        if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                             || (((c == '@') || (c == '_') || (c == ':')) && self.document.useExplColor) ){
                            
                            replacementRange.location--;
                            replacementRange.length++;
                            flag = YES;
                        }else{
                            flag = NO;
                        }
                    }else{
                        flag = NO;
                    }
                } while (flag);
                
                do {
                    if (replacementRange.location + replacementRange.length  < [textString length]){
                        c = [textString characterAtIndex: replacementRange.location + replacementRange.length];
                        
                   //     if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])){
                    // Terada, 2/5/2024
                    //    if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                    //         || (((c == '@') || (c == '_') || (c == ':')) && [SUD boolForKey:expl3SyntaxColoringKey]) ){
                        if (((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '@' && [SUD boolForKey:MakeatletterEnabledKey])
                             || (((c == '@') || (c == '_') || (c == ':')) && self.document.useExplColor) ){
                            
                            replacementRange.length++;
                            flag = YES;
                        }else{
                            flag = NO;
                        }
                    }else{
                        flag = NO;
                    }
                } while (flag);
            }
        }
		
        // added by Terada (until this line)
		
        if (replacementRange.location >= 1 && [textString characterAtIndex: replacementRange.location-1] == BACKSLASH)
		{
			replacementRange.location--;
			replacementRange.length++;
			return replacementRange;
		}
	}
    
	if ((proposedSelRange.length != 0) || (granularity != NSSelectByWord))
        return replacementRange;
	
	if (_alternateDown)
		return replacementRange;
    
	length = [textString length];
	i = proposedSelRange.location;
	if (i >= length)
		return replacementRange;
	uchar = [textString characterAtIndex: i];
    
	// If the users double clicks an opening or closing parenthesis / bracket / brace,
	// then the following code will extend the selection to the matching opposite
	// parenthesis / bracket / brace.
    
    
	if ((uchar == '}') || (uchar == ')') || (uchar == ']') || (uchar == '>')) { // modified by Terada
		j = i;
		rightpar = uchar;
		if (rightpar == '}')
			leftpar = '{';
		else if (rightpar == ')')
			leftpar = '(';
		else if (rightpar == '>') // added by Terada
			leftpar = '<'; // added by Terada
		else
			leftpar = '[';
		nestingLevel = 1;
		done = NO;
		// Try searching to the left to find a match...
		while ((i > 0) && (! done)) {
			i--;
			uchar = [textString characterAtIndex:i];
			if (uchar == rightpar)
				nestingLevel++;
			else if (uchar == leftpar)
				nestingLevel--;
			if (nestingLevel == 0) {
				done = YES;
				replacementRange.location = i;
				replacementRange.length = j - i + 1;
			}
		}
	}
	else if ((uchar == '{') || (uchar == '(') || (uchar == '[') ||  (uchar == '<') ) { // modified by Terada
		j = i;
		leftpar = uchar;
		if (leftpar == '{')
			rightpar = '}';
		else if (leftpar == '(')
			rightpar = ')';
		else if (leftpar == '<') // added by Terada
			rightpar = '>'; // added by Terada
		else
			rightpar = ']';
		nestingLevel = 1;
		done = NO;
		while ((i < (length - 1)) && (! done)) {
			i++;
			uchar = [textString characterAtIndex:i];
			if (uchar == leftpar)
				nestingLevel++;
			else if (uchar == rightpar)
				nestingLevel--;
			if (nestingLevel == 0) {
				done = YES;
				replacementRange.location = j;
				replacementRange.length = i - j + 1;
			}
		}
	}
    
	return replacementRange;
}



// added by mitsu --(A) g_texChar filtering
- (void)insertText:(id)aString
{
    
// The following is an Emoji Palette fix by Yusuke Terada
    if (![aString isKindOfClass:[NSString class]]) {
        [super insertText:aString];
        return;
    }
// End of Fix
    
	// AutoCompletion
	// Code added by Greg Landweber for auto-completions of '^', '_', etc.
	// First, avoid completing \^, \_, \"
	if ([(NSString *)aString length] == 1 &&  [self.document isDoAutoCompleteEnabled]) {
		if ([aString characterAtIndex:0] >= 128 ||
			[self selectedRange].location == 0 ||
			[[self string] characterAtIndex:[self selectedRange].location - 1 ] != g_texChar )
		{
			NSString *completionString = [[GlobalData sharedGlobalData].g_autocompletionDictionary objectForKey:aString];
			if ( completionString &&
				(!g_shouldFilter || [aString characterAtIndex:0] != YEN)) // avoid completing yen
			{
				[self.document setAutoCompleting:YES]; // added by Terada
				[self insertSpecialNonStandard:completionString
                                                undoKey: NSLocalizedString(@"Autocompletion", @"Autocompletion")];
				[self.document setAutoCompleting:NO]; // added by Terada
				return;
			}
		}
	}
	// End of code added by Greg Landweber

	NSString *newString = aString;
    
	// Filtering for Japanese
	if (g_shouldFilter == kMacJapaneseFilterMode) {
		newString = filterBackslashToYen(newString);
	} else if (g_shouldFilter == kOtherJapaneseFilterMode) {
		newString = filterYenToBackslash(newString);
	}
    
	// zenitani 1.35 (A) -- normalizing newline character for regular expression
	if ([SUD boolForKey:ConvertLFKey]) {
		newString = [OGRegularExpression replaceNewlineCharactersInString:newString
                                                            withCharacter:OgreLfNewlineCharacter];
	}
    
	[super insertText: newString];
}

// Pasted text gets LF line endings and the key bindings checked for pasting, as in a document; the
// yen signs and backslashes stay as they are.
- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)pboard type:(NSString *)type
{
	BOOL answer = NO;
	if ([self pasteFilteredTextFromPasteboard: pboard type: type japaneseFilter: NO keyBindings: [self.document isDoAutoCompleteEnabled] answer: &answer])
		return answer;
	return [super readSelectionFromPasteboard: pboard type: type];
}


// ⌘← stops after the indent as in the source window when LineStartStopsAtIndent is on (TSTextView.h).
- (void)moveToLeftEndOfLine:(id)sender
{
    TSMoveToStartOfLine(self, NO, ^{ [super moveToLeftEndOfLine:sender]; });
}

- (void)moveToLeftEndOfLineAndModifySelection:(id)sender
{
    TSMoveToStartOfLine(self, YES, ^{ [super moveToLeftEndOfLineAndModifySelection:sender]; });
}

- (void)moveToBeginningOfLine:(id)sender
{
    TSMoveToStartOfLine(self, NO, ^{ [super moveToBeginningOfLine:sender]; });
}

- (void)moveToBeginningOfLineAndModifySelection:(id)sender
{
    TSMoveToStartOfLine(self, YES, ^{ [super moveToBeginningOfLineAndModifySelection:sender]; });
}

// A command the input method leaves for Escape or Tab during composition is dropped
// (TSCompletionKeys.h).
- (void)doCommandBySelector:(SEL)selector
{
    if (TSCompletionKeyComposingView == self) return;
    [super doCommandBySelector:selector];
}

// When Escape triggers completion, Escape (and Shift-Escape) never reaches the panel,
// whose Escape would close the Experiment: with no candidate it does nothing, as in the
// source window. With Tab as the trigger, Escape closes the panel as before.
- (void)passKeyDown:(NSEvent *)theEvent
{
    unichar escape = 0x1b;
    if ([g_commandCompletionChar isEqualToString: [NSString stringWithCharacters: &escape length: 1]] &&
        TSIsPlainOrShiftedEscape(theEvent))
        return;
    [super keyDown: theEvent];
}

// Escape and Tab during composition go to the input method (TSCompletionKeys.h); any
// other key is handled by handleKeyDown:, with its commands kept even while an outer
// key is still being delivered to this view.
- (void)keyDown:(NSEvent *)theEvent
{
    // During composition, Escape and Tab with any modifier belong to the input method.
    if ([self hasMarkedText] && TSIsCompletionFamilyKey(theEvent)) {
        TSDeliverCompletionKeyToInputMethod(self, ^{ [super keyDown: theEvent]; });
        return;
    }
    TSHandleKeyOutsideComposition(self, ^{ [self handleKeyDown: theEvent]; });
}

- (void)handleKeyDown:(NSEvent *)theEvent
{
	
	// FIXME: Using static variables like this is *EVIL*
	// It will simply not work correctly when using more than one window/view (which we frequently do)!
	// TODO: Convert all of these static stack variables to member variables.
	
	// static BOOL wasCompleted = NO; // was completed on last keyDown
	// static BOOL latexSpecial = NO; // was last time LaTeX Special?  \begin{...}
	// static NSString *originalString = nil; // string before completion, starts at replaceLocation
	// static NSString *currentString = nil; // completed string
	// static NSUInteger replaceLocation = NSNotFound; // completion started here
	// static NSUInteger completionListLocation = 0; // location to start search in the list
	// static NSUInteger textLocation = NSNotFound; // location of insertion point
	BOOL foundCandidate;
	NSString *textString, *foundString, *latexString = 0;
	NSMutableString *indentString = [NSMutableString stringWithString:@""]; // Alvise Trevisan; preserve tabs code
	NSMutableString *newString;
	NSUInteger selectedLocation, currentLength;
	NSRange foundRange, searchRange, spaceRange, insRange, replaceRange;
	// Start Changed by (HS) - define ins2Range, selectlength
	NSRange ins2Range;
	NSUInteger selectlength = 0;
	NSMutableString *indentRETString = [NSMutableString stringWithString:@"\n"]; // **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
	// End Changed by (HS) - define ins2Range, selectlength,
	NSCharacterSet *charSet;
	unichar c;
    
    // The panel follows the trigger key chosen in Settings, as the source window does.
    NSString *g_commandCompletionCharTab = g_commandCompletionChar;

	
	if (TSIsCompletionTrigger(theEvent, g_commandCompletionCharTab) &&
		[SUD boolForKey: CommandCompletionAlternateMarkShortcutKey] &&
		(([theEvent modifierFlags] & NSEventModifierFlagOption) != 0))
        
    {
        [self doNextBullet:self];
        return;
    }
    
	else if (TSIsCompletionTrigger(theEvent, g_commandCompletionCharTab) &&
             [SUD boolForKey: CommandCompletionAlternateMarkShortcutKey] &&
             (([theEvent modifierFlags] & NSEventModifierFlagControl) != 0))
    {
        [self doPreviousBullet:self];
        return;
    }
    
	else if (TSIsCompletionTrigger(theEvent, g_commandCompletionCharTab) &&
             (([theEvent modifierFlags] & NSEventModifierFlagOption) == 0) &&
             ![self hasMarkedText] && g_commandCompletionList)
        
        //  if ([TSCompletionTypedKey(theEvent) isEqualToString: g_commandCompletionCharTab] && (![self hasMarkedText]) && g_commandCompletionList)
	{
        textString = [self string]; // this will change during operations (such as undo)
		selectedLocation = [self selectedRange].location;
		// check for LaTeX \begin{...}
		if (selectedLocation > 0 && [textString characterAtIndex: selectedLocation-1] == '}'
            && !latexSpecial)
		{
			charSet = [NSCharacterSet characterSetWithCharactersInString:
                       [NSString stringWithFormat: @"\n \t.,:;{}()%C", (unichar)g_texChar]]; //should be global?
			foundRange = [textString rangeOfCharacterFromSet:charSet
                                                     options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation-1)];
			if (foundRange.location != NSNotFound  &&  foundRange.location >= 6  &&
				[textString characterAtIndex: foundRange.location-6] == g_texChar  &&
				[[textString substringWithRange: NSMakeRange(foundRange.location-5, 6)]
                 isEqualToString: @"begin{"])
			{
				latexSpecial = YES;
				latexString = [textString substringWithRange:
                               NSMakeRange(foundRange.location, selectedLocation-foundRange.location)];
				
				// Alvise Trevisan; preserve tabs code (begin addition)
				NSInteger indentSpace;
				NSInteger indentTab = [self.document textViewCountTabs:self andSpaces: &indentSpace];
				NSInteger n;
				
				for (n = 0; n < indentTab; ++ n)
					[indentString appendString:@"\t"];
				for (n = 0; n < indentSpace; ++ n)
					[indentString appendString:@" "];
				// Alvise Trevisan; preserve tabs code (end addition)
				
				// if (wasCompleted)
                //[self.currentString retain]; // extend life time
			}
		}
		else
            latexSpecial = NO;
        
		// if it was completed last time, revert to the uncompleted stage
		if (wasCompleted)
		{
 			currentLength = (self.currentString)?[self.currentString length]:0;
			// make sure that it was really completed last time
			// check: insertion point, string before insertion point, undo title
			if ( selectedLocation == textLocation &&
				[textString length]>= replaceLocation+currentLength && // this shouldn't be necessary
				[[textString substringWithRange:
                  NSMakeRange(replaceLocation, currentLength)]
                 isEqualToString: self.currentString] &&
				[[[self undoManager] undoActionName] isEqualToString:
                 NSLocalizedString(@"Completion", @"Completion")])
			{
  			// revert the completion:
				// by doing this, even after showing several completion candidates
				// you can get back to the uncompleted string by one undo.
				[[self undoManager] undo];
				selectedLocation = [self selectedRange].location;
				if (selectedLocation >= replaceLocation &&
					[[textString substringWithRange:
                      NSMakeRange(replaceLocation, selectedLocation-replaceLocation)]
                     isEqualToString: self.originalString]) // still checking
				{
					// this is supposed to happen
					if (completionListLocation == NSNotFound)
					{	// this happens if last one was LaTeX Special without previous completion
						// [self.originalString release];
						// [self.currentString release];
						wasCompleted = NO;
						[self passKeyDown: theEvent];
						return; // no other completion is possible
					}
				} else { // this shouldn't happen
					[[self undoManager] redo];
					selectedLocation = [self selectedRange].location;
					// [self.originalString release];
					wasCompleted = NO;
				}
			} else { // probably there were other operations such as cut/paste/Macros which changed text
				// [self.originalString release];
				wasCompleted = NO;
			}
			// [self.currentString release];
		}
        
		if (!wasCompleted && !latexSpecial) {
			// determine the word to complete--search for word boundary
			charSet = [NSCharacterSet characterSetWithCharactersInString:
                       [NSString stringWithFormat: @"\n \t.,:;{}()%C", (unichar)g_texChar]];
			foundRange = [textString rangeOfCharacterFromSet:charSet
                                                     options:NSBackwardsSearch range:NSMakeRange(0,selectedLocation)];
			if (foundRange.location != NSNotFound) {
				if (foundRange.location + 1 == selectedLocation)
				{ [self passKeyDown: theEvent];
					return;} // no string to match
				c = [textString characterAtIndex: foundRange.location];
				if (c == g_texChar || c == '{') // special characters
					replaceLocation = foundRange.location; // include these characters for search
				else
					replaceLocation = foundRange.location + 1;
			} else {
				if (selectedLocation == 0)
				{
					[self passKeyDown: theEvent];
					return; // no string to match
				}
				replaceLocation = 0; // start from the beginning
			}
			self.originalString = [textString substringWithRange:
                                   NSMakeRange(replaceLocation, selectedLocation-replaceLocation)];
			// [self.originalString retain];
			completionListLocation = 0;
		}
        
		// try to find a completion candidate
		if (!latexSpecial) { // ordinary case -- find from the list
			while (YES) { // look for a candidate which is not equal to originalString
                // (HS) modification to reverse search 2014/05/11
                /* original code
                 if (([theEvent modifierFlags] & NSEventModifierFlagShift) && wasCompleted) {
                 // backward
                 searchRange.location = 0;
                 searchRange.length = completionListLocation-1;
                 } else {
                 // forward
                 searchRange.location = completionListLocation;
                 searchRange.length = [g_commandCompletionList length] - completionListLocation;
                 }
                 // search the string in the completion list
                 foundRange = [g_commandCompletionList rangeOfString:
                 [@"\n" stringByAppendingString: self.originalString]
                 options: (([theEvent modifierFlags] & NSEventModifierFlagShift)?NSBackwardsSearch:0)
                 range: searchRange];
                 */
                if (!([theEvent modifierFlags] & NSEventModifierFlagShift) && wasCompleted) {
					// backward
					searchRange.location = 0;
					searchRange.length = completionListLocation-1;
				} else {
					// forward
					searchRange.location = completionListLocation;
					searchRange.length = [g_commandCompletionList length] - completionListLocation;
				}
				// search the string in the completion list
				foundRange = [g_commandCompletionList rangeOfString:
                              [@"\n" stringByAppendingString: self.originalString]
                                                            options: (!(([theEvent modifierFlags] & NSEventModifierFlagShift))?NSBackwardsSearch:0)
                                                              range: searchRange];
                // End of modification to reverse search
				if (foundRange.location == NSNotFound) { // a completion candidate was not found
					foundCandidate = NO;
					break;
				} else { // found a completion candidate-- create replacement string
					foundCandidate = YES;
					// get the whole line
					foundRange.location ++; // eliminate first LF
					foundRange.length--;
					foundRange = [g_commandCompletionList lineRangeForRange: foundRange];
					foundRange.length--; // eliminate last LF
					foundString = [g_commandCompletionList substringWithRange: foundRange];
					completionListLocation = foundRange.location; // remember this location
					// check if there is ":="
					spaceRange = [foundString rangeOfString: @":="
                                                    options: 0 range: NSMakeRange(0, [foundString length])];
					if (spaceRange.location != NSNotFound) {
						spaceRange.location += 2;
						spaceRange.length = [foundString length]-spaceRange.location;
						foundString = [foundString substringWithRange: spaceRange]; //string after first space
					}
					newString = [NSMutableString stringWithString: foundString];
					// replace #RET# by linefeed -- this could be tab -> \n
					// **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
					NSInteger indentSpace;
					NSInteger indentTab = [self.document textViewCountTabs:self andSpaces: &indentSpace];
					NSInteger n;
					for (n = 0; n < indentTab; ++ n)
					    [indentRETString appendString:@"\t"];
					for (n = 0; n < indentSpace; ++ n)
					    [indentRETString appendString:@" "];
					[newString replaceOccurrencesOfString: @"#RET#" withString: indentRETString
                                                  options: 0 range: NSMakeRange(0, [newString length])];
					//[newString replaceOccurrencesOfString: @"#RET#" withString: @"\n"
					//			  options: 0 range: NSMakeRange(0, [newString length])];
					// **** 2011/03/05 preserve proper indent (HS) **** Copied from Alvise Trevisan; preserve tabs code
					// Substitute #PASTE# with the text on the clipboard
					[newString replacePasteMarkersWithClipboardText];
					// search for #INS#
					insRange = [newString rangeOfString:@"#INS#" options:0];
					// Start Changed by (HS) - find second #INS#, remove if it's there and
					// set selection length. NOTE: selectlength inited to 0 so ok if not found.
					//if (insRange.location != NSNotFound)
					//	[newString replaceCharactersInRange:insRange withString:@""];
					if (insRange.location != NSNotFound) {
						[newString replaceCharactersInRange:insRange withString:@""];
						ins2Range = [newString rangeOfString:@"#INS#" options:0];
						if (ins2Range.location != NSNotFound) {
						    [newString replaceCharactersInRange:ins2Range withString:@""];
						    selectlength = ins2Range.location - insRange.location;
						}
					}
					// End Changed by (HS) - find second #INS# if it's there and set selection length
					// Filtering for Japanese
					//if (shouldFilter == filterMacJ)//we use current encoding, so this isn't necessary
					//	newString = filterBackslashToYen(newString);
					if (![newString isEqualToString: self.originalString])
						break;		// continue search if newString is equal to self.originalString
				}
			}
		} else { // LaTeX Special -- just add \end and copy of {...}
			foundCandidate = YES;
			if (!wasCompleted) {
				self.originalString = @"" ;
				replaceLocation = selectedLocation;
				// newString = [NSMutableString stringWithFormat: @"\n%Cend%@\n",
				//					g_texChar, latexString];
				newString = [NSMutableString stringWithFormat: @"\n%@%Cend%@\n",
                             indentString, (unichar)g_texChar, latexString]; // Alvise Trevisan; preserve tabs code (revision of previous lines)
				insRange.location = 0;
				completionListLocation = NSNotFound; // just to remember that it wasn't completed
			} else {
				// reuse the current string
				// newString = [NSMutableString stringWithFormat: @"%@\n%Cend%@\n",
				//					currentString, g_texChar, latexString];
				newString = [NSMutableString stringWithFormat: @"%@\n%@%Cend%@\n",
                             self.currentString, indentString, (unichar)g_texChar, latexString];  // Alvise Trevisan; preserve tabs code (revision of previous lines)
				insRange.location = [self.currentString length];
				// [self.currentString release];
			}
		}
        
		if (foundCandidate) { // found a completion candidate
			// replace the text
			replaceRange.location = replaceLocation;
			replaceRange.length = selectedLocation-replaceLocation;
            
			[self replaceCharactersInRange:replaceRange withString: newString];
			// register undo
            
            
		//	if (self.document)
				[self /*self.document*/ registerUndoWithString:self.originalString location:replaceLocation
                                               length:[newString length]
                                                  key:NSLocalizedString(@"Completion", @"Completion")];
			//[self registerUndoWithString:self.originalString location:replaceLocation
			//		length:[newString length]
			//		key:NSLocalizedString(@"Completion", @"Completion")];
			// clean up
		//	if (self.document)
                {
				// [self.document fixColor:from :to];
				// [self.document setupTags];
			}
            
            
			self.currentString = newString;
			wasCompleted = YES;
			// flash the new string
			[self setSelectedRange: NSMakeRange(replaceLocation, [newString length])];
			[self display];
			NSDate *myDate = [NSDate date];
			while ([myDate timeIntervalSinceNow] > - 0.050) ;
			// set the insertion point
			if (insRange.location != NSNotFound) // position of #INS#
				textLocation = replaceLocation+insRange.location;
			else
				textLocation = replaceLocation+[newString length];
			// Start changed by (HS) - set selection length as well as insertion point
			// NOTE: selectlength inited to 0 so it's already correct if we get here
			//[self setSelectedRange: NSMakeRange(textLocation,0)];
			[self setSelectedRange: NSMakeRange(textLocation,selectlength)];
			[self scrollRangeToVisible: NSMakeRange(textLocation,selectlength)]; // Force into view (7/25/06) (HS)
			// End changed by (HS) - set selection length as well as insertion point
		}
		else // candidate was not found
		{
			self.originalString = self.currentString = nil;
			if (! wasCompleted)
				[self passKeyDown: theEvent];
			wasCompleted = NO;
			//NSLog(@"called super");
		}
		return;
	} else if (wasCompleted) { // we are not doing the completion
		// [self.originalString release];
		// [self.currentString release];
		self.originalString = self.currentString = nil;
		wasCompleted = NO;
		// return; //Herb Suggested Error Here		
	}
    
	[self passKeyDown: theEvent];
}


- (void) doNextBullet: (id)sender // modified by (HS)
{
    NSRange tempRange, forwardRange, markerRange, commentRange;
    NSString *text;
    
    text = [self string];
    tempRange = [self selectedRange];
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
        [self setSelectedRange:markerRange];
        [self scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) doPreviousBullet: (id)sender // modified by (HS)
{
    NSRange tempRange, backwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [self string];
    tempRange = [self selectedRange];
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
        [self setSelectedRange:markerRange];
        [self scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

// As -[TSDocument replaceMarkTextInRange:withString:actionName:]: the marks change the text as typing does, so that Undo puts it back.
- (BOOL)replaceMarkTextInRange:(NSRange)range withString:(NSString *)string actionName:(NSString *)actionName
{
    if (![self shouldChangeTextInRange:range replacementString:string])
        return NO;
    [self replaceCharactersInRange:range withString:string];
    [self didChangeText];
    [[self undoManager] setActionName:actionName];
    return YES;
}

- (void) doNextBulletAndDelete: (id)sender // modified by (HS)
{
    NSRange tempRange, forwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [self string];
    tempRange = [self selectedRange];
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
        [self setSelectedRange:markerRange];
        [self scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) doPreviousBulletAndDelete: (id)sender // modified by (HS)
{
    NSRange tempRange, backwardRange, markerRange, commentRange;
    NSString *text;
	
    text = [self string];
    tempRange = [self selectedRange];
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
        [self setSelectedRange:markerRange];
        [self scrollRangeToVisible:markerRange];
    }
    else NSBeep();
    //NSLog(@"Next • hit");
}

- (void) placeBullet: (id)sender // modified by (HS) to be a simple insertion (replacing the selection)
{
    NSRange		myRange;
    
    //  text = [self string];
    myRange = [self selectedRange];
    if (![self replaceMarkTextInRange:myRange withString:placeholderString actionName:NSLocalizedString(@"Insert Mark", @"Edit › Mark")]) //" •\n" puts • on previous line
        return;
    myRange.location += [placeholderString length];//= end+2;//start puts • on previous line
    myRange.length = 0;
    [self setSelectedRange: myRange];
    //NSLog(@"Place • hit");
}

// As -[TSDocument placeComment:]: •‹› or •‹selection›, undoable.
- (void) placeComment: (id)sender
{
    NSRange selection = [self selectedRange];
    NSString *note = [[self string] substringWithRange:selection];
    NSString *mark = [NSString stringWithFormat:@"%@%@%@", startcommentString, note, endcommentString];
    if (![self shouldChangeTextInRange:selection replacementString:mark])
        return;
    [self replaceCharactersInRange:selection withString:mark];
    [self didChangeText];
    [[self undoManager] setActionName:NSLocalizedString(@"Insert Mark with Note", @"Edit › Mark")];
    NSUInteger caret = note.length ? selection.location + mark.length : selection.location + startcommentString.length;
    [self setSelectedRange:NSMakeRange(caret, 0)];
}

// end BULLET (H. Neary) (modified by (HS))


 
#pragma mark ========Copy with Style==========

// The four commands of Edit › Copy with Style; the document finds the colors (TSStyledCopy).
- (void)copyWithStyleForAction:(SEL)action
{
	BOOL dark = NO, withBackground = NO;
	if (!TSStyledCopyAction(action, &dark, &withBackground) || !TSStyledCopyCanCopy(self) ||
		![self.document copyStyledSelectionOfTextView:self darkTheme:dark withBackground:withBackground])
		NSBeep();
}

- (IBAction)copyWithLightTheme:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithLightThemeAndBackground:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithDarkTheme:(id)sender { [self copyWithStyleForAction:_cmd]; }
- (IBAction)copyWithDarkThemeAndBackground:(id)sender { [self copyWithStyleForAction:_cmd]; }

@end

