// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSTableColumns.h
 *
 * The columns of the lists with a header: they stay in their order, their widths can be dragged, and the
 * widths are kept under the name in the user defaults, as the frame of the window is. Header only: the
 * settings, the find panels and the stationery share it without linking one another.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Call it after the columns are added and the table is the document of its scroll view.
static inline void TSKeepTableColumns(NSTableView *table, NSString *name)
{
    NSCAssert(table.enclosingScrollView != nil && table.numberOfColumns > 0, @"The table is in its scroll view with its columns");
    table.allowsColumnReordering = NO;
    table.autosaveName = name;
    table.autosaveTableColumns = YES;
    // Widths saved in a wider window would leave the last columns out of sight: AppKit narrows the columns
    // with the list only while they fit it. Those that follow the width of the list give way.
    NSClipView *clip = table.enclosingScrollView.contentView;
    clip.postsFrameChangedNotifications = YES;
    __weak NSTableView *weakTable = table;
    [NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification object:clip queue:nil usingBlock:^(NSNotification *notification) {
        NSTableView *shown = weakTable;
        CGFloat width = NSWidth(((NSView *)notification.object).bounds), narrowest = 0;
        for (NSTableColumn *column in shown.tableColumns)
            narrowest += column.minWidth;
        // Not at the passing widths of a view that is not laid out yet.
        if (shown != nil && width >= narrowest && NSWidth(shown.frame) > width)
            [shown sizeToFit];
    }];
}

NS_ASSUME_NONNULL_END
