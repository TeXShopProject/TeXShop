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
 

#import "TSDocument-SpreadCombine.h"
#import "MyPDFKitView.h"
#import "globals.h"

@implementation MyPDFKitView (ExternalEditor)


- (void)doErrorWithLine: (NSInteger)myErrorLine andPath: (NSString *)myErrorPath
{
    if (self.myDocument.syncEditorMethod == 1)
        [self sendLineToOtherEditor: myErrorLine forPath: myErrorPath];
    else if (self.myDocument.syncEditorMethod == 2)
        [self sendLineToTextMate: myErrorLine forPath: myErrorPath];
}


- (void)doExternalSync: (NSPoint)thePoint
{
    [self doNewExternalSync: thePoint];
}

- (void)allocateExternalSyncScanner
{
    NSString        *myFileName, *mySyncTeXFileName;
    const char      *fileString;
    
    myFileName = [[self.myDocument fileURL] path];
    if (! myFileName)
        return;
    mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
    if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
    {
        mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
        if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
            return;
    }
    
    if (external_scanner != NULL)
        synctex_scanner_free(external_scanner);
    external_scanner = NULL;
    fileString = [myFileName cStringUsingEncoding:NSUTF8StringEncoding];
    external_scanner = synctex_scanner_new_with_output_file(fileString, NULL, 1);
}



- (void)doNewExternalSync: (NSPoint)thePoint
{
  // The next line seems irrelevant, since this will only be called if the user asked for an external sync,
  // and since our response is the same for all external editors
  //  if ( (self.myDocument.syncMethod == 0) && (! [SUD boolForKey: TextMateSyncKey]) && (! [SUD boolForKey: OtherEditorSyncKey]))
  //      return;
    
    if ([self.myDocument isIllustratorPreview] || [self.myDocument isSpreadCombineResult])
        return;
    NSPoint windowPosition = thePoint;
    NSPoint kitPosition = [self convertPoint: windowPosition fromView:nil];
    PDFPage *thePage = [self pageForPoint: kitPosition nearest:YES];
    if (thePage == NULL)
        return;
    NSRect pageSize = [thePage boundsForBox: kPDFDisplayBoxMediaBox];
    NSPoint viewPosition = [self convertPoint: kitPosition toPage: thePage];
    NSInteger pageNumber = [[self document] indexForPage: thePage] + 1;
    CGFloat xCoordinate = viewPosition.x;
    CGFloat yOriginalCoordinate = viewPosition.y;
    CGFloat yCoordinate = pageSize.size.height - viewPosition.y;
    
    [self doExternalSyncTeXForPage: pageNumber x: xCoordinate y: yCoordinate yOriginal: yOriginalCoordinate];
    
}


- (void)doExternalSyncTeXForPage: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition
{
    NSString        *myFileName, *mySyncTeXFileName;
    const char      *theFoundFileName;
    NSString        *foundFileName;
    NSInteger       line;
    BOOL            gotSomething;
    NSString        *newFile;
    
    
    if (self.myDocument.useConTeXtSyncParser)
    {
        [self doExternalSyncTeXForPageConTeXt: pageNumber x: xPosition y: yPosition yOriginal: yOriginalPosition];
        return;
    }
        
    
    line = 0;
    foundFileName = NULL;
    
    myFileName = [[self.myDocument fileURL] path];
    if (! myFileName)
        return;
    mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
    if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
    {
        mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
        if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
            return;
    }
    
    // BEGINNING OF PARSE SYNCTEX INFO CODE
    [self allocateExternalSyncScanner];
    if (external_scanner == NULL)
        return;
    else {
        gotSomething = NO;
        if (synctex_edit_query(external_scanner, (int)pageNumber, xPosition, yPosition) > 0) {
            gotSomething = YES;
            synctex_node_p node;
            while ((node = synctex_scanner_next_result(external_scanner)) != NULL) {
                theFoundFileName = synctex_scanner_get_name(external_scanner, synctex_node_tag(node));
                if (theFoundFileName == NULL)
                    return;
                foundFileName = [NSString stringWithCString: theFoundFileName encoding:NSUTF8StringEncoding];
                line = synctex_node_line(node);
                break; // FIXME: use more nodes?
            }
            
            if (! gotSomething)
                return;
        }
        
        // A page without SyncTeX records finds no source (the folder would be sent to the editor otherwise).
        if (! gotSomething || foundFileName == nil)
            return;
        if ([foundFileName isAbsolutePath])
            newFile = [foundFileName stringByStandardizingPath];
        else
            newFile = [[[[[self.myDocument fileURL] path] stringByDeletingLastPathComponent] stringByAppendingPathComponent: foundFileName] stringByStandardizingPath];
        
  //      NSLog(@"the regular line is %d", line);
  //      NSLog(newFile);
        
        if (self.myDocument.syncEditorMethod == 1)
            [self sendLineToOtherEditor: line forPath: newFile];
        
        else if (self.myDocument.syncEditorMethod == 2)
            [self sendLineToTextMate: line forPath: newFile];
    }
}


- (void)doExternalSyncTeXForPageConTeXt: (NSInteger)pageNumber x: (CGFloat)xPosition y: (CGFloat)yPosition yOriginal: (CGFloat)yOriginalPosition
{
    NSString        *myFileName, *mySyncTeXFileName;
    NSString        *enginePath, *tetexBinPath, *alternateBinPath;
    NSDate          *myDate;
    NSMutableArray  *args;
    NSInteger       tolerance;
    NSNumber        *myNumber;
    
    
 
    myFileName = [[self.myDocument fileURL] path];
    if (! myFileName)
        return;
    mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex"];
    if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
    {
        mySyncTeXFileName = [[myFileName stringByDeletingPathExtension] stringByAppendingPathExtension: @"synctex.gz"];
        if (! [[NSFileManager defaultManager] fileExistsAtPath: mySyncTeXFileName])
            return;
    }
    
     if (self.myDocument.backwardSyncTaskExternal != nil) {
        if ([self.myDocument.backwardSyncTaskExternal isRunning])
            [self.myDocument.backwardSyncTaskExternal terminate];
        myDate = [NSDate date];
        while (([self.myDocument.backwardSyncTaskExternal isRunning]) && ([myDate timeIntervalSinceNow] > -0.5)) ;
        if (([self.myDocument.backwardSyncTaskExternal isRunning]) && ([self.myDocument.backwardSyncTaskExternal processIdentifier] > 0))
            kill([self.myDocument.backwardSyncTaskExternal processIdentifier], SIGKILL);
        self.myDocument.backwardSyncTaskExternal = nil;
        self.myDocument.backwardSyncTaskExternal = nil;
    }
    
    self.myDocument.backwardSyncTaskExternal = [[NSTask alloc] init];
    [self.myDocument.backwardSyncTaskExternal setCurrentDirectoryPath: [myFileName stringByDeletingLastPathComponent]];
    [self.myDocument.backwardSyncTaskExternal setEnvironment: [self.myDocument environmentForSubTask]];
    enginePath = [[NSBundle mainBundle] pathForResource:@"contextbackwardsyncwrap" ofType:nil inDirectory:@"Shellscripts"];
    tetexBinPath = [[SUD stringForKey:TetexBinPath] stringByExpandingTildeInPath];
    alternateBinPath = [[SUD stringForKey:AltPathKey] stringByExpandingTildeInPath];
 
    args = [NSMutableArray array];
    if (self.myDocument.useAlternatePath )
        [args addObject: alternateBinPath];
    else
        [args addObject: tetexBinPath];
    [args addObject: [[[myFileName  stringByStandardizingPath] stringByDeletingPathExtension] stringByAppendingPathExtension:@"synctex"]];
    
    tolerance = 30;
    
//    NSLog(@"Page %d x %f y %f  %d", pageNumber, xPosition, yPosition, tolerance);
    
    myNumber = [NSNumber numberWithInteger: pageNumber];
    [args addObject: [myNumber stringValue]];
    myNumber = [NSNumber numberWithFloat: xPosition];
    [args addObject: [myNumber stringValue]];
    myNumber = [NSNumber numberWithFloat: yPosition];
    [args addObject: [myNumber stringValue]];
    myNumber = [NSNumber numberWithInteger: tolerance];
    [args addObject: [myNumber stringValue]];
    
    self.myDocument.backwardSyncPipeExternal = [NSPipe pipe];
    self.myDocument.backwardSyncHandleExternal = [self.myDocument.backwardSyncPipeExternal fileHandleForReading];
    [self.myDocument.backwardSyncHandleExternal waitForDataInBackgroundAndNotify];
    [self.myDocument.backwardSyncTaskExternal setStandardOutput: self.myDocument.backwardSyncPipeExternal];
    if ((enginePath != nil) && ([[NSFileManager defaultManager] fileExistsAtPath: enginePath])) {
        [self.myDocument.backwardSyncTaskExternal setLaunchPath:enginePath];
        [self.myDocument.backwardSyncTaskExternal setArguments:args];
        [self.myDocument.backwardSyncTaskExternal launch];

    } else {
        self.myDocument.backwardSyncTaskExternal = nil;
    }
    
}
    
 
@end
