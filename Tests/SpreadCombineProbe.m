// Probe for Tests/run-combine-spreads.py. Built with Sources/Preview/TSSpreadCombine.m and
// TSSpreadCombineUI.m, the code the app runs.
//
//   SpreadCombineProbe make <source.pdf> <direction lr|tb> <cover 0|1> <rtl 0|1> <box media|crop> <turns> <pair|all> <input.pdf> <out.tex> <out.json>
//       As the app does: shows the source PDF with each page turned by TeXShop's turn (turns: comma
//       separated degrees per page, clockwise, on top of its /Rotate), copies the source to input.pdf (or, with
//       COMBINE_WRITTEN set, writes the model there, as when there is no file to copy),
//       reads the pages back (TSSpreadCombineReadPages) and writes the pdfTeX source and the layout.
//   SpreadCombineProbe verify <source.pdf> <combined.pdf> <layout.json> <box media|crop> <turns> <direction> <cover> <rtl> <pair|all>
//       Works out on its own what the combined PDF must be, from a two-page PDFView of the model (its
//       rows and their left to right order) and the size of each page as PDFKit shows it; checks the
//       app's layout and the combined PDF against that: the number of sheets, their sizes, each page
//       against PDFKit's own drawing of it at its place (one pixel a point), and the rest white.
//       Prints FAIL lines; exits 1 on any.
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TSSpreadCombine.h"
#import "TSSpreadCombineUI.h"

static NSArray<NSNumber *> *Turns(NSString *text, NSUInteger count)
{
    NSMutableArray *turns = [NSMutableArray array];
    NSArray *parts = text.length ? [text componentsSeparatedByString:@","] : @[];
    for (NSUInteger i = 0; i < count; i++)
        [turns addObject:@(i < parts.count ? [parts[i] integerValue] : 0)];
    return turns;
}

// The document as the Preview shows it: TeXShop turns the pages of the document it shows.
static PDFDocument *ShownDocument(NSString *path, NSString *turnText)
{
    PDFDocument *document = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
    NSArray<NSNumber *> *turns = Turns(turnText, document.pageCount);
    for (NSUInteger i = 0; i < document.pageCount; i++) {
        PDFPage *page = [document pageAtIndex:i];
        page.rotation = page.rotation + turns[i].integerValue;
    }
    return document;
}

static int Make(NSArray<NSString *> *a)
{
    TSSpreadCombineDirection direction = [a[3] isEqualToString:@"tb"] ? TSSpreadCombineTopToBottom : TSSpreadCombineSideBySide;
    BOOL cover = a[4].boolValue, rtl = a[5].boolValue;
    PDFDisplayBox box = [a[6] isEqualToString:@"media"] ? kPDFDisplayBoxMediaBox : kPDFDisplayBoxCropBox;
    PDFDocument *shown = ShownDocument(a[2], a[7]);
    NSURL *input = [NSURL fileURLWithPath:a[9]];
    BOOL made = getenv("COMBINE_WRITTEN") ? [shown writeToURL:input]
                                          : [NSFileManager.defaultManager copyItemAtPath:a[2] toPath:a[9] error:NULL];
    if (!made) { printf("FAIL no input\n"); return 1; }
    NSUInteger count = shown.pageCount;
    TSSpreadCombinePage *pages = calloc(count, sizeof(TSSpreadCombinePage));
    if (!TSSpreadCombineReadPages(shown, box, input, pages)) { printf("FAIL input.pdf does not have the pages of the model\n"); return 1; }
    NSUInteger onlyPair = [a[8] isEqualToString:@"all"] ? NSNotFound : (NSUInteger)a[8].integerValue;
    NSArray<TSSpreadCombineSheet *> *sheets = TSSpreadCombineSheets(pages, count, direction, cover, rtl, onlyPair);
    free(pages);
    if (!sheets) { printf("FAIL no sheets\n"); return 1; }
    [TSSpreadCombineTeXSource(sheets) writeToFile:a[10] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *layout = [NSMutableArray array];
    for (TSSpreadCombineSheet *sheet in sheets) {
        NSMutableArray *placed = [NSMutableArray array];
        for (TSSpreadCombinePlacement *p in sheet.placements)
            [placed addObject:@[@(p.pageIndex), @(p.frame.origin.x), @(p.frame.origin.y), @(p.frame.size.width), @(p.frame.size.height)]];
        [layout addObject:@{@"pair": @(sheet.pairIndex), @"w": @(sheet.size.width), @"h": @(sheet.size.height), @"placed": placed}];
    }
    [[NSJSONSerialization dataWithJSONObject:layout options:0 error:nil] writeToFile:a[11] atomically:YES];
    return 0;
}

static NSBitmapImageRep *Bitmap(NSInteger w, NSInteger h)
{
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4
                                                      hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:w * 4 bitsPerPixel:32];
}

// The size of a page as PDFKit shows it: its box, turned.
static NSSize ShownSize(PDFPage *page, PDFDisplayBox box)
{
    NSRect bounds = [page boundsForBox:box];
    NSRect media = [page boundsForBox:kPDFDisplayBoxMediaBox];
    if (box != kPDFDisplayBoxMediaBox && !NSIsEmptyRect(NSIntersectionRect(bounds, media)))
        bounds = NSIntersectionRect(bounds, media);
    return ((page.rotation % 360) + 360) % 360 % 180 ? NSMakeSize(bounds.size.height, bounds.size.width) : bounds.size;
}

// The rows of a two-page PDFView of the document, each with its pages from left to right.
static NSArray<NSArray<NSNumber *> *> *Rows(PDFDocument *shown, PDFDisplayBox box, BOOL cover, BOOL rtl)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, 1600, 1200) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    PDFView *view = [[PDFView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:view];
    view.displayMode = kPDFDisplayTwoUp;
    view.displaysAsBook = cover;
    view.displaysRTL = rtl;
    view.displayBox = box;
    view.document = shown;
    view.autoScales = NO;
    view.scaleFactor = 0.1;
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableIndexSet *seen = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < shown.pageCount; i++) {
        if ([seen containsIndex:i]) continue;
        [view goToPage:[shown pageAtIndex:i]];
        [view layoutDocumentView];
        NSMutableArray<PDFPage *> *row = [NSMutableArray array];
        for (PDFPage *v in view.visiblePages) if (v) [row addObject:v];
        [row sortUsingComparator:^NSComparisonResult(PDFPage *p1, PDFPage *p2) {
            CGFloat a1 = NSMidX([view convertRect:[p1 boundsForBox:box] fromPage:p1]), a2 = NSMidX([view convertRect:[p2 boundsForBox:box] fromPage:p2]);
            return a1 < a2 ? NSOrderedAscending : a1 > a2 ? NSOrderedDescending : NSOrderedSame;
        }];
        NSMutableArray<NSNumber *> *indexes = [NSMutableArray array];
        for (PDFPage *v in row) { [indexes addObject:@([shown indexForPage:v])]; [seen addIndex:[shown indexForPage:v]]; }
        if (![indexes containsObject:@(i)]) { [indexes removeAllObjects]; [indexes addObject:@(i)]; [seen addIndex:i]; }
        [rows addObject:indexes];
    }
    return rows;
}

typedef struct { NSUInteger page; NSRect frame; } Placed;

static int Verify(NSArray<NSString *> *a)
{
    PDFDisplayBox box = [a[5] isEqualToString:@"media"] ? kPDFDisplayBoxMediaBox : kPDFDisplayBoxCropBox;
    PDFDocument *shown = ShownDocument(a[2], a[6]);
    PDFDocument *combined = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:a[3]]];
    NSArray *layout = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:a[4]] options:0 error:nil];
    BOOL sideBySide = [a[7] isEqualToString:@"lr"], cover = a[8].boolValue, rtl = a[9].boolValue;
    NSArray<NSArray<NSNumber *> *> *rows = Rows(shown, box, cover, rtl);
    if (![a[10] isEqualToString:@"all"]) {
        NSUInteger pair = (NSUInteger)a[10].integerValue;
        rows = pair < rows.count ? @[rows[pair]] : @[];
    }
    int failures = 0;
    if (combined.pageCount != rows.count || layout.count != rows.count) {
        printf("FAIL %lu sheets (layout %lu), the Preview shows %lu spreads\n", (unsigned long)combined.pageCount, (unsigned long)layout.count, (unsigned long)rows.count);
        return 1;
    }
    const CGFloat scale = 1.0;   // one pixel a point: a shift of one point shows
    for (NSUInteger s = 0; s < rows.count; s++) {
        // What the sheet must be, from the PDFView and PDFKit's sizes alone.
        NSArray<NSNumber *> *row = rows[s];
        Placed placed[2];
        NSUInteger n = 0;
        NSSize sheetSize;
        if (row.count == 2) {
            NSUInteger left = row[0].unsignedIntegerValue, right = row[1].unsignedIntegerValue;
            NSSize l = ShownSize([shown pageAtIndex:left], box), r = ShownSize([shown pageAtIndex:right], box);
            if (sideBySide) {
                CGFloat h = MAX(l.height, r.height);
                sheetSize = NSMakeSize(l.width + r.width, h);
                placed[n++] = (Placed){left, NSMakeRect(0, (h - l.height) / 2, l.width, l.height)};
                placed[n++] = (Placed){right, NSMakeRect(l.width, (h - r.height) / 2, r.width, r.height)};
            } else {
                NSUInteger top = MIN(left, right), bottom = MAX(left, right);
                NSSize t = ShownSize([shown pageAtIndex:top], box), b = ShownSize([shown pageAtIndex:bottom], box);
                CGFloat w = MAX(t.width, b.width);
                sheetSize = NSMakeSize(w, t.height + b.height);
                placed[n++] = (Placed){top, NSMakeRect((w - t.width) / 2, b.height, t.width, t.height)};
                placed[n++] = (Placed){bottom, NSMakeRect((w - b.width) / 2, 0, b.width, b.height)};
            }
        } else {
            // A page alone keeps a space of its size: the cover in the second place, a last page in the first.
            NSUInteger only = row[0].unsignedIntegerValue;
            NSSize size = ShownSize([shown pageAtIndex:only], box);
            BOOL second = cover && only == 0;
            if (sideBySide) {
                sheetSize = NSMakeSize(size.width * 2, size.height);
                BOOL onRight = second != rtl;
                placed[n++] = (Placed){only, NSMakeRect(onRight ? size.width : 0, 0, size.width, size.height)};
            } else {
                sheetSize = NSMakeSize(size.width, size.height * 2);
                placed[n++] = (Placed){only, NSMakeRect(0, second ? 0 : size.height, size.width, size.height)};
            }
        }
        // The app's layout agrees.
        NSDictionary *sheet = layout[s];
        NSArray *appPlaced = sheet[@"placed"];
        BOOL agrees = fabs([sheet[@"w"] doubleValue] - sheetSize.width) < 0.01 && fabs([sheet[@"h"] doubleValue] - sheetSize.height) < 0.01 && appPlaced.count == n;
        for (NSUInteger k = 0; agrees && k < n; k++) {
            BOOL found = NO;
            for (NSArray *p in appPlaced)
                if ([p[0] unsignedIntegerValue] == placed[k].page && fabs([p[1] doubleValue] - NSMinX(placed[k].frame)) < 0.01 &&
                    fabs([p[2] doubleValue] - NSMinY(placed[k].frame)) < 0.01 && fabs([p[3] doubleValue] - NSWidth(placed[k].frame)) < 0.01 &&
                    fabs([p[4] doubleValue] - NSHeight(placed[k].frame)) < 0.01)
                    found = YES;
            agrees = found;
        }
        if (!agrees) { printf("FAIL sheet %lu: the app's layout differs from what the Preview shows\n", s + 1); failures++; }
        PDFPage *out = [combined pageAtIndex:s];
        NSRect outBox = [out boundsForBox:kPDFDisplayBoxMediaBox];
        if (fabs(outBox.size.width - sheetSize.width) > 0.01 || fabs(outBox.size.height - sheetSize.height) > 0.01 || out.rotation != 0) {
            printf("FAIL sheet %lu size %.2fx%.2f rotation %ld, %.2fx%.2f expected\n", s + 1, outBox.size.width, outBox.size.height, (long)out.rotation, sheetSize.width, sheetSize.height);
            failures++;
            continue;
        }
        NSInteger W = lround(outBox.size.width * scale), H = lround(outBox.size.height * scale);
        NSBitmapImageRep *whole = Bitmap(W, H), *want = Bitmap(W, H);
        for (NSBitmapImageRep *rep in @[whole, want]) {
            CGContextRef cg = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep].CGContext;
            CGContextSetRGBFillColor(cg, 1, 1, 1, 1);
            CGContextFillRect(cg, CGRectMake(0, 0, W, H));
            CGContextScaleCTM(cg, scale, scale);
            if (rep == whole) {
                [out drawWithBox:kPDFDisplayBoxMediaBox toContext:cg];
                continue;
            }
            // PDFKit's own drawing of each page at its place.
            for (NSUInteger k = 0; k < n; k++) {
                PDFPage *page = [shown pageAtIndex:placed[k].page];
                CGContextSaveGState(cg);
                CGContextTranslateCTM(cg, NSMinX(placed[k].frame), NSMinY(placed[k].frame));
                [page drawWithBox:box toContext:cg];
                CGContextRestoreGState(cg);
            }
        }
        unsigned char *wp = whole.bitmapData, *rp = want.bitmapData;
        NSMutableData *coveredData = [NSMutableData dataWithLength:W * H];
        unsigned char *covered = coveredData.mutableBytes;
        for (NSUInteger k = 0; k < n; k++) {
            NSRect f = placed[k].frame;
            NSInteger px = (NSInteger)floor(NSMinX(f) * scale), pw = (NSInteger)ceil(NSMaxX(f) * scale) - px;
            NSInteger top = H - (NSInteger)ceil(NSMaxY(f) * scale), ph = (NSInteger)ceil(NSMaxY(f) * scale) - (NSInteger)floor(NSMinY(f) * scale);
            NSUInteger counted = 0, far = 0, wrong = 0;   // wrong: a pixel nothing like PDFKit's
            for (NSInteger r = 0; r < ph; r++) for (NSInteger c = 0; c < pw; c++) {
                NSInteger gr = top + r, gc = px + c;
                if (gr < 0 || gr >= H || gc < 0 || gc >= W) continue;
                covered[gr * W + gc] = 1;
                int d = 0;
                for (int ch = 0; ch < 3; ch++) d = MAX(d, abs((int)wp[(gr * W + gc) * 4 + ch] - (int)rp[(gr * W + gc) * 4 + ch]));
                counted++;
                if (d > 64 && r >= 2 && c >= 2 && r < ph - 2 && c < pw - 2) far++;
                if (d > 160 && r >= 2 && c >= 2 && r < ph - 2 && c < pw - 2) wrong++;
            }
            // Each edge: the two outermost lines of pixels, on average (a clip a point short whitens
            // about one line, too few pixels for the share below).
            for (int side = 0; side < 4; side++) for (int line = 0; line < 2; line++) {
                double sum = 0; NSUInteger m = 0;
                NSInteger len = side < 2 ? pw : ph;
                for (NSInteger k2 = 2; k2 < len - 2; k2++) {
                    NSInteger r = side == 0 ? line : side == 1 ? ph - 1 - line : k2;
                    NSInteger c = side < 2 ? k2 : side == 2 ? line : pw - 1 - line;
                    NSInteger gr = top + r, gc = px + c;
                    if (gr < 0 || gr >= H || gc < 0 || gc >= W) continue;
                    int d = 0;
                    for (int ch = 0; ch < 3; ch++) d = MAX(d, abs((int)wp[(gr * W + gc) * 4 + ch] - (int)rp[(gr * W + gc) * 4 + ch]));
                    sum += d; m++;
                }
                if (m && sum / m > 24) {
                    printf("FAIL sheet %lu page %lu: its %s edge differs from what PDFKit shows (%.0f)\n", s + 1, placed[k].page + 1,
                        (const char *[]){"top", "bottom", "left", "right"}[side], sum / m);
                    failures++;
                }
            }
            // Inside the page, away from its edge, PDFKit and pdfTeX draw alike: a few pixels of another
            // colour are a mark added or lost (5 bp square: 25 pixels).
            if (wrong > 8) {
                printf("FAIL sheet %lu page %lu: %lu pixels inside it are unlike what PDFKit shows\n", s + 1, placed[k].page + 1, (unsigned long)wrong);
                failures++;
            }
            // A spot (a missing or added mark) shows as many pixels far apart in one place.
            if (far > 40) {
                printf("FAIL sheet %lu page %lu: %lu pixels differ much from what PDFKit shows\n", s + 1, placed[k].page + 1, (unsigned long)far);
                failures++;
            }
            double share = counted ? (double)far / counted : 1;
            if (share > 0.003) {
                printf("FAIL sheet %lu page %lu: %.2f%% of pixels differ from what PDFKit shows\n", s + 1, placed[k].page + 1, share * 100);
                failures++;
            }
        }
        // The rest of the sheet is white: nothing outside a box shown shows.
        NSUInteger marked = 0;
        for (NSInteger r = 0; r < H; r++) for (NSInteger c = 0; c < W; c++) {
            if (covered[r * W + c]) continue;
            BOOL near = NO;
            for (int dr = -1; dr <= 1 && !near; dr++) for (int dc = -1; dc <= 1; dc++) {
                NSInteger rr = r + dr, cc = c + dc;
                if (rr >= 0 && rr < H && cc >= 0 && cc < W && covered[rr * W + cc]) { near = YES; break; }
            }
            unsigned char *q = wp + (r * W + c) * 4;
            // Next to a page, only its smoothed edge: never a dark line.
            int limit = near ? 128 : 245;
            if (q[0] < limit || q[1] < limit || q[2] < limit) marked++;
        }
        if (marked > 0) { printf("FAIL sheet %lu: %lu pixels of the empty space are not white\n", s + 1, (unsigned long)marked); failures++; }
    }
    printf("%s\n", failures ? "FAILED" : "OK");
    return failures ? 1 : 0;
}

static NSData *IconPixels(NSImage *image)
{
    NSBitmapImageRep *rep = Bitmap(80, 120);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSColor.whiteColor set];
    NSRectFill(NSMakeRect(0, 0, 80, 120));
    [image drawInRect:NSMakeRect(0, 0, image.size.width * 4, image.size.height * 4)];
    [NSGraphicsContext restoreGraphicsState];
    return [NSData dataWithBytes:rep.bitmapData length:(NSUInteger)(rep.bytesPerRow * rep.pixelsHigh)];
}

// The numbers of the icons against the spread the Preview shows, as the Page Layout menu draws it:
// [1|2] or [2|1] without a cover, [2|3] or [3|2] with one; the drawn icons follow the numbers.
static int Icons(NSArray<NSString *> *a)
{
    PDFDocument *shown = ShownDocument(a[2], @"");
    int failures = 0;
    for (int cover = 0; cover < 2; cover++)
        for (int rtl = 0; rtl < 2; rtl++) {
            NSArray<NSNumber *> *pair = nil;
            for (NSArray<NSNumber *> *row in Rows(shown, kPDFDisplayBoxCropBox, cover, rtl))
                if (row.count == 2) { pair = row; break; }
            NSMutableArray<NSString *> *across = [NSMutableArray array], *down = [NSMutableArray array];
            for (NSNumber *i in pair) [across addObject:[NSString stringWithFormat:@"%lu", i.unsignedIntegerValue + 1]];
            for (NSNumber *i in [pair sortedArrayUsingSelector:@selector(compare:)]) [down addObject:[NSString stringWithFormat:@"%lu", i.unsignedIntegerValue + 1]];
            NSArray *gotAcross = TSSpreadCombineIconNumbers(YES, rtl, cover), *gotDown = TSSpreadCombineIconNumbers(NO, rtl, cover);
            if (![gotAcross isEqual:across] || ![gotDown isEqual:down]) {
                printf("FAIL icons cover %d rtl %d: side by side %s (Preview %s), top to bottom %s (Preview %s)\n", cover, rtl,
                       [gotAcross componentsJoinedByString:@"|"].UTF8String, [across componentsJoinedByString:@"|"].UTF8String,
                       [gotDown componentsJoinedByString:@"/"].UTF8String, [down componentsJoinedByString:@"/"].UTF8String);
                failures++;
            }
        }
    for (NSInteger kind = 0; kind < 4; kind++) {
        BOOL sideBySide = kind == TSSpreadCombineKindSpreadSideBySide || kind == TSSpreadCombineKindAllSideBySide;
        NSData *plain = IconPixels(TSSpreadCombineImage(kind, NO, NO, @"")), *covered = IconPixels(TSSpreadCombineImage(kind, NO, YES, @""));
        NSData *turned = IconPixels(TSSpreadCombineImage(kind, YES, NO, @""));
        if ([plain isEqual:covered]) { printf("FAIL icon %ld: the same with and without a cover\n", (long)kind); failures++; }
        if ([plain isEqual:turned] == sideBySide) { printf("FAIL icon %ld: right to left %s\n", (long)kind, sideBySide ? "draws the same" : "changes it"); failures++; }
        // The item of the menu is drawn again when the cover is switched.
        if (@available(macOS 26.0, *)) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"x" action:NULL keyEquivalent:@""];
            TSSpreadCombineUpdateItemImage(item, kind, NO, NO);
            NSImage *before = item.image;
            TSSpreadCombineUpdateItemImage(item, kind, NO, YES);
            if (item.image == before || ![IconPixels(item.image) isEqual:covered]) { printf("FAIL icon %ld: the item keeps its image when the cover is switched\n", (long)kind); failures++; }
        }
    }
    printf("%s\n", failures ? "FAILED" : "OK");
    return failures ? 1 : 0;
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSMutableArray<NSString *> *a = [NSMutableArray array];
        for (int i = 0; i < argc; i++) [a addObject:@(argv[i])];
        if (a.count >= 12 && [a[1] isEqualToString:@"make"]) return Make(a);
        if (a.count >= 11 && [a[1] isEqualToString:@"verify"]) return Verify(a);
        if (a.count >= 3 && [a[1] isEqualToString:@"icons"]) return Icons(a);
        fprintf(stderr, "usage: see the head of SpreadCombineProbe.m\n");
        return 2;
    }
}
