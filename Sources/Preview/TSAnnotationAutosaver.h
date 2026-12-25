// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationAutosaver.h
 *
 * Saves the annotations of a PDF by itself, once all its pages were saved to a file: over that
 * file, a few seconds after each change (Issue #123).
 */

#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>

NS_ASSUME_NONNULL_BEGIN

@interface TSAnnotationAutosaver : NSObject

// `url` was just written with all the pages of `model`.
- (instancetype)initWithModel:(PDFDocument *)model url:(NSURL *)url delay:(NSTimeInterval)delay NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) NSURL *url;
@property (nonatomic, readonly, weak, nullable) PDFDocument *model;
// The file was changed, moved or deleted by another, or `stop` was called: nothing is written any more.
@property (nonatomic, readonly, getter=isStopped) BOOL stopped;

// An annotation is being dragged or its text typed: the save waits.
@property (nonatomic, copy, nullable) BOOL (^isEditing)(void);
// Asked just before the file is replaced.
@property (nonatomic, copy, nullable) BOOL (^mayReplace)(NSURL *url);
@property (nonatomic, copy, nullable) void (^didSave)(NSURL *url);

// Saves what is unsaved without waiting. Whether the PDF is saved now.
- (BOOL)saveNow;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
