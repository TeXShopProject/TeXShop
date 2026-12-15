// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// The document an AppleScript macro works on (#FILEPATH#, #PDFPATH#, #DOCUMENTNAME# and the other paths): that of
// the main window when it is a source window, the single window or a Preview window. While another window is main
// (the Macro Editor when Run Script runs a macro there, a console), the document of the frontmost window of these
// kinds: the one that was main just before. Nil when there is none.
FOUNDATION_EXPORT NSDocument *_Nullable TSMacroDocumentForWindows(NSWindow *_Nullable mainWindow, NSArray<NSWindow *> *orderedWindows);

// The macro with the paths and the name of the document put in place of #FILEPATH#, #PDFPATH#, #DVIPATH#, #PSPATH#,
// #LOGPATH#, #AUXPATH#, #INDPATH#, #BBLPATH#, #HTMLPATH#, #NAMEPATH#, #TEXPATH#, #DOCUMENTNAME# and #FOLDERPATH#,
// each in quotes. Without a document, as the Macros menu has always done: an empty path and its derivatives.
FOUNDATION_EXPORT NSString *TSMacroExpandDocumentPlaceholders(NSString *macro, NSString *_Nullable filePath, NSString *_Nullable displayName);

NS_ASSUME_NONNULL_END
