#!/usr/bin/env python3
"""Annotations saved by themselves over the file all the pages were saved to (Issue #123), with the
production TSAnnotationAutosaver.m and TSAnnotationGuard.m, real PDFs and a private folder. Checks:
- a change is saved a little later, changes in quick succession once, and what Undo brings back too;
- a save waits while an annotation is dragged or its text typed, and while the question is up;
- a file changed, replaced or deleted by another is left as it is, and nothing is saved after that;
- a file that may not be replaced, or that cannot be written, leaves the annotations unsaved, and
  the file that was there stays complete also when the volume is full; no file is left behind;
- a file another puts there while the PDF is written, or just after, stays; so does a folder;
- once the file is gone, or another's, the annotations are unsaved again, also after Undo;
- changes without a pause are saved in the end;
- a symbolic link stays one; the permissions of the file stay.

--mutations [NAME ...] breaks each rule in turn; every mutation must make the test fail.
"""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import os, subprocess, sys, tempfile
from source_tree import include_args

root = Path(__file__).resolve().parents[1]
SAVER, GUARD = (root / 'Sources/Preview' / n for n in ('TSAnnotationAutosaver.m', 'TSAnnotationGuard.m'))
PROGRAM = r'''
#import <Cocoa/Cocoa.h>
#include <fcntl.h>
#include <sys/stat.h>
#import "TestAppKitIsolation.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationAutosaver.h"
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, m); failures++; } } while (0)
static void Wait(double seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }
// A save may take longer where the Mac is busy, and the next one then waits longer.
static BOOL Until(BOOL (^done)(void)) { for (int i = 0; i < 200 && !done(); i++) Wait(0.05); return done(); }
static PDFDocument *MakePDF(BOOL large)
{
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 200, 200);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    if (large) {
        NSMutableData *noise = [NSMutableData dataWithLength:1000 * 1000 * 4];
        arc4random_buf(noise.mutableBytes, noise.length);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef bitmap = CGBitmapContextCreate(noise.mutableBytes, 1000, 1000, 8, 4000, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGImageRef image = CGBitmapContextCreateImage(bitmap);
        CGContextDrawImage(context, box, image);
        CGImageRelease(image); CGContextRelease(bitmap); CGColorSpaceRelease(space);
    }
    CGPDFContextEndPage(context); CGPDFContextClose(context); CGContextRelease(context); CGDataConsumerRelease(consumer);
    return [[PDFDocument alloc] initWithData:data];
}
static void Annotate(PDFDocument *model, NSString *text)
{
    PDFAnnotation *note = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20, 20, 24, 24) forType:PDFAnnotationSubtypeText withProperties:nil];
    note.contents = text;
    [[model pageAtIndex:0] addAnnotation:note];
    TSAnnotationNoteEdit(model);
}
static NSUInteger Notes(NSURL *url)
{
    NSUInteger count = 0;
    for (PDFAnnotation *each in [[[PDFDocument alloc] initWithURL:url] pageAtIndex:0].annotations)
        count += [each.type isEqualToString:@"Text"];
    return count;
}
// Gives its data as PDFKit does; then something else happens before they are written.
@interface SlowDocument : PDFDocument
@property (copy) void (^meanwhile)(void);
@property (copy) NSArray<NSURL *> *writtenTo;
@property BOOL partly;     // writes a part of itself and answers YES, as PDFKit may on a full volume
@end
@implementation SlowDocument
- (BOOL)writeToURL:(NSURL *)url
{
    BOOL written = [super writeToURL:url];
    self.writtenTo = [self.writtenTo ?: @[] arrayByAddingObject:url];
    if (self.partly) truncate(url.fileSystemRepresentation, 600);
    if (self.meanwhile) self.meanwhile();
    return written;
}
@end
static NSData *Bytes(NSURL *url) { return [NSData dataWithContentsOfURL:url]; }
int main(int argc, char **argv) { @autoreleasepool {
    TSInstallAppKitIsolation();
    NSURL *folder = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES], *file = [folder URLByAppendingPathComponent:@"a.pdf"];
    NSURL *volume = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSFileManager *files = NSFileManager.defaultManager;
    __block NSUInteger saves = 0;
    __block BOOL editing = NO, allowed = YES;
    TSAnnotationAutosaver *(^start)(PDFDocument *, NSURL *) = ^(PDFDocument *model, NSURL *url) {
        CHECK(TSAnnotationWriteAllPages(model, url, nil), "the first save");
        TSAnnotationAutosaver *saver = [[TSAnnotationAutosaver alloc] initWithModel:model url:url delay:0.2];
        saver.isEditing = ^BOOL { return editing; };
        saver.mayReplace = ^BOOL(NSURL *place) { return allowed; };
        saver.didSave = ^(NSURL *place) { saves++; };
        return saver;
    };
    PDFDocument *model = MakePDF(NO);
    TSAnnotationAutosaver *saver = start(model, file);
    chmod(file.fileSystemRepresentation, 0640);
    Wait(0.4);
    CHECK(saves == 0 && !saver.stopped, "nothing changed: nothing is written");
    Annotate(model, @"1"); Wait(0.05); Annotate(model, @"2");
    CHECK(saves == 0, "not at once");
    Until(^BOOL { return saves == 1; }); Wait(0.5);
    CHECK(saves == 1 && Notes(file) == 2 && !TSAnnotationIsDirty(model), "two changes in quick succession are saved once");
    struct stat info;
    CHECK(stat(file.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0640, "the permissions stay");
    // Undo after a save is a change too.
    for (PDFAnnotation *each in [[model pageAtIndex:0].annotations copy])
        if ([each.contents isEqualToString:@"2"])
            [[model pageAtIndex:0] removeAnnotation:each];
    TSAnnotationRestoreContent(model, 1);
    CHECK(TSAnnotationIsDirty(model), "undone after a save: unsaved");
    CHECK(Until(^BOOL { return saves == 2; }) && Notes(file) == 1, "and saved");
    editing = YES; Annotate(model, @"3"); Wait(0.7);
    CHECK(saves == 2 && TSAnnotationIsDirty(model), "not while dragging or typing");
    editing = NO;
    CHECK(Until(^BOOL { return saves == 3; }) && Notes(file) == 2, "but after it");
    Annotate(model, @"4"); TSAnnotationSetBusy(model, YES); Wait(0.5);
    CHECK(saves == 3 && ![saver saveNow], "not while the question is up");
    TSAnnotationSetBusy(model, NO);
    CHECK([saver saveNow] && saves == 4 && [saver saveNow] && saves == 4, "at once when asked, and only what is unsaved");
    allowed = NO; Annotate(model, @"5");
    CHECK(![saver saveNow] && TSAnnotationIsDirty(model) && saves == 4 && !saver.stopped, "a file that may not be replaced now");
    allowed = YES;
    CHECK([saver saveNow] && saves == 5, "is saved to later");
    CHECK([files contentsOfDirectoryAtPath:folder.path error:NULL].count == 1, "nothing is left beside it");
    // Written by another application.
    [NSThread sleepForTimeInterval:0.02];
    NSData *other = [MakePDF(NO) dataRepresentation];
    [other writeToURL:file atomically:NO];
    Annotate(model, @"6"); Until(^BOOL { return saver.stopped; });
    CHECK([Bytes(file) isEqual:other] && saver.stopped && TSAnnotationIsDirty(model), "a file changed by another is left as it is, and the PDF stays unsaved");
    Annotate(model, @"7"); Wait(0.4);
    CHECK([Bytes(file) isEqual:other] && ![saver saveNow], "nothing is saved after that");
    // Deleted or moved.
    saver = start(model, file);
    [files removeItemAtURL:file error:NULL];
    Annotate(model, @"8");
    CHECK(![saver saveNow] && ![files fileExistsAtPath:file.path] && saver.stopped && TSAnnotationIsDirty(model), "a file that is gone is not made again");
    // Changed while the panel was up: saved without another change.
    CHECK(TSAnnotationWriteAllPages(model, file, nil), "saved");
    Annotate(model, @"9");
    saver = [[TSAnnotationAutosaver alloc] initWithModel:model url:file delay:0.1]; Until(^BOOL { return !TSAnnotationIsDirty(model); });
    CHECK(!TSAnnotationIsDirty(model), "what changed before it started is saved");
    [saver stop]; Annotate(model, @"10"); Wait(0.4);
    CHECK(![saver saveNow] && TSAnnotationIsDirty(model), "stopped, it saves nothing");
    // Changed in place by another, which keeps its size and its time.
    saver = start(model, file);
    __block struct stat kept;
    stat(file.fileSystemRepresentation, &kept);
    NSMutableData *same = [Bytes(file) mutableCopy];
    ((char *)same.mutableBytes)[same.length / 2] ^= 1;
    void (^inPlace)(NSData *) = ^(NSData *data) {
        FILE *f = fopen(file.fileSystemRepresentation, "r+"); fwrite(data.bytes, 1, data.length, f); fclose(f);
        utimensat(AT_FDCWD, file.fileSystemRepresentation, (struct timespec[2]){kept.st_atimespec, kept.st_mtimespec}, 0);
    };
    NSData *mine = Bytes(file);
    inPlace(mine);
    Annotate(model, @"12");
    CHECK([saver saveNow], "touched, with the same content, it is still the file that was saved");
    saver = start(model, file); stat(file.fileSystemRepresentation, &kept);
    same = [Bytes(file) mutableCopy]; ((char *)same.mutableBytes)[same.length / 2] ^= 1;
    inPlace(same);
    Annotate(model, @"13");
    CHECK(![saver saveNow] && saver.stopped && [Bytes(file) isEqual:same], "changed in place with the same size and time, it is left as it is");
    // Unsaved again once the file is another's, whatever Undo brings back; saved elsewhere, it is saved.
    saver = start(model, file);
    NSUInteger content = TSAnnotationContent(model);
    [other writeToURL:file atomically:YES];
    Annotate(model, @"14");
    CHECK(![saver saveNow] && saver.stopped, "another's now");
    TSAnnotationRestoreContent(model, content);
    CHECK(TSAnnotationIsDirty(model), "undone to what was saved in the file that is another's now: unsaved");
    NSURL *elsewhere = [folder URLByAppendingPathComponent:@"elsewhere.pdf"];
    CHECK(TSAnnotationWriteAllPages(model, elsewhere, nil) && !TSAnnotationIsDirty(model), "the same annotations saved elsewhere are saved");
    saver = start(model, elsewhere);
    CHECK([saver saveNow] && !TSAnnotationIsDirty(model), "nothing to save");
    [files removeItemAtURL:elsewhere error:NULL];
    CHECK(![saver saveNow] && saver.stopped && TSAnnotationIsDirty(model), "the file is gone, without another change: unsaved");
    CHECK(TSAnnotationWriteAllPages(model, elsewhere, nil) && !TSAnnotationIsDirty(model), "and saved again");
    [files removeItemAtURL:elsewhere error:NULL];
    // Something else comes to the place while the PDF is written, or just after.
    SlowDocument *slow = [[SlowDocument alloc] initWithData:[MakePDF(NO) dataRepresentation]];
    Annotate(slow, @"1");
    saver = start(slow, elsewhere);
    Annotate(slow, @"2");
    slow.meanwhile = ^{ [other writeToURL:elsewhere atomically:YES]; };
    CHECK(!TSAnnotationWriteAllPages(slow, elsewhere, nil) && [Bytes(elsewhere) isEqual:other] && TSAnnotationIsDirty(slow), "another PDF put there while this one is written stays");
    slow.meanwhile = nil;
    [files removeItemAtURL:elsewhere error:NULL];
    slow.meanwhile = ^{ [other writeToURL:elsewhere atomically:YES]; };
    CHECK(!TSAnnotationWriteAllPages(slow, elsewhere, nil) && [Bytes(elsewhere) isEqual:other], "also where there was none");
    slow.meanwhile = nil;
    slow.partly = YES;
    CHECK(TSAnnotationWriteAllPages(slow, elsewhere, nil) && Notes(elsewhere) == 2, "a part of a PDF is not used");
    slow.partly = NO;
    CHECK(slow.writtenTo.count > 1, "written through files of their own");
    for (NSURL *url in slow.writtenTo) CHECK(![files fileExistsAtPath:url.path], "nothing is left in the temporary folder");
    saver = start(slow, elsewhere);
    Annotate(slow, @"3");
    __block BOOL raced = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    struct stat old; stat(elsewhere.fileSystemRepresentation, &old);
    NSURL *ready = [folder URLByAppendingPathComponent:@"ready"];
    [other writeToURL:ready atomically:NO];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        struct stat s;
        for (long i = 0; i < 200000000 && !raced; i++)
            if (stat(elsewhere.fileSystemRepresentation, &s) == 0 && s.st_ino != old.st_ino) raced = rename(ready.fileSystemRepresentation, elsewhere.fileSystemRepresentation) == 0;
        dispatch_semaphore_signal(done);
    });
    BOOL saidSaved = [saver saveNow];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    Annotate(slow, @"4");
    CHECK(raced && ![saver saveNow] && [Bytes(elsewhere) isEqual:other], "another PDF put there just after stays when the next change is saved");
    (void)saidSaved;
    NSURL *inside = [folder URLByAppendingPathComponent:@"folder.pdf/inside"];
    [files createDirectoryAtURL:inside withIntermediateDirectories:YES attributes:nil error:NULL];
    CHECK(!TSAnnotationWriteAllPages(slow, inside.URLByDeletingLastPathComponent, nil) && [files fileExistsAtPath:inside.path], "a folder is not replaced");
    // Undone to the annotations the PDF was opened with, which only its own file held.
    PDFDocument *own = MakePDF(NO);
    Annotate(own, @"1");
    NSURL *ownFile = [folder URLByAppendingPathComponent:@"own.pdf"];
    saver = start(own, ownFile);
    [other writeToURL:ownFile atomically:YES];
    TSAnnotationRestoreContent(own, 0);
    CHECK(![saver saveNow] && saver.stopped && TSAnnotationIsDirty(own), "undone to what it was opened with, and the file is another's: unsaved");
    CHECK(TSAnnotationWriteAllPages(own, ownFile, nil) && !TSAnnotationIsDirty(own), "until it is saved again");
    // The same, saved so before the file is gone.
    [files removeItemAtURL:ownFile error:NULL];
    saver = start(own, ownFile);
    Annotate(own, @"2"); CHECK([saver saveNow], "saved");
    TSAnnotationRestoreContent(own, 0);
    CHECK([saver saveNow] && !TSAnnotationIsDirty(own), "undone, and saved");
    [files removeItemAtURL:ownFile error:NULL]; [saver checkFile];
    CHECK(saver.stopped && TSAnnotationIsDirty(own), "undone to what it was opened with and saved, and the file is gone: unsaved");
    PDFDocument *untouched = MakePDF(NO);
    saver = start(untouched, ownFile); [files removeItemAtURL:ownFile error:NULL]; [saver checkFile];
    CHECK(saver.stopped && !TSAnnotationIsDirty(untouched), "a PDF never changed has nothing to lose");
    // Renamed or moved, the file still holds the annotations; in the Trash, it does not count.
    PDFDocument *moved = MakePDF(NO);
    Annotate(moved, @"1");
    saver = start(moved, ownFile);
    NSURL *renamed = [folder URLByAppendingPathComponent:@"renamed.pdf"];
    [files moveItemAtURL:ownFile toURL:renamed error:NULL];
    [saver checkFile];
    CHECK([saver saveNow] && !saver.stopped && !TSAnnotationIsDirty(moved), "renamed: still saved");
    Annotate(moved, @"2");
    CHECK(![saver saveNow] && saver.stopped && Notes(renamed) == 1 && ![files fileExistsAtPath:ownFile.path], "but not saved to any more");
    saver = start(moved, ownFile);
    [files removeItemAtURL:ownFile error:NULL];
    CHECK(!TSAnnotationIsDirty(moved), "not known yet");
    [saver checkFile];
    CHECK(saver.stopped && TSAnnotationIsDirty(moved), "gone: unsaved, before the PDF is given up");
    saver = start(moved, ownFile);
    [files removeItemAtURL:ownFile error:NULL];
    [files createDirectoryAtURL:ownFile withIntermediateDirectories:NO attributes:nil error:NULL];
    Annotate(moved, @"3");
    CHECK(![saver saveNow] && saver.stopped, "a folder in its place");
    [files removeItemAtURL:ownFile error:NULL];
    saver = start(moved, ownFile);
    [files removeItemAtURL:ownFile error:NULL];
    [files createDirectoryAtURL:ownFile withIntermediateDirectories:NO attributes:nil error:NULL];
    [saver checkFile];
    CHECK(saver.stopped && TSAnnotationIsDirty(moved), "a folder in its place, without another change");
    [files removeItemAtURL:ownFile error:NULL];
    // A page turned in the Preview stays as it was in the file; what the user saves is as it is shown.
    saver = start(moved, ownFile);
    NSInteger (^turn)(void) = ^{ return [[[PDFDocument alloc] initWithURL:ownFile] pageAtIndex:0].rotation; };
    NSUInteger savedTurned = saves, notesTurned = Notes(ownFile);
    [moved pageAtIndex:0].rotation = 90;
    [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:moved];
    CHECK(!TSAnnotationIsDirty(moved) && [saver saveNow] && saves == savedTurned, "a turned page alone is not saved");
    Annotate(moved, @"turned");
    CHECK([saver saveNow] && turn() == 0 && Notes(ownFile) == notesTurned + 1 && [moved pageAtIndex:0].rotation == 90, "a turned page is not turned in the file");
    saver = start(moved, ownFile);
    CHECK(turn() == 90, "saved by the user, it is");
    [moved pageAtIndex:0].rotation = 0; Annotate(moved, @"turned back");
    CHECK([saver saveNow] && turn() == 90, "and stays so");
    // Several pages, each turned its own way in the file, saved again and again; also with an owner password.
    for (int locked = 0; locked < 2; locked++) {
        PDFDocument *many = MakePDF(NO);
        for (int i = 1; i < 4; i++) { [many insertPage:[MakePDF(NO) pageAtIndex:0] atIndex:i]; [many pageAtIndex:i].rotation = 90 * i; }
        if (locked) {
            NSURL *secret = [folder URLByAppendingPathComponent:@"secret.pdf"];
            [many writeToURL:secret withOptions:@{PDFDocumentOwnerPasswordOption: @"owner"}];
            many = [[PDFDocument alloc] initWithURL:secret];
            CHECK(many.isEncrypted && !many.isLocked, "an owner password only");
        }
        NSArray<NSNumber *> *inFile = TSAnnotationRotations(many);
        saver = start(many, ownFile);
        for (int i = 0; i < 4; i++) [many pageAtIndex:i].rotation += 90;
        NSArray<NSNumber *> *shown = TSAnnotationRotations(many);
        for (int i = 1; i < 4; i++) {
            Annotate(many, @"again");
            CHECK([saver saveNow] && Notes(ownFile) == i, "saved again");
            CHECK([TSAnnotationRotations([[PDFDocument alloc] initWithURL:ownFile]) isEqualToArray:inFile] && [TSAnnotationRotations(many) isEqualToArray:shown], "every page as it was in the file, each time");
        }
        CHECK([[PDFDocument alloc] initWithURL:ownFile].isEncrypted == locked, "the password stays");
    }
    // Changes without a pause.
    [files removeItemAtURL:elsewhere error:NULL];
    PDFDocument *busy = MakePDF(NO);
    Annotate(busy, @"1");
    saver = start(busy, elsewhere);
    NSUInteger savedBefore = saves;
    for (int i = 0; i < 100 && saves == savedBefore; i++) { Annotate(busy, @"on"); Wait(0.05); }
    CHECK(saves > savedBefore, "changes that go on without a pause are saved too");
    // Through a symbolic link.
    NSURL *link = [folder URLByAppendingPathComponent:@"link.pdf"];
    [files createSymbolicLinkAtURL:link withDestinationURL:file error:NULL];
    saver = start(model, link);
    NSUInteger notes = Notes(file);
    Annotate(model, @"11");
    CHECK([saver saveNow] && Notes(file) == notes + 1 && [files destinationOfSymbolicLinkAtPath:link.path error:NULL] != nil, "a link stays a link");
    // Another file of the same size within the same second, where times are kept in whole seconds.
    NSURL *coarse = [volume URLByAppendingPathComponent:@"coarse.pdf"];
    PDFDocument *second = MakePDF(NO);
    Annotate(second, @"1");
    BOOL sameTimes = NO;
    for (int i = 0; i < 20 && !sameTimes; i++) {
        saver = start(second, coarse);
        struct stat was, now;
        stat(coarse.fileSystemRepresentation, &was);
        same = [Bytes(coarse) mutableCopy]; ((char *)same.mutableBytes)[same.length / 2] ^= 1;
        FILE *f = fopen(coarse.fileSystemRepresentation, "r+"); fwrite(same.bytes, 1, same.length, f); fclose(f);
        stat(coarse.fileSystemRepresentation, &now);
        sameTimes = was.st_mtimespec.tv_sec == now.st_mtimespec.tv_sec && was.st_ctimespec.tv_sec == now.st_ctimespec.tv_sec
            && now.st_mtimespec.tv_nsec == 0 && was.st_ino == now.st_ino;
        Annotate(second, @"2");
        CHECK(![saver saveNow] && [Bytes(coarse) isEqual:same], "another file with the same times stays");
        if (failures) break;
    }
    CHECK(sameTimes, "the volume keeps whole seconds");
    [files removeItemAtURL:coarse error:NULL];
    // No room left on the volume.
    NSURL *full = [volume URLByAppendingPathComponent:@"a.pdf"];
    PDFDocument *large = MakePDF(YES);
    CHECK(TSAnnotationWriteAllPages(large, full, nil) == NO, "no room for the first save");
    PDFDocument *small = MakePDF(NO);
    CHECK(TSAnnotationWriteAllPages(small, full, nil), "room for a small one");
    NSData *complete = Bytes(full);
    saver = [[TSAnnotationAutosaver alloc] initWithModel:small url:full delay:60];
    PDFPage *heavy = [[large pageAtIndex:0] copy];
    [small insertPage:heavy atIndex:1];
    Annotate(small, @"1"); Annotate(large, @"1");
    CHECK(![saver saveNow], "no room left");
    CHECK([Bytes(full) isEqual:complete] && TSAnnotationIsDirty(small) && !saver.stopped, "a full volume keeps the file that was there, and the PDF stays unsaved");
    NSURL *fresh = [volume URLByAppendingPathComponent:@"b.pdf"];
    CHECK(!TSAnnotationWriteAllPages(large, fresh, nil) && ![files fileExistsAtPath:fresh.path] && TSAnnotationIsDirty(large), "a part of a PDF is not taken for a save");
    if (failures) return 1;
    puts("PASS: annotations are saved by themselves, and never over the file of another");
} return 0; }
'''
MUTATIONS = {
    'saved at once': (SAVER, '    [self saveAfter:MAX(0, MIN(pause, left))];', '    [self saveNow];'),
    'waits for a pause': (SAVER, 'MAX(0, MIN(pause, left))', 'pause'),
    'while dragging': (SAVER, ' || (self.isEditing && self.isEditing())', ''),
    'while the question is up': (SAVER, ' || model == nil || TSAnnotationIsBusy(model))', ' || model == nil)'),
    'over the file of another': (SAVER, 'changedByAnother = !file.unchanged;', 'changedByAnother = NO;'),
    'its own save taken for that of another': (SAVER, '    _file = TSAnnotationSavedFile(model);\n    if', '    if'),
    'goes on after another': (SAVER, '        [self stop];\n        TSAnnotationForgetSave(model);\n    }\n    if (!saved)', '        TSAnnotationForgetSave(model);\n    }\n    if (!saved)'),
    'Undo saves what another replaced': (SAVER, '        TSAnnotationForgetSave(model);\n    }\n    if (!saved)', '    }\n    if (!saved)'),
    'gone and taken for saved': (SAVER, '        [self checkFile];\n        return', '        return'),
    'what it was opened with taken for saved': (GUARD, 'state.lastContent == 0;', 'state.content == 0;'),
    'a PDF never changed is unsaved': (GUARD, 'untouched ? 0 : NSNotFound', 'NSNotFound'),
    'renamed taken for gone': (GUARD, '    NSURL *moved = _reference.filePathURL;', '    NSURL *moved = nil;'),
    'a folder taken for the file': (GUARD, '        return !isFolder;', '        return YES;'),
    'a folder noticed too late': (GUARD, 'if ((mayReplace && !mayReplace(url)) || isFolder)', 'if (isFolder || (mayReplace && !mayReplace(url)))'),
    'turned pages turned in the file': (SAVER, 'TSAnnotationWriteAllPagesTurned(model, _url, _rotations, ', 'TSAnnotationWriteAllPages(model, _url, '),
    'turned with the second save': (SAVER, '    _file = TSAnnotationSavedFile(model);\n    if', '    _file = TSAnnotationSavedFile(model);\n    _rotations = TSAnnotationRotations(model);\n    if'),
    'a part of a PDF used': (GUARD, '.location == NSNotFound)\n        return nil;\n    return data;', '.location == NSNotFound - 1)\n        return nil;\n    return data;'),
    'left in the temporary folder': (GUARD, '    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];\n    NSUInteger tail', '    NSUInteger tail'),
    'only the first page': (GUARD, 'i < rotations.count; i++', 'i < 1; i++'),
    'turned with an owner password': (GUARD, 'copy.isLocked', 'copy.isEncrypted'),
    'the pages shown turned back': (GUARD, 'PDFPage *page = [copy pageAtIndex:i];', 'PDFPage *page = [document pageAtIndex:i];'),
    'whole seconds trusted': (GUARD, ' && !wholeSeconds)', ')'),
    'not allowed': (SAVER, '        if (mayReplace && !mayReplace(place))\n            return NO;\n', ''),
    'written though saved': (SAVER, '    _unsavedSince = nil;\n    if (!TSAnnotationIsDirty(model)) {\n', '    _unsavedSince = nil;\n    if (NO) {\n'),
    'changed before it started': (SAVER, '        [self annotationsChanged:nil];\n', ''),
    'stop': (SAVER, '    if (_stopped || model == nil || TSAnnotationIsBusy', '    if (model == nil || TSAnnotationIsBusy'),
    'content not compared': (GUARD, 'if (now == nil || ![TSDigestOf(now) isEqualToData:_digest])', 'if (now == nil)'),
    'touched is changed': (GUARD, 'if (now == nil || ![TSDigestOf(now) isEqualToData:_digest])', 'if (YES)'),
    'what is there not checked': (GUARD, '        if (![written isEqualToData:data])\n            return nil;\n', ''),
    'put there meanwhile': (GUARD, '\n                && (now == before || [now isEqualToString:before])', ''),
    'put where none was': (GUARD, ' && there == [files fileExistsAtPath:place.path]\n                && (now == before || [now isEqualToString:before])', ' && (before == nil || [now isEqualToString:before])'),
    'folder replaced': (GUARD, ' || isFolder)', ')'),
    'same annotations not saved again': (GUARD, '    TSAnnotationRestoreContent(model, state.content);\n', '    state.savedGeneration = state.editGeneration;\n'),
    'replaced before complete': (GUARD, '[data writeToURL:complete options:0 error:NULL] && ', '[files removeItemAtURL:place error:NULL] && [data writeToURL:complete options:0 error:NULL] && '),
    'written by PDFKit': (GUARD, '[data writeToURL:place options:NSDataWritingAtomic error:NULL]', '[document writeToURL:place]'),
    'link replaced': (GUARD, 'TSFreshFileURL(url).URLByResolvingSymlinksInPath', 'TSFreshFileURL(url)'),
}


def run(name=None):
    with tempfile.TemporaryDirectory(prefix='texshop-annotation-autosave-') as tmp:
        tmp = Path(tmp).resolve()
        texts = {f: f.read_text(encoding='utf-8') for f in (SAVER, GUARD)}
        if name:
            file, before, after = MUTATIONS[name]
            assert texts[file].count(before) == 1, name
            texts[file] = texts[file].replace(before, after)
        assert texts[SAVER].count('TSLongestWait = 30;') == 1
        texts[SAVER] = texts[SAVER].replace('TSLongestWait = 30;', 'TSLongestWait = 1;')
        for file, text in texts.items():
            (tmp / file.name).write_text(text, encoding='utf-8')
        (tmp / 'test.m').write_text(PROGRAM, encoding='utf-8')
        for folder in ('files', 'volume'):
            (tmp / folder).mkdir()
            # In /tmp a file would get a group the user is not in, and lose permissions of it.
            os.chown(tmp / folder, -1, os.getgid())
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', '-framework', 'Quartz', '-I', str(root / 'Tests'), *include_args(root),
                        *[str(tmp / n) for n in ('test.m', SAVER.name, GUARD.name)], '-o', str(tmp / 'test')], check=True)
        subprocess.run(['hdiutil', 'create', '-quiet', '-size', '2m', '-fs', 'HFS+', '-volname', 'TeXShopTest', '-o', str(tmp / 'v.dmg')], check=True)
        subprocess.run(['hdiutil', 'attach', '-quiet', '-nobrowse', '-mountpoint', str(tmp / 'volume'), str(tmp / 'v.dmg')], check=True)
        try:
            return subprocess.run([str(tmp / 'test'), str(tmp / 'files'), str(tmp / 'volume')], capture_output=True, text=True, timeout=120)
        finally:
            subprocess.run(['hdiutil', 'detach', '-quiet', '-force', str(tmp / 'volume')], check=True)


result = run()
print(result.stdout, end='')
if result.returncode:
    raise SystemExit(result.stderr + 'FAIL: annotations saved by themselves')
if '--mutations' in sys.argv:
    MUTATIONS = {n: m for n, m in MUTATIONS.items() if not sys.argv[2:] or n in sys.argv[2:]}
    with ThreadPoolExecutor(3) as pool:
        results = dict(zip(MUTATIONS, pool.map(run, MUTATIONS)))
    missed = [name for name, r in results.items() if not (r.returncode and 'FAIL' in r.stderr)]
    for name, r in results.items():
        print('NOT DETECTED' if name in missed else 'DETECTED', name, '-', (r.stderr.strip().splitlines() or ['?'])[0])
    if missed:
        raise SystemExit(f'FAIL: mutations not detected: {missed}')
