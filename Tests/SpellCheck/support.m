#import "../TestAppKitIsolation.h"
// Learned-word lookup and Find Next, with a stand-in spell checker that never
// learns, ignores or forgets words.
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "TSSpellSupport.h"
#import "TSSpellExclusions.h"
#import "TSOwnTextFileOpening.h"
#import "SessionChecker.h"

static NSMutableArray<NSString *> *sAsked;
static NSUInteger sOffMain, sChecks;
static NSMutableArray<NSString *> *sChecked;
static NSString *sDocumentLanguage = @"en";
@implementation SessionChecker
+ (instancetype)sharedSpellChecker { static SessionChecker *checker; if (!checker) checker = [self new]; return checker; }
- (BOOL)hasLearnedWord:(NSString *)word
{
    if (![NSThread isMainThread]) sOffMain++;
    [sAsked addObject:word];
    return [word isEqualToString:@"zzlearned"] || [word isEqualToString:@"München"];
}
- (void)unlearnWord:(NSString *)word { abort(); }
- (NSString *)language { return sDocumentLanguage; }
- (NSArray *)availableLanguages { return @[@"en", @"de", @"el"]; }
- (NSArray *)guessesForWordRange:(NSRange)range inString:(NSString *)string language:(NSString *)language inSpellDocumentWithTag:(NSInteger)tag { self.guessedWord=[string substringWithRange:range]; return self.guesses; }
- (void)updateSpellingPanelWithMisspelledWord:(NSString *)word {}
- (NSRange)checkSpellingOfString:(NSString *)s startingAt:(NSInteger)start language:(NSString *)language
                          wrap:(BOOL)wrap inSpellDocumentWithTag:(NSInteger)tag wordCount:(NSInteger *)count
{
    sChecks++;
    [sChecked addObject:[NSString stringWithFormat:@"%@:%@", language ?: @"-",
        [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""]]];
    return [s rangeOfString:@"zzbad" options:0 range:NSMakeRange((NSUInteger)start, s.length - (NSUInteger)start)];
}
@end
// TeXShop's document controller, as far as opening the rules file needs it: nothing is opened.
@interface RulesOpeningController : NSDocumentController <TSOwnTextFileOpening>
@property (copy) NSString *openedPath;
@property BOOL displayed;
@end
@implementation RulesOpeningController
- (void)openOwnTextFileAtURL:(NSURL *)url completionHandler:(void (^)(NSDocument *))completionHandler
{ self.openedPath = url.path; self.displayed = YES; }
@end
@interface SupportTextView : NSTextView @end
@implementation SupportTextView
- (void)showFindIndicatorForRange:(NSRange)range {}
@end

static void Spin(double seconds)
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (until.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
}

static NSArray<NSString *> *Find(NSString *text, BOOL masked, double *callSeconds, NSUInteger *turns)
{
    __block NSArray<NSString *> *found = nil;
    __block NSUInteger between = 0;
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    [TSSpellSupport findLearnedWordsInText:text masked:masked completion:^(NSArray<NSString *> *words) { found = words; }];
    *callSeconds = CFAbsoluteTimeGetCurrent() - start;
    // Count main-queue turns that run while the lookup is going on.
    __block void (^tick)(void) = ^{ if (!found) { between++; dispatch_async(dispatch_get_main_queue(), tick); } };
    dispatch_async(dispatch_get_main_queue(), tick);
    for (int k = 0; k < 2000 && !found; k++) Spin(.01);
    tick = nil;
    *turns = between;
    return found;
}

int main(void)
{
    @autoreleasepool {
        TSInstallAppKitIsolation(); [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        sAsked = [NSMutableArray array];
        sChecked = [NSMutableArray array];
        int failures = 0;

        NSMutableString *text = [NSMutableString stringWithString:
            @"\\includegraphics{zzfigure} Hello zzlearned \\label{zzlabel} M\\\"unchen $zzmath$\n"];
        for (NSUInteger k = 0; k < 20000; k++) [text appendFormat:@"w%lux ", (unsigned long)k];
        double seconds; NSUInteger turns;
        NSArray<NSString *> *found = Find(text, YES, &seconds, &turns);
        NSSet<NSString *> *asked = [NSSet setWithArray:sAsked];
        printf("masked text: learned=%s, %lu words looked up, call returned after %.1f ms, %lu main-queue turns during the lookup, %lu lookups off the main thread\n",
               [[found componentsJoinedByString:@","] UTF8String], (unsigned long)sAsked.count, seconds * 1000, (unsigned long)turns, (unsigned long)sOffMain);
        if (![found isEqualToArray:@[@"München", @"zzlearned"]]) { puts("FAIL: learned words"); failures++; }
        for (NSString *markup in @[@"includegraphics", @"zzfigure", @"label", @"zzlabel", @"zzmath", @"unchen"])
            if ([asked containsObject:markup]) { printf("FAIL: markup word '%s' looked up\n", markup.UTF8String); failures++; }
        if (sOffMain) { puts("FAIL: spell checker used off the main thread"); failures++; }
        if (seconds > 0.05 || turns < 10) { puts("FAIL: lookup blocks the main thread"); failures++; }

        [sAsked removeAllObjects];
        found = Find(text, NO, &seconds, &turns);
        asked = [NSSet setWithArray:sAsked];
        printf("plain text: %lu words looked up, includegraphics looked up=%d\n", (unsigned long)sAsked.count, [asked containsObject:@"includegraphics"]);
        if (![asked containsObject:@"includegraphics"] || ![found containsObject:@"zzlearned"]) { puts("FAIL: plain text words"); failures++; }

        // Find Next: neighbouring segments in the same language go to the checker
        // together; segments without words are not checked on their own.
        NSTextView *view = [[SupportTextView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
        view.string = @"one \\foreignlanguage{english}{two} three \\foreignlanguage{german}{vier} "
                      @"\\foreignlanguage{german}{ } \\foreignlanguage{german}{fuenf} six zzbad";
        TSSpellMask *mask = [[TSSpellExclusions sharedExclusions] maskForText:view.string];
        NSString *word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
        printf("Find Next: %lu segments, %lu checker calls (%s), found %s\n", (unsigned long)mask.languageSegments.count,
               (unsigned long)sChecks, [[sChecked componentsJoinedByString:@" | "] UTF8String], word.UTF8String);
        NSArray *expected = @[@"-:one{two}three{", @"de:vier}{}{fuenf", @"-:}sixzzbad"];
        if (![word isEqualToString:@"zzbad"] || ![sChecked isEqualToArray:expected]) { puts("FAIL: Find Next runs"); failures++; }

        // Ancient Greek (Greek with breathings, circumflexes, grave accents) is not
        // checked: the system's Greek dictionary is for modern Greek (#104).
        [sChecked removeAllObjects];
        view.string = @"one \\foreignlanguage{greek}{ἀσκόν zzbad} two \\foreignlanguage{greek}{σπίτι zzbad}";
        mask = [[TSSpellExclusions sharedExclusions] maskForText:view.string];
        word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
        printf("Ancient Greek passage: %s\n", [[sChecked componentsJoinedByString:@" | "] UTF8String]);
        if (![word isEqualToString:@"zzbad"] || ![sChecked isEqualToArray:@[@"-:one{", @"-:}two{", @"el:σπίτιzzbad}"]]) {
            puts("FAIL: a passage of Ancient Greek is checked"); failures++;
        }
        // Two pieces marked as Greek with only a blank between them are one paragraph.
        [sChecked removeAllObjects];
        view.string = @"\\foreignlanguage{greek}{ἀσκόν} \\foreignlanguage{greek}{zzbad}\n\n\\foreignlanguage{greek}{σπίτι zzbad}";
        view.selectedRange = NSMakeRange(0, 0);
        mask = [[TSSpellExclusions sharedExclusions] maskForText:view.string];
        word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
        printf("Ancient Greek in two pieces: %s; found at %lu\n", [[sChecked componentsJoinedByString:@" | "] UTF8String], (unsigned long)view.selectedRange.location);
        if (![word isEqualToString:@"zzbad"] || view.selectedRange.location != [view.string rangeOfString:@"zzbad" options:NSBackwardsSearch].location) {
            puts("FAIL: Ancient Greek in two pieces marked as Greek"); failures++;
        }
        view.selectedRange = NSMakeRange(0, 0);
        sDocumentLanguage = @"el";
        // Greek marked as Greek in a Greek document is in the same paragraph as the text around it,
        // and so is Greek on the other side of a piece without words in another language.
        for (NSString *text in @[@"\\foreignlanguage{greek}{ἀσκόν} zzbad\n\nσπίτι zzbad",
                                 @"ἀσκόν \\foreignlanguage{greek}{zzbad}\n\nσπίτι zzbad",
                                 @"ἀσκόν \\foreignlanguage{german}{--} zzbad\n\nσπίτι zzbad",
                                 @"ἐν ἀρχῇ zzbad\n\nσπίτι zzbad", @"\\selectlanguage{greek}τὸν zzbad\n  \nσπίτι zzbad",
                                 @"ὁ\u0300 zzbad\n\nσπίτι zzbad", @"\\foreignlanguage{greek}{ε\u0313ν zzbad}\n\nσπίτι zzbad"]) {
            [sChecked removeAllObjects];
            view.string = text;
            mask = [[TSSpellExclusions sharedExclusions] maskForText:text];
            word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
            NSRange first = [text rangeOfString:@"zzbad"], second = [text rangeOfString:@"zzbad" options:NSBackwardsSearch];
            BOOL typingFirst = [TSSpellSupport mask:mask excludesSpellingInRange:first];
            BOOL typingSecond = [TSSpellSupport mask:mask excludesSpellingInRange:second];
            printf("Greek document: %s; while typing, first zzbad excluded=%d, second=%d\n",
                   [[sChecked componentsJoinedByString:@" | "] UTF8String], typingFirst, typingSecond);
            if (![word isEqualToString:@"zzbad"] || sChecked.count != 1 || ![sChecked.firstObject hasSuffix:@"σπίτιzzbad"] || !typingFirst || typingSecond) {
                puts("FAIL: a paragraph of Ancient Greek in a Greek document"); failures++;
            }
        }
        // Find Next from the last paragraph, after a paragraph of Ancient Greek, checks only
        // what follows the insertion point.
        [sChecked removeAllObjects];
        view.string = @"σπίτι\n\nἀσκόν\n\nzzbad";
        view.selectedRange = NSMakeRange(14, 0);
        mask = [[TSSpellExclusions sharedExclusions] maskForText:view.string];
        word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
        printf("Greek document, from the last paragraph: %s\n", [[sChecked componentsJoinedByString:@" | "] UTF8String]);
        if (![word isEqualToString:@"zzbad"] || ![sChecked.firstObject isEqualToString:@"-:zzbad"]) {
            puts("FAIL: Find Next from a paragraph after Ancient Greek"); failures++;
        }
        view.selectedRange = NSMakeRange(0, 0);
        // A letter of the Greek Extended block that is the same as a monotonic one (ί with
        // oxia, U+1F77) is modern Greek; a comment line does not end a paragraph.
        // A line blank in the source ends a paragraph even inside an environment the rules skip,
        // whether it is empty or has spaces.
        // A breathing on a Latin letter, or on a Greek sign that is not a letter, is not polytonic
        // Greek; Ancient Greek in another language does not leave out the Greek after it.
        for (NSArray<NSString *> *pair in @[@[@"σπ\u1F77τι zzbad", @"-:σπ\u1F77τιzzbad", @"checked"],
                                             @[@"σπίτι m\u0313 zzbad", @"-:σπίτιm\u0313zzbad", @"checked"],
                                             @[@"σπίτι \u0375\u0313 zzbad", @"-:σπίτι\u0375\u0313zzbad", @"checked"],
                                             @[@"\\foreignlanguage{german}{ἀσκόν} zzbad\n\nσπίτι zzbad", @"de:{ἀσκόν", @"checked"],
                                             @[@"ἀσκόν\n% note\nzzbad\n\nσπίτι zzbad", @"-:σπίτιzzbad", @"excluded"],
                                             @[@"ἀσκόν\n\\begin{verbatim}\n  \n\\end{verbatim}\nzzbad", @"-:zzbad", @"checked"],
                                             @[@"ἀσκόν\n\\begin{verbatim}\n\n\\end{verbatim}\nzzbad", @"-:zzbad", @"checked"]]) {
            [sChecked removeAllObjects];
            view.string = pair[0];
            mask = [[TSSpellExclusions sharedExclusions] maskForText:view.string];
            word = [TSSpellSupport findNextMisspellingInTextView:view mask:mask];
            NSRange first = [view.string rangeOfString:@"zzbad"];
            BOOL typing = [TSSpellSupport mask:mask excludesSpellingInRange:first];
            BOOL ancient = [pair[2] isEqualToString:@"excluded"];
            printf("Greek document: %s; first zzbad excluded while typing=%d\n", [[sChecked componentsJoinedByString:@" | "] UTF8String], typing);
            if (![word isEqualToString:@"zzbad"] || ![sChecked.firstObject isEqualToString:pair[1]] || typing != ancient) {
                puts("FAIL: what counts as Ancient Greek, and where its paragraph ends"); failures++;
            }
        }
        // Check While Typing asks about every word: in a long text, that stays quick.
        NSMutableString *longText = [NSMutableString string];
        for (NSUInteger line = 0; line < 4000; line++) [longText appendString:line % 50 == 0 ? @"ἀσκόν\n" : @"σπίτι\n"];
        mask = [[TSSpellExclusions sharedExclusions] maskForText:longText];
        NSDate *start = [NSDate date];
        NSUInteger excluded = 0;
        for (NSUInteger i = 0; i < longText.length; i += 6)
            excluded += [TSSpellSupport mask:mask excludesSpellingInRange:NSMakeRange(i, 5)];
        NSTimeInterval typingSeconds = -start.timeIntervalSinceNow;
        printf("Check While Typing over 4000 lines of Greek: %.0f ms, %lu words excluded\n", typingSeconds * 1000, (unsigned long)excluded);
        if (typingSeconds > 0.5 || excluded != 4000) { puts("FAIL: Check While Typing in a long Greek text"); failures++; }
        // One long line with many pieces in another language stays quick too; the German words end
        // the Ancient Greek before them, so the last word is checked.
        NSMutableString *longLine = [NSMutableString string];
        for (NSUInteger pair = 0; pair < 4000; pair++) [longLine appendString:@"ἀσκόν \\foreignlanguage{german}{Buch} "];
        [longLine appendString:@"zzbad"];
        mask = [[TSSpellExclusions sharedExclusions] maskForText:longLine];
        start = [NSDate date];
        BOOL lastExcluded = [TSSpellSupport mask:mask excludesSpellingInRange:[longLine rangeOfString:@"zzbad"]];
        NSTimeInterval lineSeconds = -start.timeIntervalSinceNow;
        printf("Check While Typing in one line of 4000 pieces: %.0f ms, zzbad excluded=%d\n", lineSeconds * 1000, lastExcluded);
        if (lineSeconds > 0.1 || lastExcluded) { puts("FAIL: Check While Typing in one long line"); failures++; }

        sDocumentLanguage = @"en";
        mask = [[TSSpellExclusions sharedExclusions] maskForText:@"ἀσκόν zzbad"];
        if ([TSSpellSupport mask:mask excludesSpellingInRange:NSMakeRange(6, 5)]) {
            puts("FAIL: text outside Greek passages of an English document is excluded"); failures++;
        }

        // Editing the exclusion rules is offered only while TeX-aware spell checking is on.
        // The setting is given in the argument domain, which is not saved.
        NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(editSpellingExclusions:) keyEquivalent:@""];
        NSMenuItem *forget = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(forgetLearnedWords:) keyEquivalent:@""];
        for (NSNumber *on in @[@NO, @YES]) {
            [[NSUserDefaults standardUserDefaults] setVolatileDomain:@{@"TeXAwareSpellChecking": on} forName:NSArgumentDomain];
            if ([TSSpellSupport validateMenuItem:edit] != on.boolValue || ![TSSpellSupport validateMenuItem:forget]) {
                printf("FAIL: Edit Spelling Exclusions menu item with TeX-aware spell checking %s\n", on.boolValue ? "on" : "off");
                failures++;
            }
        }

        // Edit Spelling Exclusions opens the rules file in TeXShop; TSDocument reads it in UTF-8 (run-texshop-own-files.py).
        // NSWorkspace's openURL: is replaced so that nothing is opened; it records the URL.
        __block NSURL *workspaceOpened = nil;
        method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)),
                                 imp_implementationWithBlock(^BOOL(id workspace, NSURL *url) { workspaceOpened = url; return YES; }));
        [[NSUserDefaults standardUserDefaults] setVolatileDomain:@{@"UseExternalEditor": @NO} forName:NSArgumentDomain];
        RulesOpeningController *controller = [RulesOpeningController new];
        if ([NSDocumentController sharedDocumentController] != controller) { puts("FAIL: the rules controller is the shared controller"); failures++; }
        [TSSpellSupport editSpellingExclusions:nil];
        if (![controller.openedPath isEqualToString:[TSSpellExclusions userRulesPath]] || !controller.displayed || workspaceOpened) {
            printf("FAIL: Edit Spelling Exclusions opens the rules file in TeXShop (%s)\n", controller.openedPath.UTF8String);
            failures++;
        }
        // With an external editor too: TSDocument edits TeXShop's own files in TeXShop (run-texshop-own-files.py).
        controller.openedPath = nil;
        [[NSUserDefaults standardUserDefaults] setVolatileDomain:@{@"UseExternalEditor": @YES} forName:NSArgumentDomain];
        [TSSpellSupport editSpellingExclusions:nil];
        if (![controller.openedPath isEqualToString:[TSSpellExclusions userRulesPath]] || workspaceOpened) {
            puts("FAIL: with an external editor, Edit Spelling Exclusions opens the rules file in TeXShop");
            failures++;
        }
        [[NSUserDefaults standardUserDefaults] setVolatileDomain:@{} forName:NSArgumentDomain];

        if (failures) return 1;
        puts("PASS: learned words looked up among the checked words without blocking; Find Next checks one run per language and leaves out Ancient Greek; the rules file opens in TeXShop, with or without an external editor.");
    }
    return 0;
}
