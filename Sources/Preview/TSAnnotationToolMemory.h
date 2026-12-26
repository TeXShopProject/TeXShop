// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationToolMemory.h
 *
 * The colors and the font last given to an annotation of each tool: the next annotation made with
 * that tool starts with them, in every document and also after TeXShop is opened again (Issue #123).
 */

#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *TSAnnotationToolName NS_TYPED_ENUM;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolStrikeout;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolHighlight;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolUnderline;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolSquare;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolBorderedSquare;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolCircle;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolBorderedCircle;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolArrow;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolText;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolBorderedText;
FOUNDATION_EXPORT TSAnnotationToolName const TSAnnotationToolPopup;

typedef NS_ENUM(NSInteger, TSAnnotationToolTrait) {
    TSAnnotationToolColor,
    TSAnnotationToolTextColor,
    TSAnnotationToolFont,
};

/// Gives an annotation a color. The head of an arrow filled with its color stays filled with it.
FOUNDATION_EXPORT void TSAnnotationSetColor(PDFAnnotation *annotation, NSColor *color);

/// The memory is kept in the settings under this key.
FOUNDATION_EXPORT NSString * const TSAnnotationToolLooksKey;

@interface TSAnnotationToolMemory : NSObject
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// A new annotation of a tool, which has the tool's own look so far: gets what was last chosen for the tool.
- (void)prepareNewAnnotation:(PDFAnnotation *)annotation ofTool:(TSAnnotationToolName)tool;
/// The tool an annotation is of: the one it was made with, or for one that was in the PDF, the one that makes such an
/// annotation; nil when no tool does. Ask before a change: the color of a text tells which of the two text tools it is.
- (nullable TSAnnotationToolName)toolOfAnnotation:(PDFAnnotation *)annotation;
/// The user gave an annotation of a tool another color or font.
- (void)noteTrait:(TSAnnotationToolTrait)trait ofAnnotation:(PDFAnnotation *)annotation tool:(nullable TSAnnotationToolName)tool;
@end

NS_ASSUME_NONNULL_END
