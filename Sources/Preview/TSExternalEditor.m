#import "TSExternalEditor.h"
#import "TSSearchPath.h"

NSString *TSExternalEditorName(TSExternalEditorKind kind)
{
    return (kind == TSExternalEditorTextMate) ? @"mate" : @"othereditor";
}

NSString *_Nullable TSExternalEditorProgram(TSExternalEditorKind kind, NSString *home, NSString *_Nullable path)
{
    NSString *name = TSExternalEditorName(kind);
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    if (kind == TSExternalEditorOther)
        [folders addObject:[home stringByAppendingPathComponent:@"Library/TeXShop/bin"]];
    [folders addObjectsFromArray:TSSearchPathFolders(path)];
    return TSFindProgram(name, folders, YES);
}

NSArray<NSString *> *TSExternalEditorArguments(TSExternalEditorKind kind, NSInteger line, NSString *file)
{
    NSString *number = [NSString stringWithFormat:@"%ld", (long)line];
    if (kind == TSExternalEditorTextMate)
        return @[@"--line", number, file];
    return @[number, file];
}
