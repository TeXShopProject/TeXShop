/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2014 Richard Koch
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
 * $Id: TSDocument-Jobs.m 254 2014-06-28 21:09:25Z fingolfin $
 *
 */


#import "TSDocument.h"
#import "globals.h"
#import "TSColorSupport.h"
#import "TSThemeSystemColor.h"
#import "TSSyntaxColorScheme.h"
#import "TSThemeAlpha.h"
#import "MyPDFKitView.h"
#import "TSPreviewSplitDivider.h"
#import "TSLayoutManager.h"
#import "ScrapTextView.h"


@implementation TSDocument (Color)

- (void) applySourceSelectionColorToTextView: (NSTextView *)aTextView
{
    // The underline of a reverse sync mark does not stay on the selection.
    NSDictionary *selected = aTextView.selectedTextAttributes;
    if (selected[NSUnderlineStyleAttributeName] != nil || selected[NSUnderlineColorAttributeName] != nil) {
        NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary: selected];
        [attributes removeObjectsForKeys: @[NSUnderlineStyleAttributeName, NSUnderlineColorAttributeName]];
        aTextView.selectedTextAttributes = attributes;
    }
    TSThemeSetSelectionColor(aTextView, self.sourceSelectionColor);
}

- (void) applyReverseSyncColorToTextView: (NSTextView *)aTextView
{
    NSColor *color = self.reverseSyncColor;
    if (aTextView == nil || color == nil)
        return;
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary: aTextView.selectedTextAttributes ?: @{}];
    attributes[NSBackgroundColorAttributeName] = color;
    // The text on the mark is drawn in one color that reads there, as the system's selection draws its text; the
    // text color of the selection of the former theme does not stay.
    NSColor *textColor = self.reverseSyncTextColor;
    if (textColor != nil)
        attributes[NSForegroundColorAttributeName] = textColor;
    else
        [attributes removeObjectForKey: NSForegroundColorAttributeName];
    // A mark of nearly the color of the background, or of the highlight of the active line it is on, is underlined in
    // that color, so that it shows whatever the colors of the text it covers are. (-applySourceSelectionColorToTextView:
    // takes it off again.)
    if (self.reverseSyncNearBackground || (self.reverseSyncNearActiveLine && self.syntaxcolorEntry && !self.blockCursor)) {
        attributes[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleThick);
        attributes[NSUnderlineColorAttributeName] = textColor ?: NSColor.textColor;
    }
    // FIXME: use temporary attributes instead of abusing the text selection
    aTextView.selectedTextAttributes = attributes;
}

- (void) applyPreviewColorsFromDictionary: (NSDictionary *)colorDictionary dark: (BOOL)withDarkColors
{
    // A color the theme does not have is the one Settings shows for it; one it has keeps its opacity.
    TSColorSupport *colors = [TSColorSupport sharedInstance];
    NSColor *foreground = [colors colorForKey: @"ImageForeground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    // The text of copied images is never drawn invisible, as it would be with a fully transparent color.
    if (foreground != nil && foreground.alphaComponent == 0)
        foreground = [foreground colorWithAlphaComponent: 1];
    self.imageForegroundColor = foreground;
    self.imageBackgroundColor = [colors colorForKey: @"ImageBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    self.previewDirectSyncColor = [colors colorForKey: @"PreviewDirectSync" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    [self.myPDFKitView setNeedsDisplay: YES];
    [self.myPDFKitView2 setNeedsDisplay: YES];
}

- (void) previewDidChangeEffectiveAppearance
{
    // A document with its source follows the appearance there (-[TSTextView viewDidChangeEffectiveAppearance]).
    if (! skipTextWindow)
        return;
    // The hidden source window may not have the new appearance yet, and the Preview may keep one of its own (full
    // screen): the light or dark colors are those of the application, which the source follows (-sourceIsDark).
    BOOL dark = [NSApp.effectiveAppearance.name isEqualToString: NSAppearanceNameDarkAqua];
    [self applyPreviewColorsFromDictionary: [self themeColorsForDark: dark] dark: dark];
}

- (void) applyInvisibleCharacterColor
{
    NSColor *color = self.invisibleCharacterColor;
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    if (textView1) [views addObject: textView1];
    if (textView2) [views addObject: textView2];
    if (scrapTextView) [views addObject: scrapTextView];
    for (NSTextView *view in views) {
        TSLayoutManager *layoutManager = (TSLayoutManager *)view.layoutManager;
        if (![layoutManager isKindOfClass: TSLayoutManager.class])
            continue;
        NSColor *shown = layoutManager.invisibleCharacterColor;
        if (shown == color || [shown isEqual: color])
            continue;
        layoutManager.invisibleCharacterColor = color;
        view.needsDisplay = YES;
    }
}

- (void) endReverseSyncSelection
{
    // The view marked, or, if it has gone (its part of a split closed), the one in use.
    NSTextView *marked = self.reverseSyncTextView ?: [self textView];
    [self setTextSelectionYellow: NO];
    [self applySourceSelectionColorToTextView: marked];
}

// The highlight of the active line was turned on or off, or the block cursor, which takes its place: a mark showing
// gets or loses its underline.
- (void) refreshReverseSyncMark
{
    NSTextView *marked = self.reverseSyncTextView;
    if (![self textSelectionYellow] || marked == nil)
        return;
    [self applySourceSelectionColorToTextView: marked];
    [self applyReverseSyncColorToTextView: marked];
}

// The reverse sync has made its selection (-setTextSelectionYellow: asks on the next turn of the run loop): the mark is
// on it from now on. A selection of more than one range is none of the sync's.
- (void) settleReverseSyncRange
{
    NSTextView *marked = self.reverseSyncTextView;
    if (![self textSelectionYellow] || marked == nil || self.reverseSyncRange.location != NSNotFound)
        return;
    NSArray<NSValue *> *ranges = marked.selectedRanges;
    if (ranges.count == 1)
        self.reverseSyncRange = ranges.firstObject.rangeValue;
    else
        [self endReverseSyncSelection];
}

// The selection of a part of the source changed. Once the sync's own selection is settled, any other one in the part
// marked (Select All from the menu, or all the matches of a search, which no click or key in the source ends the mark
// for) ends the mark, as a click or key does.
- (void) reverseSyncSelectionDidChangeIn: (NSTextView *)aTextView
{
    if (![self textSelectionYellow] || aTextView == nil || aTextView != self.reverseSyncTextView
        || self.reverseSyncRange.location == NSNotFound)
        return;
    NSArray<NSValue *> *ranges = aTextView.selectedRanges;
    if (ranges.count != 1 || !NSEqualRanges(ranges.firstObject.rangeValue, self.reverseSyncRange))
        [self endReverseSyncSelection];
}

// The reverse sync found a line but no text on it to select. The source may have lost the line since the typesetting:
// then nothing is marked, and the selection stays as it was.
- (void) reverseSyncToLine: (NSInteger)line
{
    if ([self lineRange: line].length == 0) {
        [self endReverseSyncSelection];
        return;
    }
    [self toLine: line];
}

- (void)changeColors: (BOOL)toDark;
{
    [self changeColorsUsingDictionary: [self themeColorsForDark: toDark]];
}


- (void) changeColorsUsingDictionary: (NSDictionary *)colorDictionary
{
    NSColor *myBackgroundColor;
    NSColor *myTextColor;
    NSColor *myColor;
    BOOL    withDarkColors;
    
#ifdef MOJAVEORHIGHER
    if ((atLeastMojave) && (textWindow.effectiveAppearance.name == NSAppearanceNameDarkAqua))
        withDarkColors = YES;
    else
#endif
        withDarkColors = NO;
    
    /*
     flashColor = [colorSupport colorAndAlphaFromDictionary:EditingColors andKey: @"EditorFlash"];
     if (flashColor != nil)
     EditorFlashColorWell.color = flashColor;
     else if (withDarkColors)
     EditorFlashColorWell.color = [NSColor colorWithDeviceRed:0.00 green:0.20 blue:0.20 alpha:1.00];
     else
     EditorFlashColorWell.color = [NSColor colorWithDeviceRed:1 green:0.95 blue:1 alpha:1];
     */
    
    
    // EDITOR
    // A color the theme does not have is the built-in one of the mode (TSColorSupport), never nil.
    
    [self.myPDFKitView updatePreviewPaperColor];
    [self.myPDFKitView2 updatePreviewPaperColor];
    
    myBackgroundColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    myTextColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorText" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    
    // [textView1 setTextColor: myTextColor];
    // [textView2 setTextColor: myTextColor];
    [textView1 setBackgroundColor: myBackgroundColor];
    [textView2 setBackgroundColor: myBackgroundColor];
    self.sourceThemeBackgroundColor = myBackgroundColor;
    [NSNotificationCenter.defaultCenter postNotificationName:TSSplitDividerColorsDidChangeNotification object:self];
    
    /*
     NSParagraphStyle         *    paraStyle            = [NSParagraphStyle defaultParagraphStyle];
     NSMutableParagraphStyle    *    newStyle            = [paraStyle mutableCopy] ;
     
     NSMutableDictionary *theTypingAttributes = [[NSMutableDictionary alloc] initWithCapacity:1] ;
     [theTypingAttributes setObject:newStyle forKey:NSParagraphStyleAttributeName];
     [textView1 setTypingAttributes:theTypingAttributes];
     
     NSMutableDictionary *theTypingAttributes2 = [[NSMutableDictionary alloc] initWithCapacity:1];
     [theTypingAttributes2 setObject:newStyle forKey:NSParagraphStyleAttributeName];
     [textView2 setTypingAttributes:theTypingAttributes2];
     
     [textView1 setFontSafely:font];
     [textView1 setDefaultParagraphStyle: newStyle];
     [textView2 setFontSafely:font];
     [textView2 setDefaultParagraphStyle: newStyle];
     */
    
    
    [textView1 setTextColor: myTextColor];
    [textView2 setTextColor: myTextColor];
    
    
    // LOG WINDOW
    
    myBackgroundColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"LogBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    myTextColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"LogText" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    
    [self.logTextView setTextColor: myTextColor];
    [self.logTextView setBackgroundColor: myBackgroundColor];
    
    // CONSOLE WINDOW
    
    myBackgroundColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"ConsoleBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    myTextColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"ConsoleText" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    
    [outputText setTextColor: myTextColor];
    [outputText setBackgroundColor: myBackgroundColor];
    
    
    // SYNTAX COLORS
    TSSyntaxColorScheme *scheme = [[TSSyntaxColorScheme alloc] initWithTheme:colorDictionary dark:withDarkColors];
    self.syntaxColorScheme = scheme;
    self.commentColorAttribute = [scheme attributesForRole:TSSyntaxRoleComment];
    self.commandColorAttribute = [scheme attributesForRole:TSSyntaxRoleCommand];
    self.markerColorAttribute = [scheme attributesForRole:TSSyntaxRoleMarker];
    self.markerColorParenAttribute = [scheme attributesForRole:TSSyntaxRoleBracketParen];
    self.markerColorCurlyAttribute = [scheme attributesForRole:TSSyntaxRoleBracketCurly];
    self.markerColorSquareAttribute = [scheme attributesForRole:TSSyntaxRoleBracketSquare];
    self.indexColorAttribute = [scheme attributesForRole:TSSyntaxRoleIndex];
    self.footnoteColorAttribute = [scheme attributesForRole:TSSyntaxRoleFootnote];
    // Without fullwidth colors, fullwidth characters are colored like other text.
    NSDictionary *fullwidthAttributes = [scheme attributesForRole:TSSyntaxRoleFullwidthSymbol];
    self.fullwidthSymbolColorAttribute = fullwidthAttributes.count ? fullwidthAttributes : nil;
    self.explColorAttribute1 = [scheme attributesForRole:TSSyntaxRoleExplVariable];
    self.explColorAttribute2 = [scheme attributesForRole:TSSyntaxRoleExplFunction];
    self.explColorAttribute3 = [scheme attributesForRole:TSSyntaxRoleExplIntenseVariable];
    self.explColorAttribute4 = [scheme attributesForRole:TSSyntaxRoleExplIntenseFunction];
    self.explColorAttribute5 = [scheme attributesForRole:TSSyntaxRoleExplMessage];
    self.explColorAttribute6 = [scheme attributesForRole:TSSyntaxRoleExplKey];
    self.explColorAttribute7 = [scheme attributesForRole:TSSyntaxRoleExplKeyArgument];
    self.commentXMLColorAttribute = [scheme attributesForRole:TSSyntaxRoleXMLComment];
    self.tagXMLColorAttribute = [scheme attributesForRole:TSSyntaxRoleXMLTag];
    self.specialXMLColorAttribute = [scheme attributesForRole:TSSyntaxRoleXMLSpecial];
    self.parameterXMLColorAttribute = [scheme attributesForRole:TSSyntaxRoleXMLParameter];
    self.valueXMLColorAttribute = [scheme attributesForRole:TSSyntaxRoleXMLValue];
    self.EntryColorAttribute = scheme.activeLineAttributes;
    
    myColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorReverseSync" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    self.reverseSyncColor = myColor;
    // The text on the mark: black or white, whichever reads on it (WCAG contrast 4.5; one of them always does), as the
    // text of the system's selection is black or white. When both read, the one farther from the theme's text color, so
    // that the text marked differs from the text around it even on a mark of the color of the background. The colors
    // of the text would not do: a theme may lack the mark and get the built-in one, or have a mark of the color of its
    // background or of one of its syntax colors.
    CGFloat (^luminance)(NSColor *) = ^CGFloat(NSColor *color) {
        NSColor *rgb = [color colorUsingColorSpace: NSColorSpace.sRGBColorSpace];
        if (rgb == nil)
            return 0;
        CGFloat c[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
        for (int i = 0; i < 3; i++)
            c[i] = c[i] <= 0.03928 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
    };
    CGFloat ofMark = luminance(myColor);
    CGFloat ofText = luminance([[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorText" fromDictionary: colorDictionary isWindowDark: withDarkColors]);
    // A mark that hardly differs from the background (CIE76 difference under 20; the bundled themes' marks differ by
    // more than 30), or from the highlight of the active line, is underlined too: on it, neither the text color chosen
    // below nor the theme's colors of the text always show where the sync went.
    void (^lab)(NSColor *, CGFloat *) = ^(NSColor *color, CGFloat *out) {
        NSColor *rgb = [color colorUsingColorSpace: NSColorSpace.sRGBColorSpace];
        CGFloat c[3] = {rgb.redComponent, rgb.greenComponent, rgb.blueComponent};
        for (int i = 0; i < 3; i++)
            c[i] = c[i] <= 0.04045 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
        CGFloat xyz[3] = {(0.4124 * c[0] + 0.3576 * c[1] + 0.1805 * c[2]) / 0.95047, 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2],
                          (0.0193 * c[0] + 0.1192 * c[1] + 0.9505 * c[2]) / 1.08883};
        for (int i = 0; i < 3; i++)
            xyz[i] = xyz[i] > 0.008856 ? cbrt(xyz[i]) : 7.787 * xyz[i] + 16.0 / 116;
        out[0] = 116 * xyz[1] - 16; out[1] = 500 * (xyz[0] - xyz[1]); out[2] = 200 * (xyz[1] - xyz[2]);
    };
    BOOL (^near)(NSColor *, NSColor *) = ^BOOL(NSColor *one, NSColor *other) {
        if ([one colorUsingColorSpace: NSColorSpace.sRGBColorSpace] == nil || [other colorUsingColorSpace: NSColorSpace.sRGBColorSpace] == nil)
            return NO;
        CGFloat a[3], b[3];
        lab(one, a);
        lab(other, b);
        return sqrt(pow(a[0] - b[0], 2) + pow(a[1] - b[1], 2) + pow(a[2] - b[2], 2)) < 20;
    };
    NSColor *background = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorBackground" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    self.reverseSyncNearBackground = near(myColor, background);
    self.reverseSyncNearActiveLine = near(myColor, self.EntryColorAttribute[NSBackgroundColorAttributeName]);
    BOOL blackReads = (ofMark + 0.05) / 0.05 >= 4.5, whiteReads = 1.05 / (ofMark + 0.05) >= 4.5;
    if (blackReads && whiteReads)
        self.reverseSyncTextColor = (ofText + 0.05) / 0.05 >= 1.05 / (ofText + 0.05) ? NSColor.blackColor : NSColor.whiteColor;
    else
        self.reverseSyncTextColor = (ofMark + 0.05) / 0.05 >= 1.05 / (ofMark + 0.05) ? NSColor.blackColor : NSColor.whiteColor;
    
    myColor = [[TSColorSupport sharedInstance] insertionPointColorFromDictionary: colorDictionary isWindowDark: withDarkColors];
    [textView1 setInsertionPointColor: myColor];
    [textView2 setInsertionPointColor: myColor];
    
    // The selection; a view the reverse sync has marked keeps its mark until the next click or key, in the color the
    // theme gives the mark now.
    self.sourceSelectionColor = [[TSColorSupport sharedInstance] selectionColorFromDictionary: colorDictionary isWindowDark: withDarkColors];
    NSMutableArray<NSTextView *> *views = [NSMutableArray array];
    if (textView1) [views addObject: textView1];
    if (textView2) [views addObject: textView2];
    for (NSTextView *view in views) {
        [self applySourceSelectionColorToTextView: view];
        if ([self textSelectionYellow] && view == self.reverseSyncTextView)
            [self applyReverseSyncColorToTextView: view];
    }
    
    myColor = [[TSColorSupport sharedInstance] opaqueColorForKey: @"EditorInvisibleChar" fromDictionary: colorDictionary isWindowDark: withDarkColors];
    self.invisibleCharacterColor = myColor;
    [self applyInvisibleCharacterColor];
    
    self.pdfKitWindow.alphaValue = TSThemeWindowAlpha(colorDictionary, TSThemePreviewAlphaKey);
    textWindow.alphaValue = TSThemeWindowAlpha(colorDictionary, TSThemeSourceAlphaKey);
    fullSplitWindow.alphaValue = TSThemeWindowAlpha(colorDictionary, TSThemeSourceAlphaKey);
    outputWindow.alphaValue = TSThemeWindowAlpha(colorDictionary, TSThemeConsoleAlphaKey);
    
    [self applyPreviewColorsFromDictionary: colorDictionary dark: withDarkColors];

    // update console and log
    [outputWindow display];
    [self.logWindow display];
    
    [self colorizeVisibleAreaInTextView:textView1];
    [self colorizeVisibleAreaInTextView:textView2];
    [self colorizeExperimentSource];
    
}

- (void) changeColorsFromNotification:(NSNotification *)notification
{
    NSDictionary *colorDictionary;
    
    colorDictionary = notification.userInfo;
    
    // A theme of this document's own (Source › Theme) is read again, as Settings may have changed it.
    NSDictionary *ownTheme = [self reloadWindowTheme];
    if (ownTheme != nil)
        colorDictionary = ownTheme;
    
    // next code is case when color change didn't really come from a notification
    
    if (colorDictionary == nil)
    {
        colorDictionary = liteColors;
#ifdef MOJAVEORHIGHER
       if (atLeastMojave)
       {
        if (textView1.effectiveAppearance.name == NSAppearanceNameDarkAqua)
            colorDictionary = darkColors;
       }
#endif
    }
    
    [self changeColorsUsingDictionary: colorDictionary];
    
}


@end
