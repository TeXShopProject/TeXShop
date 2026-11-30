//
//  TSApplication.m
//  
//
//  Created by Richard Koch on 7/10/11.
//  Copyright 2011 University of Oregon. All rights reserved.
//

#import "TSApplication.h"
#import "TSDocumentController.h"
#import "TSDocument.h"
#import "globals.h"
#import "TSAboutCredits.h"

BOOL TSRestoresWindows(void)
{
    static BOOL restores;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        restores = [NSUserDefaults.standardUserDefaults boolForKey:RestoreWindowsKey];
    });
    return restores;
}

void TSApplyRestoreWindows(NSWindow *window)
{
    if (!TSRestoresWindows())
        window.restorable = NO;
}

void TSApplyRestoreWindowsToAllWindows(void)
{
    if (TSRestoresWindows())
        return;
    for (NSWindow *window in NSApp.windows)
        TSApplyRestoreWindows(window);
    for (NSNotificationName name in @[NSWindowDidBecomeKeyNotification, NSWindowDidBecomeMainNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:NSWindow.class])
                TSApplyRestoreWindows(note.object);
        }];
    // A window shown without becoming key or main (a console ordered behind) is caught before TeXShop quits.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        for (NSWindow *window in NSApp.windows)
            TSApplyRestoreWindows(window);
    }];
}

@implementation TSApplication

- (id)init
{
    self = [super init];
    if (self) {
        // Initialization code here.
        
    }
    
    if ([[NSUserDefaults standardUserDefaults] boolForKey:IgnoreStartOnRebootKey] == YES)
        [self disableRelaunchOnLogin];

    return self;
}

// Every window macOS kept comes back through here. With RestoreWindows NO, none does: also windows kept by an
// earlier launch, before the setting was changed.
- (BOOL)restoreWindowWithIdentifier:(NSUserInterfaceItemIdentifier)identifier state:(NSCoder *)state completionHandler:(void (^)(NSWindow *, NSError *))completionHandler
{
    if (!TSRestoresWindows()) {
        completionHandler(nil, nil);
        return YES;
    }
    return [super restoreWindowWithIdentifier:identifier state:state completionHandler:completionHandler];
}

- (void)terminate:(id)sender;
{
    
/*
    
    NSArray *myDocuments = [[TSDocumentController sharedDocumentController]  documents];
    id obj;
    i = 0;
    while (i < [myDocuments count]) {
        j = i;
        obj = [myDocuments objectAtIndex:j];
        i++;
        skip = [(TSDocument *)obj skipTextWindow];
        // NSLog(@"considered");
        if (skip) {
            // NSLog(@"will close");
// Yusuke Terada patch to avoid crash at close
            id pdfWindow = [(TSDocument *)obj pdfWindow];
            id pdfKitWindow = [(TSDocument *)obj pdfKitWindow];
            
            if (pdfWindow && [pdfWindow respondsToSelector:@selector(isVisible)] && [pdfWindow isVisible] && [pdfWindow respondsToSelector:@selector(performClose:)])[pdfWindow performClose:self];
            else if (pdfKitWindow && [pdfKitWindow respondsToSelector:@selector(isVisible)] && [pdfKitWindow isVisible] && [pdfKitWindow respondsToSelector:@selector(performClose:)])
                [pdfKitWindow performClose:self];
// end of patch
            // [(TSDocument *)obj close];
            // NSLog(@"called close");
        }
    }
 
 */

    [super terminate:sender];
}

- (void)sendEvent:(NSEvent *)anEvent
{
    [super sendEvent:anEvent];
}


// About TeXShop shows the standard panel; its credits start with a link to the web site.
- (void)orderFrontStandardAboutPanel:(id)sender
{
    NSAttributedString *credits = TSAboutCreditsWithWebsiteLink(TSAboutBundleCredits([NSBundle mainBundle]));
    [self orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionCredits: credits}];
}

- (IBAction)GotoLibraryTeXShop: (id)sender;
{
    NSString *myString = @"~/Library/TeXShop";
    myString = [myString stringByExpandingTildeInPath];
    [[NSWorkspace sharedWorkspace] openFile:myString withApplication: @"Finder"];
}

@end
