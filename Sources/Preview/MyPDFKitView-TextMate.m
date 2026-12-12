/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2019 Richard
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 */
 

#import "MyPDFKitView.h"
#import "TSDocument.h"
#import "TSExternalEditor.h"
#import "TSAlertQueue.h"

// Alerts about the external editors: one at a time for the whole application.
static NSString *const TSExternalEditorAlertGroup = @"TSExternalEditor";

@implementation MyPDFKitView (TextMate)

- (void) sendLineToTextMate: (NSInteger)aLine forPath: (NSString *)aPath
{
    [self sendLine:aLine forPath:aPath toEditor:TSExternalEditorTextMate];
}

- (void)sendLineToOtherEditor: (NSInteger)aLine forPath: (NSString *)aPath
{
    [self sendLine:aLine forPath:aPath toEditor:TSExternalEditorOther];
}

// The editor is looked for at every send, in the PATH TeXShop gives the programs it starts, and is started
// with that PATH in the folder of the source. The previous program started by this preview for the same
// editor is asked to end, without waiting for it.
- (void)sendLine:(NSInteger)aLine forPath:(NSString *)aPath toEditor:(TSExternalEditorKind)kind
{
    // No source file (an untitled document): there is nothing to show in the editor.
    if ([aPath length] == 0)
        return;

    NSTask *previous = (kind == TSExternalEditorTextMate) ? textMateTask : otherEditorTask;
    if ([previous isRunning])
        [previous terminate];
    if (kind == TSExternalEditorTextMate)
        textMateTask = nil;
    else
        otherEditorTask = nil;

    TSDocument *document = self.myDocument;
    NSDictionary *environment = (document != nil) ? [document environmentForSubTask] : [[NSProcessInfo processInfo] environment];
    NSString *name = TSExternalEditorName(kind);
    NSString *program = TSExternalEditorProgram(kind, NSHomeDirectory(), [environment objectForKey:@"PATH"]);
    if (program == nil) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"%@ was not found.", @"An external editor program (mate, othereditor) was not found"), name];
        [[TSAlertQueue sharedQueue] showAlert:alert group:TSExternalEditorAlertGroup];
        return;
    }

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:program isDirectory:NO];
    task.arguments = TSExternalEditorArguments(kind, aLine, aPath);
    task.currentDirectoryURL = [NSURL fileURLWithPath:[aPath stringByDeletingLastPathComponent] isDirectory:YES];
    task.environment = environment;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"%@ could not be started.", @""), name];
        alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", program, error.localizedDescription ?: @""];
        [[TSAlertQueue sharedQueue] showAlert:alert group:TSExternalEditorAlertGroup];
        return;
    }
    if (kind == TSExternalEditorTextMate)
        textMateTask = task;
    else
        otherEditorTask = task;
}

@end
