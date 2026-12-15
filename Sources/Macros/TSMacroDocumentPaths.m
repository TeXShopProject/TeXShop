// SPDX-License-Identifier: GPL-2.0-or-later
#import "TSMacroDocumentPaths.h"

// The document of a source window, the single window, a Preview window or an HTML preview window, which answer -document with theirs; none
// for any other window, a console among them, though it answers -document with the document it typesets.
static NSDocument *_Nullable TSMacroDocumentOfWindow(NSWindow *_Nullable window)
{
    if (window == nil)
        return nil;
    BOOL documentWindow = NO;
    for (NSString *name in @[@"TSTextEditorWindow", @"TSFullSplitWindow", @"TSPreviewWindow", @"TSHTMLWindow"]) {
        Class kind = NSClassFromString(name);
        if (kind != Nil && [window isKindOfClass:kind])
            documentWindow = YES;
    }
    if (!documentWindow || ![window respondsToSelector:@selector(document)])
        return nil;
    id document = [(id)window document];
    return [document isKindOfClass:NSDocument.class] ? (NSDocument *)document : nil;
}

NSDocument *_Nullable TSMacroDocumentForWindows(NSWindow *_Nullable mainWindow, NSArray<NSWindow *> *orderedWindows)
{
    NSDocument *document = TSMacroDocumentOfWindow(mainWindow);
    if (document != nil)
        return document;
    for (NSWindow *window in orderedWindows) {
        document = TSMacroDocumentOfWindow(window);
        if (document != nil)
            return document;
    }
    return nil;
}

NSString *TSMacroExpandDocumentPlaceholders(NSString *macro, NSString *_Nullable filePath, NSString *_Nullable displayName)
{
    NSMutableString *string = [macro mutableCopy];
    void (^replace)(NSString *, NSString *) = ^(NSString *placeholder, NSString *value) {
        [string replaceOccurrencesOfString:placeholder withString:[NSString stringWithFormat:@"\"%@\"", value]
                                   options:0 range:NSMakeRange(0, string.length)];
    };
    NSString *path = filePath ?: @"";
    replace(@"#FILEPATH#", path);
    NSString *base = path.stringByDeletingPathExtension;
    NSString *folder = [base.stringByDeletingLastPathComponent stringByAppendingString:@"/"];
    // In the order the Macros menu has always replaced them.
    for (NSString *extension in @[@"PDF", @"DVI", @"PS", @"LOG", @"AUX", @"IND", @"BBL", @"HTML"])
        replace([NSString stringWithFormat:@"#%@PATH#", extension], [base stringByAppendingFormat:@".%@", extension.lowercaseString]);
    replace(@"#NAMEPATH#", base);
    replace(@"#TEXPATH#", [base stringByAppendingString:@".tex"]);
    replace(@"#DOCUMENTNAME#", displayName ?: @"(null)");
    replace(@"#FOLDERPATH#", folder);
    return string;
}
