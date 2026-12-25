// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationHistory.m
 */

#import "TSAnnotationHistory.h"
#import "TSAnnotationGuard.h"
#import <objc/runtime.h>

#pragma mark The look of an annotation

static BOOL TSSame(id _Nullable a, id _Nullable b)
{
    return a == b || [a isEqual:b];
}

static BOOL TSIsLine(PDFAnnotation *annotation)
{
    return [annotation.type isEqualToString:@"Line"];
}

static BOOL TSIsMarkup(PDFAnnotation *annotation)
{
    NSString *type = annotation.type;
    return [type isEqualToString:@"Highlight"] || [type isEqualToString:@"Underline"] || [type isEqualToString:@"StrikeOut"];
}

static BOOL TSHasInterior(PDFAnnotation *annotation)
{
    NSString *type = annotation.type;
    return [type isEqualToString:@"Square"] || [type isEqualToString:@"Circle"];
}

static BOOL TSIsFreeText(PDFAnnotation *annotation)
{
    return [annotation.type isEqualToString:@"FreeText"];
}

static PDFAnnotationKey const TSStyledTextKey = @"/RC";

static NSString *_Nullable TSStringOfData(CFDataRef _Nullable data)
{
    if (data == NULL)
        return nil;
    NSString *text = nil;
    [NSString stringEncodingForData:(__bridge NSData *)data encodingOptions:@{NSStringEncodingDetectionSuggestedEncodingsKey: @[@(NSUTF8StringEncoding)]}
                    convertedString:&text usedLossyConversion:NULL];
    return text;
}

static NSString *_Nullable TSStringInDictionary(CGPDFDictionaryRef dictionary, const char *key)
{
    CGPDFStringRef string = NULL;
    if (CGPDFDictionaryGetString(dictionary, key, &string))
        return CFBridgingRelease(CGPDFStringCopyTextString(string));
    CGPDFStreamRef stream = NULL;
    if (!CGPDFDictionaryGetStream(dictionary, key, &stream))
        return nil;
    CGPDFDataFormat format = CGPDFDataFormatRaw;
    CFDataRef data = CGPDFStreamCopyData(stream, &format);
    NSString *text = TSStringOfData(data);
    if (data != NULL)
        CFRelease(data);
    return text;
}

static NSString *TSWithOneLineEnd(NSString *_Nullable text)
{
    NSString *lines = [text ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    return [lines stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
}

// The text with its style that another app wrote (/RC). PDFKit keeps it but does not give it: it is read from the
// PDF for all annotations of a page before the first change there, while they are the ones of the PDF, in its order.
@interface TSStyledText : NSObject
@property (nonatomic, copy, nullable) NSString *text;
/// It is not known which one of the PDF the annotation is, and there is a styled text that may be its own.
@property (nonatomic) BOOL uncertain;
@end

@implementation TSStyledText
@end

static char TSStyledTextOfPDFKey;

// PDFKit gives the place as the PDF has it.
static const CGFloat TSSamePlace = 0.01;

static BOOL TSIsAtPlace(CGPDFDictionaryRef dictionary, PDFAnnotation *annotation)
{
    CGPDFArrayRef corners = NULL;
    CGPDFReal x1 = 0, y1 = 0, x2 = 0, y2 = 0;
    if (!CGPDFDictionaryGetArray(dictionary, "Rect", &corners) || !CGPDFArrayGetNumber(corners, 0, &x1) || !CGPDFArrayGetNumber(corners, 1, &y1)
        || !CGPDFArrayGetNumber(corners, 2, &x2) || !CGPDFArrayGetNumber(corners, 3, &y2))
        return NO;
    NSRect bounds = annotation.bounds;
    if (fabs(MIN(x1, x2) - NSMinX(bounds)) >= TSSamePlace || fabs(MAX(y1, y2) - NSMaxY(bounds)) >= TSSamePlace)
        return NO;
    // PDFKit gives the icon of a note its own size, from the top left corner.
    if ([annotation.type isEqualToString:@"Text"])
        return YES;
    return fabs(MAX(x1, x2) - NSMaxX(bounds)) < TSSamePlace && fabs(MIN(y1, y2) - NSMinY(bounds)) < TSSamePlace;
}

static BOOL TSIsSameAnnotation(CGPDFDictionaryRef dictionary, PDFAnnotation *annotation)
{
    const char *type = NULL;
    return CGPDFDictionaryGetName(dictionary, "Subtype", &type) && [annotation.type isEqualToString:@(type)]
        && TSSame(TSStringInDictionary(dictionary, "T") ?: @"", annotation.userName ?: @"")
        && [TSWithOneLineEnd(TSStringInDictionary(dictionary, "Contents")) isEqualToString:TSWithOneLineEnd(annotation.contents)];
}

static void TSKeepStyledText(PDFAnnotation *annotation, NSString *_Nullable text, BOOL uncertain)
{
    TSStyledText *styled = [[TSStyledText alloc] init];
    styled.text = text;
    styled.uncertain = uncertain;
    objc_setAssociatedObject(annotation, &TSStyledTextOfPDFKey, styled, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void TSAnnotationReadStyledTexts(PDFPage *page)
{
    if (page == nil || objc_getAssociatedObject(page, &TSStyledTextOfPDFKey) != nil)
        return;
    objc_setAssociatedObject(page, &TSStyledTextOfPDFKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGPDFDictionaryRef dictionary = page.pageRef != NULL ? CGPDFPageGetDictionary(page.pageRef) : NULL;
    CGPDFArrayRef inPDF = NULL;
    if (dictionary == NULL || !CGPDFDictionaryGetArray(dictionary, "Annots", &inPDF))
        return;
    // Only the text of these can be changed here; a page may have thousands of others.
    NSArray<NSString *> *types = @[@"Text", @"FreeText"];
    NSIndexSet *all = [[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, CGPDFArrayGetCount(inPDF))]
        indexesPassingTest:^BOOL(NSUInteger index, BOOL *stop) {
            CGPDFDictionaryRef each = NULL;
            const char *type = NULL;
            return CGPDFArrayGetDictionary(inPDF, index, &each) && CGPDFDictionaryGetName(each, "Subtype", &type) && [types containsObject:@(type)];
        }];
    NSArray<PDFAnnotation *> *annotations = [page.annotations filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(PDFAnnotation *annotation, NSDictionary *bindings) { return [types containsObject:annotation.type ?: @""]; }]];
    // Those of the PDF that each annotation may be: more than one where some are alike.
    NSMutableArray<NSIndexSet *> *alike = [NSMutableArray array];
    NSMutableIndexSet *left = [all mutableCopy];
    for (PDFAnnotation *annotation in annotations) {
        NSIndexSet *found = [all indexesPassingTest:^BOOL(NSUInteger index, BOOL *stop) {
            CGPDFDictionaryRef each = NULL;
            return CGPDFArrayGetDictionary(inPDF, index, &each) && TSIsAtPlace(each, annotation) && TSIsSameAnnotation(each, annotation);
        }];
        [alike addObject:found];
    }
    NSMutableArray<PDFAnnotation *> *notFound = [NSMutableArray array];
    for (NSUInteger i = 0; i < annotations.count; i++) {
        NSIndexSet *found = alike[i];
        // Alike ones are told apart by their order, which holds only where all of them were found.
        NSIndexSet *together = [alike indexesOfObjectsPassingTest:^BOOL(NSIndexSet *other, NSUInteger index, BOOL *stop) {
            return [other isEqualToIndexSet:found];
        }];
        CGPDFDictionaryRef same = NULL;
        if (found.count == 0 || found.count != together.count) {
            [notFound addObject:annotations[i]];
            continue;
        }
        NSUInteger index = found.firstIndex;
        for (NSUInteger before = [together countOfIndexesInRange:NSMakeRange(0, i)]; before > 0; before--)
            index = [found indexGreaterThanIndex:index];
        if (!CGPDFArrayGetDictionary(inPDF, index, &same))
            continue;
        [left removeIndex:index];
        TSKeepStyledText(annotations[i], TSStringInDictionary(same, "RC"), NO);
    }
    for (PDFAnnotation *annotation in notFound) {
        NSUInteger styled = [left indexPassingTest:^BOOL(NSUInteger index, BOOL *stop) {
            // Its text or its place may have changed already.
            CGPDFDictionaryRef each = NULL;
            const char *type = NULL;
            return CGPDFArrayGetDictionary(inPDF, index, &each) && CGPDFDictionaryGetName(each, "Subtype", &type)
                && [annotation.type isEqualToString:@(type)] && TSStringInDictionary(each, "RC") != nil;
        }];
        TSKeepStyledText(annotation, nil, styled != NSNotFound);
    }
}

// An annotation that came later has no styled text.
static TSStyledText *_Nullable TSStyledTextOfAnnotation(PDFAnnotation *annotation)
{
    TSAnnotationReadStyledTexts(annotation.page);
    return objc_getAssociatedObject(annotation, &TSStyledTextOfPDFKey);
}

static void TSSetStyledText(PDFAnnotation *annotation, NSString *_Nullable text)
{
    TSKeepStyledText(annotation, text, NO);
    if (text != nil)
        [annotation setValue:text forAnnotationKey:TSStyledTextKey];
    else
        [annotation removeValueForAnnotationKey:TSStyledTextKey];
}

@interface TSAnnotationLook ()
@property (nonatomic) NSRect bounds;
@property (nonatomic) BOOL line;
@property (nonatomic) NSPoint startPoint;
@property (nonatomic) NSPoint endPoint;
@property (nonatomic, copy, nullable) NSArray<NSValue *> *quadrilateralPoints;
@property (nonatomic, copy, nullable) NSString *contents;
@property (nonatomic, copy, nullable) NSString *styledText;
@property (nonatomic) BOOL freeText;
@property (nonatomic) NSTextAlignment alignment;
@property (nonatomic, strong, nullable) NSFont *font;
@property (nonatomic) BOOL textColor;
@property (nonatomic, strong, nullable) NSColor *fontColor;
@property (nonatomic, strong, nullable) NSColor *color;
@property (nonatomic) BOOL interior;
@property (nonatomic, strong, nullable) NSColor *interiorColor;
@end

@implementation TSAnnotationLook

+ (instancetype)lookOfAnnotation:(PDFAnnotation *)annotation
{
    TSAnnotationLook *look = [[TSAnnotationLook alloc] init];
    TSAnnotationReadStyledTexts(annotation.page);
    look.bounds = annotation.bounds;
    look.line = TSIsLine(annotation);
    if (look.line) {
        look.startPoint = annotation.startPoint;
        look.endPoint = annotation.endPoint;
    }
    if (TSIsMarkup(annotation))
        look.quadrilateralPoints = annotation.quadrilateralPoints;
    look.contents = annotation.contents;
    look.freeText = TSIsFreeText(annotation);
    if (look.freeText) {
        look.alignment = annotation.alignment;
        look.font = annotation.font;
    }
    look.textColor = look.freeText;
    if (look.textColor)
        look.fontColor = annotation.fontColor;
    look.color = annotation.color;
    look.interior = TSHasInterior(annotation);
    if (look.interior)
        look.interiorColor = annotation.interiorColor;
    return look;
}

- (void)takeStyledTextOffAnnotation:(PDFAnnotation *)annotation
{
    TSStyledText *_Nullable styled = TSStyledTextOfAnnotation(annotation);
    self.styledText = styled.text;
    if (styled.uncertain)
        TSAnnotationNoteLoss(annotation.page.document);
    TSSetStyledText(annotation, nil);
}

- (BOOL)isEqualToLook:(TSAnnotationLook *)other
{
    if (other == nil)
        return NO;
    return NSEqualRects(self.bounds, other.bounds) && [self sameButPlaceAs:other];
}

- (BOOL)sameButPlaceAs:(TSAnnotationLook *)other
{
    return self.line == other.line && NSEqualPoints(self.startPoint, other.startPoint) && NSEqualPoints(self.endPoint, other.endPoint)
        && TSSame(self.quadrilateralPoints, other.quadrilateralPoints) && TSSame(self.contents, other.contents)
        && self.freeText == other.freeText && self.alignment == other.alignment && TSSame(self.font, other.font)
        && self.textColor == other.textColor && TSSame(self.fontColor, other.fontColor) && TSSame(self.color, other.color)
        && self.interior == other.interior && TSSame(self.interiorColor, other.interiorColor);
}

- (BOOL)differsOnlyInPlaceFrom:(TSAnnotationLook *)other
{
    return NSEqualSizes(self.bounds.size, other.bounds.size) && [self sameButPlaceAs:other];
}

- (void)applyToAnnotation:(PDFAnnotation *)annotation
{
    TSAnnotationLook *now = [TSAnnotationLook lookOfAnnotation:annotation];
    if (!NSEqualRects(now.bounds, self.bounds))
        annotation.bounds = self.bounds;
    if (self.line && now.line) {
        if (!NSEqualPoints(now.startPoint, self.startPoint))
            annotation.startPoint = self.startPoint;
        if (!NSEqualPoints(now.endPoint, self.endPoint))
            annotation.endPoint = self.endPoint;
    }
    if (self.quadrilateralPoints && !TSSame(now.quadrilateralPoints, self.quadrilateralPoints))
        annotation.quadrilateralPoints = self.quadrilateralPoints;
    if (!TSSame(now.contents, self.contents))
        annotation.contents = self.contents;
    // An item that was not set is not set again: no color is the clear color PDFKit reads back as none.
    if (self.freeText && now.freeText) {
        if (now.alignment != self.alignment)
            annotation.alignment = self.alignment;
        if (!TSSame(now.font, self.font))
            annotation.font = self.font;
    }
    if (self.textColor && now.textColor && !TSSame(now.fontColor, self.fontColor))
        annotation.fontColor = self.fontColor;
    if (!TSSame(now.color, self.color))
        annotation.color = self.color ?: NSColor.clearColor;
    if (self.interior && now.interior && !TSSame(now.interiorColor, self.interiorColor))
        annotation.interiorColor = self.interiorColor;
}

@end

#pragma mark Putting annotations in order

void TSAnnotationArrangePage(PDFPage *page, NSArray<PDFAnnotation *> *order)
{
    // Taking an annotation off may take off another one before it (a note takes its popup with it):
    // what is left is what is in its place.
    NSUInteger kept;
    for (;;) {
        NSArray<PDFAnnotation *> *now = [page.annotations copy];
        kept = 0;
        while (kept < now.count && kept < order.count && now[kept] == order[kept])
            kept++;
        if (kept == now.count)
            break;
        for (NSUInteger i = kept; i < now.count; i++) {
            // A note's popup is taken off first: taken off with the note, an open one is still saved.
            PDFAnnotation *popup = now[i].popup;
            if (popup != nil && [now indexOfObjectIdenticalTo:popup] != NSNotFound)
                [page removeAnnotation:popup];
            [page removeAnnotation:now[i]];
        }
    }
    for (NSUInteger i = kept; i < order.count; i++) {
        PDFAnnotation *each = order[i];
        [page addAnnotation:each];
        // PDFKit puts a note's popup on the page with it: the popup goes in its own place.
        NSArray<PDFAnnotation *> *added = [page.annotations copy];
        NSUInteger at = [added indexOfObjectIdenticalTo:each];
        if (at != NSNotFound)
            for (NSUInteger j = at + 1; j < added.count; j++)
                [page removeAnnotation:added[j]];
    }
}

#pragma mark The actions

// What the actions of one PDF are registered with: the history forgets them all at once.
@interface TSAnnotationHistoryMarker : NSObject
@property (nonatomic, weak) PDFDocument *document;
@property (nonatomic, strong, nullable) id lastChange;
@property (nonatomic) NSTimeInterval lastChangeTime;
@end

@implementation TSAnnotationHistoryMarker
@end

static char TSAnnotationHistoryMarkerKey;

static TSAnnotationHistoryMarker *_Nullable TSMarkerOf(PDFDocument *_Nullable document, BOOL create)
{
    if (document == nil)
        return nil;
    TSAnnotationHistoryMarker *marker = objc_getAssociatedObject(document, &TSAnnotationHistoryMarkerKey);
    if (marker == nil && create) {
        marker = [[TSAnnotationHistoryMarker alloc] init];
        marker.document = document;
        objc_setAssociatedObject(document, &TSAnnotationHistoryMarkerKey, marker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return marker;
}

static char TSAnnotationHistoryRegistryKey;

// The PDFs that have actions in the history.
static NSHashTable<TSAnnotationHistoryMarker *> *TSRegistryOf(NSUndoManager *undo)
{
    NSHashTable *registry = objc_getAssociatedObject(undo, &TSAnnotationHistoryRegistryKey);
    if (registry == nil) {
        registry = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(undo, &TSAnnotationHistoryRegistryKey, registry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return registry;
}

static __weak id<TSAnnotationHistoryView> TSActingView;

void TSAnnotationHistorySetActingView(id<TSAnnotationHistoryView> view)
{
    TSActingView = view;
}

// An annotation on its page, or off it: adding and deleting.
@interface TSAnnotationPresence : NSObject
@property (nonatomic, strong) PDFAnnotation *annotation;
@property (nonatomic, strong) PDFPage *page;
// The page's annotations while it is on the page, and those that come and go with it (its popup).
@property (nonatomic, copy) NSArray<PDFAnnotation *> *orderWith;
@property (nonatomic, copy) NSArray<PDFAnnotation *> *coming;
@property (nonatomic) NSUInteger contentWith;
@property (nonatomic) NSUInteger contentWithout;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, weak) id<TSAnnotationHistoryView> view;
@end

@implementation TSAnnotationPresence
@end

@interface TSAnnotationChange : NSObject
@property (nonatomic, strong) PDFAnnotation *annotation;
@property (nonatomic, strong) TSAnnotationLook *before;
@property (nonatomic, strong) TSAnnotationLook *after;
@property (nonatomic, copy, nullable) NSDate *dateBefore;
@property (nonatomic, copy, nullable) NSDate *dateAfter;
@property (nonatomic) NSUInteger contentBefore;
@property (nonatomic) NSUInteger contentAfter;
@property (nonatomic) TSAnnotationChangeKind kind;
@property (nonatomic, weak) id<TSAnnotationHistoryView> view;
@end

@implementation TSAnnotationChange
@end

static id<TSAnnotationHistoryView> _Nullable TSViewFor(id<TSAnnotationHistoryView> _Nullable recorded)
{
    return TSActingView ?: recorded;
}

static NSArray<PDFAnnotation *> *TSComing(PDFAnnotation *annotation, NSArray<PDFAnnotation *> *order)
{
    PDFAnnotation *popup = annotation.popup;
    if (popup && [order indexOfObjectIdenticalTo:popup] != NSNotFound)
        return @[annotation, popup];
    return @[annotation];
}

static void TSSetPresent(TSAnnotationPresence *record, BOOL present)
{
    PDFPage *page = record.page;
    PDFDocument *document = page.document;
    if (document == nil)
        return;
    id<TSAnnotationHistoryView> view = TSViewFor(record.view);
    NSMutableArray<PDFAnnotation *> *order = [page.annotations mutableCopy];
    if (present) {
        // Each comes back after the nearest one before it that is still on the page.
        for (NSUInteger i = 0; i < record.orderWith.count; i++) {
            PDFAnnotation *each = record.orderWith[i];
            if ([record.coming indexOfObjectIdenticalTo:each] == NSNotFound || [order indexOfObjectIdenticalTo:each] != NSNotFound)
                continue;
            NSUInteger at = 0;
            for (NSUInteger j = i; j > 0; j--) {
                NSUInteger before = [order indexOfObjectIdenticalTo:record.orderWith[j - 1]];
                if (before != NSNotFound) {
                    at = before + 1;
                    break;
                }
            }
            [order insertObject:each atIndex:at];
        }
    } else {
        [view annotationHistoryWillRemove:record.annotation];
        for (PDFAnnotation *each in record.coming)
            [order removeObjectIdenticalTo:each];
    }
    TSAnnotationArrangePage(page, order);
    TSAnnotationRestoreContent(document, present ? record.contentWith : record.contentWithout);
    if (present)
        [view annotationHistoryShow:record.annotation];
}

static void TSRegisterPresence(NSUndoManager *undo, TSAnnotationHistoryMarker *marker, TSAnnotationPresence *record, BOOL makePresent)
{
    [TSRegistryOf(undo) addObject:marker];
    // The history does not keep its targets: the action keeps the marker, so the history can still
    // find and forget it after its PDF is gone.
    __weak NSUndoManager *history = undo;
    TSAnnotationHistoryMarker *kept = marker;
    [undo registerUndoWithTarget:marker handler:^(TSAnnotationHistoryMarker *target) {
        NSUndoManager *undoing = history;
        kept.lastChange = nil;
        TSSetPresent(record, makePresent);
        if (undoing)
            TSRegisterPresence(undoing, kept, record, !makePresent);
    }];
    [undo setActionName:record.name];
}

static void TSApplyChange(TSAnnotationChange *record, BOOL after)
{
    PDFDocument *document = record.annotation.page.document;
    if (document == nil)
        return;
    [(after ? record.after : record.before) applyToAnnotation:record.annotation];
    if (record.before.styledText != nil)
        TSSetStyledText(record.annotation, after ? nil : record.before.styledText);
    record.annotation.modificationDate = after ? record.dateAfter : record.dateBefore;
    TSAnnotationRestoreContent(document, after ? record.contentAfter : record.contentBefore);
    [TSViewFor(record.view) annotationHistoryShow:record.annotation];
}

static void TSRegisterChange(NSUndoManager *undo, TSAnnotationHistoryMarker *marker, TSAnnotationChange *record, BOOL toAfter)
{
    [TSRegistryOf(undo) addObject:marker];
    __weak NSUndoManager *history = undo;
    TSAnnotationHistoryMarker *kept = marker;
    [undo registerUndoWithTarget:marker handler:^(TSAnnotationHistoryMarker *target) {
        NSUndoManager *undoing = history;
        kept.lastChange = nil;
        TSApplyChange(record, toAfter);
        if (undoing)
            TSRegisterChange(undoing, kept, record, !toAfter);
    }];
    [undo setActionName:TSAnnotationHistoryActionName(record.kind)];
}

void TSAnnotationHistoryRecordAdd(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation, NSUInteger contentBefore)
{
    NSUndoManager *undo = [view annotationUndoManager];
    PDFPage *page = annotation.page;
    TSAnnotationHistoryMarker *marker = TSMarkerOf(page.document, YES);
    if (undo == nil || marker == nil)
        return;
    TSAnnotationPresence *record = [[TSAnnotationPresence alloc] init];
    record.annotation = annotation;
    record.page = page;
    record.orderWith = [page.annotations copy];
    record.coming = TSComing(annotation, record.orderWith);
    record.contentWith = TSAnnotationContent(page.document);
    record.contentWithout = contentBefore;
    record.name = TSAnnotationHistoryAddName();
    record.view = view;
    marker.lastChange = nil;
    TSRegisterPresence(undo, marker, record, NO);
}

void TSAnnotationHistoryRecordDelete(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation, PDFPage *page,
                                     NSArray<PDFAnnotation *> *orderBefore, NSUInteger contentBefore)
{
    NSUndoManager *undo = [view annotationUndoManager];
    TSAnnotationHistoryMarker *marker = TSMarkerOf(page.document, YES);
    if (undo == nil || marker == nil || [orderBefore indexOfObjectIdenticalTo:annotation] == NSNotFound)
        return;
    TSAnnotationPresence *record = [[TSAnnotationPresence alloc] init];
    record.annotation = annotation;
    record.page = page;
    record.orderWith = [orderBefore copy];
    record.coming = TSComing(annotation, record.orderWith);
    record.contentWith = contentBefore;
    record.contentWithout = TSAnnotationContent(page.document);
    record.name = TSAnnotationHistoryDeleteName();
    record.view = view;
    marker.lastChange = nil;
    TSRegisterPresence(undo, marker, record, YES);
}

void TSAnnotationHistoryRecordChange(id<TSAnnotationHistoryView> view, PDFAnnotation *annotation,
                                     TSAnnotationLook *before, TSAnnotationChangeKind kind, NSUInteger contentBefore)
{
    TSAnnotationLook *after = [TSAnnotationLook lookOfAnnotation:annotation];
    if ([after isEqualToLook:before])
        return;
    // PDFKit dates an annotation only when it is made.
    NSDate *dateBefore = annotation.modificationDate;
    NSDate *dateAfter = [NSDate date];
    annotation.modificationDate = dateAfter;
    // A drag was told step by step, before the date.
    if (annotation.page.document != nil)
        [NSNotificationCenter.defaultCenter postNotificationName:TSAnnotationsDidChangeNotification object:annotation.page.document];
    NSUndoManager *undo = [view annotationUndoManager];
    PDFDocument *document = annotation.page.document;
    TSAnnotationHistoryMarker *marker = TSMarkerOf(document, YES);
    if (undo == nil || marker == nil)
        return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // The panels send a change for each step: one that follows the last one closely, with nothing
    // else done to the annotations since, makes that action longer.
    TSAnnotationChange *last = marker.lastChange;
    if ((kind == TSAnnotationChangeColor || kind == TSAnnotationChangeFont) && last && last.annotation == annotation
        && last.kind == kind && last.contentAfter == contentBefore && now - marker.lastChangeTime < 1.0
        && undo.canUndo && !undo.isUndoing && !undo.isRedoing
        && [undo.undoActionName isEqualToString:TSAnnotationHistoryActionName(kind)]) {
        last.after = after;
        last.dateAfter = dateAfter;
        last.contentAfter = TSAnnotationContent(document);
        marker.lastChangeTime = now;
        return;
    }
    TSAnnotationChange *record = [[TSAnnotationChange alloc] init];
    record.annotation = annotation;
    record.before = before;
    record.after = after;
    record.dateBefore = dateBefore;
    record.dateAfter = dateAfter;
    record.contentBefore = contentBefore;
    record.contentAfter = TSAnnotationContent(document);
    record.kind = kind;
    record.view = view;
    TSRegisterChange(undo, marker, record, NO);
    marker.lastChange = record;
    marker.lastChangeTime = now;
}

void TSAnnotationHistoryForget(NSUndoManager *undoManager, PDFDocument *document)
{
    TSAnnotationHistoryMarker *marker = TSMarkerOf(document, NO);
    if (marker == nil)
        return;
    marker.lastChange = nil;
    [undoManager removeAllActionsWithTarget:marker];
}

void TSAnnotationHistoryForgetAllBut(NSUndoManager *undoManager, NSArray<PDFDocument *> *shown)
{
    if (undoManager == nil)
        return;
    NSHashTable<TSAnnotationHistoryMarker *> *registry = TSRegistryOf(undoManager);
    for (TSAnnotationHistoryMarker *marker in registry.allObjects) {
        PDFDocument *document = marker.document;
        if (document != nil && [shown indexOfObjectIdenticalTo:document] != NSNotFound)
            continue;
        marker.lastChange = nil;
        [undoManager removeAllActionsWithTarget:marker];
        [registry removeObject:marker];
    }
}

NSString *TSAnnotationHistoryActionName(TSAnnotationChangeKind kind)
{
    switch (kind) {
        case TSAnnotationChangeMove:
            return NSLocalizedString(@"Move Annotation", @"Undo action: an annotation dragged to another place");
        case TSAnnotationChangeResize:
            return NSLocalizedString(@"Resize Annotation", @"Undo action: an annotation made larger or smaller, or the end of an arrow moved");
        case TSAnnotationChangeText:
            return NSLocalizedString(@"Change Annotation Text", @"Undo action: the text of an annotation changed in its popover");
        case TSAnnotationChangeColor:
            return NSLocalizedString(@"Change Annotation Color", @"Undo action: the color of an annotation changed in the Colors panel");
        case TSAnnotationChangeFont:
            return NSLocalizedString(@"Change Annotation Font", @"Undo action: the font of an annotation changed in the Fonts panel");
    }
    return @"";
}

NSString *TSAnnotationHistoryAddName(void)
{
    return NSLocalizedString(@"Add Annotation", @"Undo action: an annotation made with a tool");
}

NSString *TSAnnotationHistoryDeleteName(void)
{
    return NSLocalizedString(@"Delete Annotation", @"Undo action: an annotation deleted");
}

BOOL TSAnnotationHistoryIsNext(NSUndoManager *undoManager, BOOL redo)
{
    if (undoManager == nil || !(redo ? undoManager.canRedo : undoManager.canUndo))
        return NO;
    NSString *name = redo ? undoManager.redoActionName : undoManager.undoActionName;
    NSArray<NSString *> *names = @[TSAnnotationHistoryAddName(), TSAnnotationHistoryDeleteName(),
                                   TSAnnotationHistoryActionName(TSAnnotationChangeMove), TSAnnotationHistoryActionName(TSAnnotationChangeResize),
                                   TSAnnotationHistoryActionName(TSAnnotationChangeText), TSAnnotationHistoryActionName(TSAnnotationChangeColor),
                                   TSAnnotationHistoryActionName(TSAnnotationChangeFont)];
    return [names containsObject:name];
}
