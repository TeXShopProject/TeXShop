// SPDX-License-Identifier: GPL-2.0-or-later
// The columns of a list with a header (Sources/Windows/TSTableColumns.h). No window is ordered, and the
// widths are kept in memory only.
#import "TestAppKitIsolation.h"
#import "TSTableColumns.h"

static int failures;
static void Check(BOOL ok, NSString *what) { if (!ok) failures++; fprintf(ok ? stdout : stderr, "%s: %s\n", ok ? "PASS" : "FAIL", what.UTF8String); }
static NSMutableArray<NSWindow *> *windows;

static NSTableView *List(CGFloat width)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    [windows addObject:window];
    NSTableView *table = [NSTableView new];
    table.style = NSTableViewStyleInset;
    table.intercellSpacing = NSZeroSize;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    for (NSArray *each in @[@[@"name", @110, @70], @[@"text", @180, @120]]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:each[0]];
        column.minWidth = [each[2] doubleValue];
        column.width = [each[1] doubleValue];
        column.resizingMask = [each[0] isEqual:@"text"] ? NSTableColumnAutoresizingMask : NSTableColumnUserResizingMask;
        [table addTableColumn:column];
    }
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = table;
    TSKeepTableColumns(table, @"Test");
    [window.contentView addSubview:scroll];
    scroll.frameSize = NSMakeSize(width, 150);
    [scroll tile];
    return table;
}

// Drags in the header with mouse events, as the pointer does.
static void Drag(NSTableView *table, CGFloat from, CGFloat by)
{
    NSTableHeaderView *header = table.headerView;
    NSPoint start = [header convertPoint:NSMakePoint(from, NSMidY(header.bounds)) toView:nil];
    NSEvent *(^event)(NSEventType, CGFloat) = ^(NSEventType type, CGFloat dx) {
        return [NSEvent mouseEventWithType:type location:NSMakePoint(start.x + dx, start.y) modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:header.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    };
    for (int i = 1; i <= 5; i++) [NSApp postEvent:event(NSEventTypeLeftMouseDragged, by * i / 5) atStart:NO];
    [NSApp postEvent:event(NSEventTypeLeftMouseUp, by) atStart:NO];
    [header mouseDown:event(NSEventTypeLeftMouseDown, 0)];
}

static CGFloat Width(NSTableView *table, NSInteger column) { return table.tableColumns[(NSUInteger)column].width; }
static BOOL Fits(NSTableView *table) { return NSWidth(table.frame) <= NSWidth(table.enclosingScrollView.contentView.bounds) + 0.5; }

int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation();
    [NSApplication sharedApplication];
    windows = [NSMutableArray new];
    NSTableView *table = List(700);
    CGFloat edge = NSMaxX([table.headerView headerRectOfColumn:0]) - 1;
    Drag(table, edge, 60);
    Check(fabs(Width(table, 0) - 170) < 1 && Fits(table), @"Dragging the edge of a column in the header changes its width, and the list still fits");
    Drag(table, NSMidX([table.headerView headerRectOfColumn:0]), 300);
    Check([table.tableColumns[0].identifier isEqual:@"name"], @"Dragging a column title does not move the column");
    Check(fabs(Width(List(700), 0) - 170) < 1, @"A list made again has the width dragged before");
    NSTableView *wide = List(900), *narrow = List(400);
    Check(fabs(Width(wide, 0) - 170) < 1 && Fits(wide) && Width(wide, 1) > 600, @"In a wider window the last column takes the rest");
    Check(fabs(Width(narrow, 0) - 170) < 1 && Fits(narrow), @"In a narrower window the last column gives way and the list fits");
    // A column given one width since: the wider one kept for it is not used.
    NSTableView *fixed = [NSTableView new];
    for (NSString *name in @[@"name", @"text"]) [fixed addTableColumn:[[NSTableColumn alloc] initWithIdentifier:name]];
    fixed.tableColumns[0].width = 80;
    fixed.tableColumns[0].minWidth = fixed.tableColumns[0].maxWidth = 80;
    NSScrollView *scroll = [NSScrollView new];
    scroll.documentView = fixed;
    TSKeepTableColumns(fixed, @"Test");
    Check(Width(fixed, 0) == 80, @"A column of one width keeps it whatever width was kept before");
    return failures ? 1 : 0;
}}
