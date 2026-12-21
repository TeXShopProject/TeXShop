// A second source file that includes TSConsoleButtonRow.h, as the Experiment console does beside the
// console of a document: ConsoleAndSmallPanels.m lays out a row here first, so that the rows it lays out
// itself afterwards depend on what this file set up (the class of the observers, the keys).
#import <Cocoa/Cocoa.h>
#import "TSConsoleButtonRow.h"

NSView *ConsoleRowLaidOutInAnotherFile(void)
{
    if (!TSConsoleUsesGlassButtons()) return nil;
    if (@available(macOS 26.0, *)) {
        NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 504, 100)];
        NSButton *stop = [NSButton buttonWithTitle:@"Stop Experiment" target:nil action:NSSelectorFromString(@"abort:")];
        [host addSubview:stop];
        TSLayoutConsoleGlassButtons(host, @[], @[stop], 32);
        return host;
    }
    return nil;
}
