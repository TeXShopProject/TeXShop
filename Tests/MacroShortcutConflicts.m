#import "TestAppKitIsolation.h"
// Production methods with memory-only defaults, temporary files and invisible UI doubles.
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "TSKeyboardShortcuts.m"
#import "TSMacroEditor.h"
#import "TSMacroMenuController.h"
#import "TSMacroOutlineController.h"
typedef enum { kNoFilterMode = 0, kMacJapaneseFilterMode = 1 } TSFilterMode;
static TSFilterMode savedFilter = kNoFilterMode;
NSMutableString *filterYenToBackslash(NSString *aString) { return [aString mutableCopy]; }
#define REQUIRE(...) do { if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while (0)
#import <objc/runtime.h>
static NSEvent *(^eventMonitor)(NSEvent *);
static NSWindow *modalTestWindow;
static NSModalResponse modalAnswer, expectedEscape = NSAlertFirstButtonReturn;
static BOOL monitorRemoved;
static id AddMonitor(id self, SEL cmd, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) { eventMonitor=[handler copy]; return @"test"; }
static void RemoveMonitor(id self, SEL cmd, id token) { monitorRemoved=YES; eventMonitor=nil; }
static NSWindow *ModalWindow(id self, SEL cmd) { return modalTestWindow; }
static void StopModal(id self, SEL cmd, NSModalResponse answer) { modalAnswer=answer; }
@interface InvisibleAlert : NSAlert
@end
@implementation InvisibleAlert
- (NSModalResponse)runModal {
    modalTestWindow=self.window;
    NSEvent *other=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"x" charactersIgnoringModifiers:@"x" isARepeat:NO keyCode:7];
    REQUIRE(eventMonitor(other)==other);
    NSEvent *escape=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\e" charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53];
    REQUIRE(!eventMonitor(escape) && modalAnswer==expectedEscape);
    return modalAnswer;
}
@end
static void CheckEscape(void) {
    Method methods[]={class_getClassMethod(NSEvent.class,@selector(addLocalMonitorForEventsMatchingMask:handler:)),class_getClassMethod(NSEvent.class,@selector(removeMonitor:)),class_getInstanceMethod(NSApplication.class,@selector(modalWindow)),class_getInstanceMethod(NSApplication.class,@selector(stopModalWithCode:))};
    IMP replacements[]={(IMP)AddMonitor,(IMP)RemoveMonitor,(IMP)ModalWindow,(IMP)StopModal}, originals[4];
    for(int i=0;i<4;i++) originals[i]=method_setImplementation(methods[i],replacements[i]);
    InvisibleAlert *alert=[InvisibleAlert new]; [alert addButtonWithTitle:@"Return to Editing"]; [alert addButtonWithTitle:@"Save Anyway"]; [alert addButtonWithTitle:@"Remove Keys"];
    REQUIRE([alert.buttons[0].keyEquivalent isEqual:@"\r"]);
    REQUIRE(TSRunShortcutAlert(alert)==NSAlertFirstButtonReturn && monitorRemoved);
    // With a button whose key equivalent is Escape (Cancel on the leading side), Escape presses that button.
    InvisibleAlert *withCancel=[InvisibleAlert new]; [withCancel addButtonWithTitle:@"OK"]; [withCancel addButtonWithTitle:@"Cancel"].keyEquivalent=@"\e";
    REQUIRE(TSShortcutAlertEscapeResponse(withCancel)==NSAlertSecondButtonReturn && TSShortcutAlertEscapeResponse(alert)==NSAlertFirstButtonReturn);
    // Through the event monitor of TSRunShortcutAlert, too: Escape stops the alert with Cancel's answer.
    monitorRemoved=NO; modalAnswer=0; expectedEscape=NSAlertSecondButtonReturn;
    REQUIRE(TSRunShortcutAlert(withCancel)==NSAlertSecondButtonReturn && monitorRemoved);
    expectedEscape=NSAlertFirstButtonReturn;
    for(int i=0;i<4;i++) method_setImplementation(methods[i],originals[i]);
    modalTestWindow=nil;
    puts("PASS: Return is safe; Escape returns to editing and removes the temporary event monitor");
}
@interface MemoryDefaults : NSObject
@property NSMutableDictionary *values;
@end
@implementation MemoryDefaults
- (instancetype)init { if ((self=[super init])) _values=[NSMutableDictionary dictionary]; return self; }
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (void)setObject:(id)value forKey:(NSString *)key { self.values[key]=value; }
- (void)removeObjectForKey:(NSString *)key { [self.values removeObjectForKey:key]; }
@end
static int reloads, writeAlerts;

@implementation TSMacroMenuController
+ (id)sharedInstance { static id instance; if (!instance) instance=[self new]; return instance; }
- (void)reloadMacros:(id)sender { reloads++; [self setupMainMacroMenu]; }
- (void)doMacro:(id)sender {}

- (void)doNothing:(id)sender {}
#include "MacroMenuProduction.inc"
@end
#include "MacroKeyProduction.inc"
static NSString *MacrosPath;
static int g_macroType;
enum { TexEngine, LatexEngine, BibtexEngine, IndexEngine, MetapostEngine };
static NSInteger TestWriteAlert(NSString *title, NSString *format, ...) { writeAlerts++; return 0; }
static void (^sheetCompletion)(NSModalResponse);
static int sheetStarts, sheetDismissals;
static NSModalResponse sheetRunModal = NSAlertFirstButtonReturn;
static NSString *sheetMessage;
static NSArray *sheetButtonTitles, *sheetButtonKeys;
static BOOL sheetAnyDestructive;
@interface InvisibleSheetWindow : NSWindow @end
@implementation InvisibleSheetWindow
- (void)orderOut:(id)sender { sheetDismissals++; }
@end
static void CaptureSheet(id self, SEL cmd, NSWindow *window, void (^handler)(NSModalResponse)) { sheetStarts++; sheetCompletion=[handler copy]; }

@interface TestSheetAlert : NSAlert
@end
@implementation TestSheetAlert
- (NSModalResponse)runModal {
    sheetMessage=[self.messageText copy];
    NSMutableArray *titles=[NSMutableArray array];
    NSMutableArray *keys=[NSMutableArray array];
    sheetAnyDestructive=NO;
    for (NSButton *button in self.buttons) { [titles addObject:button.title]; [keys addObject:button.keyEquivalent]; sheetAnyDestructive|=button.hasDestructiveAction; }
    sheetButtonTitles=[titles copy];
    sheetButtonKeys=[keys copy];
    return sheetRunModal;
}
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))handler { CaptureSheet(self,_cmd,window,handler); }
- (NSWindow *)window { static NSWindow *w; if (!w) w=[InvisibleSheetWindow new]; return w; }
@end
#define NSAlert TestSheetAlert
#define NSRunAlertPanel TestWriteAlert
@implementation TSMacroEditor
#include "MacroEditorProduction.inc"
@end
#undef NSRunAlertPanel
#undef NSAlert
@interface TestOutline : NSObject
@property TSMacroTreeNode *rootOfTree;
@property NSArray *selection;
@end
@implementation TestOutline
- (void)expandItem:(id)item {}
- (void)reloadData {}
- (NSInteger)numberOfRows { return 0; }
- (NSInteger)numberOfColumns { return 2; }
- (void)reloadDataForRowIndexes:(NSIndexSet *)rows columnIndexes:(NSIndexSet *)columns {}
- (void)selectItems:(NSArray *)items byExtendingSelection:(BOOL)extend { self.selection=items; }
@end
@interface TestWindow : NSObject
@property int closes;
@property int commits;
@property BOOL rejectCommit;
@property NSWindow *attachedSheet;
@end
@implementation TestWindow
- (BOOL)makeFirstResponder:(id)item { self.commits++; return !self.rejectCommit; }
- (void)close { self.closes++; }

@end
@interface TestEditor : TSMacroEditor
@property NSModalResponse answer;
@property NSString *details;
@property int prompts;
@property TestWindow *testWindow;
@property TestOutline *testOutline;
@property BOOL failWrite;
@property int recordingRequests;
@property TSMacroTreeNode *recordingRequest;
@property BOOL conflictClearedBeforeSave;
@property int reflectCalls;
- (void)rememberOriginalShortcutKeys;
- (void)dropWindowForTest;
- (BOOL)validateMacroShortcutsBeforeSaving;
- (void)updatePendingShortcutStatus;
- (BOOL)windowShouldClose:(id)sender;
@end
@implementation TestEditor
- (instancetype)init { if ((self=[super init])) {
    _testWindow=[TestWindow new]; window=_testWindow;
    _testOutline=[TestOutline new]; outlineController=_testOutline; outlineView=_testOutline;
    dataTouched=YES;
} return self; }
- (NSModalResponse)showShortcutConflicts:(NSString *)details { self.prompts++; self.details=details; return self.answer; }
- (void)reflectChangesInEditor:(BOOL)force { self.reflectCalls++; } // No live field editor in these save-path tests.
- (void)dropWindowForTest { window = nil; }
// Return to Editing records the shortcut of the item it selects; the list is not built in these tests.
- (BOOL)beginRecordingShortcutForItem:(TSMacroTreeNode *)item { self.recordingRequests++; self.recordingRequest=item; return YES; }
- (BOOL)saveNodes:(id)nodes toFile:(NSString *)path { return [super saveNodes:nodes toFile:self.failWrite ? [path stringByAppendingPathComponent:@"missing/file"] : path]; }
- (void)endShortcutRecording {}
- (void)endShortcutRecordingUnlessSelected {}
// The window is not laid out in these tests: there is no test document to move under the message, and the title of
// Test is not laid out (run-macro-shortcut-layout checks it).
- (void)layoutTestDocument {}
- (void)syncTestButtonTitle {}
// The menu refresh inside a clear has to update this editor before the save. A later rebuild would hide a missing refresh.
- (BOOL)autosaveMacroEdits {
    self.conflictClearedBeforeSave = self.previousItem != nil && [self shortcutConflictForNode:self.previousItem] == nil;
    return [super autosaveMacroEdits];
}
@end
@interface TestShortcuts : TSShortcutPaneController
@property TSShortcutCommand *selection;
@property BOOL consent;
@property int confirmations;
@property NSString *error;
@property int commandReloads;
@property BOOL pretendLoaded;
@end
@implementation TestShortcuts
- (TSShortcutCommand *)selectedCommand { return self.selection; }
- (void)confirmMacrosUsingBindings:(NSArray *)bindings completion:(void (^)(BOOL))completion {
    NSUInteger macros = 0;
    for (TSShortcutBinding *binding in bindings) macros += [self.store macrosUsingKey:binding.key modifiers:binding.modifiers].count;
    if (!macros) { completion(YES); return; }
    self.confirmations++; completion(self.consent);
}
- (void)showError:(NSString *)error { self.error=error; }
- (NSWindow *)window { static NSWindow *inert; if (!inert) inert=[NSWindow new]; return inert; }
- (BOOL)isViewLoaded { return self.pretendLoaded; }
- (void)reloadCommands { self.commandReloads++; }
@end
static NSDictionary *Candidate(NSString *path, NSString *key, NSUInteger flags) { return @{@"path":path,@"key":key,@"modifiers":@(flags)}; }
static NSMenuItem *Command(NSString *name, NSString *key) {
    NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:name action:@selector(description) keyEquivalent:key];
    item.allowsAutomaticKeyEquivalentLocalization=NO;
    item.identifier=[@"TSShortcut." stringByAppendingString:name]; item.keyEquivalentModifierMask=NSEventModifierFlagCommand; return item;
}
static NSDictionary *Macro(NSString *name,NSString *key) { return @{@"name":name,@"content":@"KEEP",@"key":key}; }
static void Drain(void) {
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:.04];
    while([until timeIntervalSinceNow]>0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}
static NSMutableArray *assignments;
@interface TrackedItem : NSMenuItem @end
@implementation TrackedItem
- (void)setKeyEquivalent:(NSString *)key {
    if(assignments) [assignments addObject:@[self.title,key]];
    [super setKeyEquivalent:key];
}
@end
static TestEditor *EditorSentBackToEditing(NSString *firstName, NSString *laterName, TSMacroTreeNode **firstOut, TSMacroTreeNode **laterOut) {
    TSMacroTreeNode *first=[TSMacroTreeNode nodeWithName:firstName content:@"KEEP" key:@"X"];
    TSMacroTreeNode *later=[TSMacroTreeNode nodeWithName:laterName content:@"KEEP" key:@"Z"];
    TSMacroTreeNode *root=[TSMacroTreeNode submenuNodeWithName:@"ROOT"];
    [root addChildren:@[first, later]];
    TestEditor *editor=[TestEditor new];
    editor.testOutline.rootOfTree=root;
    [editor rememberOriginalShortcutKeys];
    first.key=@"Z";
    [editor setValue:@YES forKey:@"dataTouched"];
    editor.answer=NSAlertFirstButtonReturn;
    [editor savePressed:nil];
    REQUIRE(editor.prompts==1 && [first.key isEqual:@"Z"] && [later.key isEqual:@"Z"]);
    *firstOut=first; *laterOut=later;
    return editor;
}
static void CheckAssignmentOrder(void) {
    NSMenu *menu=[NSMenu new];
    for(NSString *key in @[@"f",@"g"]) {
        NSMenuItem *item=[[TrackedItem alloc] initWithTitle:key action:@selector(description) keyEquivalent:key];
        item.identifier=[@"TSShortcut." stringByAppendingString:key]; [menu addItem:item];
    }
    TSShortcutStore *store=[[TSShortcutStore alloc] initWithMenu:menu defaults:(id)[MemoryDefaults new]];
    // Items that keep their keys are left alone: assigning a key again makes AppKit show the
    // given key until it adapts the key to the keyboard layout once more.
    assignments=[NSMutableArray new]; [store applySavedOverrides];
    REQUIRE(assignments.count==0);
    // Swapping two keys clears both before either is assigned.
    NSMutableDictionary *overrides=[store valueForKey:@"overrides"];
    overrides[@"TSShortcut.f"]=TSBinding(@"g",NSEventModifierFlagCommand); overrides[@"TSShortcut.g"]=TSBinding(@"f",NSEventModifierFlagCommand);
    [store applySavedOverrides];
    NSMutableArray *keys=[NSMutableArray new];
    for(NSArray *assignment in assignments) if([assignment[1] length]) [keys addObject:assignment[1]];
    REQUIRE(assignments.count>=4 && ![assignments[0][1] length] && ![assignments[1][1] length]);
    REQUIRE([keys isEqualToArray:(@[@"g",@"f"])]); assignments=nil;
    REQUIRE(store.unavailableCommands.count==0);
}
#include "QuitGate.inc"
int main(int argc, char **argv) { @autoreleasepool {
    CheckQuitGate();
    TSInstallAppKitIsolation(); [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    CheckEscape(); CheckAssignmentOrder();
    NSEvent *punctuation=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand|NSEventModifierFlagShift timestamp:0 windowNumber:0 context:nil characters:@"{" charactersIgnoringModifiers:@"{" isARepeat:NO keyCode:33];
    REQUIRE([TSRecordedBinding(punctuation,@"[") isEqual:TSBinding(@"{",NSEventModifierFlagCommand)]);
    REQUIRE([TSShortcutStore event:punctuation matchesItem:Command(@"Find punctuation",@"{")]);
    NSMenuItem *legacy=Command(@"Legacy Find",@"{"); legacy.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    REQUIRE([TSShortcutStore event:punctuation matchesItem:legacy]);
    NSUInteger control=NSEventModifierFlagControl, shifted=NSEventModifierFlagShift;
    NSEvent *cyrillic=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:control|shifted timestamp:0 windowNumber:0 context:nil characters:@"Ж" charactersIgnoringModifiers:@"Ж" isARepeat:NO keyCode:41];
    REQUIRE([TSRecordedBinding(cyrillic,@"ж") isEqual:TSBinding(@"Ж",control|shifted)]);
    REQUIRE([TSRecordedBinding(punctuation,@"") isEqual:TSBinding(@"{",NSEventModifierFlagCommand)]);
    REQUIRE([TSRecordedBinding(punctuation,@"ab") isEqual:TSBinding(@"{",NSEventModifierFlagCommand)]);
    REQUIRE([TSEventBindings(punctuation,@"[") containsObject:TSBinding(@"{",NSEventModifierFlagCommand|shifted)]);
    MacrosPath=[NSString stringWithUTF8String:argv[1]]; g_macroType=LatexEngine;
    NSUInteger cmd=NSEventModifierFlagCommand, shift=NSEventModifierFlagShift;
    NSMenu *menu=[NSMenu new]; NSApp.mainMenu=menu;
    NSMenuItem *find=Command(@"Find",@"f"), *zoom=Command(@"Zoom",@"="); [menu addItem:find]; [menu addItem:zoom];
    NSMenuItem *macrosEntry=[[NSMenuItem alloc] initWithTitle:@"Macros" action:nil keyEquivalent:@""];
    NSMenu *macroMenu=[NSMenu new]; macrosEntry.submenu=macroMenu; [menu addItem:macrosEntry];
    [macroMenu addItem:[[NSMenuItem alloc] initWithTitle:@"Editor" action:nil keyEquivalent:@""]];
    TSMacroMenuController *macros=[TSMacroMenuController sharedInstance]; [macros setValue:macroMenu forKey:@"macroMenu"];
    MemoryDefaults *defaults=[MemoryDefaults new];
    TSShortcutStore *store=[[TSShortcutStore alloc] initWithMenu:menu defaults:(id)defaults];
    TSShortcutCommand *findCommand=store.commands.firstObject;
    TSKeyboardShortcuts *coordinator=[TSKeyboardShortcuts sharedController]; coordinator.store=store;
    [[NSNotificationCenter defaultCenter] addObserverForName:TSRebuildMacrosNotification object:nil queue:nil usingBlock:^(NSNotification *n){ [macros setupMainMacroMenu]; }];
    REQUIRE(![store setKey:@"k" modifiers:cmd forCommand:findCommand]);
    macros.macroDict=@{@"submenu":@[Macro(@"Freed",@"F"),Macro(@"Blocked",@"K"),Macro(@"Root",@"-+ShiftKey"),Macro(@"Duplicate",@"F")]};
    [coordinator refreshMenuAndMacros];
    REQUIRE(macroMenu.numberOfItems==6);
    // Each macro item is named after the place of its macro in the file, as shortcutEntries counts it.
    for (NSUInteger index=0; index<4; index++)
        REQUIRE([macroMenu.itemArray[index+2].identifier isEqual:TSMacroItemIdentifier([NSIndexPath indexPathWithIndex:index])]);
    REQUIRE([find.keyEquivalent isEqual:@"k"] && store.unavailableCommands.count==0);
    REQUIRE([macroMenu.itemArray[2].keyEquivalent isEqual:@"f"]);
    REQUIRE(macroMenu.itemArray[3].keyEquivalent.length==0 && [macroMenu.itemArray[3].toolTip containsString:@"Find"]);
    REQUIRE([macroMenu.itemArray[4].keyEquivalent isEqual:@"-"] && macroMenu.itemArray[4].keyEquivalentModifierMask==(cmd|shift));
    REQUIRE(macroMenu.itemArray[5].keyEquivalent.length==0);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"freed",@"f",cmd)]].count==0);
    REQUIRE([store macrosUsingKey:@"f" modifiers:cmd].count==1 && [store macrosAffectedByRestoringAll].count==1);
    TestShortcuts *ui=[[TestShortcuts alloc] initWithShortcuts:coordinator]; ui.store=store; ui.selection=findCommand;
    [ui restoreShortcut:nil]; REQUIRE(ui.confirmations==1 && [find.keyEquivalent isEqual:@"k"]);
    ui.consent=YES; [ui restoreShortcut:nil]; REQUIRE(ui.confirmations==2 && [find.keyEquivalent isEqual:@"f"] && macroMenu.itemArray[2].keyEquivalent.length==0);
    REQUIRE(![store setKey:@"k" modifiers:cmd forCommand:findCommand]); [coordinator refreshMenuAndMacros];
    // Cancel in the confirmation ends the recording and keeps the shortcut.
    ui.capturedKey=@"f";ui.capturedModifiers=cmd;ui.editingCommand=findCommand;ui.consent=NO;
    [ui applyCapturedShortcut:nil]; REQUIRE(ui.confirmations==3 && [find.keyEquivalent isEqual:@"k"] && ui.editingCommand==nil);
    ui.capturedKey=@"f";ui.capturedModifiers=cmd;ui.editingCommand=findCommand;
    ui.consent=YES;[ui applyCapturedShortcut:nil];REQUIRE(ui.confirmations==4 && [find.keyEquivalent isEqual:@"f"] && ui.editingCommand==nil);
    macros.macroDict=@{@"submenu":@[Macro(@"Engine switch",@"F"),Macro(@"Still free",@"Z")]};[coordinator refreshMenuAndMacros];
    REQUIRE([find.keyEquivalent isEqual:@"f"] && !macroMenu.itemArray[2].keyEquivalent.length && store.unavailableCommands.count==0);
    // Exercise the UI actions themselves, including the restore-all sheet callback.
    [ui removeShortcut:nil];
    REQUIRE(!find.keyEquivalent.length && [macroMenu.itemArray[2].keyEquivalent isEqual:@"f"]);
    Method sheetMethod=class_getInstanceMethod(NSAlert.class,@selector(beginSheetModalForWindow:completionHandler:));
    IMP originalSheet=method_setImplementation(sheetMethod,(IMP)CaptureSheet);
    [ui restoreAll:nil]; REQUIRE(sheetCompletion); sheetCompletion(NSAlertFirstButtonReturn);
    method_setImplementation(sheetMethod,originalSheet);
    REQUIRE([find.keyEquivalent isEqual:@"f"] && !macroMenu.itemArray[2].keyEquivalent.length && [macroMenu.itemArray[3].keyEquivalent isEqual:@"z"]);
    // An engine-only rebuild must reapply saved menu keys and refresh an open settings list.
    find.keyEquivalent=@"x"; [macros setupMainMacroMenu]; REQUIRE([find.keyEquivalent isEqual:@"f"]);
    ui.pretendLoaded=YES; [coordinator beginMenuRebuild]; [coordinator endMenuRebuild]; REQUIRE(ui.commandReloads>0); ui.pretendLoaded=NO;
    NSDictionary *validMacros=macros.macroDict;
    macros.macroDict=@{@"submenu":@[@42]};
    BOOL caught=NO; @try { [macros setupMainMacroMenu]; } @catch(NSException *e) { caught=YES; }
    REQUIRE(caught && !coordinator.rebuildingMacros);
    macros.macroDict=validMacros; [macros setupMainMacroMenu];
    NSEvent *upperEvent=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:cmd|shift timestamp:0 windowNumber:0 context:nil characters:@"T" charactersIgnoringModifiers:@"T" isARepeat:NO keyCode:17];
    REQUIRE([TSShortcutStore event:upperEvent matchesItem:Command(@"Upper",@"T")]);
    NSMenuItem *importItem=[[NSMenuItem alloc] initWithTitle:@"Import" action:@selector(readDictionaryToMacroEditor:) keyEquivalent:@""];
    [macroMenu insertItem:importItem atIndex:1]; [coordinator refreshMenuAndMacros]; REQUIRE([macroMenu.itemArray containsObject:importItem]);
    [macroMenu removeItem:importItem];
    NSMenuItem *upper=Command(@"Uppercase",@"T"); [menu addItem:upper];
    macros.macroDict=@{@"submenu":@[Macro(@"Letter collision",@"T+ShiftKey"),Macro(@"First",@"Y"),@{@"name":@"Nested",@"submenu":@[Macro(@"Later",@"Y")]}]};
    [coordinator refreshMenuAndMacros];
    REQUIRE(!macroMenu.itemArray[2].keyEquivalent.length && [macroMenu.itemArray[2].toolTip containsString:@"Uppercase"]);
    REQUIRE(!macroMenu.itemArray[4].submenu.itemArray[0].keyEquivalent.length && [macroMenu.itemArray[4].submenu.itemArray[0].toolTip containsString:@"First"]);
    [menu removeItem:upper];
    // Keys saved by earlier versions keep Command; only +NoCommandKey, which this version
    // writes for a shortcut without Command, takes it away.
    NSUInteger option=NSEventModifierFlagOption;
    REQUIRE(getKeyModifierMaskFromString(@"Y")==cmd && getKeyModifierMaskFromString(@"Y+ShiftKey+OptionKey+ControlKey")==(cmd|shift|option|control));
    REQUIRE([getStringFormKeyEquivalent(@"y",YES,NO,YES) isEqual:@"Y+ShiftKey+ControlKey"] && [getStringFormKeyEquivalentWithModifiers(@"y",cmd|shift) isEqual:@"Y+ShiftKey"]);
    REQUIRE([getStringFormKeyEquivalentWithModifiers(@"y",control) isEqual:@"Y+ControlKey+NoCommandKey"] && getKeyModifierMaskFromString(@"Y+ControlKey+NoCommandKey")==control);
    NSString *f5=[NSString stringWithFormat:@"%C",(unichar)NSF5FunctionKey], *savedF5=getStringFormKeyEquivalentWithModifiers(f5,0);
    REQUIRE([getKeyEquivalentFromString(savedF5) isEqual:f5] && getKeyModifierMaskFromString(savedF5)==0);
    REQUIRE([getStringFormKeyEquivalentWithModifiers(@"ß",control) hasPrefix:@"ß+"] && [getKeyEquivalentFromString(getStringFormKeyEquivalentWithModifiers(@"ß",control)) isEqual:@"ß"]);
    REQUIRE([getMenuItemString(@"Y+ShiftKey") isEqual:@"⇧⌘Y"] && [getMenuItemString(@"Y+ControlKey+NoCommandKey") isEqual:@"⌃Y"]
            && [getMenuItemString(@"Y+ControlKey") isEqual:@"⌃⌘Y"] && [getMenuItemString(savedF5) isEqual:@"F5"] && [getMenuItemString(@"") isEqual:@""]);
    macros.macroDict=@{@"submenu":@[Macro(@"Control only",@"J+ControlKey+NoCommandKey"),Macro(@"Function key",savedF5),Macro(@"Saved before",@"J+ControlKey")]};
    [coordinator refreshMenuAndMacros];
    REQUIRE([macroMenu.itemArray[2].keyEquivalent isEqual:@"j"] && macroMenu.itemArray[2].keyEquivalentModifierMask==control);
    REQUIRE([macroMenu.itemArray[3].keyEquivalent isEqual:f5] && macroMenu.itemArray[3].keyEquivalentModifierMask==0);
    REQUIRE([macroMenu.itemArray[4].keyEquivalent isEqual:@"j"] && macroMenu.itemArray[4].keyEquivalentModifierMask==(cmd|control));
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"Control only",@"j",control),Candidate(@"Saved before",@"j",cmd|control)]].count==0);
    // Command completion and the mark keys own Tab and Escape, with or without Shift, Option or Control.
    // Recording refuses them; a macro file that names one gets no shortcut, and says why.
    NSString *refusal=[TSShortcutStore reasonForMacroConflict:@{@"refused":@YES}];
    REQUIRE([refusal isEqual:NSLocalizedString(@"This key cannot be used as a shortcut. Use Command or Control with a key, or F1–F20.", @"")]);
    NSArray *reservedKeys=@[@"\t+NoCommandKey",@"\x19+ShiftKey+NoCommandKey",@"\t+ShiftKey+NoCommandKey",@"\x1b+NoCommandKey",@"\x1b+ShiftKey+NoCommandKey",
        @"\t+ControlKey+NoCommandKey",@"\t+OptionKey+NoCommandKey",@"\x1b+ControlKey+NoCommandKey",@"\x1b+OptionKey+NoCommandKey",@"\x1b",@"\t+ControlKey"];
    NSMutableArray *reservedMacros=[NSMutableArray array];
    for (NSString *key in reservedKeys) [reservedMacros addObject:Macro([@"Reserved " stringByAppendingString:key],key)];
    [reservedMacros addObject:Macro(@"After them",@"J+ControlKey+NoCommandKey")];
    macros.macroDict=@{@"submenu":reservedMacros};
    [coordinator refreshMenuAndMacros];
    for (NSUInteger n=0; n<reservedKeys.count; n++)
        REQUIRE(macroMenu.itemArray[2+n].keyEquivalent.length==0 && [macroMenu.itemArray[2+n].toolTip isEqual:refusal]);
    REQUIRE([macroMenu.itemArray[2+reservedKeys.count].keyEquivalent isEqual:@"j"] && macroMenu.itemArray[2+reservedKeys.count].toolTip==nil);
    NSArray *refused=[store conflictsForMacroShortcuts:@[Candidate(@"Control-Escape",@"\x1b",control),Candidate(@"Control-J",@"j",control),Candidate(@"Escape",@"\x1b",0)]];
    REQUIRE(refused.count==2 && [refused[0][@"index"] isEqual:@0] && [refused[1][@"index"] isEqual:@2]
            && [[TSShortcutStore reasonForMacroConflict:refused[0]] isEqual:refusal] && [[TSShortcutStore reasonForMacroConflict:refused[1]] isEqual:refusal]);
    puts("PASS: macro files cannot give Tab or Escape, with any modifier, to a macro; the item says why");
    puts("PASS: macro keys without Command (+NoCommandKey) and function keys; keys saved before keep Command");
    puts("PASS: effective menu precedence, freed defaults, takeover confirmation/cancel, restore, engine changes and inactive tooltip");
    NSMenu *services=[NSMenu new];NSApp.servicesMenu=services;NSMenuItem *serviceParent=[[NSMenuItem alloc] initWithTitle:@"Services" action:nil keyEquivalent:@""];serviceParent.submenu=services;[menu addItem:serviceParent];
    [services addItem:Command(@"Service",@"z")];
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"z",@"z",cmd)]].count==0);
    NSMenuItem *dynamic=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    dynamic.keyEquivalentModifierMask=cmd|shift;[menu addItem:dynamic];[coordinator refreshMenuAndMacros];
    TSShortcutCommand *tabs=nil;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) tabs=command;
    REQUIRE([dynamic.identifier isEqual:@"TSShortcut.toggleTabOverview:.0"]);
    REQUIRE(dynamic.keyEquivalent.length==0 && dynamic.keyEquivalentModifierMask==0);
    REQUIRE(tabs && !tabs.managedBySystem && tabs.defaultKey.length==0 && tabs.defaultModifiers==0);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"abs",@"\\",cmd|shift)]].count==0);
    TSShortcutCommand *sameTabs=tabs;
    dynamic.keyEquivalent=@"\\"; dynamic.keyEquivalentModifierMask=cmd|shift; [coordinator refreshMenuAndMacros];
    REQUIRE(dynamic.keyEquivalent.length==0 && dynamic.keyEquivalentModifierMask==0 && tabs==sameTabs && tabs.defaultKey.length==0);
    REQUIRE(![store setKey:@"\\" modifiers:cmd|shift forCommand:tabs]); [coordinator refreshMenuAndMacros];
    REQUIRE([dynamic.keyEquivalent isEqual:@"\\"] && dynamic.keyEquivalentModifierMask==(cmd|shift));
    NSArray *taken=[store conflictsForMacroShortcuts:@[Candidate(@"abs",@"\\",cmd|shift)]];
    REQUIRE(taken.count==1 && [taken[0][@"other"][@"commandID"] isEqual:@"TSShortcut.toggleTabOverview:.0"]);
    REQUIRE(![store restoreCommand:tabs]); [coordinator refreshMenuAndMacros];
    REQUIRE(dynamic.keyEquivalent.length==0 && [store conflictsForMacroShortcuts:@[Candidate(@"abs",@"\\",cmd|shift)]].count==0);
    REQUIRE(![store setKey:@"\\" modifiers:cmd|shift forCommand:tabs]);
    [menu removeItem:dynamic];
    NSMenuItem *replaced=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    replaced.keyEquivalentModifierMask=cmd|shift; [menu addItem:replaced]; [coordinator refreshMenuAndMacros];
    NSUInteger tabCommands=0; TSShortcutCommand *fresh=nil;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) { tabCommands++; fresh=command; }
    REQUIRE(tabCommands==1 && fresh.item==replaced && fresh.defaultKey.length==0);
    REQUIRE([replaced.keyEquivalent isEqual:@"\\"] && replaced.keyEquivalentModifierMask==(cmd|shift) && dynamic.menu==nil);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"abs",@"\\",cmd|shift)]].count==1);
    REQUIRE(![store restoreCommand:fresh]); [menu removeItem:replaced]; [coordinator refreshMenuAndMacros];
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"abs",@"\\",cmd|shift)]].count==0);
    NSMenuItem *again=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    again.keyEquivalentModifierMask=cmd|shift; [menu addItem:again]; [coordinator refreshMenuAndMacros];
    TSShortcutCommand *stable=nil;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) stable=command;
    for (int i=0;i<3;i++) [coordinator refreshMenuAndMacros];
    TSShortcutCommand *still=nil;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) still=command;
    REQUIRE(still==stable && still.defaultKey.length==0 && again.keyEquivalent.length==0 && again.keyEquivalentModifierMask==0);
    NSMenuItem *hidden=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    hidden.keyEquivalentModifierMask=cmd|shift; hidden.hidden=YES; [menu addItem:hidden]; [coordinator refreshMenuAndMacros];
    REQUIRE(hidden.keyEquivalent.length==0 && hidden.keyEquivalentModifierMask==0 && again.keyEquivalent.length==0);
    NSUInteger afterHidden=0; for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) afterHidden++;
    REQUIRE(afterHidden==1);
    [menu removeItem:hidden]; [menu removeItem:again]; [coordinator refreshMenuAndMacros];
    // A hidden copy that appears first must not take the command, or a saved key would do nothing.
    NSMenuItem *hiddenFirst=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    hiddenFirst.keyEquivalentModifierMask=cmd|shift; hiddenFirst.hidden=YES; [menu addItem:hiddenFirst];
    NSMenuItem *visibleAfter=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    visibleAfter.keyEquivalentModifierMask=cmd|shift; [menu addItem:visibleAfter];
    [coordinator refreshMenuAndMacros];
    TSShortcutCommand *preferred=nil; NSUInteger preferredCount=0;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) { preferredCount++; preferred=command; }
    REQUIRE(preferredCount==1 && preferred.item==visibleAfter);
    REQUIRE(![store setKey:@"t" modifiers:cmd forCommand:preferred]);
    REQUIRE([visibleAfter.keyEquivalent isEqual:@"t"] && visibleAfter.keyEquivalentModifierMask==cmd && hiddenFirst.keyEquivalent.length==0);
    REQUIRE(![store restoreCommand:preferred]);
    REQUIRE(visibleAfter.keyEquivalent.length==0 && hiddenFirst.keyEquivalent.length==0);
    [menu removeItem:hiddenFirst]; [menu removeItem:visibleAfter]; [coordinator refreshMenuAndMacros];
    // Copies share TSShortcut.toggleTabOverview:.0. A hidden copy is the command when nothing visible was added.
    NSMenuItem *hiddenOnly=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    hiddenOnly.keyEquivalentModifierMask=cmd|shift; hiddenOnly.hidden=YES; [menu addItem:hiddenOnly];
    [coordinator refreshMenuAndMacros];
    TSShortcutCommand *hiddenCommand=nil; NSUInteger hiddenCommandCount=0;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) { hiddenCommandCount++; hiddenCommand=command; }
    REQUIRE(hiddenCommandCount==1 && hiddenCommand.item==hiddenOnly);
    [menu removeItem:hiddenOnly]; [coordinator refreshMenuAndMacros];
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"one",@"T",cmd),Candidate(@"two",@"t",cmd|shift)]].count==1);
    REQUIRE(![[TSShortcutStore normalizedKey:@"x" modifiers:cmd] isEqual:[TSShortcutStore normalizedKey:@"x" modifiers:cmd|shift]]);
    REQUIRE(![[TSShortcutStore normalizedKey:@"x" modifiers:cmd|shift] isEqual:[TSShortcutStore normalizedKey:@"x" modifiers:cmd]]);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"plain",@"x",cmd),Candidate(@"shifted",@"x",cmd|shift)]].count==0);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"shifted",@"x",cmd|shift),Candidate(@"plain",@"x",cmd)]].count==0);
    puts("PASS: services excluded; Show All Tabs is a command with an empty default; ASCII Shift comparison");

    // Observe real AppKit notifications; visual validation changes must not rebuild.
    __block int rebuilds=0;
    id counter=[[NSNotificationCenter defaultCenter] addObserverForName:TSRebuildMacrosNotification object:nil queue:nil usingBlock:^(NSNotification *n){ rebuilds++; }];
    [coordinator observeMenuChanges]; Drain(); int before=rebuilds;
    for(int i=0;i<10;i++) { find.enabled=!find.enabled; find.state=i%2; find.title=[NSString stringWithFormat:@"Title %d",i]; find.toolTip=@"changed"; [menu update]; Drain(); }
    REQUIRE(rebuilds==before);
    NSMenuItem *added=Command(@"Dynamic observed",@"v"); [menu addItem:added]; Drain(); REQUIRE(rebuilds==before+1);
    [menu removeItem:added]; Drain(); REQUIRE(rebuilds==before+2);
    NSMenuItem *replacement=Command(@"Dynamic observed",@"w"); [menu addItem:replacement]; Drain(); REQUIRE(rebuilds==before+3);
    for (NSString *guard in @[@"applyingMenus",@"rebuildingMacros"]) {
        [coordinator setValue:@YES forKey:guard];
        [menu removeItem:replacement];
        REQUIRE(!coordinator.menuRefreshPending);
        [menu addItem:replacement];
        [coordinator setValue:@NO forKey:guard];
    }
    Drain(); REQUIRE(rebuilds==before+3);
    [menu removeItem:replacement]; Drain(); REQUIRE(rebuilds==before+4);
    // Reinsert the same object with only its key or modifier changed.
    [menu addItem:replacement]; Drain(); before=rebuilds;
    [menu removeItem:replacement]; replacement.keyEquivalent=@"u"; [menu addItem:replacement];
    Drain(); REQUIRE(rebuilds==before+1); before=rebuilds;
    [menu removeItem:replacement]; replacement.keyEquivalentModifierMask=cmd|shift; [menu addItem:replacement];
    Drain(); REQUIRE(rebuilds==before+1);
    [menu removeItem:replacement]; Drain(); before=rebuilds;
    // AppKit can hide an anonymous item's key when an installed macro already uses it.
    NSDictionary *priorMacros=macros.macroDict;
    macros.macroDict=@{@"submenu":@[Macro(@"Late collision",@"C+ControlKey")]};
    [coordinator refreshMenuAndMacros]; Drain(); before=rebuilds;
    REQUIRE([macroMenu.itemArray[2].keyEquivalent isEqual:@"c"]);
    NSMenuItem *late=[[NSMenuItem alloc] initWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"c"];
    late.keyEquivalentModifierMask=cmd|control;
    [menu addItem:late]; Drain();
    REQUIRE(rebuilds==before+1 && [late.keyEquivalent isEqual:@"c"]);
    REQUIRE(!macroMenu.itemArray[2].keyEquivalent.length && [macroMenu.itemArray[2].toolTip containsString:@"Enter Full Screen"]);
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"Late collision",@"c",cmd|control)]].count==1);
    [menu removeItem:late]; Drain();
    REQUIRE([macroMenu.itemArray[2].keyEquivalent isEqual:@"c"]);
    macros.macroDict=priorMacros; [coordinator refreshMenuAndMacros]; Drain(); before=rebuilds;
    NSMenuItem *recent=[[NSMenuItem alloc] initWithTitle:@"Recent document" action:@selector(description) keyEquivalent:@""];
    // A burst of structural edits coalesces into one refresh when it leaves a different menu.
    for(int i=0;i<5;i++) { [menu addItem:recent]; [menu removeItem:recent]; }
    [menu addItem:recent]; Drain(); REQUIRE(rebuilds==before+1);
    [menu removeItem:recent]; Drain(); REQUIRE(rebuilds==before+2);
    // Replacing Show All Tabs coalesces into one refresh. With no saved key the item ends empty;
    // with a saved key the assignment survives the replacement.
    before=rebuilds;
    NSMenuItem *tabsBurst=[[NSMenuItem alloc] initWithTitle:@"Show All Tabs" action:NSSelectorFromString(@"toggleTabOverview:") keyEquivalent:@"\\"];
    tabsBurst.keyEquivalentModifierMask=cmd|shift; [menu addItem:tabsBurst];
    for (int i=0;i<4;i++) { [menu removeItem:tabsBurst]; tabsBurst.keyEquivalent=@"\\"; tabsBurst.keyEquivalentModifierMask=cmd|shift; [menu addItem:tabsBurst]; }
    Drain(); REQUIRE(rebuilds==before+1 && tabsBurst.keyEquivalent.length==0 && tabsBurst.keyEquivalentModifierMask==0);
    TSShortcutCommand *burstCommand=nil;
    for (TSShortcutCommand *command in store.commands) if ([command.commandID isEqual:@"TSShortcut.toggleTabOverview:.0"]) burstCommand=command;
    REQUIRE(burstCommand && burstCommand.defaultKey.length==0);
    REQUIRE(![store setKey:@"\\" modifiers:cmd|shift forCommand:burstCommand]);
    before=rebuilds;
    for (int i=0;i<4;i++) { [menu removeItem:tabsBurst]; tabsBurst.keyEquivalent=@"\\"; tabsBurst.keyEquivalentModifierMask=cmd|shift; [menu addItem:tabsBurst]; }
    Drain();
    REQUIRE(rebuilds==before+1 && [tabsBurst.keyEquivalent isEqual:@"\\"] && tabsBurst.keyEquivalentModifierMask==(cmd|shift));
    REQUIRE(![store restoreCommand:burstCommand]); [menu removeItem:tabsBurst]; Drain();
    [[NSNotificationCenter defaultCenter] removeObserver:counter];
    [[NSNotificationCenter defaultCenter] removeObserver:coordinator name:NSMenuDidAddItemNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:coordinator name:NSMenuDidRemoveItemNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:coordinator name:NSMenuDidChangeItemNotification object:nil];
    find.title=@"Find";
    puts("PASS: actual notifications ignore validation/title/state, track add/remove/replacement and reject reentry");
    TSMacroTreeNode *root=[TSMacroTreeNode submenuNodeWithName:@"ROOT"],*group=[TSMacroTreeNode submenuNodeWithName:@"Nested"];
    TSMacroTreeNode *old=[TSMacroTreeNode nodeWithName:@"Old collision" content:@"KEEP OLD" key:@"F"];
    TSMacroTreeNode *a=[TSMacroTreeNode nodeWithName:@"New collision" content:@"KEEP NEW" key:@"Y"];
    TSMacroTreeNode *b=[TSMacroTreeNode nodeWithName:@"Free" content:@"KEEP FREE" key:@"Z"];
    [root addChild:group];[group addChildren:@[old,a,b]];
    TestEditor *editor=[TestEditor new];editor.testOutline.rootOfTree=root;[editor rememberOriginalShortcutKeys];
    [editor refreshShortcutConflicts];REQUIRE([[editor shortcutConflictForNode:old] containsString:@"Find"]);
    editor.pendingShortcutKey=@"F";
    editor.shortcutStatus=[NSTextField wrappingLabelWithString:@""];editor.previousItem=a;
    [editor updatePendingShortcutStatus];
    REQUIRE([a.key isEqual:@"Y"] && [editor.shortcutStatus.stringValue containsString:@"Find"] && [editor.shortcutStatus.stringValue containsString:@"⌘F"]);
    editor.pendingShortcutKey=@"X";[editor updatePendingShortcutStatus];REQUIRE(editor.shortcutStatus.stringValue.length==0 && [a.key isEqual:@"Y"]);
    // Without Command the same letter is another shortcut.
    editor.pendingShortcutKey=@"F+ControlKey+NoCommandKey";[editor updatePendingShortcutStatus];REQUIRE(editor.shortcutStatus.stringValue.length==0 && [a.key isEqual:@"Y"]);
    editor.previousItem=nil;
    NSString *file=[MacrosPath stringByAppendingPathComponent:@"Macros_Latex.plist"];
    [@"SENTINEL" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSString *backup=[[file stringByDeletingPathExtension] stringByAppendingString:@"~.plist"];
    [editor savePressed:nil];REQUIRE(editor.prompts==0 && editor.testWindow.closes==0 && reloads==1);
    REQUIRE([@"SENTINEL" isEqual:[NSString stringWithContentsOfFile:backup encoding:NSUTF8StringEncoding error:NULL]]);
    a.key=@"F";[editor setValue:@YES forKey:@"dataTouched"];editor.answer=NSAlertFirstButtonReturn;[editor savePressed:nil];
    REQUIRE(editor.prompts==1 && editor.testWindow.closes==0 && reloads==1 && [a.key isEqual:@"F"]);
    REQUIRE(editor.testOutline.selection.firstObject==a && editor.recordingRequests==1 && editor.recordingRequest==a && ![editor.details containsString:@"Old collision"]);
    REQUIRE([editor.details componentsSeparatedByString:@"Find"].count==2); // one opponent, with its key
    editor.testWindow.rejectCommit=YES;[editor savePressed:nil];REQUIRE(editor.prompts==1);editor.testWindow.rejectCommit=NO;
    editor.answer=NSAlertSecondButtonReturn;[editor savePressed:nil];
    REQUIRE(editor.prompts==2 && editor.testWindow.closes==0 && reloads==2 && [a.key isEqual:@"F"]);
    NSDictionary *saved=[NSDictionary dictionaryWithContentsOfFile:file];REQUIRE([saved[@"submenu"][0][@"submenu"][1][@"key"] isEqual:@"F"]);
    REQUIRE([@"SENTINEL" isEqual:[NSString stringWithContentsOfFile:backup encoding:NSUTF8StringEncoding error:NULL]]);
    // That save accepted F, so a later save of the same key does not ask again. Z is a new conflict.
    a.key=@"Z";[editor setValue:@YES forKey:@"dataTouched"];editor.answer=NSAlertThirdButtonReturn;[editor savePressed:nil];
    REQUIRE(editor.prompts==3 && editor.testWindow.closes==0 && reloads==3 && [a.key isEqual:@""] && [old.key isEqual:@"F"]);
    REQUIRE([a.content isEqual:@"KEEP NEW"] && [b.key isEqual:@"Z"]);
    TSMacroTreeNode *imported=[TSMacroTreeNode nodeWithName:@"Imported" content:@"KEEP IMPORT" key:@"Z"];[group addChild:imported];
    [editor setValue:@YES forKey:@"dataTouched"];editor.answer=NSAlertFirstButtonReturn;[editor savePressed:nil];REQUIRE(editor.prompts==4 && [editor.details containsString:@"Imported"] && [editor.details containsString:@"Free"]);
    imported.key=@""; editor.failWrite=YES;[editor savePressed:nil];REQUIRE(writeAlerts==1 && reloads==3 && editor.testWindow.closes==0);
    int alertsAfterFailure=writeAlerts, loadsAfterFailure=reloads;
    REQUIRE(![editor autosaveMacroEdits] && writeAlerts==alertsAfterFailure && reloads==loadsAfterFailure);
    editor.failWrite=NO; a.key=@"F"; editor.answer=NSAlertFirstButtonReturn;
    int prompts=editor.prompts;
    int oldStarts=sheetStarts; editor.testWindow.attachedSheet=[InvisibleSheetWindow new];
    REQUIRE(![editor windowShouldClose:editor.testWindow] && sheetStarts==oldStarts && editor.prompts==prompts);
    editor.testWindow.attachedSheet=nil;
    REQUIRE(![editor windowShouldClose:editor.testWindow] && sheetStarts==oldStarts);
    REQUIRE(editor.prompts==prompts+1 && editor.testWindow.closes==0 && reloads==3);
    puts("PASS: closing asks about a conflicting shortcut and stays open when editing continues");
    TSMacroTreeNode *first=[TSMacroTreeNode nodeWithName:@"Changed first" content:@"KEEP" key:@"X"], *later=[TSMacroTreeNode nodeWithName:@"Existing later" content:@"KEEP" key:@"Z"];
    TSMacroTreeNode *secondRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"];[secondRoot addChildren:@[first,later]];
    TestEditor *second=[TestEditor new];second.testOutline.rootOfTree=secondRoot;[second rememberOriginalShortcutKeys];first.key=@"Z";
    second.answer=NSAlertFirstButtonReturn;[second savePressed:nil];REQUIRE(second.prompts==1 && second.testWindow.closes==0 && [second.details containsString:@"Existing later"] && [second.details containsString:@"appears later"]);
    second.answer=NSAlertThirdButtonReturn;[second savePressed:nil];REQUIRE(!first.key.length && [later.key isEqual:@"Z"] && second.testWindow.closes==0);
    puts("PASS: changing an earlier macro warns before making a later macro inactive");
    // A key that cannot be a shortcut (here Control-Escape, from a macro file) overlaps nothing: saving does not
    // call it a conflict, alone or next to a real one, and the key is kept as written.
    NSString *controlEscape=@"\x1b+ControlKey+NoCommandKey";
    TSMacroTreeNode *refusedOnly=[TSMacroTreeNode nodeWithName:@"Refused alone" content:@"KEEP" key:@""];
    TSMacroTreeNode *thirdRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"];[thirdRoot addChild:refusedOnly];
    TestEditor *third=[TestEditor new];third.testOutline.rootOfTree=thirdRoot;[third rememberOriginalShortcutKeys];refusedOnly.key=controlEscape;
    third.answer=NSAlertFirstButtonReturn;[third savePressed:nil];REQUIRE(third.prompts==0 && third.testWindow.closes==0 && [refusedOnly.key isEqual:controlEscape]);
    TSMacroTreeNode *mixedFirst=[TSMacroTreeNode nodeWithName:@"Mixed first" content:@"KEEP" key:@"X"], *mixedLater=[TSMacroTreeNode nodeWithName:@"Mixed later" content:@"KEEP" key:@"Z"];
    TSMacroTreeNode *mixedRefused=[TSMacroTreeNode nodeWithName:@"Refused mixed" content:@"KEEP" key:@""];
    TSMacroTreeNode *fourthRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"];[fourthRoot addChildren:@[mixedFirst,mixedRefused,mixedLater]];
    TestEditor *fourth=[TestEditor new];fourth.testOutline.rootOfTree=fourthRoot;[fourth rememberOriginalShortcutKeys];mixedFirst.key=@"Z";mixedRefused.key=controlEscape;
    fourth.answer=NSAlertThirdButtonReturn;[fourth savePressed:nil];
    REQUIRE(fourth.prompts==1 && [fourth.details containsString:@"Mixed later"] && ![fourth.details containsString:@"Refused mixed"] && ![fourth.details containsString:@"cannot be used"]);
    REQUIRE(!mixedFirst.key.length && [mixedLater.key isEqual:@"Z"] && [mixedRefused.key isEqual:controlEscape] && fourth.testWindow.closes==0);
    puts("PASS: saving does not report a key that cannot be a shortcut as a conflict, alone or with a real one; the key is kept");
    puts("PASS: existing conflicts save without prompting; new/imported keys have three choices; cancellation and write errors preserve content");
    // A macro warning can remove a menu shortcut Settings can clear. Cancel leaves it.
    // Full Screen is kept by macOS, Minimize All has no command, and a later macro loses to an earlier one.
    NSMenuItem *minimizeAll=[[NSMenuItem alloc] initWithTitle:@"Minimize All" action:@selector(miniaturizeAll:) keyEquivalent:@"m"];
    minimizeAll.keyEquivalentModifierMask=cmd|option;
    [menu addItem:minimizeAll];
    NSMenuItem *fullScreen=[[NSMenuItem alloc] initWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"g"];
    fullScreen.identifier=@"TSShortcut.toggleFullScreen:.0";
    fullScreen.keyEquivalentModifierMask=cmd;
    [menu addItem:fullScreen];
    [coordinator refreshMenuAndMacros];
    BOOL sawFind=NO, sawMini=NO, sawFull=NO;
    for (NSDictionary *entry in [TSShortcutStore menuBindings:menu]) {
        if ([entry[@"path"] isEqual:@"Find"] && [entry[@"key"] isEqual:@"f"]) { REQUIRE([entry[@"commandID"] isEqual:findCommand.commandID]); sawFind=YES; }
        if ([entry[@"path"] isEqual:@"Minimize All"]) { REQUIRE(entry[@"commandID"]==nil); sawMini=YES; }
        if ([entry[@"path"] isEqual:@"Enter Full Screen"]) { REQUIRE(entry[@"commandID"]==nil); sawFull=YES; }
    }
    REQUIRE(sawFind && sawMini && sawFull);
    TSMacroTreeNode *removableRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"];
    TSMacroTreeNode *takesFind=[TSMacroTreeNode nodeWithName:@"Takes Find" content:@"KEEP" key:@"F"];
    TSMacroTreeNode *takesMini=[TSMacroTreeNode nodeWithName:@"Takes Minimize" content:@"KEEP" key:@"M+OptionKey"];
    TSMacroTreeNode *takesFull=[TSMacroTreeNode nodeWithName:@"Takes Full Screen" content:@"KEEP" key:@"G"];
    TSMacroTreeNode *earlierMacro=[TSMacroTreeNode nodeWithName:@"Earlier" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *laterMacro=[TSMacroTreeNode nodeWithName:@"Later" content:@"KEEP" key:@"Y"];
    [removableRoot addChildren:@[takesFind, takesMini, takesFull, earlierMacro, laterMacro]];
    TestEditor *remover=[TestEditor new];
    remover.testOutline.rootOfTree=removableRoot;
    remover.shortcutStatus=[NSTextField wrappingLabelWithString:@""];
    [remover rememberOriginalShortcutKeys];
    id removerObserver=[[NSNotificationCenter defaultCenter] addObserverForName:TSMacroShortcutsChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note){ [remover menuShortcutsChanged:note]; }];
    [remover refreshShortcutConflicts];
    NSString *findReason=[remover shortcutConflictForNode:takesFind];
    REQUIRE([findReason containsString:@"Find"] && [findReason containsString:@"⌘F"]);
    remover.previousItem=takesFind;
    [remover showShortcutStatus:findReason];
    NSDictionary *findOther=[remover removableMenuShortcutForStatus:remover.shortcutStatus.stringValue];
    REQUIRE([findOther[@"commandID"] isEqual:findCommand.commandID] && remover.removeMenuShortcutButton==nil);
    sheetRunModal=NSAlertSecondButtonReturn; // Cancel
    [remover removeConflictingMenuShortcut:nil];
    NSString *question=[NSString stringWithFormat:NSLocalizedString(@"Remove the shortcut %2$@ from the menu item “%1$@”?", @""), @"Find", @"⌘F"];
    REQUIRE([sheetMessage isEqual:question] && sheetButtonTitles.count==2);
    // OK is the default button on the trailing side, Cancel (Escape) on its leading side; neither is red.
    REQUIRE([sheetButtonTitles[0] isEqual:NSLocalizedString(@"OK", @"")] && [sheetButtonTitles[1] isEqual:NSLocalizedString(@"Cancel", @"")]);
    REQUIRE([sheetButtonKeys[0] isEqual:@"\r"] && [sheetButtonKeys[1] isEqual:@"\e"] && !sheetAnyDestructive);
    REQUIRE([find.keyEquivalent isEqual:@"f"]);
    // Recording hides Remove… for a shortcut Settings can clear. A different sentence does not offer it either.
    remover.recordingItem=takesFind;
    [remover showShortcutStatus:findReason];
    REQUIRE([remover removableMenuShortcutForStatus:remover.shortcutStatus.stringValue]==nil);
    remover.recordingItem=nil;
    [remover showShortcutStatus:findReason];
    REQUIRE([remover removableMenuShortcutForStatus:findReason][@"commandID"]!=nil);
    REQUIRE([remover removableMenuShortcutForStatus:@"not the warning"]==nil);
    sheetRunModal=NSAlertFirstButtonReturn; // OK
    [remover removeConflictingMenuShortcut:nil];
    REQUIRE(remover.conflictClearedBeforeSave);
    REQUIRE(!find.keyEquivalent.length && [remover shortcutConflictForNode:takesFind]==nil);
    REQUIRE(remover.shortcutStatus.stringValue.length==0 && [remover removableMenuShortcutForStatus:findReason]==nil);
    REQUIRE([minimizeAll.keyEquivalent isEqual:@"m"] && [fullScreen.keyEquivalent isEqual:@"g"]);
    remover.previousItem=takesMini;
    NSString *miniReason=[remover shortcutConflictForNode:takesMini];
    REQUIRE(miniReason.length && [miniReason containsString:@"Minimize All"] && [remover removableMenuShortcutForStatus:miniReason]==nil);
    remover.previousItem=takesFull;
    NSString *fullReason=[remover shortcutConflictForNode:takesFull];
    REQUIRE(fullReason.length && [fullReason containsString:@"Enter Full Screen"] && [remover removableMenuShortcutForStatus:fullReason]==nil);
    remover.previousItem=laterMacro;
    NSString *macroReason=[remover shortcutConflictForNode:laterMacro];
    REQUIRE([macroReason containsString:@"Earlier"] && [remover removableMenuShortcutForStatus:macroReason]==nil);
    remover.previousItem=takesMini;
    remover.recordingItem=takesMini;
    [remover showShortcutStatus:miniReason];
    REQUIRE([remover removableMenuShortcutForStatus:remover.shortcutStatus.stringValue]==nil);
    [[NSNotificationCenter defaultCenter] removeObserver:removerObserver];
    puts("PASS: the macro editor removes a menu shortcut Settings can clear, after OK, and offers that for nothing else");
    REQUIRE(![store setKey:@"f" modifiers:cmd forCommand:findCommand]);
    [coordinator refreshMenuAndMacros];
    REQUIRE([find.keyEquivalent isEqual:@"f"]);
    NSString *plist=[MacrosPath stringByAppendingPathComponent:@"Macros_Latex.plist"];
    // Return to Editing, then clear the menu key: the macro key is written, and the macro menu shows it.
    TSMacroTreeNode *probeFind=[TSMacroTreeNode nodeWithName:@"Probe Find" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *probeRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [probeRoot addChild:probeFind];
    TestEditor *probe=[TestEditor new]; probe.testOutline.rootOfTree=probeRoot;
    probe.shortcutStatus=[NSTextField wrappingLabelWithString:@""];
    [probe rememberOriginalShortcutKeys]; probeFind.key=@"F";
    [probe setValue:@YES forKey:@"dataTouched"]; probe.answer=NSAlertFirstButtonReturn;
    int probeLoads=reloads;
    REQUIRE(![probe autosaveMacroEdits] && probe.prompts==1 && reloads==probeLoads);
    [probe refreshShortcutConflicts];
    NSString *probeReason=[probe shortcutConflictForNode:probeFind];
    REQUIRE([probeReason containsString:@"Find"]);
    probe.previousItem=probeFind; [probe showShortcutStatus:probeReason];
    sheetRunModal=NSAlertFirstButtonReturn; // OK
    [probe removeConflictingMenuShortcut:nil];
    REQUIRE(probe.prompts==1 && reloads==probeLoads+1 && [probeFind.key isEqual:@"F"]);
    NSDictionary *written=[NSDictionary dictionaryWithContentsOfFile:plist];
    REQUIRE([written[@"submenu"][0][@"name"] isEqual:@"Probe Find"] && [written[@"submenu"][0][@"key"] isEqual:@"F"]);
    macros.macroDict=written; [macros setupMainMacroMenu];
    NSMenuItem *probeItem=nil; for (NSMenuItem *item in macroMenu.itemArray) if ([item.title isEqual:@"Probe Find"]) probeItem=item;
    REQUIRE(probeItem && [probeItem.keyEquivalent isEqual:@"f"] && probeItem.keyEquivalentModifierMask==cmd);
    puts("PASS: removing the menu shortcut after Return to Editing writes the macro key");
    // Another conflict still asks. Dropping the clear of reviewPending would stay quiet instead.
    macros.macroDict=@{@"submenu":@[Macro(@"Idle",@"Z")]}; [macros setupMainMacroMenu];
    NSMenuItem *keep=Command(@"Keep",@"k"); [menu addItem:keep]; [coordinator refreshMenuAndMacros];
    REQUIRE(![store setKey:@"f" modifiers:cmd forCommand:findCommand]); [coordinator refreshMenuAndMacros];
    REQUIRE([find.keyEquivalent isEqual:@"f"]);
    TSMacroTreeNode *pairFind=[TSMacroTreeNode nodeWithName:@"Pair Find" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *pairKeep=[TSMacroTreeNode nodeWithName:@"Pair Keep" content:@"KEEP" key:@"Q"];
    TSMacroTreeNode *pairRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [pairRoot addChildren:@[pairFind, pairKeep]];
    TestEditor *pair=[TestEditor new]; pair.testOutline.rootOfTree=pairRoot;
    pair.shortcutStatus=[NSTextField wrappingLabelWithString:@""];
    [pair rememberOriginalShortcutKeys]; pairFind.key=@"F"; pairKeep.key=@"K";
    [pair setValue:@YES forKey:@"dataTouched"]; pair.answer=NSAlertFirstButtonReturn;
    REQUIRE(![pair autosaveMacroEdits] && pair.prompts==1);
    [pair refreshShortcutConflicts];
    NSString *pairReason=[pair shortcutConflictForNode:pairFind];
    pair.previousItem=pairFind; [pair showShortcutStatus:pairReason];
    sheetRunModal=NSAlertFirstButtonReturn; // OK
    int pairPrompts=pair.prompts;
    [pair removeConflictingMenuShortcut:nil];
    REQUIRE(pair.prompts==pairPrompts+1 && [pairFind.key isEqual:@"F"] && [pairKeep.key isEqual:@"K"]);
    puts("PASS: clearing one menu shortcut still asks about another conflict");
    macros.macroDict=@{@"submenu":@[Macro(@"Idle",@"Z")]}; [macros setupMainMacroMenu];
    REQUIRE(![store setKey:@"f" modifiers:cmd forCommand:findCommand]); [coordinator refreshMenuAndMacros];
    REQUIRE([find.keyEquivalent isEqual:@"f"]);
    // A clean editor closes and writes. Nothing is asked.
    TSMacroTreeNode *cleanNode=[TSMacroTreeNode nodeWithName:@"Clean" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *cleanRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [cleanRoot addChild:cleanNode];
    TestEditor *cleanEditor=[TestEditor new]; cleanEditor.testOutline.rootOfTree=cleanRoot;
    [cleanEditor rememberOriginalShortcutKeys];
    int cleanPrompts=cleanEditor.prompts, cleanLoads=reloads;
    REQUIRE([cleanEditor windowShouldClose:cleanEditor.testWindow] && cleanEditor.prompts==cleanPrompts && reloads==cleanLoads+1);
    // Sent back to editing: a later automatic save stays quiet, and closing asks once.
    TSMacroTreeNode *backNode=[TSMacroTreeNode nodeWithName:@"Back" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *backRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [backRoot addChild:backNode];
    TestEditor *backEditor=[TestEditor new]; backEditor.testOutline.rootOfTree=backRoot;
    [backEditor rememberOriginalShortcutKeys]; backNode.key=@"F";
    [backEditor setValue:@YES forKey:@"dataTouched"]; backEditor.answer=NSAlertFirstButtonReturn;
    int backPrompts=backEditor.prompts, backLoads=reloads;
    [backEditor savePressed:nil];
    REQUIRE(backEditor.prompts==backPrompts+1 && reloads==backLoads);
    REQUIRE(![backEditor autosaveMacroEdits] && backEditor.prompts==backPrompts+1);
    REQUIRE(![backEditor windowShouldClose:backEditor.testWindow] && backEditor.prompts==backPrompts+2 && backEditor.testWindow.closes==0);
    // Save Anyway records the key, so the same key does not ask again.
    TSMacroTreeNode *anywayNode=[TSMacroTreeNode nodeWithName:@"Anyway" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *anywayRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [anywayRoot addChild:anywayNode];
    TestEditor *anywayEditor=[TestEditor new]; anywayEditor.testOutline.rootOfTree=anywayRoot;
    [anywayEditor rememberOriginalShortcutKeys]; anywayNode.key=@"F";
    [anywayEditor setValue:@YES forKey:@"dataTouched"]; anywayEditor.answer=NSAlertSecondButtonReturn;
    [anywayEditor savePressed:nil];
    REQUIRE(anywayEditor.prompts==1 && [anywayNode.key isEqual:@"F"]);
    int anywayPrompts=anywayEditor.prompts, anywayLoads=reloads;
    [anywayEditor setValue:@YES forKey:@"dataTouched"];
    REQUIRE([anywayEditor autosaveMacroEdits] && anywayEditor.prompts==anywayPrompts && reloads==anywayLoads+1);
    puts("PASS: closing and saving ask once, then stay quiet while the same conflict remains");
    // Each edit that can change a macro writes it.
    TSMacroTreeNode *touchNode=[TSMacroTreeNode nodeWithName:@"Touch" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *touchRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [touchRoot addChild:touchNode];
    TestEditor *touch=[TestEditor new]; touch.testOutline.rootOfTree=touchRoot;
    touch.shortcutStatus=[NSTextField wrappingLabelWithString:@""];
    [touch rememberOriginalShortcutKeys]; touch.previousItem=touchNode;
    int touchLoads=reloads;
    [touch setValue:@YES forKey:@"dataTouched"]; [touch setPendingShortcut:@"Y"]; REQUIRE(reloads==touchLoads+1);
    touchLoads=reloads; [touch setValue:@YES forKey:@"dataTouched"]; [touch nameFieldAction:nil]; REQUIRE(reloads==touchLoads+1);
    touch.previousItem=nil; touchLoads=reloads; [touch setValue:@YES forKey:@"dataTouched"]; [touch textDidChange:nil]; REQUIRE(reloads==touchLoads+1);
    touchLoads=reloads; [touch setValue:@YES forKey:@"dataTouched"]; [touch outlineViewSelectionChanged:nil]; REQUIRE(reloads==touchLoads+1);
    touchLoads=reloads; [touch setValue:@YES forKey:@"dataTouched"]; [touch outlineViewItemsChanged:nil]; REQUIRE(reloads==touchLoads+1);
    puts("PASS: editing the name, contents, shortcut, selection, or list writes the macros");
    // After Return to Editing, quitting asks again. Each answer is the same as closing.
    NSString *plistBeforeQuit=[NSString stringWithContentsOfFile:plist encoding:NSUTF8StringEncoding error:NULL];
    TSMacroTreeNode *stayFirst=nil, *stayLater=nil;
    TestEditor *stay=EditorSentBackToEditing(@"Stay first", @"Stay later", &stayFirst, &stayLater);
    int stayPrompts=stay.prompts, stayLoads=reloads, stayReflects=stay.reflectCalls, stayCommits=stay.testWindow.commits;
    stay.answer=NSAlertFirstButtonReturn;
    REQUIRE(![stay prepareMacrosBeforeTermination]);
    REQUIRE(stay.prompts==stayPrompts+1 && reloads==stayLoads && [stay.details containsString:@"Stay later"]);
    // Return to Editing reflects again when it selects the macro. The commit itself is checked on Save Anyway.
    REQUIRE(stay.reflectCalls>stayReflects && stay.testWindow.commits==stayCommits+1);
    REQUIRE([stayFirst.key isEqual:@"Z"] && [stayLater.key isEqual:@"Z"]);
    REQUIRE([[NSString stringWithContentsOfFile:plist encoding:NSUTF8StringEncoding error:NULL] isEqual:plistBeforeQuit]);
    stay.testWindow.attachedSheet=[InvisibleSheetWindow new];
    int blockedPrompts=stay.prompts;
    REQUIRE(![stay prepareMacrosBeforeTermination] && stay.prompts==blockedPrompts);
    stay.testWindow.attachedSheet=nil;
    stay.testWindow.rejectCommit=YES;
    REQUIRE(![stay prepareMacrosBeforeTermination] && stay.prompts==blockedPrompts);
    stay.testWindow.rejectCommit=NO;
    TSMacroTreeNode *anywayFirst=nil, *anywayLater=nil;
    TestEditor *anywayQuit=EditorSentBackToEditing(@"Anyway first", @"Anyway later", &anywayFirst, &anywayLater);
    anywayQuit.answer=NSAlertSecondButtonReturn;
    int anywayQuitPrompts=anywayQuit.prompts, anywayQuitLoads=reloads;
    int anywayReflects=anywayQuit.reflectCalls, anywayCommits=anywayQuit.testWindow.commits;
    REQUIRE([anywayQuit prepareMacrosBeforeTermination] && anywayQuit.prompts==anywayQuitPrompts+1 && reloads==anywayQuitLoads+1);
    REQUIRE(anywayQuit.reflectCalls==anywayReflects+1 && anywayQuit.testWindow.commits==anywayCommits+1);
    NSDictionary *anywayQuitSaved=[NSDictionary dictionaryWithContentsOfFile:plist];
    REQUIRE([anywayFirst.key isEqual:@"Z"] && [anywayLater.key isEqual:@"Z"]);
    REQUIRE([anywayQuitSaved[@"submenu"][0][@"name"] isEqual:@"Anyway first"] && [anywayQuitSaved[@"submenu"][0][@"key"] isEqual:@"Z"]);
    REQUIRE([anywayQuitSaved[@"submenu"][1][@"name"] isEqual:@"Anyway later"] && [anywayQuitSaved[@"submenu"][1][@"key"] isEqual:@"Z"]);
    int afterLoads=reloads;
    [anywayQuit writeMacrosBeforeTermination:nil];
    REQUIRE(anywayQuit.prompts==anywayQuitPrompts+1 && reloads==afterLoads);
    TSMacroTreeNode *dropFirst=nil, *dropLater=nil;
    TestEditor *drop=EditorSentBackToEditing(@"Drop first", @"Drop later", &dropFirst, &dropLater);
    drop.answer=NSAlertThirdButtonReturn;
    int dropPrompts=drop.prompts, dropLoads=reloads;
    REQUIRE([drop prepareMacrosBeforeTermination] && drop.prompts==dropPrompts+1 && reloads==dropLoads+1);
    NSDictionary *dropSaved=[NSDictionary dictionaryWithContentsOfFile:plist];
    REQUIRE(!dropFirst.key.length && [dropLater.key isEqual:@"Z"]);
    REQUIRE([dropSaved[@"submenu"][0][@"key"] isEqual:@""] && [dropSaved[@"submenu"][1][@"key"] isEqual:@"Z"]);
    // The notification cannot cancel. It drops the new key instead of taking the later one.
    TSMacroTreeNode *noteFirst=[TSMacroTreeNode nodeWithName:@"Note first" content:@"KEEP" key:@"X"];
    TSMacroTreeNode *noteLater=[TSMacroTreeNode nodeWithName:@"Note later" content:@"KEEP" key:@"Z"];
    TSMacroTreeNode *noteRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [noteRoot addChildren:@[noteFirst, noteLater]];
    TestEditor *noteEditor=[TestEditor new]; noteEditor.testOutline.rootOfTree=noteRoot;
    [noteEditor rememberOriginalShortcutKeys]; noteFirst.key=@"Z";
    [noteEditor setValue:@YES forKey:@"dataTouched"]; noteEditor.answer=NSAlertFirstButtonReturn;
    int notePrompts=noteEditor.prompts, noteLoads=reloads;
    [noteEditor writeMacrosBeforeTermination:nil];
    NSDictionary *noteSaved=[NSDictionary dictionaryWithContentsOfFile:plist];
    REQUIRE(noteEditor.prompts==notePrompts && reloads==noteLoads+1 && !noteFirst.key.length && [noteLater.key isEqual:@"Z"]);
    REQUIRE([noteSaved[@"submenu"][0][@"key"] isEqual:@""] && [noteSaved[@"submenu"][1][@"key"] isEqual:@"Z"]);
    TestEditor *closed=[TestEditor new]; [closed dropWindowForTest];
    REQUIRE([closed prepareMacrosBeforeTermination] && closed.prompts==0);
    puts("PASS: quitting asks about a displaced shortcut; Return to Editing cancels, and the notification keeps the later key");
    // A successful save clears the failure, so the next failure and a following close each ask once.
    TSMacroTreeNode *failNode=[TSMacroTreeNode nodeWithName:@"Fail again" content:@"KEEP" key:@"Y"];
    TSMacroTreeNode *failRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [failRoot addChild:failNode];
    TestEditor *failEditor=[TestEditor new]; failEditor.testOutline.rootOfTree=failRoot;
    [failEditor rememberOriginalShortcutKeys]; failEditor.failWrite=YES;
    [failEditor setValue:@YES forKey:@"dataTouched"];
    int failAlerts=writeAlerts;
    REQUIRE(![failEditor autosaveMacroEdits] && writeAlerts==failAlerts+1);
    failEditor.failWrite=NO; [failEditor setValue:@YES forKey:@"dataTouched"];
    REQUIRE([failEditor autosaveMacroEdits] && writeAlerts==failAlerts+1);
    failEditor.failWrite=YES; [failEditor setValue:@YES forKey:@"dataTouched"];
    REQUIRE(![failEditor autosaveMacroEdits] && writeAlerts==failAlerts+2);
    REQUIRE(![failEditor windowShouldClose:failEditor.testWindow] && writeAlerts==failAlerts+3 && failEditor.testWindow.closes==0);
    puts("PASS: a successful automatic save reports the next failure, and closing reports it too");
    // A yielding default is not a warning and not a shortcut to remove, until an override reserves it.
    NSMenuItem *complete=[[NSMenuItem alloc] initWithTitle:@"Complete" action:NSSelectorFromString(@"completeLabelOrCitationKey:") keyEquivalent:@"j"];
    complete.identifier=@"TSShortcut.completeLabelOrCitationKey:.0"; complete.keyEquivalentModifierMask=cmd; [menu addItem:complete];
    [coordinator refreshMenuAndMacros];
    TSMacroTreeNode *yieldNode=[TSMacroTreeNode nodeWithName:@"Yield" content:@"KEEP" key:@"J"];
    TSMacroTreeNode *yieldRoot=[TSMacroTreeNode submenuNodeWithName:@"ROOT"]; [yieldRoot addChild:yieldNode];
    TestEditor *yieldEditor=[TestEditor new]; yieldEditor.testOutline.rootOfTree=yieldRoot;
    yieldEditor.shortcutStatus=[NSTextField wrappingLabelWithString:@""]; yieldEditor.previousItem=yieldNode;
    [yieldEditor rememberOriginalShortcutKeys]; [yieldEditor refreshShortcutConflicts];
    REQUIRE([store conflictsForMacroShortcuts:@[Candidate(@"Yield",@"j",cmd)]].count==0);
    REQUIRE([yieldEditor shortcutConflictForNode:yieldNode]==nil);
    [yieldEditor showShortcutStatus:@""];
    REQUIRE([yieldEditor removableMenuShortcutForStatus:yieldEditor.shortcutStatus.stringValue]==nil);
    NSMutableDictionary *yieldOverrides=[store valueForKey:@"overrides"];
    yieldOverrides[complete.identifier]=TSBinding(@"j", cmd);
    [coordinator refreshMenuAndMacros]; [yieldEditor refreshShortcutConflicts];
    NSArray *yieldHeld=[store conflictsForMacroShortcuts:@[Candidate(@"Yield",@"j",cmd)]];
    REQUIRE(yieldHeld.count==1 && [yieldHeld[0][@"other"][@"commandID"] isEqual:complete.identifier]);
    NSString *yieldReason=[yieldEditor shortcutConflictForNode:yieldNode];
    REQUIRE([yieldReason containsString:@"Complete"]);
    [yieldEditor showShortcutStatus:yieldReason];
    REQUIRE([yieldEditor removableMenuShortcutForStatus:yieldReason][@"commandID"]!=nil);
    puts("PASS: a yielding default is not a conflict until it is overridden");
} return 0; }
