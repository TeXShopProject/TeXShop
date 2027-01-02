// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationList.h
 *
 * The annotations of a PDF as the rows of a list (Issue #123): what each one says, who wrote it
 * and when, in the order of the pages, of the dates or of the authors. Nothing here changes the PDF.
 *
 * An item describes its annotation as it was when the list was made; a new list is made when the
 * annotations change.
 */

#import <Foundation/Foundation.h>
#import <PDFKit/PDFKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TSAnnotationKind) {
    TSAnnotationKindHighlight,
    TSAnnotationKindUnderline,
    TSAnnotationKindStrikeout,
    TSAnnotationKindNote,
    TSAnnotationKindText,
    TSAnnotationKindSquare,
    TSAnnotationKindCircle,
    TSAnnotationKindLine,
    TSAnnotationKindOther,
};

/// The numbers are kept for the next launch.
typedef NS_ENUM(NSInteger, TSAnnotationOrder) {
    TSAnnotationOrderPage = 0,
    TSAnnotationOrderModifiedNewest = 1,
    TSAnnotationOrderAuthor = 2,
    TSAnnotationOrderModifiedOldest = 3,
    TSAnnotationOrderCreatedNewest = 4,
    TSAnnotationOrderCreatedOldest = 5,
};

/// Whether the PDF shows an annotation on the screen. PDFKit's shouldDisplay is NO for the NoView flag of a PDF only; it does not draw one with the Hidden flag either.
static inline BOOL TSAnnotationIsShown(PDFAnnotation *annotation)
{
    static const NSUInteger hidden = 1 << 1;
    if (!annotation.shouldDisplay)
        return NO;
    NSObject *flags = [annotation valueForAnnotationKey:PDFAnnotationKeyFlags];
    return ![flags isKindOfClass:NSNumber.class] || (((NSNumber *)flags).unsignedIntegerValue & hidden) == 0;
}

/// The name of a kind, as the annotation toolbar gives it.
NSString *TSAnnotationKindName(TSAnnotationKind kind);
/// The SF Symbol of a kind.
NSString *TSAnnotationKindSymbolName(TSAnnotationKind kind);

@interface TSAnnotationListItem : NSObject

- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) TSAnnotationKind kind;
/// The position of the page, from 0.
@property (nonatomic, readonly) NSUInteger pageIndex;
/// The text of the annotation; nil when it has none.
@property (nonatomic, readonly, copy, nullable) NSString *contents;
/// nil when the PDF does not say.
@property (nonatomic, readonly, copy, nullable) NSString *author;
/// When the annotation was last changed. One for which the PDF gives only the date it was made has that one,
/// and the other way round; nil when the PDF gives neither.
@property (nonatomic, readonly, copy, nullable) NSDate *dateModified;
@property (nonatomic, readonly, copy, nullable) NSDate *dateCreated;
@property (nonatomic, readonly, copy, nullable) NSColor *color;
/// nil once the PDF is gone.
@property (nonatomic, readonly, weak, nullable) PDFAnnotation *annotation;

/// The words of the page under a highlight, underline or strikeout; nil for the other kinds and
/// where the page has no text. Read from the page the first time it is asked for.
@property (nonatomic, readonly, copy, nullable) NSString *markedText;
/// What the row says: the text of the annotation, else the marked words, else the name of the kind.
@property (nonatomic, readonly, copy) NSString *title;

/// Whether the title or the author has the words of `search`, in any case. An empty search matches.
/// Whether a row for the other item would look the same and lead to the same annotation.
- (BOOL)showsSameAs:(TSAnnotationListItem *)other;
/// Whether the title is known without reading the words on the page, which takes time in a long PDF.
@property (nonatomic, readonly) BOOL titleIsRead;
/// The search looks in the author and, once it is read, in the title.
- (BOOL)matchesSearch:(NSString *)search;

@end

/// Writes into the annotation that it is made now: PDFKit gives a new one only the date it was changed.
void TSAnnotationNoteCreation(PDFAnnotation *annotation);

/// Whether the annotation is one for the list: no link, form field or popup of a note.
BOOL TSAnnotationIsListed(PDFAnnotation *annotation);

/// The annotations of the PDF, from the first page to the last, on each page from the top down as it
/// is shown. Links, form fields and the popup windows that belong to notes are left out.
NSArray<TSAnnotationListItem *> *TSAnnotationListItems(PDFDocument *_Nullable document);

/// The items (in page order) in another order. An item without a date or an author comes last; items
/// that are equal in the order stay in the `earlier` order, the one the list was in before, and else in page order.
NSArray<TSAnnotationListItem *> *TSAnnotationListSorted(NSArray<TSAnnotationListItem *> *items, TSAnnotationOrder order,
                                                        TSAnnotationOrder earlier);

/// The items that match the search, in the order they are in.
NSArray<TSAnnotationListItem *> *TSAnnotationListMatching(NSArray<TSAnnotationListItem *> *items, NSString *search);

NS_ASSUME_NONNULL_END
