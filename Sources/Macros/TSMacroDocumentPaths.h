// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The document an AppleScript macro works on (#FILEPATH#, #PDFPATH#, #DOCUMENTNAME# and the other paths): that of
// the main window, a source window, the single window or a Preview window. While a window without a document is main,
// as the Macro Editor is when Run Script runs a macro, the document of the frontmost window that has one: the one
// that was main just before. Nil when no window has a document.
FOUNDATION_EXPORT NSDocument *_Nullable TSMacroDocumentForWindows(NSWindow *_Nullable mainWindow, NSArray<NSWindow *> *orderedWindows);

// The macro with the paths and the name of the document put in place of #FILEPATH#, #PDFPATH#, #DVIPATH#, #PSPATH#,
// #LOGPATH#, #AUXPATH#, #INDPATH#, #BBLPATH#, #HTMLPATH#, #NAMEPATH#, #TEXPATH#, #DOCUMENTNAME# and #FOLDERPATH#,
// each in quotes. Without a document, as the Macros menu has always done: an empty path and its derivatives.
FOUNDATION_EXPORT NSString *TSMacroExpandDocumentPlaceholders(NSString *macro, NSString *_Nullable filePath, NSString *_Nullable displayName);

NS_ASSUME_NONNULL_END
