// The external editors that the preview can send a line to (the hidden settings TextMateSync and
// OtherEditorSync): which program is started, and with which arguments. Foundation only.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSExternalEditorKind) {
    TSExternalEditorTextMate,   // mate --line <line> <file>
    TSExternalEditorOther,      // othereditor <line> <file>
};

NSString *TSExternalEditorName(TSExternalEditorKind kind);

// The program to start: for othereditor, ~/Library/TeXShop/bin/othereditor of the given home first; then
// the absolute folders of the PATH. Only a file that can run counts. nil when there is none.
NSString *_Nullable TSExternalEditorProgram(TSExternalEditorKind kind, NSString *home, NSString *_Nullable path);

NSArray<NSString *> *TSExternalEditorArguments(TSExternalEditorKind kind, NSInteger line, NSString *file);

NS_ASSUME_NONNULL_END
