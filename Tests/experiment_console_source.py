"""The production Experiment console controller, as the checks compile it: its
source, and the stubs it needs (encoding filters copied from their source,
theme colors and preferences)."""
from pathlib import Path
from source_tree import advanced_find_syntax_sources


def cut(text, start, end):
    a = text.index(start)
    return text[a:text.index(end, a)]


def detector_source(root):
    """The wait detector the consoles share; the controller is compiled with it."""
    return str(Path(root) / 'Sources/Typesetting/TSConsoleWaitDetector.m')


def controller_source(root):
    return (Path(root) / 'Sources/Typesetting/TSExperimentConsoleController.m').read_text().replace('#import "TSEncodingSupport.h"', '').replace('#import "globals.h"', '')


def prefix(root):
    enc = (Path(root) / 'Sources/App/TSEncodingSupport.m').read_text(encoding='latin1')
    helpers = cut(enc, '// UTF-8 in which each byte that does not start or continue a valid character is replaced', '// The byte order mark that starts data')
    japanese = cut(enc, '// Japanese encodings read the byte 0x5C', '- (BOOL)ptexUtfOutputCheck:')
    filters = enc[enc.index('// replace backslashes by yens'):].rstrip() + '\n'
    return PREFIX.replace('HELPERS', helpers).replace('JAPANESE', japanese).replace('FILTERS', filters)


PREFIX = r'''
#import <Cocoa/Cocoa.h>
#import "TestAppKitIsolation.h"
#import "TSExperimentJob.h"
#import "TSColorSupport.h"
#import "TSEncodingSupport.h"
typedef enum { kNoFilterMode = 0, kMacJapaneseFilterMode = 1, kOtherJapaneseFilterMode = 2 } TSFilterMode;
static TSFilterMode g_shouldFilter = kNoFilterMode;
static NSString *yenString = @"\u00a5";
@implementation TSEncodingSupport
+ (instancetype)sharedInstance { static TSEncodingSupport *s; if (!s) s = [self new]; return s; }
HELPERS
JAPANESE
@end
FILTERS
static NSDictionary *liteColors;
static NSDictionary *darkColors;
@implementation TSColorSupport
+ (id)sharedInstance { static id s; if (!s) s = [self new]; return s; }
- (NSColor *)opaqueColorForKey:(NSString *)key fromDictionary:(NSDictionary *)theme isWindowDark:(BOOL)dark
{ return theme[key] ?: (dark ? NSColor.blackColor : NSColor.whiteColor); }
@end
// Show Console: behind is "when error occurs"; consoleBehavior, when not negative, is the value read.
static BOOL behind, redAfterError;
static NSInteger consoleBehavior = -1;
@interface TestDefaults : NSObject
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (float)floatForKey:(NSString *)key;
@end
@implementation TestDefaults
- (NSString *)stringForKey:(NSString *)key { return @"Menlo"; }
- (float)floatForKey:(NSString *)key { return 15; }
- (BOOL)boolForKey:(NSString *)key
{
    if ([key isEqualToString:@"RedConsoleAfterError"]) return redAfterError;
    return [key isEqualToString:@"ConsoleBehavior"] ? [self integerForKey:key] != 0 : YES;
}
- (NSInteger)integerForKey:(NSString *)key
{
    if ([key isEqualToString:@"ConsoleBehavior"]) return consoleBehavior >= 0 ? consoleBehavior : behind;
    return 0;
}
@end
#define SUD ((TestDefaults *)[TestDefaults new])
#define SourceColorChangedNotification @"SourceColorChanged"
#define ConsoleFontNameKey @"ConsoleFontName"
#define ConsoleFontSizeKey @"ConsoleFontSize"
#define ConsoleFontChangedNotification @"ConsoleFontChanged"
#define ConsoleBehaviorKey @"ConsoleBehavior"
#define BringPdfFrontOnTypesetKey @"BringPdfFront"
#define RedConsoleAfterErrorKey @"RedConsoleAfterError"
'''


def advanced_find_sources(root, tmp):
    """The Experiment output is a TSAdvancedFindTextView: the sources of Sources/Find, with what the panel's fields need
    of the shared syntax coloring. The tests that use this define their own TSColorSupport (see prefix), so the
    stand-in for it is left out."""
    syntax = [str(p) for p in advanced_find_syntax_sources(root) if p.name != 'TSColorSupportStub.m']
    return [str(p) for p in sorted((Path(root) / 'Sources/Find').glob('*.m'))] + syntax
