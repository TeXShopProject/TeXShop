//
//  TSApplication.h
//  
//
//  Created by Richard Koch on 7/10/11.
//  Copyright 2011 University of Oregon. All rights reserved.
//

#import <AppKit/AppKit.h>

/// Whether macOS keeps TeXShop's windows for the next launch: the hidden setting RestoreWindows (YES unless set), read
/// once, after the settings are migrated at launch. When NO, no window is kept and none is restored.
FOUNDATION_EXPORT BOOL TSRestoresWindows(void);

/// When RestoreWindows is NO, makes a window one macOS does not keep (NSWindow.restorable); otherwise leaves it as it is.
FOUNDATION_EXPORT void TSApplyRestoreWindows(NSWindow *window);

/// When RestoreWindows is NO, applies TSApplyRestoreWindows to every window there is, to every window that becomes
/// key or main later. Called once, when TeXShop has finished launching; -terminate: applies it to every window again.
FOUNDATION_EXPORT void TSApplyRestoreWindowsToAllWindows(void);

@interface TSApplication : NSApplication

- (void)terminate:(id)sender;
- (IBAction)GotoLibraryTeXShop: (id)sender;
- (void)sendEvent:(NSEvent *)event;

@end
