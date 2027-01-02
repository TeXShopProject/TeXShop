// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * TSAnnotationTextPopover.m
 */

#import "TSAnnotationTextPopover.h"
#import "TSAnnotationGuard.h"
#import "TSAnnotationBar.h"
#import "TSAnnotationHistory.h"

// The size of the text field: notes are paragraphs of comments, read and written here (Issue #123).
static const CGFloat TSAnnotationTextFieldWidth = 400;
static const CGFloat TSAnnotationTextFieldHeight = 180;
static const CGFloat TSAnnotationTextFieldMinHeight = 60;
static const CGFloat TSAnnotationTextMargin = 12;

CGFloat const TSAnnotationTextFontSize = 15;

@implementation TSAnnotationNoteStyle

- (instancetype)initWithFont:(NSFont *)font textColor:(NSColor *)textColor backgroundColor:(NSColor *)backgroundColor
{
    self = [super init];
    if (self) {
        _font = font;
        _textColor = textColor;
        _backgroundColor = backgroundColor;
    }
    return self;
}

@end

@interface TSAnnotationTextPopover () <NSPopoverDelegate, NSTextViewDelegate, NSWindowDelegate>
@end

@implementation TSAnnotationTextPopover {
    NSPanel *_panel;        // for writing
    NSPopover *_popover;    // for reading
    id _monitor;
    BOOL _shown;
    NSUInteger _opening;    // an answer to a question of an earlier opening is not used
    NSPoint _placed;        // the top left corner of the panel, from that of the Preview's window
    NSPoint _movedTo;       // where the user moved it
    BOOL _wasMoved;
    __weak PDFView *_boundView;
    __weak PDFAnnotation *_boundAnnotation;
    __weak PDFDocument *_boundDocument;
    NSString *_shownText;
    NSTextAlignment _shownAlignment;
    BOOL _note;
    BOOL _readOnly;
    NSRect _notePlace;
    NSScrollView *_scroll;
    NSArray<NSLayoutConstraint *> *_editingConstraints;
    NSArray<NSLayoutConstraint *> *_readingConstraints;
    NSTextView *_textView;
    NSSegmentedControl *_alignmentControl;
    NSButton *_okButton, *_cancelButton, *_showButton;
}

+ (BOOL)canEditAnnotation:(PDFAnnotation *)annotation
{
    NSString *type = annotation.type;
    if (type.length == 0)
        return NO;
    return [[@"/" stringByAppendingString:type] isEqualToString:PDFAnnotationSubtypeFreeText]
        || [self isNote:annotation] || [self isComment:annotation];
}

+ (BOOL)isNote:(PDFAnnotation *)annotation
{
    NSString *type = annotation.type;
    if (type.length == 0)
        return NO;
    return [[@"/" stringByAppendingString:type] isEqualToString:PDFAnnotationSubtypeText];
}

+ (BOOL)isComment:(PDFAnnotation *)annotation
{
    NSString *type = annotation.type;
    // A text that was deleted counts: its icon stays on the page.
    if (type.length == 0 || (annotation.contents == nil && annotation.popup == nil))
        return NO;
    return [@[@"Highlight", @"Underline", @"StrikeOut"] containsObject:type];
}

// PDFKit goes through the annotations of the page: a comment has an icon for its text, and its popup,
// wherever it is among them, has another at the same place.
+ (NSArray<PDFAnnotation *> *)commentsOfIconsOnPage:(PDFPage *)page
{
    NSArray<PDFAnnotation *> *annotations = page.annotations;
    NSMapTable<PDFAnnotation *, PDFAnnotation *> *commentOfPopup = [NSMapTable strongToStrongObjectsMapTable];
    for (PDFAnnotation *annotation in annotations) {
        PDFAnnotation *popup = annotation.popup;
        if (popup != nil && [self isComment:annotation])
            [commentOfPopup setObject:annotation forKey:popup];
    }
    NSMutableArray<PDFAnnotation *> *comments = [NSMutableArray array];
    for (PDFAnnotation *annotation in annotations) {
        PDFAnnotation *comment = [commentOfPopup objectForKey:annotation];
        if (comment == nil && annotation.contents != nil && [self isComment:annotation])
            comment = annotation;
        if (comment != nil)
            [comments addObject:comment];
    }
    return comments;
}

// PDFKit puts the icon of a comment at the top right corner of its first line, 2 points off it, at
// any magnification and rotation of the page.
+ (NSRect)iconPlaceOf:(PDFAnnotation *)annotation
{
    NSRect bounds = annotation.bounds;
    if ([self isNote:annotation])
        return bounds;
    NSArray<NSValue *> *corners = annotation.quadrilateralPoints;
    if (corners.count >= 4) {
        // The corners of a line are from the origin of the bounds.
        CGFloat right = -CGFLOAT_MAX, top = -CGFLOAT_MAX;
        for (NSValue *corner in [corners subarrayWithRange:NSMakeRange(0, 4)]) {
            right = MAX(right, corner.pointValue.x);
            top = MAX(top, corner.pointValue.y);
        }
        return NSMakeRect(NSMinX(bounds) + right + 2, NSMinY(bounds) + top + 2, 16, 16);
    }
    return NSMakeRect(NSMaxX(bounds) + 2, NSMaxY(bounds) + 2, 16, 16);
}

static BOOL TSColorIsDark(NSColor *color);

- (instancetype)init
{
    self = [super initWithNibName:nil bundle:nil];
    if (self == nil)
        return nil;
    __weak TSAnnotationTextPopover *weakSelf = self;
    _askToDiscard = ^(void (^answer)(BOOL discard)) {
        [weakSelf showDiscardQuestion:answer];
    };
    return self;
}

- (void)loadView
{
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, TSAnnotationTextFieldWidth, TSAnnotationTextFieldHeight)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    // TextKit 1, as the source: with TextKit 2 the text of a note opened over the Preview was not drawn.
    _textView = [NSTextView textViewUsingTextLayoutManager:NO];
    _textView.frame = scroll.contentView.bounds;
    // The contents of an annotation are a plain string: one alignment for the whole text.
    _textView.richText = NO;
    _textView.importsGraphics = NO;
    _textView.allowsUndo = YES;
    _textView.font = [NSFont systemFontOfSize:TSAnnotationTextFontSize];
    _textView.autoresizingMask = NSViewWidthSizable;
    _textView.minSize = NSMakeSize(0, 0);
    _textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    _textView.verticallyResizable = YES;
    _textView.textContainer.widthTracksTextView = YES;
    _textView.delegate = self;
    scroll.documentView = _textView;
    _scroll = scroll;

    _alignmentControl = [NSSegmentedControl segmentedControlWithLabels:@[NSLocalizedString(@"Left", @"Alignment of the text of an annotation"),
                                                                          NSLocalizedString(@"Center", @"Alignment of the text of an annotation"),
                                                                          NSLocalizedString(@"Right", @"Alignment of the text of an annotation")]
                                                          trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                target:self action:@selector(alignmentChanged:)];
    _alignmentControl.controlSize = NSControlSizeSmall;
    _alignmentControl.font = [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
    _alignmentControl.translatesAutoresizingMaskIntoConstraints = NO;

    _okButton = [NSButton buttonWithTitle:NSLocalizedString(@"OK", @"OK") target:self action:@selector(ok:)];
    _okButton.keyEquivalent = @"\r";
    _okButton.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    _okButton.translatesAutoresizingMaskIntoConstraints = NO;
    // Escape is not its key equivalent: that would take the key from an input method that is converting.
    _cancelButton = [NSButton buttonWithTitle:NSLocalizedString(@"Cancel", @"Cancel") target:self action:@selector(cancel:)];
    _cancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    NSString *showName = NSLocalizedString(@"Show Annotation", @"Window of the text of an annotation: scrolls the Preview back to the annotation");
    _showButton = [NSButton buttonWithTitle:showName target:self action:@selector(showAnnotation:)];
    _showButton.translatesAutoresizingMaskIntoConstraints = NO;
    // The alignment is left out for a note.
    NSStackView *left = [NSStackView stackViewWithViews:@[_alignmentControl, _showButton]];
    left.spacing = TSAnnotationTextMargin;
    left.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, TSAnnotationTextFieldWidth + 2 * TSAnnotationTextMargin,
                                                            TSAnnotationTextFieldHeight + 2 * TSAnnotationTextMargin)];
    [view addSubview:scroll];
    [view addSubview:left];
    [view addSubview:_cancelButton];
    [view addSubview:_okButton];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:view.topAnchor constant:TSAnnotationTextMargin],
        [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:TSAnnotationTextMargin],
        [scroll.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-TSAnnotationTextMargin],
        [_okButton.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [_cancelButton.centerYAnchor constraintEqualToAnchor:_okButton.centerYAnchor],
        [_cancelButton.trailingAnchor constraintEqualToAnchor:_okButton.leadingAnchor constant:-8],
    ]];
    // Reading a note shows its text alone.
    _editingConstraints = @[
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:TSAnnotationTextFieldMinHeight],
        [left.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [left.centerYAnchor constraintEqualToAnchor:_okButton.centerYAnchor],
        [_cancelButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:left.trailingAnchor constant:TSAnnotationTextMargin],
        [_okButton.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:10],
        [_okButton.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-TSAnnotationTextMargin],
    ];
    _readingConstraints = @[
        [scroll.heightAnchor constraintEqualToConstant:TSAnnotationTextFieldHeight],
        [scroll.widthAnchor constraintEqualToConstant:TSAnnotationTextFieldWidth],
        [left.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [left.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [_okButton.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-TSAnnotationTextMargin],
    ];
    [NSLayoutConstraint activateConstraints:_editingConstraints];
    self.view = view;
}

- (NSTextView *)textView { [self view]; return _textView; }
- (NSSegmentedControl *)alignmentControl { [self view]; return _alignmentControl; }
- (NSButton *)okButton { [self view]; return _okButton; }
- (NSButton *)cancelButton { [self view]; return _cancelButton; }
- (NSButton *)showButton { [self view]; return _showButton; }
- (NSPanel *)panel { return _panel; }
- (PDFView *)boundView { return _boundView; }
- (PDFAnnotation *)boundAnnotation { return _boundAnnotation; }
- (BOOL)shown { return _shown; }
- (BOOL)readOnly { return _readOnly; }

static NSInteger TSSegmentForAlignment(NSTextAlignment alignment)
{
    switch (alignment) {
        case NSTextAlignmentLeft: return 0;
        case NSTextAlignmentRight: return 2;
        default: return 1;
    }
}

static NSTextAlignment TSAlignmentForSegment(NSInteger segment)
{
    switch (segment) {
        case 0: return NSTextAlignmentLeft;
        case 2: return NSTextAlignmentRight;
        default: return NSTextAlignmentCenter;
    }
}

- (void)showForAnnotation:(PDFAnnotation *)annotation inView:(PDFView *)view relativeToView:(NSView *)anchor
{
    if (self.shown)
        [self finishWithReason:TSAnnotationTextFinishCommit];
    // Not while unsaved annotations are asked about, nor while typesetting will replace the PDF (Issue #92).
    if (!TSAnnotationEditingAllowed(view.document)) {
        NSBeep();
        return;
    }
    [self showAnnotation:annotation inView:view readOnly:NO relativeToRect:anchor.bounds ofView:anchor];
}

- (void)showNoteForReading:(PDFAnnotation *)note inView:(PDFView *)view
{
    if (self.shown)
        [self finishWithReason:TSAnnotationTextFinishCommit];
    PDFPage *page = note.page;
    if (page == nil || view.window == nil || !([TSAnnotationTextPopover isNote:note] || [TSAnnotationTextPopover isComment:note]))
        return;
    // At the icon, or the part of it that can be seen.
    NSRect icon = NSIntersectionRect([view convertRect:[TSAnnotationTextPopover iconPlaceOf:note] fromPage:page], view.bounds);
    if (NSIsEmptyRect(icon))
        return;
    [self showAnnotation:note inView:view readOnly:YES relativeToRect:icon ofView:view];
}

- (void)showAnnotation:(PDFAnnotation *)annotation inView:(PDFView *)view readOnly:(BOOL)readOnly
        relativeToRect:(NSRect)rect ofView:(NSView *)anchor
{
    [self view];
    _boundView = view;
    _boundAnnotation = annotation;
    _boundDocument = view.document;
    _shown = YES;
    _opening++;
    _note = [TSAnnotationTextPopover isNote:annotation] || [TSAnnotationTextPopover isComment:annotation];
    _readOnly = readOnly;
    _textView.editable = !readOnly;
    _textView.selectable = YES;
    // The Fonts panel is for the text on the page, not for a note, which has no font of its own.
    _textView.usesFontPanel = !_note;
    [self readAnnotation:annotation];
    _alignmentControl.hidden = _note;
    _okButton.hidden = _cancelButton.hidden = _showButton.hidden = readOnly;
    [NSLayoutConstraint deactivateConstraints:readOnly ? _editingConstraints : _readingConstraints];
    [NSLayoutConstraint activateConstraints:readOnly ? _readingConstraints : _editingConstraints];
    [self updateStyle];
    _textView.alignment = _shownAlignment;
    if (readOnly)
        [self openPopoverAtRect:rect ofView:anchor];
    else
        [self openPanelOverView:view atRect:rect ofView:anchor];
    [_textView.undoManager removeAllActions];
    [self.view.window makeFirstResponder:_textView];
    // A text on the page starts as a word to type over; a note is gone on with at its end, and read from its start.
    if (_note)
        _textView.selectedRange = NSMakeRange(readOnly ? 0 : _textView.string.length, 0);
    else
        [_textView selectAll:nil];
    [_textView scrollRangeToVisible:_textView.selectedRange];
    if (readOnly) {
        [self startMonitor];
        [self followPlaceInView:view];
    }
}

// Fills the field; nothing else writes into it while it is open.
- (void)readAnnotation:(PDFAnnotation *)annotation
{
    _shownText = annotation.contents ?: @"";
    // A note has no alignment: it is neither shown nor written.
    _shownAlignment = _note ? NSTextAlignmentNatural : annotation.alignment;
    _textView.string = _shownText;
    _textView.alignment = _shownAlignment;
    _alignmentControl.selectedSegment = TSSegmentForAlignment(_shownAlignment);
    [_textView.undoManager removeAllActions];
}

- (void)openPopoverAtRect:(NSRect)rect ofView:(NSView *)anchor
{
    _popover = [[NSPopover alloc] init];
    // Not transient: AppKit would close it on a click before that click's action decides
    // whether the text is kept.
    _popover.behavior = NSPopoverBehaviorApplicationDefined;
    _popover.contentViewController = self;
    _popover.delegate = self;
    if (anchor.window)
        [_popover showRelativeToRect:rect ofView:anchor preferredEdge:NSRectEdgeMaxY];
}

#pragma mark The window for writing

// The panel floats over the window of the Preview and goes with it: into full screen, into the Dock, behind other windows.
- (void)openPanelOverView:(PDFView *)view atRect:(NSRect)rect ofView:(NSView *)anchor
{
    if (_panel == nil) {
        _panel = [[NSPanel alloc] initWithContentRect:self.view.frame
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                              backing:NSBackingStoreBuffered defer:YES];
        _panel.releasedWhenClosed = NO;
        _panel.hidesOnDeactivate = NO;
        _panel.floatingPanel = NO;
        _panel.restorable = NO;
        _panel.excludedFromWindowsMenu = YES;
        _panel.tabbingMode = NSWindowTabbingModeDisallowed;
        _panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
        _panel.animationBehavior = NSWindowAnimationBehaviorUtilityWindow;
        _panel.delegate = self;
        _panel.contentViewController = self;
        [_panel setContentSize:NSMakeSize(TSAnnotationTextFieldWidth + 2 * TSAnnotationTextMargin,
                                          TSAnnotationTextFieldHeight + 3 * TSAnnotationTextMargin + _okButton.fittingSize.height)];
    }
    _panel.title = [self annotationName];
    NSWindow *window = view.window;
    // Without a window, as in the tests, nothing is shown.
    if (window == nil || anchor.window == nil)
        return;
    // As wide as the buttons need, before it is placed.
    NSSize content = _panel.contentView.frame.size, least = self.view.fittingSize;
    [_panel setContentSize:NSMakeSize(fmax(content.width, least.width), fmax(content.height, least.height))];
    NSRect under = [anchor.window convertRectToScreen:[anchor convertRect:rect toView:nil]];
    NSPoint corner = NSMakePoint(NSMidX(under) - NSWidth(_panel.frame) / 2, NSMinY(under) - 6);
    if (_wasMoved)
        corner = NSMakePoint(NSMinX(window.frame) + _movedTo.x, NSMaxY(window.frame) + _movedTo.y);
    [_panel setFrameTopLeftPoint:[self corner:corner onScreen:window.screen]];
    _placed = [self cornerInWindow:window];
    [window addChildWindow:_panel ordered:NSWindowAbove];
    [_panel makeKeyAndOrderFront:nil];
}

- (NSPoint)corner:(NSPoint)corner onScreen:(NSScreen *)screen
{
    NSRect free = screen.visibleFrame;
    if (NSIsEmptyRect(free))
        return corner;
    NSSize size = _panel.frame.size;
    corner.x = fmax(NSMinX(free), fmin(corner.x, NSMaxX(free) - size.width));
    corner.y = fmin(NSMaxY(free), fmax(corner.y, NSMinY(free) + size.height));
    return corner;
}

- (NSPoint)cornerInWindow:(NSWindow *)window
{
    return NSMakePoint(NSMinX(_panel.frame) - NSMinX(window.frame), NSMaxY(_panel.frame) - NSMaxY(window.frame));
}

// A window the user moved aside comes back there for the next annotation.
- (void)noteMovedByUserInWindow:(NSWindow *)window
{
    NSPoint corner = [self cornerInWindow:window];
    if (fabs(corner.x - _placed.x) > 1 || fabs(corner.y - _placed.y) > 1) {
        _movedTo = corner;
        _wasMoved = YES;
    }
}

- (void)closePanel
{
    NSWindow *sheet = _panel.attachedSheet;
    if (sheet != nil)
        [_panel endSheet:sheet returnCode:NSModalResponseCancel];
    NSWindow *window = _panel.parentWindow;
    if (window == nil)
        return;
    [self noteMovedByUserInWindow:window];
    BOOL wasKey = _panel.keyWindow || sheet.keyWindow;
    [window removeChildWindow:_panel];
    [_panel orderOut:nil];
    if (wasKey && window.visible)
        [window makeKeyWindow];
}

// The name of the tool that makes such an annotation.
- (NSString *)annotationName
{
    NSString *type = _boundAnnotation.type ?: @"";
    if ([type isEqualToString:@"Highlight"])
        return NSLocalizedString(@"Highlight", @"Annotation tool");
    if ([type isEqualToString:@"Underline"])
        return NSLocalizedString(@"Underline", @"Annotation tool");
    if ([type isEqualToString:@"StrikeOut"])
        return NSLocalizedString(@"Strikeout", @"Annotation tool");
    if ([type isEqualToString:@"Text"])
        return NSLocalizedString(@"Popup", @"Annotation tool");
    return NSLocalizedString(@"Text Annotation", @"Annotation tool: text without a background");
}

- (void)bringToFront
{
    if (_panel.visible)
        [_panel makeKeyAndOrderFront:nil];
}

- (void)showAnnotation:(id)sender
{
    PDFView *view = _boundView;
    PDFAnnotation *annotation = _boundAnnotation;
    if (annotation == nil || ![self bindingIsValid])
        return;
    if ([view conformsToProtocol:@protocol(TSAnnotationSelecting)] && [view respondsToSelector:@selector(showEditedAnnotation:clearOfWindow:)])
        // Swift: (view as? TSAnnotationSelecting)?.showEditedAnnotation?(annotation, clearOf: panel)
        [self movePanelOffRect:[(id<TSAnnotationSelecting>)view showEditedAnnotation:annotation clearOfWindow:_panel]];
}

// The PDF could not be scrolled far enough, as at its first or last page: the panel makes way, as
// little as it can. It is not moved by the user then.
- (void)movePanelOffRect:(NSRect)rect
{
    NSWindow *window = _panel.parentWindow;
    NSRect frame = _panel.frame;
    if (window == nil || NSIsEmptyRect(rect) || !NSIntersectsRect(frame, rect))
        return;
    NSRect free = (window.screen ?: _panel.screen).visibleFrame;
    const CGFloat room = 12;   // less where the screen ends
    NSPoint origins[] = {
        NSMakePoint(NSMinX(frame), NSMaxY(rect) + room),
        NSMakePoint(NSMinX(frame), NSMinY(rect) - room - NSHeight(frame)),
        NSMakePoint(NSMaxX(rect) + room, NSMinY(frame)),
        NSMakePoint(NSMinX(rect) - room - NSWidth(frame), NSMinY(frame)),
    };
    // On the screen; of a panel larger than the screen, enough of its title bar to move it.
    BOOL wide = NSWidth(frame) > NSWidth(free), high = NSHeight(frame) > NSHeight(free);
    CGFloat left = wide ? NSMinX(free) + 100 - NSWidth(frame) : NSMinX(free);
    CGFloat right = wide ? NSMaxX(free) - 100 : NSMaxX(free) - NSWidth(frame);
    CGFloat bottom = high ? NSMinY(free) + 28 - NSHeight(frame) : NSMinY(free);
    NSRect best = frame;
    CGFloat least = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < sizeof origins / sizeof *origins; i++) {
        NSPoint origin = origins[i];
        origin.x = fmax(left, fmin(origin.x, right));
        origin.y = fmax(bottom, fmin(origin.y, NSMaxY(free) - NSHeight(frame)));
        NSRect moved = { origin, frame.size };
        CGFloat way = hypot(NSMinX(moved) - NSMinX(frame), NSMinY(moved) - NSMinY(frame));
        if (way < least && !NSIntersectsRect(moved, rect)) {
            best = moved;
            least = way;
        }
    }
    if (least == CGFLOAT_MAX)
        return;
    [self noteMovedByUserInWindow:window];
    [_panel setFrameOrigin:best.origin];
    _placed = [self cornerInWindow:window];
}

// The close button.
- (BOOL)windowShouldClose:(NSWindow *)window
{
    [self cancel:window];
    return NO;
}

- (void)cancel:(id)sender
{
    if (!self.shown || _panel.attachedSheet != nil)
        return;
    if (![self changed] || ![self bindingIsValid]) {
        [self finishWithReason:TSAnnotationTextFinishCancel];
        return;
    }
    NSUInteger opening = _opening;
    __weak TSAnnotationTextPopover *weakSelf = self;
    self.askToDiscard(^(BOOL discard) {
        TSAnnotationTextPopover *popover = weakSelf;
        if (popover == nil || !popover.shown || popover->_opening != opening)
            return;
        if (discard)
            [popover finishWithReason:TSAnnotationTextFinishCancel];
        else
            [popover->_panel makeFirstResponder:popover->_textView];
    });
}

- (void)showDiscardQuestion:(void (^)(BOOL discard))answer
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Do you want to discard your changes to this text?", @"Asked when Cancel or Escape would lose the text written for an annotation");
    // Return pressed once more, as with an input method, goes on with the text.
    [alert addButtonWithTitle:NSLocalizedString(@"Continue Editing", @"Continue Editing")];
    [alert addButtonWithTitle:NSLocalizedString(@"Reinterpret: Discard Changes", @"Discard Changes")].hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:_panel completionHandler:^(NSModalResponse response) {
        answer(response == NSAlertSecondButtonReturn);
    }];
}

#pragma mark Style

- (void)updateNoteStyle
{
    if (self.shown && _note)
        [self updateStyle];
}

// A note is shown in the font of Settings and in the colors of the theme; the text of the page in the system's.
- (void)updateStyle
{
    TSAnnotationNoteStyle *style = nil;
    PDFView *view = _boundView;
    if (_note && [view conformsToProtocol:@protocol(TSAnnotationSelecting)] && [view respondsToSelector:@selector(annotationNoteStyle)])
        style = [(id<TSAnnotationSelecting>)view annotationNoteStyle]; // Swift: (view as? TSAnnotationSelecting)?.annotationNoteStyle?()
    NSColor *background = style.backgroundColor ?: NSColor.textBackgroundColor;
    NSColor *text = style.textColor ?: NSColor.textColor;
    _textView.font = style.font ?: [NSFont systemFontOfSize:TSAnnotationTextFontSize];
    _textView.textColor = text;
    _textView.insertionPointColor = text;
    _textView.backgroundColor = background;
    _scroll.backgroundColor = background;
    // The selection and the scroller go with the background, which need not be that of the window.
    _scroll.appearance = style == nil ? nil : [NSAppearance appearanceNamed:TSColorIsDark(background) ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

static BOOL TSColorIsDark(NSColor *color)
{
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil)
        return NO;
    return 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent < 0.5;
}

// The second press of a double click belongs to the click that opened the popover; one that began outside closed it already.
- (BOOL)isOutsideClick:(NSEvent *)event
{
    return event.window != self.view.window && event.clickCount < 2;
}

- (void)startMonitor
{
    [self stopMonitor];
    __weak TSAnnotationTextPopover *weakSelf = self;
    _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                                     handler:^NSEvent *(NSEvent *event) {
        TSAnnotationTextPopover *strongSelf = weakSelf;
        // A click outside a note being read closes it, once what the click does is over.
        if (strongSelf && strongSelf.shown && [strongSelf isOutsideClick:event])
            [strongSelf performSelector:@selector(outsideClickIsOver) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
        return event;
    }];
}

// The popover would stay where it is while the page moves under it: a note being read closes then.
- (void)followPlaceInView:(PDFView *)view
{
    _notePlace = [self notePlace];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSClipView *clip = view.documentView.enclosingScrollView.contentView;
    if (clip != nil) {
        clip.postsBoundsChangedNotifications = YES;
        [center addObserver:self selector:@selector(placeChanged:) name:NSViewBoundsDidChangeNotification object:clip];
    }
    [center addObserver:self selector:@selector(placeChanged:) name:NSViewFrameDidChangeNotification object:view];
    [center addObserver:self selector:@selector(placeChanged:) name:PDFViewScaleChangedNotification object:view];
    [center addObserver:self selector:@selector(placeChanged:) name:PDFViewPageChangedNotification object:view];
}

// Where the icon of the note is in the window; an empty rectangle when its page is not shown.
- (NSRect)notePlace
{
    PDFView *view = _boundView;
    PDFAnnotation *note = _boundAnnotation;
    PDFPage *page = note.page;
    if (view == nil || page == nil || ![view.visiblePages containsObject:page])
        return NSZeroRect;
    return [view convertRect:[view convertRect:[TSAnnotationTextPopover iconPlaceOf:note] fromPage:page] toView:nil];
}

- (void)placeChanged:(NSNotification *)notification
{
    if (!self.shown || !_readOnly)
        return;
    // PDFKit also moves the pages by a fraction of a point as it lays them out: nothing to be seen.
    NSRect now = [self notePlace];
    if (fabs(NSMinX(now) - NSMinX(_notePlace)) < 1 && fabs(NSMinY(now) - NSMinY(_notePlace)) < 1
        && fabs(NSWidth(now) - NSWidth(_notePlace)) < 1 && fabs(NSHeight(now) - NSHeight(_notePlace)) < 1)
        return;
    [self finishWithReason:TSAnnotationTextFinishDiscard];
}

- (void)stopMonitor
{
    if (_monitor)
        [NSEvent removeMonitor:_monitor];
    _monitor = nil;
}

- (void)outsideClickIsOver
{
    if (self.shown)
        [self finishWithReason:TSAnnotationTextFinishDiscard];
}

- (BOOL)bindingIsValid
{
    PDFView *view = _boundView;
    PDFAnnotation *annotation = _boundAnnotation;
    PDFDocument *document = _boundDocument;
    if (!view || !annotation || !document)
        return NO;
    if (view.document != document)
        return NO;
    PDFPage *page = annotation.page;
    if (!page || page.document != document)
        return NO;
    return [page.annotations indexOfObjectIdenticalTo:annotation] != NSNotFound;
}

- (BOOL)changed
{
    if (_readOnly)
        return NO;
    if (_note)
        return ![_textView.string isEqualToString:_shownText];
    // Alignments the segments cannot show (natural, justified) count as centered, as before.
    return ![_textView.string isEqualToString:_shownText]
        || _alignmentControl.selectedSegment != TSSegmentForAlignment(_shownAlignment);
}

- (void)finishWithReason:(TSAnnotationTextFinish)reason
{
    if (!_shown)
        return;
    BOOL write = reason == TSAnnotationTextFinishCommit && [self changed] && [self bindingIsValid];
    // Text that cannot be put in now is not given up: the window stays open with it.
    if (write && !TSAnnotationEditingAllowed(_boundDocument)) {
        NSBeep();
        return;
    }
    _shown = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(outsideClickIsOver) object:nil];
    [self stopMonitor];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    // The one place where the popover writes into an annotation.
    if (write) {
        PDFAnnotation *annotation = _boundAnnotation;
        PDFView *boundView = _boundView;
        // A drag of an annotation still going on becomes its own action first.
        if ([boundView conformsToProtocol:@protocol(TSAnnotationSelecting)] && [boundView respondsToSelector:@selector(annotationWillChange)])
            [(id<TSAnnotationSelecting>)boundView annotationWillChange]; // Swift: (boundView as? TSAnnotationSelecting)?.annotationWillChange?()
        TSAnnotationLook *before = [TSAnnotationLook lookOfAnnotation:annotation];
        NSUInteger contentBefore = TSAnnotationContent(_boundDocument);
        if (![_textView.string isEqualToString:_shownText]) {
            [before takeStyledTextOffAnnotation:annotation];
            BOOL hadText = annotation.contents != nil;
            annotation.contents = [_textView.string copy];
            // PDFKit makes the icon of a first text only when the annotation comes to the page.
            if (!hadText && [TSAnnotationTextPopover isComment:annotation])
                TSAnnotationPutOnPageAgain(annotation);
        }
        if (!_note)
            annotation.alignment = TSAlignmentForSegment(_alignmentControl.selectedSegment);
        TSAnnotationNoteChange(_boundDocument, annotation);
        PDFView *view = _boundView;
        if ([view conformsToProtocol:@protocol(TSAnnotationSelecting)] && [view respondsToSelector:@selector(annotationAppearanceChanged:)])
            [(id<TSAnnotationSelecting>)view annotationAppearanceChanged:annotation]; // Swift: (view as? TSAnnotationSelecting)?.annotationAppearanceChanged?(annotation)
        if ([view conformsToProtocol:@protocol(TSAnnotationSelecting)] && [view respondsToSelector:@selector(annotationTextChanged:from:content:)])
            [(id<TSAnnotationSelecting>)view annotationTextChanged:annotation from:before content:contentBefore]; // Swift: (view as? TSAnnotationSelecting)?.annotationTextChanged?(annotation, from: before, content: contentBefore)
        [view setNeedsDisplay:YES];
    }
    NSPopover *popover = _popover;
    _popover = nil;
    [popover close];
    [self closePanel];
    _boundView = nil;
    _boundAnnotation = nil;
    _boundDocument = nil;
}

- (void)commitBeforeSaving
{
    if (self.shown)
        [self finishWithReason:TSAnnotationTextFinishCommit];
}

- (void)annotationMayHaveChanged
{
    if (!self.shown || _readOnly || [self changed] || ![self bindingIsValid])
        return;
    [self readAnnotation:_boundAnnotation];
}

- (void)letGoOfPanel
{
    [self closePanel];
    // The panel keeps its content view controller, and this keeps the panel.
    _panel.contentViewController = nil;
    _panel = nil;
}

- (BOOL)hasUncommittedTextForDocument:(PDFDocument *)document
{
    return self.shown && document != nil && _boundDocument == document && [self changed];
}

- (void)discardIfBoundToView:(PDFView *)view
{
    if (self.shown && (view == nil || _boundView == view))
        [self finishWithReason:TSAnnotationTextFinishDiscard];
}

- (void)discardIfBoundToAnnotation:(PDFAnnotation *)annotation
{
    if (self.shown && _boundAnnotation == annotation)
        [self finishWithReason:TSAnnotationTextFinishDiscard];
}

- (void)ok:(id)sender
{
    [self finishWithReason:TSAnnotationTextFinishCommit];
}

- (void)alignmentChanged:(id)sender
{
    _textView.alignment = TSAlignmentForSegment(_alignmentControl.selectedSegment);
}

- (void)cancelOperation:(id)sender
{
    [self cancel:sender];
}

- (BOOL)textView:(NSTextView *)textView doCommandBySelector:(SEL)selector
{
    if (selector == @selector(cancelOperation:)) {
        [self cancel:textView];
        return YES;
    }
    return NO;
}

// Close (Command-W) while the text is typed closes the window the annotation is in, as it does
// elsewhere; the window of the text alone would ask about the text. The text goes in first.
- (void)performClose:(id)sender
{
    NSWindow *window = _boundView.window;
    [self commitBeforeSaving];
    if (window != nil)
        [window performClose:sender];
}

// AppKit closed the popover of a note being read by itself.
- (void)popoverDidClose:(NSNotification *)notification
{
    if (notification.object == _popover)
        [self finishWithReason:TSAnnotationTextFinishDiscard];
}

- (void)dealloc
{
    [self stopMonitor];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

@end
