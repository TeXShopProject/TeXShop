#!/usr/bin/env python3
"""Exercise production link-popup event handling without showing windows or saving settings."""
from pathlib import Path
import argparse
import os
import subprocess
import tempfile
from source_tree import include_args

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--mutation', choices=['move-dismisses', 'stale-timer', 'other-window', 'cleanup-state', 'ordinary-escape', 'modified-escape', 'click-cleanup', 'initialize-cleanup',
                                           'unpinned-interactive', 'pinned-transparent', 'scroll-chains', 'scroll-moves-frame', 'option-not-forwarded', 'kill-leaves-view', 'cursor-overridden', 'resize-scales',
                                           'click-kills-pin', 'cleanup-in-click-kills-pin', 'cursor-not-restored', 'hand-selects', 'no-selection', 'move-confined', 'copy-ignores-popup', 'click-keeps-selection', 'toggle-keeps-popup', 'link-popups-per-view', 'reads-settings-again',
                                           'tool-change-kills-pin', 'flag-not-restored', 'click-keeps-focus',
                                           'no-page-label', 'label-in-page-points', 'tooltip-kept', 'tooltip-always-hidden',
                                           'tooltip-trusts-data', 'label-from-index', 'label-ignores-setting',
                                           'magnifier-kills-pin', 'switch-kills-pin', 'keep-marquee', 'contains-unpinned', 'contains-hidden-part',
                                           'detach-keeps-state', 'attach-keeps-old-tool', 'attach-replaces-pin', 'not-kept-in-view',
                                           'window-magnifier-bypass', 'window-resign-kills-pin', 'window-split-kills-pin', 'window-unsplit-moves-pin',
                                           'window-layout-not-kept', 'drag-cursor-stays', 'hidden-part-cursor', 'no-exit-tracking', 'exit-ignored',
                                           'outside-always-arrow', 'visible-beyond-bounds', 'escape-ignores-active-part',
                                           'outside-on-toolbar-tool-cursor', 'under-toolbar-counts-as-seen',
                                           'popup-under-toolbar',
                                           'popup-side-fitted', 'popup-side-always-kept', 'no-next-page', 'selection-first-page',
                                           'control-ignored-when-off', 'control-ignored-when-on', 'command-still-shows', 'control-popup-stays',
                                           'timer-ignores-release', 'tooltip-ignores-control', 'tooltip-back-under-popup',
                                           'pinned-blocks-hover', 'pin-keeps-old', 'over-pin-keeps-hover', 'pin-times-out',
                                           'escape-falls-to-other-part', 'escape-closes-hover',
                                           'link-closes-pin', 'outline-closes-pin', 'back-closes-pin', 'forward-closes-pin', 'page-number-closes-pin',
                                           'last-page-closes-pin', 'sync-closes-pin', 'zoom-kills-pin', 'zoom-moves-into-view', 'next-page-kills-pin',
                                           'empty-outline-kills-pin', 'stuck-back-kills-pin', 'stuck-single-page-kills-pin', 'single-page-first-kills-pin', 'move-not-restored', 'away-forgets-place', 'replaced-pin-moved', 'repin-not-taken', 'page-turn-stays-away', 'page-turn-forgets-place',
                                           'copy-at-window-place', 'copy-kept-in-view', 'close-kills-pin', 'close-keeps-hover',
                                           'next-link-keeps-popup', 'next-link-no-wait', 'next-link-ignores-control', 'broken-link-switches', 'same-place-other-page',
                                           'gap-closes', 'gap-any-link', 'gap-any-height', 'gap-any-width',
                                           'popup-times-out', 'popup-outlives-link', 'popup-under-other-window', 'popup-beyond-view', 'timer-once', 'same-target-far-away', 'same-target-same-line', 'same-line-other-page', 'pieces-of-a-line', 'only-next-line'])
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Preview/MyPDFKitView.m').read_text(encoding='latin1')
# The annotations of the PDF shown before (run-annotation-undo.py checks them) are not part of this test.
source = source.replace('\n    if (document != previousDocument)\n        [self annotationDocumentWillChange];', '', 1)
def method(signature):
    start = source.rindex(signature)
    body = source[start:source.index('\n}', start) + 2]
    if args.mutation == 'click-cleanup' and signature == '- (void) mouseDown:':
        body = body.replace('if (self.handlingLink) [self killTransientLinkPreview];', '')
    if args.mutation == 'click-kills-pin' and signature == '- (void) mouseDown:':
        body = body.replace('if (self.handlingLink) [self killTransientLinkPreview];', '[self doKillPopup];')
    if args.mutation == 'initialize-cleanup' and signature == '- (void) initializeDisplay':
        body = body.replace('if (self.handlingLink || pinnedLinkPreview) [self doKillPopup];', '')
    return body
methods = '\n'.join(method(signature) for signature in (
    '- (void) increaseTimerNumber', '- (void) changeLinkPopups', '- (void) mouseMoved:',
    '- (PDFAnnotation *) linkAnnotationForEvent:', '- (BOOL) link: (PDFAnnotation *) link isSameLinkAs:', '- (BOOL) linkIsPartOfHoveredLink:', '- (BOOL) eventIsBetweenLinesOfHoveredLink:', '- (void) waitForLinkPreviewWithEvent:',
    '- (void)handleLink:', '- (NSEvent *)handleLinkPreviewEvent:',
    '- (void)observeLinkPreviewEvents', '- (void)linkPreviewWindowWillClose:',
    '- (void)viewWillMoveToWindow:', '- (void)doKillPopup', '- (BOOL)pointerIsOnHoveredLink', '- (void)killPopup:',
    '- (void)setDocument:(PDFDocument *)document', '- (void)cleanupMarquee:',
    '- (void) mouseDown:', '- (void) mouseDownKeepingPinnedLinkPreview:', '- (void) initializeDisplay',
    '- (NSCursor *) cursorForToolWithEvent:', '- (void) showToolCursorOutsideLinkPreviewWithEvent:', '- (void) copy:', '- (BOOL) validateMenuItem:',
    '- (void) keepingPinnedLinkPreview:', '- (void) changeMouseMode:',
    '- (void) linkPopupsChanged', '- (BOOL) skipLinks', '- (void) setSkipLinks:', '- (BOOL) showsLinkPopupsWithModifierFlags:',
    '+ (void)initialize', '- (BOOL)showsLinkPreviewForAnnotation:',
    '- (void) fancyMouseDown:', '- (void) fancyMouseDownKeepingPinnedLinkPreview:',
    '- (void)cleanupMarqueeKeepingPinnedLinkPreview', '- (BOOL)hasPinnedLinkPreview',
    '- (BOOL)pinnedLinkPreviewContainsWindowPoint:', '- (TSLinkPreviewView *)detachPinnedLinkPreviewWithWindowFrame:',
    '- (BOOL)placePinnedLinkPreview:', '- (void)attachPinnedLinkPreview:', '- (void)showCopyOfPinnedLinkPreviewOfView:', '- (void)keepPinnedLinkPreviewInView',
    '- (BOOL)isActivePreviewPart', '- (void)pinLinkPreview', '- (void)killTransientLinkPreview',
    '- (void)closePinnedLinkPreview', '- (void)keepPinnedLinkPreviewThroughMove',
    '- (BOOL)beginKeepingPinnedLinkPreviewOnPage', '- (void)endKeepingPinnedLinkPreviewOnPage:',
    # The ways to go to another place, which keep the pinned popup on its page, and the other ways that keep it (#35).
    '- (void) goBack:', '- (void) goForward:', '- (IBAction) takeDestinationFromOutline:', '- (void)setIndexForMark:',
    '- (void) mouseUp:', '- (PDFDestination *)internalLinkDestinationAtPoint:', '- (void) firstPage:', '- (void) lastPage:',
    '- (void) previousPage:', '- (void) nextPage:', '- (void) changeScale:', '- (void) goToKitPageNumber:'))
view_mutations = {
    # A popup that was to come appears after the pointer has gone on to the toolbar (#44).
    # #66: the copy goes to the same place in the window instead of on its page, or is brought into view.
    'copy-at-window-place': ('    NSRect here = [self convertRect:[self convertRect:onPage fromPage:page] toView:nil];',
                             '    NSRect here = [source.superview convertRect:source.frame toView:nil];'),
    # The behavior up to 6.00 RC2: closing the Preview closed the pinned popup as well (#70).
    'close-kills-pin': ('    [self killTransientLinkPreview];\n}\n- (void)viewWillMoveToWindow:',
                        '    [self doKillPopup];\n}\n- (void)viewWillMoveToWindow:'),
    'close-keeps-hover': ('    [self killTransientLinkPreview];\n}\n- (void)viewWillMoveToWindow:',
                          '    ;\n}\n- (void)viewWillMoveToWindow:'),
    'copy-kept-in-view': ('    [self placePinnedLinkPreview:[source copyWithFrame:source.frame] windowFrame:here];',
                          '    [self attachPinnedLinkPreview:[source copyWithFrame:source.frame] windowFrame:here];'),
    'popup-under-toolbar': ('    if (TSDocumentWindowPointIsUnderToolbar(self.window, [self.window convertPointFromScreen: currentPoint]))',
                            '    if (NO)'),
    'magnifier-kills-pin': ('[self keepingPinnedLinkPreview:^{ [self fancyMouseDownKeepingPinnedLinkPreview: theEvent]; }];',
                            '[self fancyMouseDownKeepingPinnedLinkPreview: theEvent];'),
    'switch-kills-pin': ('    [self keepingPinnedLinkPreview:^{ [self cleanupMarquee: YES]; }];\n}\n- (BOOL)hasPinnedLinkPreview',
                         '    [self cleanupMarquee: YES];\n}\n- (BOOL)hasPinnedLinkPreview'),
    'keep-marquee': ('    [self keepingPinnedLinkPreview:^{ [self cleanupMarquee: YES]; }];\n}\n- (BOOL)hasPinnedLinkPreview',
                     '    [self keepingPinnedLinkPreview:^{ }];\n}\n- (BOOL)hasPinnedLinkPreview'),
    'contains-unpinned': ('    return pinnedLinkPreview.superview != nil;',
                          '    return (pinnedLinkPreview ?: linkPreview).superview != nil;'),
    'contains-hidden-part': ('    return NSPointInRect(local, TSDocumentWindowRectBelowToolbar(documentView, documentView.visibleRect))\n        && NSPointInRect(local, pinnedLinkPreview.frame);',
                             '    return NSPointInRect(local, pinnedLinkPreview.frame);'),
    'detach-keeps-state': ('    [preview removeFromSuperview];\n    pinnedLinkPreview = nil;\n    [self doKillPopup];\n    return preview;',
                           '    [preview removeFromSuperview];\n    return preview;'),
    'attach-keeps-old-tool': ('        return view && view->mouseMode == NEW_MOUSE_MODE_SCROLL;\n    };\n    [documentView addSubview:pinnedLinkPreview];',
                              '        return NO;\n    };\n    [documentView addSubview:pinnedLinkPreview];'),
    'attach-replaces-pin': ('    if (!preview || !documentView || [self hasPinnedLinkPreview]) return NO;', '    if (!preview || !documentView) return NO;'),
    'not-kept-in-view': ('    if (![pinnedLinkPreview returnToPlaceIfAway]) [pinnedLinkPreview keepInView];', '    [pinnedLinkPreview returnToPlaceIfAway];'),
    'escape-ignores-active-part': ('        if (![self isActivePreviewPart])\n            return event;\n', ''),
    # The behavior before: with none in the active part, Escape went to the other part (#14).
    'escape-falls-to-other-part': ('        if (![self isActivePreviewPart])\n            return event;\n',
                                   '        if (![self isActivePreviewPart] && [(MyPDFKitView *)self.myPDFWindow.activeView hasPinnedLinkPreview])\n            return event;\n'),
    'escape-closes-hover': ('        [self closePinnedLinkPreview];\n        return nil;\n', '        [self doKillPopup];\n        return nil;\n'),
    # The behavior before: a pinned popup kept other links from showing theirs.
    'pinned-blocks-hover': ('if (self.handlingLink > 0 || [self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])',
                            'if (!pinnedLinkPreview && (self.handlingLink > 0 || [self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]]))'),
    'pin-keeps-old': ('    if (!linkPreview) return;\n    [pinnedLinkPreview removeFromSuperview];\n', '    if (!linkPreview) return;\n'),
    'over-pin-keeps-hover': ('        if (self.handlingLink) [self killTransientLinkPreview];\n        [previewCursor set];', '        [previewCursor set];'),
    'pin-times-out': ('    pinnedLinkPreview.pinned = YES;\n    [self increaseTimerNumber];\n', '    pinnedLinkPreview.pinned = YES;\n'),
    # The behavior up to 6.00 beta 5: going to another place closed the pinned popup.
    'link-closes-pin': ('\t\t\tif ([self internalLinkDestinationAtPoint: [self convertPoint: [theEvent locationInWindow] fromView: nil]])\n\t\t\t\t[self keepPinnedLinkPreviewThroughMove];\n',
                        '\t\t\tif ([self internalLinkDestinationAtPoint: [self convertPoint: [theEvent locationInWindow] fromView: nil]])\n\t\t\t\t[self closePinnedLinkPreview];\n'),
    'outline-closes-pin': ('\tif (destination)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n', '\tif (destination)\n\t\t[self closePinnedLinkPreview];\n'),
    'empty-outline-kills-pin': ('\tif (destination)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n', '\t[self closePinnedLinkPreview];\n'),
    'back-closes-pin': ('\tBOOL moves = [self canGoBack];\n\tif (moves)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n', '\tBOOL moves = [self canGoBack];\n\tif (moves)\n\t\t[self closePinnedLinkPreview];\n'),
    'stuck-back-kills-pin': ('\tBOOL moves = [self canGoForward];\n\tif (moves)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n', '\tBOOL moves = [self canGoForward];\n\t[self closePinnedLinkPreview];\n'),
    # The behavior that the first audit found: in Single Page and Double Page display Back and
    # Forward cleaned up the marquee with the pinned popup, also with nowhere to go.
    'stuck-single-page-kills-pin': ('\tBOOL moves = [self canGoBack];\n\tif (moves)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarqueeKeepingPinnedLinkPreview];',
                                    '\tBOOL moves = [self canGoBack];\n\tif (moves)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarquee: YES];'),
    'forward-closes-pin': ('\tBOOL moves = [self canGoForward];\n\tif (moves)\n\t\t[self keepPinnedLinkPreviewThroughMove];\n', '\tBOOL moves = [self canGoForward];\n\tif (moves)\n\t\t[self closePinnedLinkPreview];\n'),
    'page-number-closes-pin': ('\t// A page number goes to another place: the pinned popup of this part stays on its page (#35).\n\t[self keepPinnedLinkPreviewThroughMove];\n',
                               '\t[self closePinnedLinkPreview];\n'),
    'last-page-closes-pin': ('- (void) lastPage: (id)sender\n{\n\t[self keepPinnedLinkPreviewThroughMove];\n', '- (void) lastPage: (id)sender\n{\n\t[self closePinnedLinkPreview];\n'),
    'sync-closes-pin': ('\t[self keepPinnedLinkPreviewThroughMove];\n\tpageIndexForMark = idx;', '\t[self closePinnedLinkPreview];\n\tpageIndexForMark = idx;'),
    # Up to 6.00 beta 5 Single Page display cleaned up the marquee with the pinned popup.
    'single-page-first-kills-pin': ('- (void) firstPage: (id)sender\n{\n\t[self keepPinnedLinkPreviewThroughMove];\n\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarqueeKeepingPinnedLinkPreview];',
                                    '- (void) firstPage: (id)sender\n{\n\t[self keepPinnedLinkPreviewThroughMove];\n\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarquee: YES];'),
    # e74cc066: the move of a replaced popup put the new one into view.
    'replaced-pin-moved': ('        if (preview && view->pinnedLinkPreview == preview)\n', '        if (YES)\n'),
    # e7623b40: a move for a popup pinned while an earlier move held another one's place did not take its place.
    'repin-not-taken': ('    if (pinnedLinkPreviewMovePending && movingPinnedLinkPreview != pinnedLinkPreview) {\n', '    if (NO) {\n'),
    # d8aa5c5a: turning one page moved the popup into view without taking its place first.
    'page-turn-forgets-place': ('\t[self keepPinnedLinkPreviewThroughMove];\n\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarqueeKeepingPinnedLinkPreview];\n\t[self stepPageForward:YES sender:sender];\n',
                                '\tif  ((pageStyle == PDF_SINGLE_PAGE_STYLE) || (pageStyle == PDF_TWO_PAGE_STYLE))\n\t\t[self cleanupMarqueeKeepingPinnedLinkPreview];\n\t[self stepPageForward:YES sender:sender];\n\t[self keepPinnedLinkPreviewInView];\n'),
    # e7623b40: turning a page back to the page of a popup away from its place kept it in view instead.
    'page-turn-stays-away': ('    if ([self hasPinnedLinkPreview] && ![pinnedLinkPreview returnToPlaceOnPage])\n        [pinnedLinkPreview keepInView];\n', '    if ([self hasPinnedLinkPreview])\n        [pinnedLinkPreview keepInView];\n'),
    # The place is taken before the move, but the popup never goes back to it.
    'move-not-restored': ('            [view endKeepingPinnedLinkPreviewOnPage: YES];\n', '            ;\n'),
    'zoom-kills-pin': ('\t// A pinned popup stays, growing and shrinking with the page it is on (#35).\n\t[self cleanupMarqueeKeepingPinnedLinkPreview];',
                       '\t[self cleanupMarquee: YES];'),
    # The behavior before #56: zoom moved the popup into view, off its place on its page.
    'zoom-moves-into-view': ('\tresizeOption = NEW_PDF_FIT_TO_NONE;\n\tif (sender == myScale1) {',
                             '\tresizeOption = NEW_PDF_FIT_TO_NONE;\n\t[self keepPinnedLinkPreviewInView];\n\tif (sender == myScale1) {'),
    'next-page-kills-pin': ('\t\t[self cleanupMarqueeKeepingPinnedLinkPreview];\n\t[self stepPageForward:YES sender:sender];', '\t\t[self cleanupMarquee: YES];\n\t[self stepPageForward:YES sender:sender];'),
    'popup-side-fitted': ('            BOOL keepSide = displayMode == kPDFDisplaySinglePageContinuous ||\n                            displayMode == kPDFDisplayTwoUpContinuous;\n',
                          '            BOOL keepSide = displayMode != displayMode;\n'),
    'no-next-page': ('            if (keepSide && linkedIndex != NSNotFound', '            if (NO && linkedIndex != NSNotFound'),
    'popup-side-always-kept': ('            BOOL keepSide = displayMode == kPDFDisplaySinglePageContinuous ||\n                            displayMode == kPDFDisplayTwoUpContinuous;\n',
                               '            BOOL keepSide = displayMode == displayMode;\n'),
}
# The behavior up to 6.00 RC6: a popup stayed while the pointer went on to a link touching its own.
view_mutations['next-link-keeps-popup'] = ('(mouseMode != 5) && link && link != hoveredLink\n', '(mouseMode != 5) && NO\n')
# A link broken over lines is one annotation per line, all going to the same place.
view_mutations['broken-link-switches'] = ('                 && ![self linkIsPartOfHoveredLink: link]) {', ') {')
# The gap between the lines of a link broken over lines: the pointer crosses it without leaving the link.
view_mutations['gap-closes'] = ('            && ![self eventIsBetweenLinesOfHoveredLink: theEvent]) {', ') {')
view_mutations['gap-any-link'] = ('if ([[annotation type] isEqualToString: @"Link"] && [self link: annotation isSameLinkAs: hovered])', 'if ([[annotation type] isEqualToString: @"Link"])')
view_mutations['gap-any-height'] = ('gap < 0 || gap > 4)', 'gap < 0 || gap > 40)')
view_mutations['gap-any-width'] = ('            if (point.x >= MIN(NSMinX(upper), NSMinX(lower)) && point.x <= MAX(NSMaxX(upper), NSMaxX(lower))\n                && point.y', '            if (point.y')
view_mutations['same-place-other-page'] = ('return here.page == there.page && NSEqualPoints(here.point, there.point);', 'return NSEqualPoints(here.point, there.point);')
view_mutations['next-link-no-wait'] = ('            if ([self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])\n                [self waitForLinkPreviewWithEvent: theEvent link: link];',
                                       '            ;')
view_mutations['next-link-ignores-control'] = ('            if ([self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])\n                [self waitForLinkPreviewWithEvent:',
                                               '            if (YES)\n                [self waitForLinkPreviewWithEvent:')
# The popup stays while the pointer rests on its link, and goes when it is elsewhere without a mouseMoved (#131).
view_mutations['popup-times-out'] = ('    if ([self pointerIsOnHoveredLink]) return;\n', '')
view_mutations['popup-outlives-link'] = ('    if ([self pointerIsOnHoveredLink]) return;\n', '    return;\n')
view_mutations['popup-under-other-window'] = (' || [NSWindow windowNumberAtPoint:onScreen belowWindowWithWindowNumber:0] != window.windowNumber)', ')')
view_mutations['popup-beyond-view'] = ('    if (!NSPointInRect([self convertPoint:inWindow fromView:nil], self.visibleRect) ||\n', '    if (\n')
view_mutations['same-target-far-away'] = ('reach = 2 * NSHeight(hovered.bounds);', 'reach = 1000;')
view_mutations['same-target-same-line'] = ('NSMinY(there)) > height / 2)', 'NSMinY(there)) > 1000)')
view_mutations['same-line-other-page'] = ('return link.page == hovered.page &&\n', 'return\n')
view_mutations['pieces-of-a-line'] = ('<= height / 2;', '<= -1000;')
view_mutations['only-next-line'] = ('                grown = YES;\n', '')
view_mutations['timer-once'] = ('                                            repeats:YES];', '                                            repeats:NO];')
if args.mutation in view_mutations:
    old, new = view_mutations[args.mutation]
    assert methods.count(old) == 1, args.mutation
    methods = methods.replace(old, new)
control_mutations = {
    'control-ignored-when-off': ('    return !self.skipLinks != ((flags & NSEventModifierFlagControl) != 0);',
                                 '    return !self.skipLinks && (flags & NSEventModifierFlagControl) == 0;'),
    'control-ignored-when-on': ('    return !self.skipLinks != ((flags & NSEventModifierFlagControl) != 0);',
                                '    return !self.skipLinks || (flags & NSEventModifierFlagControl) != 0;'),
    'command-still-shows': ('    return !self.skipLinks != ((flags & NSEventModifierFlagControl) != 0);',
                            '    return (!self.skipLinks != ((flags & NSEventModifierFlagControl) != 0)) || (flags & NSEventModifierFlagCommand) != 0;'),
    'control-popup-stays': ('if (self.handlingLink > 0 || [self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])',
                            'if ([self showsLinkPopupsWithModifierFlags: [theEvent modifierFlags]])'),
    'timer-ignores-release': ('    if (![self showsLinkPopupsWithModifierFlags: modifiers]) {',
                              '    if (![self showsLinkPopupsWithModifierFlags: [(NSEvent *)theTimer.userInfo[2] modifierFlags]]) {'),
    'tooltip-ignores-control': ('    BOOL showsPopups = [self showsLinkPopupsWithModifierFlags: [NSEvent modifierFlags]] ||',
                                '    BOOL showsPopups = !self.skipLinks ||'),
    'tooltip-back-under-popup': ('                       self.handlingLink != 0;', '                       NO;'),
}
if args.mutation in control_mutations:
    old, new = control_mutations[args.mutation]
    assert methods.count(old) == 1, args.mutation
    methods = methods.replace(old, new)
if args.mutation == 'move-dismisses':
    old = '            [self killTransientLinkPreview]; // sets handlingLink to 0'
    assert methods.count(old) == 1
    methods = methods.replace(old, '            [self doKillPopup]; // sets handlingLink to 0')
elif args.mutation == 'stale-timer':
    methods = methods.replace('aTimerNumber != self.timerNumber || ', '')
elif args.mutation == 'other-window':
    old = '    if (!self.window || event.window != self.window)\n        return event;'
    assert methods.count(old) == 1
    methods = methods.replace(old, '    if (!self.window)\n        return event;')
elif args.mutation == 'cleanup-state':
    old = '    if (!keepsPinnedLinkPreview && (self.handlingLink || pinnedLinkPreview)) { [self doKillPopup]; return; }\n'
    assert methods.count(old) == 1
    methods = methods.replace(old, '')
elif args.mutation == 'ordinary-escape':
    old = 'if (pinnedLinkPreview && event.type == NSEventTypeKeyDown'
    assert methods.count(old) == 1
    methods = methods.replace(old, 'if ((pinnedLinkPreview || linkPreview) && event.type == NSEventTypeKeyDown')
elif args.mutation == 'option-not-forwarded':
    old = '        && self.handlingLink == 2 && linkPreview)\n        [self pinLinkPreview];'
    assert methods.count(old) == 1
    methods = methods.replace(old, '        && self.handlingLink == 2 && linkPreview)\n        ;')
elif args.mutation == 'kill-leaves-view':
    old = '    [pinnedLinkPreview removeFromSuperview];\n    pinnedLinkPreview = nil;\n    [self observeLinkPreviewEvents];'
    assert methods.count(old) == 1
    methods = methods.replace(old, '    pinnedLinkPreview = nil;\n    [self observeLinkPreviewEvents];')
elif args.mutation == 'cursor-overridden':
    methods = methods.replace('        [previewCursor set];\n        showsLinkPreviewCursor = YES;\n        return;', '        [previewCursor set];\n        showsLinkPreviewCursor = YES;')
elif args.mutation == 'cleanup-in-click-kills-pin':
    old = 'if (!keepsPinnedLinkPreview && (self.handlingLink || pinnedLinkPreview))'
    assert methods.count(old) == 1
    methods = methods.replace(old, 'if (self.handlingLink || pinnedLinkPreview)')
elif args.mutation == 'tool-change-kills-pin':
    methods = methods.replace('[self keepingPinnedLinkPreview:^{ [self cleanupMarquee: YES]; }];', '[self cleanupMarquee: YES];')
elif args.mutation == 'flag-not-restored':
    methods = methods.replace('    @finally {\n        keepsPinnedLinkPreview = previous;\n    }', '    @finally {\n    }')
elif args.mutation == 'cursor-not-restored':
    assert methods.count('    [[self cursorForToolWithEvent: theEvent] set];\n') == 1
    methods = methods.replace('    [[self cursorForToolWithEvent: theEvent] set];\n', '')
elif args.mutation == 'label-from-index':
    assert methods.count('if (linkedPage.label.length && ') == 1
    methods = methods.replace('if (linkedPage.label.length && ', 'if ((linkedPage = [linkedPage.document pageAtIndex:[linkedPage.document indexForPage:linkedPage]]).label.length && ').replace(
        '@"Page label in the corner of a link popup; %@ is the page label given in the PDF"), linkedPage.label]',
        '@"Page label in the corner of a link popup; %@ is the page label given in the PDF"), @([linkedPage.document indexForPage:linkedPage] + 1).stringValue]')
elif args.mutation == 'label-ignores-setting':
    old = 'if (linkedPage.label.length && [SUD boolForKey: LinkPopupPageLabelKey])'
    assert methods.count(old) == 1
    methods = methods.replace(old, 'if (linkedPage.label.length)')
elif args.mutation == 'tooltip-always-hidden':
    old = 'return showsPopups && mouseMode != NEW_MOUSE_MODE_SELECT_PDF &&'
    assert methods.count(old) == 1
    methods = methods.replace(old, 'return')
elif args.mutation == 'copy-ignores-popup':
    methods = methods.replace('\tif (previewText.length) {', '\tif (NO) {')
elif args.mutation == 'modified-escape':
    methods = methods.replace('&& !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl\n                                    | NSEventModifierFlagOption | NSEventModifierFlagShift))', '')
preview_source = (root / 'Sources/Preview/TSLinkPreviewView.m').read_text()
preview_mutations = {
    # 5f2… e74cc066: a popup brought into view forgot the place it had on its page.
    'away-forgets-place': ('        _placePage = page;\n        _awayFromPlace = YES;\n        return NO;\n', '        return NO;\n'),
    'unpinned-interactive': ('return self.pinned ? [super hitTest:point] : nil;', 'return [super hitTest:point];'),
    'pinned-transparent': ('return self.pinned ? [super hitTest:point] : nil;', 'return nil;'),
    'scroll-moves-frame': ('    [self setNeedsDisplay:YES];\n    [self.window invalidateRestorableState];\n}\n\n@end', '    self.frame = NSOffsetRect(self.frame, 0.1, 0);\n    [self setNeedsDisplay:YES];\n    [self.window invalidateRestorableState];\n}\n\n@end'),
    'scroll-chains': ('    [self setNeedsDisplay:YES];\n    [self.window invalidateRestorableState];\n}\n\n@end', '    [self setNeedsDisplay:YES];\n    [self.window invalidateRestorableState];\n    [super scrollWheel:event];\n}\n\n@end'),
    'hand-selects': ('return _pageCount && !(self.usesHandTool && self.usesHandTool());', 'return _pageCount != 0;'),
    'no-selection': ('} else if ([self selectsText] && [self isTextOnPage:page atPoint:pagePoint]) {', '} else if (NO) {'),
    'move-confined': ('frame = TSLinkPreviewMove(_startFrame, delta, [self availableRect], [self keptSizeForFrame:frame], flipped);',
                      'frame = TSLinkPreviewMove(_startFrame, delta, [self availableRect], _startFrame.size, flipped);'),
    'click-keeps-selection': ('NSEqualRects(self.frame, _startFrame)) self.selection = nil;', 'NO) self.selection = nil;'),
    'click-keeps-focus': ('    if (owner && self.window.firstResponder != owner) [self.window makeFirstResponder:owner];\n', ''),
    'no-page-label': ('    if (!self.pageLabel.length) return;\n', '    return;\n'),
    'label-in-page-points': ('    CGFloat fontSize = TSLinkPreviewLabelFontSize * scale;\n',
                             '    CGFloat fontSize = TSLinkPreviewLabelFontSize;\n'),
    'tooltip-kept': ('if (annotation && [pdfView respondsToSelector:@selector(showsLinkPreviewForAnnotation:)] &&\n        [pdfView showsLinkPreviewForAnnotation:annotation])', 'if (NO)'),
    'tooltip-trusts-data': ('if (found && (__bridge void *)found == data) annotation = found;', 'if (found) annotation = found;'),
    'resize-scales': ('                            [self availableRect], _pageSize, flipped, &frame, &source);',
                      '                            [self availableRect], _pageSize, flipped, &frame, &source);\n        source = _startSource;'),
    'drag-cursor-stays': ('    else [self showCursorOutsideWithEvent:event];\n', ''),
    'hidden-part-cursor': (' || !NSPointInRect(point, [self visibleRectOfPreview])) return nil;', ') return nil;'),
    # In a window whose content runs under the toolbar (#44): the tool's cursor comes back on the toolbar,
    # and the part of the pages under the toolbar counts as part of the preview that can be seen.
    'outside-on-toolbar-tool-cursor': ('        && !TSDocumentWindowPointIsUnderToolbar(event.window, event.locationInWindow)\n', ''),
    'under-toolbar-counts-as-seen': ('    return TSDocumentWindowRectBelowToolbar(self.superview, self.superview.visibleRect);',
                                     '    return self.superview.visibleRect;'),
    'no-exit-tracking': ('        [self addTrackingArea:', '        if (NO) [self addTrackingArea:'),
    'exit-ignored': ('    [self showCursorOutsideWithEvent:event];\n}\n\n- (void)mouseDown:', '}\n\n- (void)mouseDown:'),
    'outside-always-arrow': ('    if (owner && owner.window == event.window', '    if (NO && owner && owner.window == event.window'),
    'visible-beyond-bounds': ('NSIntersectionRect(owner.bounds, owner.visibleRect)', 'owner.visibleRect'),
    'selection-first-page': ('        if (d < distance) { distance = d; nearest = i; }\n', ''),
}
if args.mutation in preview_mutations:
    old, new = preview_mutations[args.mutation]
    assert preview_source.count(old) == 1, args.mutation
    preview_source = preview_source.replace(old, new)
document_source = (root / 'Sources/Document/TSDocument.m').read_text(encoding='latin1')
start = document_source.index('- (void)toggleLinkPopups:(id)sender')
document_methods = document_source[start:document_source.index('\n}', start) + 2]
if args.mutation == 'toggle-keeps-popup':
    document_methods = document_methods.replace('    [self.myPDFKitView linkPopupsChanged];\n', '')
if args.mutation == 'link-popups-per-view':
    methods = methods.replace('    return document ? !document.linkPopups : _skipLinks;', '    return _skipLinks;').replace(
        '    if (document)\n        document.linkPopups = !skip;\n    else\n        _skipLinks = skip;', '    _skipLinks = skip;')
if args.mutation == 'reads-settings-again':
    methods = methods.replace('    if (!self.myDocument)\n        self.skipLinks = (! [SUD boolForKey: LinkPopupsKey]);', '    self.skipLinks = (! [SUD boolForKey: LinkPopupsKey]);')
# The preview windows hand clicks in a pinned popup to it, keep pinned popups when another
# window becomes main, and keep them when the window is split (#14). Unsplitting closes the pinned
# popup of the part that goes away (#52); run-preview-switch-views.py checks that the part in use stays.
preview_window = (root / 'Sources/Windows/TSPreviewWindow.m').read_text(encoding='latin1')
split_window = (root / 'Sources/Windows/TSFullSplitWindow.m').read_text(encoding='latin1')
window_mutations = {
    'window-magnifier-bypass': ('preview', '          if (inPDF && ! [(MyPDFKitView *)aView pinnedLinkPreviewContainsWindowPoint: thePoint])', '          if (inPDF)'),
    'window-resign-kills-pin': ('preview', '    [(MyPDFKitView *)self.myPDFKitView cleanupMarqueeKeepingPinnedLinkPreview];\n    [(MyPDFKitView *)self.myPDFKitView2 cleanupMarqueeKeepingPinnedLinkPreview];\n    [super resignMainWindow];',
                                '    [(MyPDFKitView *)self.myPDFKitView cleanupMarquee: YES];\n    [(MyPDFKitView *)self.myPDFKitView2 cleanupMarquee: YES];\n    [super resignMainWindow];'),
    'window-split-kills-pin': ('preview', '    [(MyPDFKitView *)self.myPDFKitView cleanupMarqueeKeepingPinnedLinkPreview];\n    [(MyPDFKitView *)self.myPDFKitView2 cleanupMarqueeKeepingPinnedLinkPreview];\n    \n',
                               '    [(MyPDFKitView *)self.myPDFKitView cleanupMarquee: YES];\n    [(MyPDFKitView *)self.myPDFKitView2 cleanupMarquee: YES];\n    \n'),
    'window-unsplit-moves-pin': ('preview', '        [(MyPDFKitView *)self.myPDFKitView2 detachPinnedLinkPreviewWithWindowFrame: NULL];\n',
                                 '        [(MyPDFKitView *)self.myPDFKitView attachPinnedLinkPreview: [(MyPDFKitView *)self.myPDFKitView2 detachPinnedLinkPreviewWithWindowFrame: NULL] windowFrame: NSZeroRect];\n'),
    'window-layout-not-kept': ('preview', '    if (! continuesBelow)\n        [self keepPinnedLinkPreviewsInView];\n}',
                               '}'),
}
if args.mutation in window_mutations:
    which, old, new = window_mutations[args.mutation]
    assert preview_window.count(old) == 1, args.mutation
    preview_window = preview_window.replace(old, new)
def window_method(text, signature, after=0):
    start = text.index(signature, after)
    return text[start:text.index('\n}\n', start) + 3]
window_problems = []
for name, text in (('TSPreviewWindow', preview_window), ('TSFullSplitWindow', split_window)):
    send = window_method(text, '- (void)sendEvent:')
    guard = send[send.index('BOOL inPDF'):send.index('fancyMouseDown: theEvent')]
    if 'pinnedLinkPreviewContainsWindowPoint: thePoint' not in guard.split('if (inPDF')[1].split('\n')[0]:
        window_problems.append(f'{name} hands clicks in a pinned popup to the magnifying glass')
resign = window_method(preview_window, '- (void)resignMainWindow')
if 'cleanupMarquee: YES' in resign or resign.count('cleanupMarqueeKeepingPinnedLinkPreview') != 2:
    window_problems.append('another window becoming main closes pinned popups')
first = preview_window.index('- (void) mainSplitPdfKitWindow')
split = window_method(preview_window, '- (void) mainSplitPdfKitWindow', preview_window.index('- (void) mainSplitPdfKitWindow', first + 1))
if 'cleanupMarquee: YES' in split or split.count('cleanupMarqueeKeepingPinnedLinkPreview') != 2:
    window_problems.append('splitting closes pinned popups')
detach, remove = (split.find(x) for x in ('[(MyPDFKitView *)self.myPDFKitView2 detachPinnedLinkPreviewWithWindowFrame: NULL];',
    '[self.myPDFKitView2 removeFromSuperview]'))
if not (0 <= detach < remove) or 'attachPinnedLinkPreview' in split:
    window_problems.append('unsplitting moves the pinned popup of the part that goes away to the part that stays')
if not split.rstrip().endswith('[self keepPinnedLinkPreviewsInView];\n}'):
    window_problems.append('splitting does not bring pinned popups back into view')
keep = window_method(preview_window, '- (void)keepPinnedLinkPreviewsInView')
if keep.count('keepPinnedLinkPreviewInView]') != 4 or 'dispatch_async(dispatch_get_main_queue()' not in keep:
    window_problems.append('pinned popups are not brought back into view after layout')
if args.mutation in window_mutations:
    assert window_problems, args.mutation
    print('PASS: detected mutation ' + args.mutation + ': ' + window_problems[0])
    raise SystemExit(0)
assert not window_problems, window_problems
print('PASS: preview windows keep pinned popups through the magnifying glass, other windows and splitting')
program = r'''
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import "TestAppKitIsolation.h"
#import "TSZoomSteps.h"
#import "TSLinkPreviewGeometry.h"
#import "OverView.h"
#import "TSLinkPreviewView.h"
#import "TSScrollPageTurn.h"
#import "TSPreviewScrollerKeeper.h"
#import "TSAnnotationSharpness.h"
#import "TSContentWidth.h"
#import "TSAdvancedFindController.h"
#import "TSPreviewAppearance.h"
#import "TSPreviewAutoscroll.h"
#import "TSDocumentWindowGlass.h"
// The drawer that follows the pointer has a test of its own (run-drawer-at-screen-edge.py).
static void TSDrawerGiveKeysTo(NSView *view) { (void)view; }
// Links found in the text have a test of their own (run-preview-detected-links.py).
static void TSPreviewApplyDetectedLinks(PDFView *view) { (void)view; }
#define SUD NSUserDefaults.standardUserDefaults
#define FlashFixKey @"flash"
#define FlashDelayKey @"delay"
#define LinkPopupsKey @"links"
#define LinkPopupPageLabelKey @"pageLabel"
#define ShowSyncMarksKey @"sync"
#define PdfPageStyleKey @"pageStyle"
#define PdfFirstPageStyleKey @"firstPage"
#define PdfKitFitSizeKey @"fit"
#define NEW_PDF_FIT_TO_WIDTH 2
#define NEW_PDF_FIT_TO_HEIGHT 3
#define NEW_PDF_FIT_TO_CONTENT_WIDTH 6
#define NEW_PDF_FIT_TO_NONE 2
static inline BOOL TSContentAllMeasured(PDFDocument *document, PDFDisplayBox box) { return NO; }
#define PDF_FIT_TO_WINDOW 4
// The values of Sources/App/globals.h, which mouseMoved: also uses as numbers.
#define NEW_MOUSE_MODE_SCROLL 1
#define NEW_MOUSE_MODE_SELECT_TEXT 2
#define NEW_MOUSE_MODE_SELECT_PDF 5
#define NEW_MOUSE_MODE_MAG_GLASS 3
#define NEW_MOUSE_MODE_MAG_GLASS_L 4
#define PDF_SINGLE_PAGE_STYLE 1
#define PDF_TWO_PAGE_STYLE 2
#define PDF_MULTI_PAGE_STYLE 3
#define PDF_MAX_SCALE 2000
#define PdfCopyTypeKey @"copyType"
#define IMAGE_TYPE_PDF 3
#define IMAGE_TYPE_EPS 4
static NSUInteger checks;
static void check(BOOL ok, NSString *message) {
    checks++;
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); exit(1); }
}
static NSEventModifierFlags flags;
static NSEventModifierFlags currentFlags(id self, SEL sel) { return flags; }
static NSPoint testMouse; // where the pointer is on the screen, for handleLink:
static NSPoint currentMouse(id self, SEL sel) { return testMouse; }
static NSInteger testTopWindow; // the number of the window under the pointer, for killPopup:
static NSInteger windowUnderPointer(id self, SEL sel, NSPoint point, NSInteger below) { return testTopWindow; }
// handleLink: reads Shift and Command from the event being handled.
static NSEventModifierFlags eventFlags;
static NSEvent *currentEvent(id self, SEL sel) {
    return eventFlags ? [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:eventFlags
        timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:0] : nil;
}
// The page point that the pointer hovers over, on the first page's link.
static NSPoint linkPoint = {30, 730};
static NSMutableArray *handlers;
static id addMonitor(id self, SEL sel, NSEventMask mask, id handler) {
    // Text views add monitors of their own; only the popup's is recorded.
    if (mask != (NSEventMaskKeyDown | NSEventMaskFlagsChanged)) return [NSObject new];
    id block = [handler copy]; [handlers addObject:block]; return block;
}
static void removeMonitor(id self, SEL sel, id monitor) { [handlers removeObjectIdenticalTo:monitor]; }
// Whether a click also cleans up the marquee on its way, as selecting text or the magnifying glass do.
static BOOL cleanupInClick;
// Makes the click fail on its way, as an exception would.
static BOOL throwInClick;
// Copy writes to a private pasteboard, never the user's clipboard.
static NSPasteboard *testPasteboard;
static NSPasteboard *generalPasteboard(id self, SEL sel) { return testPasteboard; }
@interface NSObject (TestLinkPopups)
- (void)linkPopupsChanged;
@end
@interface TestDocument : NSObject
@property BOOL previewDisplaysAsBook, previewDisplaysRTL, pdfSinglePage, linkPopups;
@property id myPDFKitView, myPDFKitView2;
- (void)toggleLinkPopups:(id)sender;
@property NSInteger stringWindowAlignment;
// The page box of Preview › Page Box: CropBox, as in a new document (run-preview-page-box.py).
@property PDFDisplayBox previewDisplayBox;
@property NSUInteger previewBoxOutlines;
- (void)updatePreviewLayoutControls;
- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item;
- (NSMenu *)mousemodeMenu;
- (NSMatrix *)mousemodeMatrix;
- (NSWindow *)magnificationPanel;
- (BOOL)validateAnnotationBarItem:(NSMenuItem *)item;
@end
@implementation TestDocument
- (instancetype)init { if ((self = [super init])) _previewDisplayBox = kPDFDisplayBoxCropBox; return self; }
- (BOOL)validateAnnotationBarItem:(NSMenuItem *)item { return YES; }
- (void)updatePreviewLayoutControls {}
- (BOOL)validatePreviewLayoutItem:(NSMenuItem *)item { return YES; }
- (NSMenu *)mousemodeMenu { return nil; }
- (NSMatrix *)mousemodeMatrix { return nil; }
- (NSWindow *)magnificationPanel { return nil; }
DOCUMENTMETHODS
@end
#define TSDocument TestDocument
// The preview window's active view, which the toolbar and Escape work with (#14).
// An Expanded toolbar with a few items, as the document windows have.
@interface TestToolbar : NSObject <NSToolbarDelegate>
@end
@implementation TestToolbar
- (NSArray *)items { return @[@"a", @"b", @"c"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return self.items; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return self.items; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = identifier; item.image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
    return item;
}
@end
@interface TestPreviewWindow : NSWindow
@property PDFView *activeView;
@end
@implementation TestPreviewWindow
@end
// Preview › Drawer is checked as in MyPDFKitView.h; run-drawer-menu-check.py tests it.
static void TSCheckDrawerItem(NSMenuItem *item, id drawer) {}
@interface MyPDFKitView : PDFView <TSContentWidthMeasuring> {
    PDFAnnotation *_activeAnnotation;
    id _drawer;
    NSInteger mouseMode, currentMouseMode;
    NSInteger pageIndexForMark, scaleMag;
    id myScale, myScale1, smyScale, myStepper, smyStepper, myStepper1, currentPage0, scurrentPage, currentPage1;
    BOOL _editMode,protectFind,downOverLink,showSync,fromTypesetOrQuit,firstTimeSave,drawMark;
    NSInteger pageStyle,firstPageStyle,resizeOption;
    NSRect oldVisibleRect,rect,selectedRect;
    BOOL _pdfViewReady;
    BOOL _measuringContent;
    id linkPreviewEventMonitor;
    TSLinkPreviewView *linkPreview;
    TSLinkPreviewView *pinnedLinkPreview;
    BOOL _dragging;
    __weak PDFAnnotation *hoveredLink;
    BOOL showsLinkPreviewCursor;
    BOOL pointerIsUnderToolbar;
    BOOL keepsPinnedLinkPreview;
    BOOL keepsPinnedLinkPreviewOnPage;
    __weak TSLinkPreviewView *movingPinnedLinkPreview;
    BOOL pinnedLinkPreviewMovePending;
    NSUInteger pinnedLinkPreviewMoveCount;
    BOOL _skipLinks;
    PDFAnnotation *_pressedNote;
}
@property BOOL skipLinks, inLink;
@property (readonly) BOOL globalLongTerm;
- (void)linkPopupsChanged;
@property TestDocument *myDocument;
@property NSInteger handlingLink, timerNumber;
@property OverView *overView;
@property BOOL firstTime,oldUsed,doScroll,PDFFlashFix;
@property NSInteger stringAlignment;
@property NSString *oneOffSearchString;
@property TestPreviewWindow *myPDFWindow;
@property NSTimeInterval PDFFlashDelay;
@property NSView *myHideView1;
@property NSTimer *selRectTimer;
- (void)initializeDisplay;
- (void)cleanupMarquee:(BOOL)terminate;
- (void)setupPageStyle;
- (void)setupMagnificationStyle;
- (void)doKillPopup;
- (NSEvent *)handleLinkPreviewEvent:(NSEvent *)event;
- (void)observeLinkPreviewEvents;
- (void)handleLink:(NSTimer *)timer;
- (void)killPopup:(NSTimer *)timer;
- (TSLinkPreviewView *)preview;
- (TSLinkPreviewView *)transientPreview;
- (void)closePinnedLinkPreview;
- (void)keepPinnedLinkPreviewThroughMove;
- (void)killTransientLinkPreview;
- (void)setTestMouseMode:(NSInteger)mode;
- (void)setTestPageStyle:(NSInteger)style;
- (void)setTestScaleField:(NSTextField *)field;
- (void)setTestDownOverLink;
- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
- (IBAction)takeDestinationFromOutline:(id)sender;
- (void)setIndexForMark:(NSInteger)index;
- (void)firstPage:(id)sender;
- (void)lastPage:(id)sender;
- (void)previousPage:(id)sender;
- (void)nextPage:(id)sender;
- (void)changeScale:(id)sender;
- (void)goToKitPageNumber:(NSInteger)page;
- (void)fancyMouseDown:(NSEvent *)event;
- (void)cleanupMarqueeKeepingPinnedLinkPreview;
- (BOOL)hasPinnedLinkPreview;
- (BOOL)pinnedLinkPreviewContainsWindowPoint:(NSPoint)point;
- (TSLinkPreviewView *)detachPinnedLinkPreviewWithWindowFrame:(NSRect *)frame;
- (void)attachPinnedLinkPreview:(TSLinkPreviewView *)preview windowFrame:(NSRect)frame;
- (void)showCopyOfPinnedLinkPreviewOfView:(MyPDFKitView *)other;
- (void)keepPinnedLinkPreviewInView;
- (void)closeOtherViewPinnedLinkPreview;
- (NSUndoManager *)rotationUndoManager;
- (BOOL)mayUndoOrRedo:(BOOL)redo;
@end
@implementation MyPDFKitView
// Notes opened by a click are checked in run-annotation-notes.py.
- (BOOL)noteMouseDown:(NSEvent *)event { return NO; }
- (BOOL)noteMouseUp:(NSEvent *)event { return NO; }
// Undo and Redo of the turns of the pages have their own test, run-preview-switch-views.py, and those
// of the annotations run-annotation-undo.py.
- (NSUndoManager *)rotationUndoManager { return nil; }
- (BOOL)mayUndoOrRedo:(BOOL)redo { return NO; }
// The state kept for the next launch of TeXShop has its own test, run-preview-restore-state.py.
- (void)previewStateChanged {}
// The other view of Switch Views has its own test, run-preview-switch-views.py.
- (void)closeOtherViewPinnedLinkPreview {}
// The popup on show, the pinned one if there is one; and whether one is pinned.
- (TSLinkPreviewView *)preview { return pinnedLinkPreview ?: linkPreview; }
- (TSLinkPreviewView *)transientPreview { return linkPreview; }
- (BOOL)globalLongTerm { return pinnedLinkPreview != nil; }
// The page number box has its own test, run-page-number-correction.py.
- (void)displayPageChange:(NSInteger)pageNumber {}
- (void)setupPageStyle {}
- (void)setupMagnificationStyle {}
// Fit to Content Width has its own test, run-fit-content-width.py.
- (void)fitContentWidth {}
- (void)measureContentLater {}
// Without a drawer the production method returns at once; the drawer's Find has its own test.
- (void)observePreviewDrawerFind {}
- (void)setupAnnotationList {}
// The probe has no toolbar search field and no drawer: the Find commands are disabled, as in production.
- (NSSearchField *)previewToolbarSearchField { return nil; }
- (id)drawerSearchOwner { return nil; }
- (void)centreContentRowLater {}
- (void)updateBackground:(NSRect)rect {}
- (void)setDrawMark:(BOOL)value { drawMark=value; }
- (void)setTestMouseMode:(NSInteger)mode { mouseMode = currentMouseMode = mode; }
- (void)setTestPageStyle:(NSInteger)style { pageStyle = style; }
- (void)setTestScaleField:(NSTextField *)field { myScale = field; }
- (void)setTestDownOverLink { downOverLink = YES; }
- (BOOL)annotationMouseUp:(NSEvent *)event { return NO; }
- (void)endAnnotationDrag {}
- (void)stepPageForward:(BOOL)forward sender:(id)sender {
    if (forward) [self goToNextPage:sender]; else [self goToPreviousPage:sender];
}
- (NSData *)imageDataFromSelectionType:(NSInteger)type { return nil; }
// Stop the rest of mouseDown after its production popup-cleanup entry path. Clicks clean up
// the marquee on their way (selecting text, the magnifying glass), so do that here too.
- (BOOL)annotationMouseDown:(NSEvent *)event {
    if (cleanupInClick) [self cleanupMarquee:YES];
    if (throwInClick) [NSException raise:@"TestException" format:@"click fails"];
    return YES;
}
- (void)doSync:(NSPoint)point {}
- (void)doMagnifyingGlass:(NSEvent *)event level:(NSInteger)level {}
- (void)scrollByDragging:(NSEvent *)event {}
- (void)startDragging:(NSEvent *)event {}
- (void)selectARectForMavericks:(NSEvent *)event {}
- (void)updateDarkModeInversion {}
- (void)updateBoxOutlines {}
- (void)scaleChanged:(id)sender {}
- (PDFAreaOfInterest)areaOfInterestForMouse:(NSEvent *)event { return self.inLink ? kPDFLinkArea : kPDFPageArea; }
METHODS
@end
static NSEvent *event(NSWindow *window, NSEventType type, NSEventModifierFlags modifiers, NSString *text, NSPoint point) {
    if (type == NSEventTypeMouseMoved)
        return [NSEvent mouseEventWithType:type location:point modifierFlags:modifiers timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
    return [NSEvent keyEventWithType:type location:point modifierFlags:modifiers timestamp:0 windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:0];
}
// The timer of a popup. killPopup: invalidates a timer whose popup is gone, so each call needs its own.
static NSTimer *timeoutOf(MyPDFKitView *view, NSInteger number) {
    return [NSTimer timerWithTimeInterval:4 target:view selector:@selector(killPopup:) userInfo:@[@(number)] repeats:NO];
}
static NSTimer *timeout(MyPDFKitView *view) { return timeoutOf(view, view.timerNumber); }
static NSTimer *showTimer(MyPDFKitView *view) {
    NSPoint location = [view convertPoint:linkPoint fromPage:[view.document pageAtIndex:0]];
    location = [view convertPoint:location toView:nil];
    NSEvent *move = event(view.window, NSEventTypeMouseMoved, flags, @"", location);
    return [NSTimer timerWithTimeInterval:.2 target:view selector:@selector(handleLink:)
        userInfo:@[@(view.timerNumber), [NSValue valueWithPoint:NSZeroPoint], move] repeats:NO];
}
static void show(MyPDFKitView *view, NSEventModifierFlags modifiers) {
    flags = modifiers;
    view.handlingLink = 1;
    [view handleLink:showTimer(view)];
    check(view.handlingLink == 2 && view.preview.superview == view.documentView, @"real link produces popup");
    check(view.preview.pinned == ((modifiers & NSEventModifierFlagOption) != 0), @"popup is pinned only with Option");
}

static NSEvent *clicks(NSWindow *window, NSEventType type, NSPoint point, NSInteger count) {
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
        context:nil eventNumber:0 clickCount:count pressure:1];
}
static NSEvent *mouse(NSWindow *window, NSEventType type, NSPoint point) { return clicks(window, type, point, 1); }
static NSEvent *scroll(int32_t dy, int32_t dx) {
    CGEventRef cg = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, dy, dx);
    NSEvent *result = [NSEvent eventWithCGEvent:cg]; CFRelease(cg); return result;
}
static BOOL approx(CGFloat a, CGFloat b) { return fabs(a-b) < 0.01; }
// Window coordinates of a point inside the popup, `inset` screen points from its right edge.
static NSPoint windowPoint(TSLinkPreviewView *preview, CGFloat fromLeft, CGFloat fromBottom) {
    NSRect frame = [preview.superview convertRect:preview.frame toView:nil];
    return NSMakePoint(NSMinX(frame) + fromLeft, NSMinY(frame) + fromBottom);
}
static void testInteraction(MyPDFKitView *view, NSWindow *window) {
    NSView *root = window.contentView.superview;
    show(view, 0);
    TSLinkPreviewView *preview = view.preview;
    NSPoint center = windowPoint(preview, NSWidth([preview convertRect:preview.bounds toView:nil])/2,
                                 NSHeight([preview convertRect:preview.bounds toView:nil])/2);
    check([root hitTest:center] != preview, @"hovering popup leaves the mouse to the preview");
    check([preview cursorAtPoint:[view.documentView convertPoint:center fromView:nil]] == nil, @"hovering popup keeps the preview cursor");
    flags = NSEventModifierFlagOption;
    NSEvent *(^handler)(NSEvent *) = handlers.lastObject;
    handler(event(window,NSEventTypeFlagsChanged,NSEventModifierFlagOption,@"",NSZeroPoint));
    flags = 0;
    check(preview.pinned, @"Option while shown makes the popup interactive");
    check([root hitTest:center] == preview, @"pinned popup takes clicks inside it");
    NSRect outside = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint far = NSMakePoint(NSMinX(outside) + 2, NSMinY(outside) + 2);
    check([root hitTest:far] != preview, @"clicks outside the pinned popup reach the preview");

    NSRect startFrame = preview.frame, startSource = preview.source;
    CGFloat scale = NSWidth(startFrame) / NSWidth(startSource);
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, center)];
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, center)];
    check(view.preview == preview && preview.superview && view.handlingLink == 2 && handlers.count == 1,
          @"click inside pinned popup keeps it");
    check(NSEqualRects(preview.frame, startFrame) && NSEqualRects(preview.source, startSource), @"click without drag changes nothing");

    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, center)];
    check(NSCursor.currentCursor == NSCursor.closedHandCursor, @"dragging shows a closed hand");
    [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(center.x - 30, center.y - 20))];
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(center.x - 30, center.y - 20))];
    NSRect moved = [view.documentView convertRect:preview.frame toView:nil];
    NSRect before = [view.documentView convertRect:startFrame toView:nil];
    check(approx(NSMinX(moved), NSMinX(before) - 30) && approx(NSMinY(moved), NSMinY(before) - 20) &&
          approx(NSWidth(moved), NSWidth(before)) && NSEqualRects(preview.source, startSource),
          @"dragging the inside moves the popup with its contents");

    NSRect frame = preview.frame, source = preview.source;
    NSRect onScreen = [view.documentView convertRect:frame toView:nil];
    NSPoint edge = windowPoint(preview, NSWidth(onScreen) - 2, NSHeight(onScreen) / 2);
    NSPoint edgeInView = [view.documentView convertPoint:edge fromView:nil];
    check([preview cursorAtPoint:edgeInView] != NSCursor.openHandCursor && [preview cursorAtPoint:edgeInView] != nil,
          @"edge shows a resize cursor");
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, edge)];
    [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, NSMakePoint(edge.x - 40, edge.y + 15))];
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, NSMakePoint(edge.x - 40, edge.y + 15))];
    NSRect resized = [view.documentView convertRect:preview.frame toView:nil];
    check(approx(NSWidth(resized), NSWidth(onScreen) - 40) && approx(NSMinX(resized), NSMinX(onScreen)) &&
          approx(NSHeight(resized), NSHeight(onScreen)), @"dragging the right edge resizes the popup");
    check(approx(NSWidth(preview.frame) / NSWidth(preview.source), scale) && approx(NSMinX(preview.source), NSMinX(source)),
          @"resizing keeps the text size and the left side of the page");

    NSRect clip = view.documentView.enclosingScrollView.contentView.bounds;
    source = preview.source; frame = preview.frame;
    CGFloat unit = NSWidth([view.documentView convertRect:NSMakeRect(0,0,1,1) fromView:nil]);
    [preview scrollWheel:scroll(12, -9)];
    check(approx(NSMinY(preview.source), NSMinY(source) + 12 * unit / scale) &&
          approx(NSMinX(preview.source), NSMinX(source) + 9 * unit / scale) &&
          approx(NSWidth(preview.source), NSWidth(source)),
          @"scrolling moves the page inside the popup");
    check(NSEqualRects(preview.frame, frame), @"scrolling leaves the popup in place");
    check(NSEqualRects(view.documentView.enclosingScrollView.contentView.bounds, clip),
          @"scrolling the popup leaves the preview where it is");
    for (int i = 0; i < 400; i++) [preview scrollWheel:scroll(-40, 0)];
    check(approx(NSMinY(preview.source), 0) && NSEqualRects(view.documentView.enclosingScrollView.contentView.bounds, clip),
          @"scrolling stops at the bottom of the page");
    check(NSEqualRects(preview.frame, frame), @"scrolling to the page edge leaves the popup in place");

    [NSCursor.arrowCursor set];
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, windowPoint(preview, 20, 15))];
    check(NSCursor.currentCursor == NSCursor.openHandCursor, @"pointer over pinned popup shows an open hand");

    check(handler(event(window,NSEventTypeKeyDown,0,@"\033",NSZeroPoint)) == nil, @"Escape closes a moved popup");
    check(!view.preview && !preview.superview && !handlers.count, @"closing removes the popup view");
}
// A page whose text starts at the link destination (20, 600).
static PDFDocument *textDocument(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 600, 800);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    CGPDFContextBeginPage(context, NULL);
    NSDictionary *attributes = @{(id)kCTFontAttributeName: (__bridge id)CTFontCreateWithName(CFSTR("Helvetica"), 12, NULL)};
    NSArray *lines = @[@"Lemma 2. Every bounded sequence of real numbers has a convergent subsequence.",
                       @"Proof. Choose a monotone subsequence and apply the monotone convergence theorem.",
                       @"This completes the proof of the lemma, which is used again in the next section."];
    for (NSUInteger i = 0; i < lines.count; i++) {
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
            [[NSAttributedString alloc] initWithString:lines[i] attributes:attributes]);
        CGContextSetTextPosition(context, 20, 588 - 16 * i);
        CTLineDraw(line, context);
        CFRelease(line);
    }
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    PDFDocument *doc = [[PDFDocument alloc] initWithData:data];
    PDFPage *page = [doc pageAtIndex:0];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(20,600)]; [page addAnnotation:link];
    return doc;
}
// Window points inside the popup where the cursor is `cursor`, away from the edges.
static NSPoint findPoint(MyPDFKitView *view, NSCursor *cursor) {
    TSLinkPreviewView *preview = view.preview;
    NSRect frame = [preview.superview convertRect:preview.frame toView:nil];
    for (CGFloat y = NSMaxY(frame) - 10; y > NSMinY(frame) + 10; y -= 2)
        for (CGFloat x = NSMinX(frame) + 10; x < NSMaxX(frame) - 10; x += 3) {
            NSPoint point = NSMakePoint(x, y);
            if ([preview cursorAtPoint:[view.documentView convertPoint:point fromView:nil]] == cursor) return point;
        }
    return NSMakePoint(NAN, NAN);
}
// Some system cursors are new objects on each call.
static BOOL sameCursor(NSCursor *a, NSCursor *b) {
    return a == b || (a && b && NSEqualPoints(a.hotSpot, b.hotSpot) &&
                      [a.image.TIFFRepresentation isEqualToData:b.image.TIFFRepresentation]);
}
static void drag(TSLinkPreviewView *preview, NSWindow *window, NSPoint from, NSPoint to) {
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, from)];
    [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, to)];
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, to)];
}
static void testTools(MyPDFKitView *view, NSWindow *window, PDFDocument *doc) {
    view.document = doc; [view layoutDocumentView];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    show(view, NSEventModifierFlagOption);
    flags = 0;
    TSLinkPreviewView *preview = view.preview;
    NSPoint text = findPoint(view, NSCursor.IBeamCursor), blank = findPoint(view, NSCursor.openHandCursor);
    check(!isnan(text.x), @"pointer over text in a pinned popup shows an I-beam");
    check(!isnan(blank.x), @"pointer away from text shows an open hand to move the popup");
    NSRect frame = preview.frame;
    drag(preview, window, text, NSMakePoint(text.x + 120, text.y));
    check(preview.selection.string.length > 3 && preview.selectionIsRecent && NSEqualRects(preview.frame, frame),
          @"dragging over text selects it and leaves the popup in place");
    NSString *selected = preview.selection.string;
    NSMenuItem *copyItem = [[NSMenuItem alloc] initWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@""];
    check([view validateMenuItem:copyItem], @"Copy is enabled for text selected in the popup");
    [testPasteboard clearContents];
    [view copy:nil];
    check([[testPasteboard stringForType:NSPasteboardTypeString] isEqualToString:selected], @"Copy copies the popup selection");
    // With the keyboard elsewhere, a click in the popup brings Copy to its preview.
    NSTextView *field = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 50, 20)];
    [window.contentView addSubview:field];
    field.string = @"sourceSentinel"; [field selectAll:nil];
    [window makeFirstResponder:field];
    [preview mouseDown:clicks(window, NSEventTypeLeftMouseDown, text, 2)];
    [preview mouseUp:clicks(window, NSEventTypeLeftMouseUp, text, 2)];
    check(window.firstResponder == view, @"clicking the popup makes its preview the active view");
    [testPasteboard clearContents];
    check([window.firstResponder tryToPerform:@selector(copy:) with:nil] &&
          [[testPasteboard stringForType:NSPasteboardTypeString] isEqualToString:preview.selection.string],
          @"Copy through the responder chain copies the popup selection");
    [field removeFromSuperview];
    [preview mouseDown:clicks(window, NSEventTypeLeftMouseDown, text, 1)];
    [preview mouseUp:clicks(window, NSEventTypeLeftMouseUp, text, 1)];
    drag(preview, window, text, NSMakePoint(text.x + 120, text.y));
    cleanupInClick = YES;
    [view mouseDown:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
    cleanupInClick = NO;
    check(view.preview == preview && !preview.selectionIsRecent && preview.selection,
          @"clicking the preview keeps the popup and its highlight but not for Copy");
    [preview mouseDown:clicks(window, NSEventTypeLeftMouseDown, text, 2)];
    [preview mouseUp:clicks(window, NSEventTypeLeftMouseUp, text, 2)];
    check(preview.selection.string.length > 0 && preview.selection.string.length < 20 && preview.selectionIsRecent,
          @"double-clicking selects a word");
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, blank)];
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, blank)];
    check(!preview.selection && NSEqualRects(preview.frame, frame), @"a click away from text clears the selection");
    drag(preview, window, blank, NSMakePoint(blank.x + 7, blank.y - 5));
    NSRect moved = [view.documentView convertRect:preview.frame toView:nil];
    NSRect before = [view.documentView convertRect:frame toView:nil];
    check(approx(NSMinX(moved), NSMinX(before) + 7) && approx(NSMinY(moved), NSMinY(before) - 5),
          @"dragging away from text moves the popup");

    [view setTestMouseMode:NEW_MOUSE_MODE_MAG_GLASS];
    check(!isnan(findPoint(view, NSCursor.IBeamCursor).x), @"the magnifying glass acts as the pointer inside the popup");
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
    check(!isnan(findPoint(view, NSCursor.IBeamCursor).x), @"the selection tool acts as the pointer inside the popup");

    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    check(isnan(findPoint(view, NSCursor.IBeamCursor).x), @"with the hand tool the whole popup moves");
    text = findPoint(view, NSCursor.openHandCursor);
    frame = preview.frame;
    drag(preview, window, text, NSMakePoint(text.x + 5, text.y + 4));
    check(!preview.selection && !NSEqualRects(preview.frame, frame), @"hand tool moves over text instead of selecting");

    // Leaving the popup shows the tool's cursor, however fast the pointer moves.
    NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint away = NSMakePoint(NSMinX(visible) + 3, NSMinY(visible) + 3);
    NSDictionary *expected = @{@(NEW_MOUSE_MODE_SCROLL): NSCursor.openHandCursor, @(NEW_MOUSE_MODE_MAG_GLASS): NSCursor.arrowCursor,
                               @(NEW_MOUSE_MODE_SELECT_PDF): NSCursor.crosshairCursor, @(NEW_MOUSE_MODE_SELECT_TEXT): NSCursor.arrowCursor};
    for (NSNumber *mode in expected) {
        [view setTestMouseMode:mode.integerValue];
        NSPoint edge = windowPoint(preview, 2, 20);
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
        check(!sameCursor(NSCursor.currentCursor, expected[mode]), @"edge of the popup shows a resize cursor");
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, away)];
        check(sameCursor(NSCursor.currentCursor, expected[mode]), @"leaving the popup shows the tool's cursor");
    }

    // A pinned popup can be pushed almost out of the preview.
    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    CGFloat unit = NSWidth([view.documentView convertRect:NSMakeRect(0,0,1,1) fromView:nil]);
    NSRect available = NSInsetRect(view.documentView.visibleRect, 5, 5);
    for (NSValue *direction in @[[NSValue valueWithSize:NSMakeSize(-5000,-5000)], [NSValue valueWithSize:NSMakeSize(5000,5000)]]) {
        NSPoint start = findPoint(view, NSCursor.openHandCursor);
        frame = preview.frame;
        drag(preview, window, start, NSMakePoint(start.x + direction.sizeValue.width, start.y + direction.sizeValue.height));
        NSRect shown = NSIntersectionRect(preview.frame, available);
        check(approx(NSWidth(shown), MAX(NSWidth(frame) * 0.05, 20 * unit)) &&
              approx(NSHeight(shown), MAX(NSHeight(frame) * 0.05, 20 * unit)) &&
              approx(NSWidth(preview.frame), NSWidth(frame)),
              @"moved popup keeps only a small part in view");
        drag(preview, window, findPoint(view, NSCursor.openHandCursor), findPoint(view, NSCursor.openHandCursor));
    }
    // Changing the tool keeps a pinned popup; the selection tool's marquee goes away.
    for (NSNumber *target in @[@(NEW_MOUSE_MODE_SELECT_TEXT), @(NEW_MOUSE_MODE_MAG_GLASS), @(NEW_MOUSE_MODE_SCROLL)]) {
        [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
        OverView *marquee = [[OverView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [view.documentView addSubview:marquee]; view.overView = marquee;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""]; item.tag = target.integerValue;
        [view changeMouseMode:item];
        check(view.preview == preview && preview.superview && view.globalLongTerm && handlers.count == 1,
              @"changing the tool keeps a pinned popup");
        if (target.integerValue != NEW_MOUSE_MODE_SCROLL)
            check(!view.overView && !marquee.superview, @"changing the tool still removes the marquee");
        [marquee removeFromSuperview]; view.overView = nil;
    }
    // A click that fails on its way leaves later cleanups as they were.
    throwInClick = YES;
    @try { [view mouseDown:mouse(window, NSEventTypeLeftMouseDown, away)]; } @catch (NSException *exception) {}
    throwInClick = NO;
    check(view.preview == preview, @"a failed click keeps the pinned popup");
    [view cleanupMarquee:YES];
    check(!view.preview && !handlers.count, @"after a failed click, cleanup outside a click dismisses the popup");

    // Hovering shows popups with every tool but the selection tool.
    for (NSNumber *mode in @[@(NEW_MOUSE_MODE_SCROLL), @(NEW_MOUSE_MODE_SELECT_TEXT), @(NEW_MOUSE_MODE_MAG_GLASS), @(NEW_MOUSE_MODE_SELECT_PDF)]) {
        [view setTestMouseMode:mode.integerValue];
        view.inLink = YES; view.handlingLink = 0;
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, away)];
        check((view.handlingLink == 1) == (mode.integerValue != NEW_MOUSE_MODE_SELECT_PDF), @"hovering a link starts a popup unless the selection tool is chosen");
        view.inLink = NO; [view doKillPopup];
    }
    [view doKillPopup];
    [view setTestMouseMode:0];
}
static NSEvent *exited(NSWindow *window, NSPoint point) {
    return [NSEvent enterExitEventWithType:NSEventTypeMouseExited location:point modifierFlags:0 timestamp:0
        windowNumber:window.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL];
}
// The pointer leaves a pinned popup, or a drag of it ends, outside the popup: no cursor of the
// popup stays there, as the resize arrows did over the toolbar (#14).
static void testCursorOutside(MyPDFKitView *view, NSWindow *window) {
    view.document = textDocument(); [view layoutDocumentView];
    NSRect content = window.contentLayoutRect;
    // TeXShop's toolbar lies above the content, as the title bar does in this window. On macOS 26
    // and later the preview runs under the toolbar (`under`): the point is then inside the preview.
    BOOL under = (window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0;
    NSPoint toolbar = NSMakePoint(NSMidX(content), NSMaxY(content) + 5);
    NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint away = NSMakePoint(NSMinX(visible) + 3, NSMinY(visible) + 3);
    if (under)
        check(!NSPointInRect(toolbar, content) && NSPointInRect(toolbar, visible) &&
              NSPointInRect([view convertPoint:toolbar fromView:nil], view.bounds),
              @"the toolbar point lies over the preview, which runs under the toolbar");
    else
        check(!NSPointInRect(toolbar, content) && toolbar.y < NSHeight(window.frame) && NSMaxY(visible) <= NSMaxY(content),
              @"the toolbar point lies above the preview, in the window");

    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
    show(view, NSEventModifierFlagOption); flags = 0;
    TSLinkPreviewView *preview = view.preview;
    BOOL watches = NO;
    for (NSTrackingArea *area in preview.trackingAreas)
        watches |= area.owner == preview && (area.options & NSTrackingMouseEnteredAndExited) && (area.options & NSTrackingInVisibleRect);
    check(watches, @"the popup watches the pointer leave it");
    NSRect onScreen = [preview.superview convertRect:preview.frame toView:nil];
    NSPoint top = NSMakePoint(NSMidX(onScreen), NSMaxY(onScreen) - 2);
    NSCursor *resize = [preview cursorAtPoint:[view.documentView convertPoint:top fromView:nil]];
    check(resize && !sameCursor(resize, NSCursor.openHandCursor) && !sameCursor(resize, NSCursor.arrowCursor),
          @"the top edge of the popup shows a resize cursor");
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, top)];
    [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, toolbar)];
    [preview mouseExited:exited(window, toolbar)];
    check(sameCursor(NSCursor.currentCursor, resize), @"a drag keeps its cursor when the pointer leaves the popup");
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, toolbar)];
    NSRect resized = [preview.superview convertRect:preview.frame toView:nil];
    check(NSMaxY(resized) > NSMaxY(onScreen) && NSMaxY(resized) < MIN(NSMaxY(visible), NSMaxY(content)) && approx(NSMinY(resized), NSMinY(onScreen)),
          @"the top edge stops below the toolbar");
    check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"releasing the edge over the toolbar shows the arrow");

    // Released in the preview but outside the popup: the tool's cursor, whichever tool it is.
    NSDictionary *expected = @{@(NEW_MOUSE_MODE_SCROLL): NSCursor.openHandCursor, @(NEW_MOUSE_MODE_SELECT_PDF): NSCursor.crosshairCursor,
                               @(NEW_MOUSE_MODE_MAG_GLASS): NSCursor.arrowCursor, @(NEW_MOUSE_MODE_SELECT_TEXT): NSCursor.arrowCursor};
    for (NSNumber *mode in expected) {
        [view setTestMouseMode:mode.integerValue];
        NSPoint edge = windowPoint(preview, 2, 20);
        [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, edge)];
        [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, away)];
        check(!sameCursor(NSCursor.currentCursor, expected[mode]), @"a drag of the edge shows a resize cursor");
        [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, away)];
        check([preview cursorAtPoint:[view.documentView convertPoint:away fromView:nil]] == nil &&
              sameCursor(NSCursor.currentCursor, expected[mode]),
              @"releasing a drag in the preview outside the popup shows the tool's cursor");
    }

    // Leaving the popup straight onto the toolbar, with no move over the preview between.
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
    NSPoint edge = windowPoint(preview, 2, 20);
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
    check(!sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"the edge shows a resize cursor before leaving");
    [preview mouseExited:exited(window, toolbar)];
    check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"leaving the popup straight onto the toolbar shows the arrow");
    if (under) {
        // The pointer was on the toolbar before, came down onto the popup and goes back up (#44).
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, toolbar)];
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
        check(!sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"back on the popup, its edge shows a resize cursor again");
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, toolbar)];
        check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"moving from the popup onto the toolbar shows the arrow");
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, toolbar)];
        [preview mouseExited:exited(window, toolbar)];
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, toolbar)];
        check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"an exit that arrives after the move onto the toolbar keeps the arrow");
    }
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
    [preview mouseExited:exited(window, away)];
    check(sameCursor(NSCursor.currentCursor, NSCursor.crosshairCursor), @"leaving the popup into the preview shows the tool's cursor");
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, edge)];
    NSCursor *before = NSCursor.currentCursor;
    [preview mouseExited:exited(window, edge)];
    check(NSCursor.currentCursor == before, @"an exit while the pointer is still on the popup changes nothing");

    // Moved under the toolbar, the popup's hidden part shows no hand there.
    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    NSPoint start = findPoint(view, NSCursor.openHandCursor);
    [preview mouseDown:mouse(window, NSEventTypeLeftMouseDown, start)];
    [preview mouseDragged:mouse(window, NSEventTypeLeftMouseDragged, toolbar)];
    check(sameCursor(NSCursor.currentCursor, NSCursor.closedHandCursor), @"moving the popup shows a closed hand");
    [preview mouseUp:mouse(window, NSEventTypeLeftMouseUp, toolbar)];
    check(NSPointInRect([view.documentView convertPoint:toolbar fromView:nil], preview.frame),
          @"the moved popup lies under the toolbar point");
    check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"releasing a moved popup over the toolbar shows the arrow");
    check(![preview cursorAtPoint:[view.documentView convertPoint:toolbar fromView:nil]],
          @"the hidden part of the popup shows no cursor of its own");
    if (under) {
        [view mouseMoved:mouse(window, NSEventTypeMouseMoved, toolbar)];
        check(sameCursor(NSCursor.currentCursor, NSCursor.arrowCursor), @"after the release, moving on the toolbar keeps the arrow");
        NSRect moved = NSIntersectionRect([preview.superview convertRect:preview.frame toView:nil], content);
        check(NSWidth(moved) >= 19 && NSHeight(moved) >= 19, @"a part of the moved popup stays below the toolbar, where it can be dragged back");
    }

    // An ordinary popup leaves the cursor to the preview.
    [view doKillPopup];
    show(view, 0);
    [NSCursor.IBeamCursor set];
    [view.preview mouseExited:exited(window, toolbar)];
    check(NSCursor.currentCursor == NSCursor.IBeamCursor, @"leaving an ordinary popup changes no cursor");
    [view doKillPopup];
    [view setTestMouseMode:0];
}
// Fraction of the pixels in `rect` (view points, y up) that are the label's gray, not page white or text black.
static double grayShare(NSBitmapImageRep *rep, NSView *view, NSRect rect) {
    double scale = rep.pixelsWide / NSWidth(view.bounds); NSUInteger gray = 0, all = 0;
    for (NSInteger y = (NSInteger)(NSMinY(rect) * scale); y < (NSInteger)(NSMaxY(rect) * scale); y++)
        for (NSInteger x = (NSInteger)(NSMinX(rect) * scale); x < (NSInteger)(NSMaxX(rect) * scale); x++) {
            NSColor *c = [[rep colorAtX:x y:rep.pixelsHigh - 1 - y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            CGFloat l = (c.redComponent + c.greenComponent + c.blueComponent) / 3;
            all++; if (l > 0.55 && l < 0.75 && fabs(c.redComponent - c.blueComponent) < 0.05) gray++;
        }
    return all ? (double)gray / all : 0;
}
static NSBitmapImageRep *render(NSView *view) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}
// Stands in front of PDFKit's tool tip method before the filter is installed, so that user
// data PDFKit would not pass reaches it intact instead of being read by the filter.
static struct { int notAnObject; } opaqueToolTipData = {77};
static NSString *(*pdfKitToolTip)(id, SEL, NSView *, NSToolTipTag, NSPoint, void *);
static NSString *fakeToolTip(id self, SEL sel, NSView *view, NSToolTipTag tag, NSPoint point, void *data) {
    if (data == &opaqueToolTipData) return opaqueToolTipData.notAnObject == 77 ? @"opaque" : @"changed";
    return pdfKitToolTip(self, sel, view, tag, point, data);
}
static void installFakeToolTip(void) {
    Method method = class_getInstanceMethod(NSClassFromString(@"PDFPageView"), @selector(view:stringForToolTip:point:userData:));
    check(method != NULL, @"PDFKit's page view has a tool tip method");
    pdfKitToolTip = (NSString *(*)(id, SEL, NSView *, NSToolTipTag, NSPoint, void *))method_setImplementation(method, (IMP)fakeToolTip);
}
static NSView *pageViewOf(PDFView *view) {
    NSMutableArray *views = [NSMutableArray arrayWithObject:view];
    while (views.count) {
        NSView *candidate = views.lastObject; [views removeLastObject];
        if ([NSStringFromClass(candidate.class) isEqualToString:@"PDFPageView"] && candidate.window) return candidate;
        [views addObjectsFromArray:candidate.subviews];
    }
    return nil;
}
// The tool tip PDFKit's page view gives for `annotation`, asked at its center as the tool tip manager would.
static NSString *toolTip(PDFView *view, PDFAnnotation *annotation, void *data) {
    NSView *pageView = pageViewOf(view);
    check(pageView != nil, @"PDFKit draws pages in page views");
    NSPoint center = [view convertPoint:NSMakePoint(NSMidX(annotation.bounds), NSMidY(annotation.bounds)) fromPage:annotation.page];
    return [(id<NSViewToolTipOwner>)pageView view:pageView stringForToolTip:0 point:[pageView convertPoint:center fromView:view] userData:data];
}
// Physical page 1 is labeled i and page 2 is 157, as in a book with front matter.
static PDFDocument *labeledDocument(void) {
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:@(getenv("TS_LABELED_PDF"))]];
    check(doc.pageCount == 2 && [[doc pageAtIndex:0].label isEqualToString:@"i"] && [[doc pageAtIndex:1].label isEqualToString:@"157"],
          @"labeled test PDF");
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
    [[doc pageAtIndex:0] addAnnotation:link];
    PDFAnnotation *web = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,650,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    web.URL = [NSURL URLWithString:@"https://example.com/"];
    [[doc pageAtIndex:0] addAnnotation:web];
    return doc;
}
// The center of an annotation in the window's coordinates.
static NSPoint annotationInWindow(PDFView *view, PDFAnnotation *annotation) {
    NSPoint center = [view convertPoint:NSMakePoint(NSMidX(annotation.bounds), NSMidY(annotation.bounds)) fromPage:annotation.page];
    return [view convertPoint:center toView:nil];
}
// Scrolls the pages until the center of `annotation` is at `y` in the window.
static void scrollAnnotationTo(PDFView *view, PDFAnnotation *annotation, CGFloat y) {
    NSScrollView *scroll = view.documentView.enclosingScrollView;
    NSClipView *clip = scroll.contentView;
    CGFloat gain = 0;
    for (int i = 0; i < 8; i++) {
        CGFloat now = annotationInWindow(view, annotation).y, distance = y - now;
        if (fabs(distance) < 0.5) return;
        CGFloat step = gain != 0 ? distance / gain : distance;
        NSRect bounds = clip.bounds; bounds.origin.y += step;
        [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin]; [scroll reflectScrolledClipView:clip];
        CGFloat moved = annotationInWindow(view, annotation).y - now;
        if (fabs(moved) > 0.01) gain = moved / step;
    }
}
// On macOS 26 and later the pages run under the title bar and the toolbar. A popup that was to
// come does not appear once the pointer has gone on to the toolbar (#44).
static void testLinksUnderToolbar(MyPDFKitView *view, NSWindow *window) {
    PDFDocument *doc = labeledDocument();
    view.document = doc; view.autoScales = NO; view.scaleFactor = 1; [view layoutDocumentView];
    [view goToPage:[doc pageAtIndex:0]];
    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    [window.contentView display];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    PDFAnnotation *link = nil;
    for (PDFAnnotation *annotation in [doc pageAtIndex:0].annotations)
        if (annotation.destination) link = annotation;
    NSRect layout = window.contentLayoutRect;
    CGFloat band = NSHeight(window.contentView.frame) - NSMaxY(layout);
    check(link && band > 20, @"fixture: a link and a toolbar over the pages");

    // A popup that was to come: the pointer was over a link just below the toolbar and went on
    // to the toolbar, closer than the 30 points that otherwise end the wait.
    scrollAnnotationTo(view, link, NSMaxY(layout) - 10);
    NSPoint onLink = annotationInWindow(view, link), onToolbar = NSMakePoint(onLink.x, NSMaxY(layout) + 8);
    check(fabs(onLink.y - (NSMaxY(layout) - 10)) < 1 && onToolbar.y - onLink.y < 30 && onToolbar.y < NSMaxY(layout) + band,
          @"fixture: a link just below the toolbar");
    NSPoint screenLink = [window convertPointToScreen:onLink], screenToolbar = [window convertPointToScreen:onToolbar];
    NSEvent *move = event(window, NSEventTypeMouseMoved, 0, @"", onLink);
    flags = 0;
    NSArray *(^info)(void) = ^NSArray *{ return @[@(view.timerNumber), [NSValue valueWithPoint:screenLink], move]; };
    testMouse = screenLink; view.handlingLink = 1;
    [view handleLink:[NSTimer timerWithTimeInterval:.2 target:view selector:@selector(handleLink:) userInfo:info() repeats:NO]];
    check(view.handlingLink == 2 && view.preview.superview, @"fixture: still over the link, its popup appears");
    [view doKillPopup];
    testMouse = screenToolbar; view.handlingLink = 1;
    [view handleLink:[NSTimer timerWithTimeInterval:.2 target:view selector:@selector(handleLink:) userInfo:info() repeats:NO]];
    check(view.handlingLink == 0 && !view.preview, @"the popup of a link stays away once the pointer has gone on to the toolbar");
    testMouse = NSZeroPoint;
    [view doKillPopup];
    [view setTestMouseMode:0];
}
static void testPageLabelAndToolTips(MyPDFKitView *view, NSWindow *window, PDFDocument *doc) {
    view.document = doc; view.autoScales = NO; view.scaleFactor = 2; [view layoutDocumentView];
    [view goToPage:[doc pageAtIndex:0]];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    show(view, 0);
    TSLinkPreviewView *preview = view.preview;
    check([preview.pageLabel isEqualToString:[@"Page " stringByAppendingString:[doc pageAtIndex:0].label]],
          @"popup names the target page by its label");
    check([[doc pageAtIndex:0].label isEqualToString:@"1"], @"a PDF without page labels numbers its pages");
    CGFloat unit = NSWidth([view.documentView convertRect:NSMakeRect(0,0,1,1) fromView:nil]);
    NSRect bounds = preview.bounds;
    NSBitmapImageRep *rep = render(preview);
    // The capsule sits in the corner, about 2.4 page points in from the right and the bottom:
    // three points on screen inside the edge and its page-point curve. At 200% its type is
    // 11 points on screen, so it is about 6.5 page points high.
    NSRect corner = NSMakeRect(NSMaxX(bounds) - 20, NSMinY(bounds) + 4, 12, 3);
    NSRect left = NSMakeRect(NSMinX(bounds) + 4 * unit, NSMinY(bounds) + 4, 26 * unit, 3);
    check(grayShare(rep, preview, corner) > 0.3 && grayShare(rep, preview, left) < 0.01,
          @"page label is drawn in the lower right corner");
    // The label keeps the size it has on screen (#14). At 200% a label in page points would
    // reach this far left; one that stays on screen does not.
    NSRect grown = NSMakeRect(NSMaxX(bounds) - 52, NSMinY(bounds) + 4, 6, 3);
    check(grayShare(rep, preview, grown) < 0.01, @"page label stays the size it has on screen");
    NSRect beyond = NSMakeRect(NSMaxX(bounds) - 90, NSMinY(bounds) + 3, 20, 10);
    check(grayShare(rep, preview, beyond) < 0.01, @"page label ends at its text");
    if (getenv("TS_LABEL_PNG")) [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(getenv("TS_LABEL_PNG")) atomically:YES];
    [view doKillPopup];
    view.autoScales = YES; [view layoutDocumentView];

    // The popup names the linked page by its label, not by its position or the page with the link.
    PDFDocument *labeled = labeledDocument();
    view.document = labeled; [view layoutDocumentView]; [view goToPage:[labeled pageAtIndex:0]];
    show(view, 0);
    check([view.preview.pageLabel isEqualToString:@"Page 157"], @"popup shows the label of the linked page");
    [view doKillPopup];
    // Settings can leave out the page number; a popup opened then has none (#14).
    [SUD setBool:NO forKey:LinkPopupPageLabelKey];
    show(view, 0);
    check(view.preview && view.preview.pageLabel == nil, @"with the page number switched off, the popup has no page label");
    [view doKillPopup];
    [SUD removeObjectForKey:LinkPopupPageLabelKey];
    show(view, 0);
    check([view.preview.pageLabel isEqualToString:@"Page 157"], @"with the page number switched on again, the popup shows it");
    [view doKillPopup];

    // PDFKit's "Go to page" tool tip gives way to the popup.
    [window.contentView display];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    PDFAnnotation *link = nil, *web = nil;
    for (PDFAnnotation *annotation in [labeled pageAtIndex:0].annotations) {
        if (annotation.destination) link = annotation;
        if (annotation.URL) web = annotation;
    }
    check(toolTip(view, link, (__bridge void *)link) == nil, @"internal link gets no PDFKit tool tip while popups are on");
    check([toolTip(view, web, (__bridge void *)web) length] > 0, @"a web link keeps its tool tip");
    check([toolTip(view, link, &opaqueToolTipData) isEqualToString:@"opaque"],
          @"user data that is not the link reaches PDFKit untouched");
    view.skipLinks = YES;
    check([toolTip(view, link, (__bridge void *)link) length] > 0, @"tool tip stays when link popups are off");
    // Control reverses Link Popups: with it off, Control brings the popup and keeps the tool
    // tip away; with it on, Control leaves the tool tip as with popups off (#30).
    flags = NSEventModifierFlagCommand;
    check([toolTip(view, link, (__bridge void *)link) length] > 0, @"with link popups off, Command alone keeps the tool tip");
    flags = NSEventModifierFlagControl;
    check(toolTip(view, link, (__bridge void *)link) == nil, @"with link popups off, Control leaves out the tool tip");
    eventFlags = NSEventModifierFlagControl;
    show(view, NSEventModifierFlagControl);
    flags = 0; eventFlags = 0;
    check(toolTip(view, link, (__bridge void *)link) == nil,
          @"a popup shown with Control keeps the tool tip away after Control is released");
    [view doKillPopup];
    check([toolTip(view, link, (__bridge void *)link) length] > 0, @"once that popup is gone, the tool tip is back");
    view.skipLinks = NO;
    flags = NSEventModifierFlagControl;
    check([toolTip(view, link, (__bridge void *)link) length] > 0, @"with link popups on, Control lets the tool tip through");
    flags = 0;
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
    check([toolTip(view, link, (__bridge void *)link) length] > 0, @"tool tip stays with the selection tool, which shows no popups");
    [view setTestMouseMode:0];
    // Another PDFView showing the same document keeps PDFKit's tool tips.
    PDFView *plain = [[PDFView alloc] initWithFrame:NSMakeRect(0, 0, 650, 850)];
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,650,850) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    other.releasedWhenClosed = NO;
    [other.contentView addSubview:plain];
    plain.document = labeled; plain.autoScales = YES; [plain layoutDocumentView];
    [other.contentView display];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    check([toolTip(plain, link, (__bridge void *)link) length] > 0, @"a PDFView without popups keeps the tool tip");
    [plain removeFromSuperview];
    view.autoScales = YES; [view layoutDocumentView];
    [view setTestMouseMode:0];
}
// A document reads Link Popups when it is opened; both panes follow it from then on (the
// second pane may get its document only when the window is split, without initializing).
// Two pages: a statement that starts at the bottom of the first page, where the link points,
// and goes on at the top of the second.
static PDFDocument *brokenStatementDocument(void) {
    NSMutableData *data = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
    CGRect box = CGRectMake(0, 0, 600, 800);
    CGContextRef context = CGPDFContextCreate(consumer, &box, NULL);
    NSDictionary *attributes = @{(id)kCTFontAttributeName: (__bridge id)CTFontCreateWithName(CFSTR("Helvetica"), 12, NULL)};
    NSArray *pages = @[@[@"Theorem 4. Every alpha sequence in a compact metric space has a limit point,"],
                       @[@"and every omega sequence that is monotone converges in the given space."]];
    CGFloat baselines[] = {60, 770};
    for (NSUInteger p = 0; p < 2; p++) {
        CGPDFContextBeginPage(context, NULL);
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
            [[NSAttributedString alloc] initWithString:pages[p][0] attributes:attributes]);
        CGContextSetTextPosition(context, 20, baselines[p]);
        CTLineDraw(line, context);
        CFRelease(line);
        CGPDFContextEndPage(context);
    }
    CGPDFContextClose(context);
    CGContextRelease(context);
    CGDataConsumerRelease(consumer);
    PDFDocument *doc = [[PDFDocument alloc] initWithData:data];
    PDFPage *page = [doc pageAtIndex:0];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(20,72)]; [page addAnnotation:link];
    return doc;
}
// Window coordinates of a point given in the popup's image.
static NSPoint imageToWindow(TSLinkPreviewView *preview, NSPoint image) {
    NSRect bounds = preview.bounds, source = preview.source;
    NSPoint local = NSMakePoint(NSMinX(bounds) + (image.x - NSMinX(source)) * NSWidth(bounds) / NSWidth(source),
                                NSMinY(bounds) + (image.y - NSMinY(source)) * NSHeight(bounds) / NSHeight(source));
    return [preview convertPoint:local toView:nil];
}
// A destination near the bottom of its page: in the continuous displays the popup goes on with
// the next page, whose text can be selected with the rest; elsewhere it becomes lower instead
// of filling up with what comes before the destination (#14).
static void testNextPage(MyPDFKitView *view, NSWindow *window) {
    PDFDocument *previous = view.document;
    PDFDisplayMode previousMode = view.displayMode;
    PDFDocument *doc = brokenStatementDocument();
    view.document = doc;
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    linkPoint = NSMakePoint(30,730);
    for (NSNumber *mode in @[@(kPDFDisplaySinglePageContinuous), @(kPDFDisplayTwoUpContinuous), @(kPDFDisplaySinglePage), @(kPDFDisplayTwoUp)]) {
        view.displayMode = mode.integerValue; view.autoScales = YES; [view layoutDocumentView];
        BOOL continuous = mode.integerValue == kPDFDisplaySinglePageContinuous || mode.integerValue == kPDFDisplayTwoUpContinuous;
        eventFlags = NSEventModifierFlagCommand;
        show(view, NSEventModifierFlagOption);
        eventFlags = 0; flags = 0;
        TSLinkPreviewView *preview = view.preview;
        NSRect source = preview.source;
        if (!continuous) {
            check(approx(NSMinY(source), 0) && approx(NSMaxY(source), 82),
                  @"without the next page, a destination near the bottom gives a lower popup");
            [view doKillPopup];
            continue;
        }
        // The linked page lies above the next one, 6 points apart.
        CGFloat first = 800 + TSLinkPreviewPageGap;
        check(approx(NSHeight(source), 360) && approx(NSMaxY(source), first + 82) && NSMinY(source) < 760,
              @"in the continuous displays the popup goes on with the next page");
        NSPoint onFirst = imageToWindow(preview, NSMakePoint(24, first + 64));
        NSPoint onSecond = imageToWindow(preview, NSMakePoint(200, 774));
        NSPoint inGap = imageToWindow(preview, NSMakePoint(200, 800 + TSLinkPreviewPageGap / 2));
        check(sameCursor([preview cursorAtPoint:[view.documentView convertPoint:onSecond fromView:nil]], NSCursor.IBeamCursor),
              @"the text of the next page shows an I-beam");
        check(!sameCursor([preview cursorAtPoint:[view.documentView convertPoint:inGap fromView:nil]], NSCursor.IBeamCursor),
              @"the gap between the pages is no text");
        drag(preview, window, onFirst, onSecond);
        NSString *selected = preview.selection.string;
        check([selected containsString:@"alpha"] && [selected containsString:@"omega"],
              @"text can be selected across the two pages");
        [view doKillPopup];
    }
    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    view.displayMode = previousMode; view.document = previous; [view layoutDocumentView];
}
// In Multi-Page and Double Multi-Page display the popup stays below the link, or above it with
// Shift, even when part of it falls outside the window; in Single Page and Double Page display
// a popup that does not fit there moves to the other side of the link (#14).
static void testPopupSide(MyPDFKitView *view, NSWindow *window) {
    PDFDocument *previous = view.document;
    PDFDisplayMode previousMode = view.displayMode;
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    PDFPage *page = [[PDFPage alloc] initWithImage:image]; [doc insertPage:page atIndex:0];
    for (NSValue *bounds in @[[NSValue valueWithRect:NSMakeRect(20,720,100,25)], [NSValue valueWithRect:NSMakeRect(20,30,100,25)]]) {
        PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:bounds.rectValue forType:PDFAnnotationSubtypeLink withProperties:nil];
        link.destination = [[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(20,600)]; [page addAnnotation:link];
    }
    view.document = doc;
    struct { PDFDisplayMode mode; BOOL kept; } modes[] = {
        {kPDFDisplaySinglePageContinuous, YES}, {kPDFDisplayTwoUpContinuous, YES},
        {kPDFDisplaySinglePage, NO}, {kPDFDisplayTwoUp, NO}};
    for (int m = 0; m < 4; m++) {
        view.displayMode = modes[m].mode; view.autoScales = YES; [view layoutDocumentView];
        // Window coordinates, with y up.
        NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
        struct { NSPoint point; NSEventModifierFlags modifiers; BOOL below, fits; } cases[] = {
            {{30,730}, 0, YES, YES},                                                        // fits below
            {{30,42}, 0, YES, NO},                                                          // no room below the bottom link
            {{30,730}, NSEventModifierFlagShift, NO, NO},                                   // no room above the top link
            {{30,730}, NSEventModifierFlagShift | NSEventModifierFlagCommand, NO, NO},
            {{30,42}, NSEventModifierFlagCommand, YES, NO},                                 // no room below the bottom link
            {{30,730}, NSEventModifierFlagCommand, YES, YES}};
        for (int c = 0; c < 6; c++) {
            linkPoint = cases[c].point;
            NSPoint cursor = [view convertPoint:[view convertPoint:linkPoint fromPage:page] toView:nil];
            check(NSPointInRect(cursor, visible), @"the link is in view");
            eventFlags = cases[c].modifiers;
            show(view, 0);
            eventFlags = 0;
            NSRect frame = [view.documentView convertRect:view.preview.frame toView:nil];
            BOOL below = NSMaxY(frame) < cursor.y, above = NSMinY(frame) > cursor.y;
            check(below || above, @"the popup does not cover the link");
            BOOL inside = NSMinX(frame) >= NSMinX(visible) - 0.01 && NSMaxX(frame) <= NSMaxX(visible) + 0.01;
            check(inside, @"the popup stays in view sideways");
            if (cases[c].fits || modes[m].kept) {
                check(below == cases[c].below,
                      @"in the continuous displays the popup stays below the link, or above it with Shift");
                if (!cases[c].fits)
                    check(cases[c].below ? NSMinY(frame) < NSMinY(visible) : NSMaxY(frame) > NSMaxY(visible),
                          @"a popup that does not fit is left partly outside the window");
            } else {
                check(below != cases[c].below && NSMinY(frame) >= NSMinY(visible) - 0.01 && NSMaxY(frame) <= NSMaxY(visible) + 0.01,
                      @"in Single Page and Double Page display a popup that does not fit moves to the other side");
            }
            [view doKillPopup];
        }
    }
    linkPoint = NSMakePoint(30,730);
    view.displayMode = previousMode; view.document = previous; [view layoutDocumentView];
}
static void testDocumentLinkPopups(MyPDFKitView *view, NSWindow *window, PDFDocument *pdf) {
    for (NSNumber *setting in @[@NO, @YES]) {
        TestDocument *document = [TestDocument new];
        document.linkPopups = setting.boolValue;          // as TSDocument's init reads it
        [SUD setBool:!setting.boolValue forKey:LinkPopupsKey]; // Settings changed after opening
        MyPDFKitView *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
        view.myDocument = document; document.myPDFKitView = view; document.myPDFKitView2 = second;
        [view initializeDisplay];                          // the first PDF after the first typesetting
        check(view.skipLinks == !setting.boolValue && document.linkPopups == setting.boolValue,
              @"the first PDF uses the value from when the document was opened");
        second.myDocument = document;                      // split later
        check(second.skipLinks == view.skipLinks, @"a pane added by splitting matches the other pane");
        for (int round = 0; round < 2; round++) {
            BOOL before = document.linkPopups;
            if (!view.skipLinks) show(view, NSEventModifierFlagOption);
            [document toggleLinkPopups:nil];
            check(document.linkPopups == !before && view.skipLinks == before && second.skipLinks == before,
                  @"Link Popups in the menu switches both panes together");
            if (!document.linkPopups) check(!view.preview && !handlers.count, @"switching link popups off closes a pinned popup");
        }
        [view doKillPopup];
        view.myDocument = nil;
    }
    [SUD removeObjectForKey:LinkPopupsKey];
}

// A pinned popup stays through clicks with the magnifying glass, another window becoming
// main, and splitting the window, and moves with its part when the parts change places (#14).
static void testKeepingPinned(MyPDFKitView *view, MyPDFKitView *second, NSWindow *window) {
    show(view, NSEventModifierFlagOption);
    TSLinkPreviewView *preview = view.preview;
    NSPoint inside = windowPoint(preview, 20, 15);
    NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint away = NSMakePoint(NSMinX(visible) + 2, NSMinY(visible) + 2);
    check([view pinnedLinkPreviewContainsWindowPoint:inside], @"the window finds a click in a pinned popup");
    check(![view pinnedLinkPreviewContainsWindowPoint:away], @"the window leaves a click outside the popup to the tool");
    for (NSNumber *mode in @[@(NEW_MOUSE_MODE_MAG_GLASS), @(NEW_MOUSE_MODE_MAG_GLASS_L)]) {
        [view setTestMouseMode:mode.integerValue];
        [view fancyMouseDown:mouse(window, NSEventTypeLeftMouseDown, away)];
        check(view.preview == preview && preview.superview && view.globalLongTerm && handlers.count == 1,
              @"a click with the magnifying glass keeps a pinned popup");
    }
    OverView *marquee = [[OverView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    [view.documentView addSubview:marquee]; view.overView = marquee;
    [view cleanupMarqueeKeepingPinnedLinkPreview];
    check(view.preview == preview && preview.superview && view.globalLongTerm && handlers.count == 1,
          @"another window becoming main keeps a pinned popup");
    check(!view.overView && !marquee.superview, @"another window becoming main still removes the marquee");

    // The part of a popup outside the pane is not clickable there.
    NSRect saved = preview.frame;
    NSRect available = NSInsetRect(view.documentView.visibleRect, 5, 5);
    preview.frame = NSOffsetRect(saved, NSMaxX(available) - NSMinX(saved) - 10, 0);
    NSRect onScreen = [view.documentView convertRect:preview.frame toView:nil];
    check(![view pinnedLinkPreviewContainsWindowPoint:NSMakePoint(NSMaxX(onScreen) - 3, NSMidY(onScreen))],
          @"the hidden part of a pinned popup is not taken for a click");
    // After the pane changes size, the popup comes back into view as far as dragging allows.
    preview.frame = NSOffsetRect(saved, 5000, 5000);
    [view keepPinnedLinkPreviewInView];
    CGFloat unit = NSWidth([view.documentView convertRect:NSMakeRect(0,0,1,1) fromView:nil]);
    NSRect shown = NSIntersectionRect(preview.frame, available);
    check(approx(NSWidth(shown), MAX(NSWidth(saved) * 0.05, 20 * unit)) &&
          approx(NSHeight(shown), MAX(NSHeight(saved) * 0.05, 20 * unit)) && NSEqualSizes(preview.frame.size, saved.size),
          @"a pinned popup outside the pane comes back into view");
    preview.frame = saved;
    [view keepPinnedLinkPreviewInView];
    check(NSEqualRects(preview.frame, saved), @"a popup in view stays where it is");

    // Unsplitting: the popup of the pane that goes away moves to the pane that stays.
    [view doKillPopup];
    show(second, NSEventModifierFlagOption);
    preview = second.preview;
    NSRect windowFrame = NSZeroRect;
    NSRect expected = [second.documentView convertRect:preview.frame toView:nil];
    check([second detachPinnedLinkPreviewWithWindowFrame:&windowFrame] == preview && NSEqualRects(windowFrame, expected),
          @"detaching gives the popup and its place in the window");
    check(!second.preview && !preview.superview && !second.handlingLink && !second.globalLongTerm && !handlers.count,
          @"the pane that gives up its popup is left without one");
    check([second detachPinnedLinkPreviewWithWindowFrame:&windowFrame] == nil, @"a pane without a pinned popup has none to give");
    [second removeFromSuperview];
    view.frame = window.contentView.bounds; [view layoutDocumentView];
    [view setTestMouseMode:NEW_MOUSE_MODE_SCROLL];
    [view attachPinnedLinkPreview:preview windowFrame:windowFrame];
    check(view.preview == preview && preview.superview == view.documentView && !view.transientPreview &&
          view.globalLongTerm && preview.pinned && handlers.count == 1, @"the pane that stays shows the moved popup pinned");
    NSRect moved = [view.documentView convertRect:preview.frame toView:nil];
    check(approx(NSMinX(moved), NSMinX(windowFrame)) && approx(NSMinY(moved), NSMinY(windowFrame)) &&
          approx(NSWidth(moved), NSWidth(windowFrame)) && approx(NSHeight(moved), NSHeight(windowFrame)),
          @"the moved popup keeps its place and size on screen");
    check(preview.usesHandTool(), @"the moved popup follows the tool of its new pane");
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    check(!preview.usesHandTool(), @"the moved popup follows a change of tool in its new pane");
    [window.contentView addSubview:second]; [second layoutDocumentView];
    show(second, NSEventModifierFlagOption);
    TSLinkPreviewView *other = second.preview;
    NSRect otherFrame = NSZeroRect;
    [second detachPinnedLinkPreviewWithWindowFrame:&otherFrame];
    [view attachPinnedLinkPreview:other windowFrame:otherFrame];
    check(view.preview == preview && !other.superview && handlers.count == 1, @"a pane keeps its own pinned popup");
    NSEvent *(^escape)(NSEvent *) = handlers.lastObject;
    check(escape(event(window,NSEventTypeKeyDown,0,@"\033",NSZeroPoint)) == nil && !view.preview && !preview.superview &&
          !handlers.count, @"Escape closes the moved popup");
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    show(view, 0);
    check([view detachPinnedLinkPreviewWithWindowFrame:&windowFrame] == nil && view.preview, @"an ordinary popup is not moved");
    [view cleanupMarqueeKeepingPinnedLinkPreview];
    check(!view.preview && !handlers.count, @"another window becoming main closes an ordinary popup");
}
// The first split of pages one below the other (#66): the bottom part gets its own copy of the
// pinned popup, at the same place on the same page, also when that place is out of view there;
// it is not brought into view. The top part keeps its popup.
static void testSplitCopy(NSWindow *window) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    for (NSUInteger i = 0; i < 4; i++) [doc insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    PDFPage *first = [doc pageAtIndex:0];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)]; [first addAnnotation:link];
    NSRect bounds = window.contentView.bounds;
    MyPDFKitView *top = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, NSHeight(bounds) / 2, NSWidth(bounds), NSHeight(bounds) / 2)];
    MyPDFKitView *bottom = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(bounds), NSHeight(bounds) / 2)];
    for (MyPDFKitView *v in @[top, bottom]) {
        [window.contentView addSubview:v];
        v.document = doc; v.displayMode = kPDFDisplaySinglePageContinuous; v.autoScales = NO; v.scaleFactor = 1;
        [v layoutDocumentView];
        [v goToPage:first];
    }
    linkPoint = NSMakePoint(30,730);
    show(top, NSEventModifierFlagOption);
    TSLinkPreviewView *pinned = top.preview;
    // The bottom part shows pages further down, where the popup's place is out of view.
    [bottom goToPage:[doc pageAtIndex:2]]; [bottom layoutDocumentView];
    NSRect topFrame = [pinned.superview convertRect:pinned.frame toView:nil];
    NSPoint corner = NSMakePoint(NSMinX(topFrame), NSMaxY(topFrame));
    NSPoint onTop = [top convertPoint:[top convertPoint:corner fromView:nil] toPage:first];
    [bottom showCopyOfPinnedLinkPreviewOfView:top];
    TSLinkPreviewView *copy = bottom.preview;
    check(copy && copy != pinned && copy.superview == bottom.documentView && copy.pinned && bottom.globalLongTerm,
          @"split copy: the bottom part shows its own pinned copy");
    check(top.preview == pinned && pinned.superview == top.documentView, @"split copy: the top part keeps its popup");
    NSRect copyFrame = [copy.superview convertRect:copy.frame toView:nil];
    NSPoint onBottom = [bottom convertPoint:[bottom convertPoint:NSMakePoint(NSMinX(copyFrame), NSMaxY(copyFrame)) fromView:nil] toPage:first];
    check(approx(onTop.x, onBottom.x) && approx(onTop.y, onBottom.y) && approx(NSWidth(copyFrame), NSWidth(topFrame)) &&
          approx(NSHeight(copyFrame), NSHeight(topFrame)),
          [NSString stringWithFormat:@"split copy: the same place on the same page (%.1f,%.1f / %.1f,%.1f)", onTop.x, onTop.y, onBottom.x, onBottom.y]);
    check(!NSIntersectsRect(copy.frame, bottom.documentView.visibleRect), @"split copy: out of view, not brought into view");
    check(NSEqualRects(copy.source, pinned.source) && (copy.pageLabel == pinned.pageLabel || [copy.pageLabel isEqual:pinned.pageLabel]),
          @"split copy: the same part of the same page and its label");
    [bottom showCopyOfPinnedLinkPreviewOfView:top];
    check(bottom.preview == copy, @"split copy: a part with a pinned popup keeps it");
    [top doKillPopup]; [bottom doKillPopup];
    [top removeFromSuperview]; [bottom removeFromSuperview];
}
// AppKit calls each local monitor with what the one before returned and stops at nil;
// try both orders, since both parts watch Escape while they show a pinned popup.
static NSEvent *dispatchEvent(NSEvent *e, BOOL lastFirst) {
    NSArray *monitors = lastFirst ? handlers.reverseObjectEnumerator.allObjects : [handlers copy];
    for (NSEvent *(^monitor)(NSEvent *) in monitors) {
        if (![handlers containsObject:monitor]) continue;
        e = monitor(e);
        if (!e) break;
    }
    return e;
}
// In a split window Escape dismisses the pinned popup of the active part only; the other
// part keeps its own (#14).
static void testSplitEscape(MyPDFKitView *view, MyPDFKitView *second, TestPreviewWindow *window) {
    NSRect bounds = window.contentView.bounds;
    view.frame = NSMakeRect(0, 0, NSWidth(bounds) / 2, NSHeight(bounds));
    second.frame = NSMakeRect(NSWidth(bounds) / 2, 0, NSWidth(bounds) / 2, NSHeight(bounds));
    [view layoutDocumentView]; [second layoutDocumentView];
    view.myPDFWindow = window; second.myPDFWindow = window;
    for (NSNumber *lastFirst in @[@YES, @NO]) {
        for (MyPDFKitView *active in @[view, second]) {
            MyPDFKitView *other = active == view ? second : view;
            for (MyPDFKitView *pinnedFirst in @[view, second]) {
                MyPDFKitView *pinnedLast = pinnedFirst == view ? second : view;
                [view doKillPopup]; [second doKillPopup];
                show(pinnedFirst, NSEventModifierFlagOption);
                show(pinnedLast, NSEventModifierFlagOption);
                flags = 0;
                TSLinkPreviewView *otherPreview = other.preview;
                window.activeView = active;
                check(handlers.count == 2 && active.preview && otherPreview, @"both parts show a pinned popup");
                NSEvent *escape = event(window, NSEventTypeKeyDown, 0, @"\033", NSZeroPoint);
                check(dispatchEvent(escape, lastFirst.boolValue) == nil, @"Escape is used by a pinned popup");
                check(!active.preview && other.preview == otherPreview && otherPreview.superview && other.globalLongTerm &&
                      handlers.count == 1, @"Escape dismisses the pinned popup of the active part, whichever was shown last");
                check(dispatchEvent(escape, lastFirst.boolValue) == escape && other.preview == otherPreview &&
                      otherPreview.superview && handlers.count == 1,
                      @"with none in the active part, Escape leaves the pinned popup of the other part");
                [other doKillPopup];
            }
            // An ordinary popup in the active part, too, leaves the pinned one in the other part.
            show(other, NSEventModifierFlagOption);
            show(active, 0);
            window.activeView = active;
            NSEvent *escape = event(window, NSEventTypeKeyDown, 0, @"\033", NSZeroPoint);
            check(dispatchEvent(escape, lastFirst.boolValue) == escape && other.preview.pinned && active.preview,
                  @"an ordinary popup in the active part leaves Escape and the pinned popup of the other part alone");
            [active doKillPopup]; [other doKillPopup];
        }
        // Without an active part in this window, as when the other window of the document has it,
        // Escape still dismisses one of the popups.
        show(view, NSEventModifierFlagOption); show(second, NSEventModifierFlagOption); flags = 0;
        window.activeView = nil;
        NSEvent *escape = event(window, NSEventTypeKeyDown, 0, @"\033", NSZeroPoint);
        check(dispatchEvent(escape, lastFirst.boolValue) == nil && handlers.count == 1 && (!view.preview) != (!second.preview),
              @"without an active part Escape dismisses one pinned popup");
        check(dispatchEvent(escape, lastFirst.boolValue) == nil && !view.preview && !second.preview && !handlers.count,
              @"and the next Escape the other");
    }
    view.frame = bounds; [view layoutDocumentView];
}
// While a popup is pinned, hovering over other links still shows their popups, above the pinned
// one; Option pins such a popup in place of the one pinned before, and moving onto the pinned
// popup dismisses a popup shown by hovering (#35).
static void testHoverWhilePinned(MyPDFKitView *view, NSWindow *window) {
    [view doKillPopup];
    view.skipLinks = NO;
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    show(view, NSEventModifierFlagOption);
    flags = 0;
    TSLinkPreviewView *pinned = view.preview;
    check(view.handlingLink == 2 && !view.transientPreview, @"pinning leaves the pointer over its link without another popup");
    NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint far = NSMakePoint(NSMinX(visible) + 2, NSMinY(visible) + 2);
    view.inLink = NO;
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, far)];
    check(view.preview == pinned && pinned.superview && !view.handlingLink, @"leaving the link keeps the pinned popup");
    view.inLink = YES;
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, far)];
    check(view.handlingLink == 1, @"while a popup is pinned, hovering over a link starts its popup");
    [view handleLink:showTimer(view)];
    TSLinkPreviewView *hover = view.transientPreview;
    check(view.handlingLink == 2 && hover.superview == view.documentView && !hover.pinned && pinned.superview &&
          view.preview == pinned && handlers.count == 1, @"while a popup is pinned, hovering over a link shows its popup");
    NSArray *subviews = view.documentView.subviews;
    check([subviews indexOfObjectIdenticalTo:hover] > [subviews indexOfObjectIdenticalTo:pinned],
          @"the popup shown by hovering is above the pinned popup");
    [view killPopup:timeout(view)];
    check(!view.transientPreview && !hover.superview && pinned.superview && handlers.count == 1,
          @"the popup shown by hovering goes off its link and the pinned popup stays");
    NSEvent *(^handler)(NSEvent *) = handlers.lastObject;
    view.handlingLink = 1;
    [view handleLink:showTimer(view)];
    hover = view.transientPreview;
    NSTimer *hoverTimeout = timeout(view);
    flags = NSEventModifierFlagOption;
    handler(event(window, NSEventTypeFlagsChanged, NSEventModifierFlagOption, @"", NSZeroPoint));
    flags = 0;
    check(view.preview == hover && hover.pinned && !pinned.superview && !view.transientPreview,
          @"pinning another popup replaces the one pinned before");
    pinned = hover;
    [view killPopup:hoverTimeout];
    check(pinned.superview && view.preview == pinned, @"a popup pinned while shown no longer times out");
    check(view.handlingLink == 2 && !view.transientPreview,
          @"pinning leaves the pointer over its link without another popup after the timeout");
    view.inLink = NO;
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, far)];
    view.handlingLink = 1;
    [view handleLink:showTimer(view)];
    check(view.transientPreview != nil, @"a second popup is shown beside the pinned one");
    [view mouseMoved:mouse(window, NSEventTypeMouseMoved, windowPoint(pinned, 20, 15))];
    check(!view.transientPreview && !view.handlingLink && pinned.superview,
          @"moving onto the pinned popup dismisses the popup shown by hovering");
    view.handlingLink = 1;
    [view handleLink:showTimer(view)];
    handler = handlers.lastObject;
    check(handler(event(window, NSEventTypeKeyDown, 0, @"\033", NSZeroPoint)) == nil && !pinned.superview &&
          view.transientPreview && handlers.count == 1, @"Escape dismisses the pinned popup and leaves the one shown by hovering");
    [view doKillPopup];
    check(!handlers.count, @"closing both popups stops watching the keyboard");
}

@interface TestOutlineItem : NSObject
@property PDFDestination *destination;
@end
@implementation TestOutlineItem
@end
@interface TestOutlineView : NSObject
@property TestOutlineItem *item;
@end
@implementation TestOutlineView
- (NSInteger)selectedRow { return 0; }
- (id)itemAtRow:(NSInteger)row { return self.item; }
@end

// Going to another place keeps the pinned popup of the part that goes there at its place on its
// page: following an internal link, the outline, Back and Forward, a page number, the first or
// last page and a sync. It goes back to that place once the move is done, in the next pass of
// the main queue. Scrolling, zoom and turning one page keep it too (#35).
static NSRect placeOnPage(MyPDFKitView *view, TSLinkPreviewView *preview, PDFPage *page) {
    return [view convertRect:[view convertRect:preview.frame fromView:preview.superview] toPage:page];
}
static BOOL samePlace(NSRect a, NSRect b) {
    return fabs(NSMinX(a) - NSMinX(b)) < 1 && fabs(NSMinY(a) - NSMinY(b)) < 1 &&
           fabs(NSWidth(a) - NSWidth(b)) < 1 && fabs(NSHeight(a) - NSHeight(b)) < 1;
}
static void afterMove(void) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}
static void testJumps(MyPDFKitView *view, NSWindow *window) {
    [view doKillPopup];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    for (NSUInteger i = 0; i < 4; i++) [doc insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    PDFPage *first = [doc pageAtIndex:0], *third = [doc pageAtIndex:2];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:third atPoint:NSMakePoint(20,600)]; [first addAnnotation:link];
    view.document = doc; view.displayMode = kPDFDisplaySinglePageContinuous; view.autoScales = NO; view.scaleFactor = 1;
    [view layoutDocumentView];
    [view setTestPageStyle:PDF_MULTI_PAGE_STYLE];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    view.skipLinks = NO;
    flags = 0;
    void (^pin)(void) = ^{
        [view goToPage:first];
        [view.documentView scrollPoint:[view convertPoint:[view convertPoint:NSMakePoint(0, 800) fromPage:first] toView:view.documentView]];
        show(view, NSEventModifierFlagOption);
        flags = 0;
    };

    pin();
    TSLinkPreviewView *preview = view.preview;
    [view.documentView scrollPoint:NSMakePoint(0, NSMinY(view.documentView.visibleRect) - 300)];
    check(view.preview == preview && preview.superview, @"scrolling keeps the pinned popup");

    // Each way to go to another place: the same popup stays, at the same place on the first page.
    BOOL (^kept)(void (^)(void)) = ^BOOL(void (^move)(void)) {
        pin();
        TSLinkPreviewView *before = view.preview;
        NSRect place = placeOnPage(view, before, first);
        move();
        afterMove();
        return before && view.preview == before && before.superview && before.pinned &&
               samePlace(placeOnPage(view, before, first), place);
    };
    NSPoint onLink = [view convertPoint:[view convertPoint:NSMakePoint(30, 730) fromPage:first] toView:nil];
    BOOL linkKept = kept(^{
        view.inLink = YES;
        [view setTestDownOverLink];
        [view mouseUp:mouse(window, NSEventTypeLeftMouseUp, onLink)];
    });
    check(linkKept, @"following an internal link keeps the pinned popup at its place on its page");

    TestOutlineView *outline = [TestOutlineView new];
    outline.item = [TestOutlineItem new];
    pin();
    [view takeDestinationFromOutline:outline];
    check(view.preview != nil, @"an outline item without a target keeps the pinned popup");
    outline.item.destination = [[PDFDestination alloc] initWithPage:third atPoint:NSMakePoint(0, 800)];
    check(kept(^{ [view takeDestinationFromOutline:outline]; }) && view.currentPage == third,
          @"the outline keeps the pinned popup at its place on its page");

    check(kept(^{ [view goToKitPageNumber:4]; }) && view.currentPage == [doc pageAtIndex:3],
          @"a page number keeps the pinned popup at its place on its page");
    check(kept(^{ [view lastPage:nil]; }), @"going to the last page keeps the pinned popup at its place on its page");
    check(kept(^{ [view goToPage:third]; [view firstPage:nil]; }), @"going to the first page keeps the pinned popup at its place on its page");
    check(kept(^{ [view setIndexForMark:2]; [view goToPage:third]; }), @"a sync from the source keeps the pinned popup at its place on its page");

    // In Single Page display the page of the popup is no longer shown after the move: the popup
    // is brought into view instead. The last page is much smaller, so the place the popup had
    // is outside the page shown.
    NSImage *small = [[NSImage alloc] initWithSize:NSMakeSize(300,200)];
    [small lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,300,200)); [small unlockFocus];
    [doc removePageAtIndex:3];
    [doc insertPage:[[PDFPage alloc] initWithImage:small] atIndex:3];
    [view setTestPageStyle:PDF_SINGLE_PAGE_STYLE];
    view.displayMode = kPDFDisplaySinglePage;
    [view layoutDocumentView];
    pin();
    TSLinkPreviewView *single = view.preview;
    // Low on the first page, where the small last page has nothing.
    NSRect low = single.frame;
    low.origin.y = NSMaxY(view.documentView.bounds) - NSHeight(low) - 40;
    single.frame = low;
    check(NSIntersectsRect(single.frame, view.documentView.visibleRect), @"the pinned popup is in view low on the first page");
    NSRect lowPlace = placeOnPage(view, single, first);
    [view goToKitPageNumber:4];
    afterMove();
    check(view.preview == single && single.superview && view.currentPage == [doc pageAtIndex:3] &&
          NSContainsRect(NSInsetRect(view.documentView.visibleRect, -1, -1), NSIntersectionRect(single.frame, view.documentView.visibleRect)) &&
          NSIntersectsRect(single.frame, view.documentView.visibleRect),
          @"in Single Page display a page number brings the pinned popup into view on the page shown");
    [view firstPage:nil];
    afterMove();
    check(view.preview == single && single.superview && view.currentPage == first,
          @"in Single Page display going to the first page keeps the pinned popup");
    check(samePlace(placeOnPage(view, single, first), lowPlace),
          @"in Single Page display the pinned popup goes back to its place when its page is shown again");
    [view lastPage:nil];
    afterMove();
    check(view.preview == single && single.superview && NSIntersectsRect(single.frame, view.documentView.visibleRect),
          @"in Single Page display going to the last page keeps the pinned popup in view");
    // Turning pages back to its page brings it back to its place there.
    for (int i = 0; i < 3; i++) [view previousPage:nil];
    afterMove();
    check(view.currentPage == first && view.preview == single && samePlace(placeOnPage(view, single, first), lowPlace),
          @"in Single Page display turning pages back to its page brings the pinned popup back to its place");
    // Leaving its page by turning one page, to a smaller page, and coming back with a page
    // number or Back: the popup goes back to its place.
    NSImage *shortPage = [[NSImage alloc] initWithSize:NSMakeSize(300,250)];
    [shortPage lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,300,250)); [shortPage unlockFocus];
    [doc removePageAtIndex:1];
    [doc insertPage:[[PDFPage alloc] initWithImage:shortPage] atIndex:1];
    [view layoutDocumentView];
    [view nextPage:nil];
    afterMove();
    check(view.currentPage == [doc pageAtIndex:1] && view.preview == single && NSIntersectsRect(single.frame, view.documentView.visibleRect),
          @"in Single Page display turning to a smaller page brings the pinned popup into view");
    [view goToKitPageNumber:1];
    afterMove();
    check(view.currentPage == first && view.preview == single && samePlace(placeOnPage(view, single, first), lowPlace),
          @"in Single Page display a page number back to its page after turning a page brings the pinned popup back to its place");
    [view nextPage:nil];
    afterMove();
    [view goBack:nil];
    afterMove();
    check(view.currentPage == first && view.preview == single && samePlace(placeOnPage(view, single, first), lowPlace),
          @"in Single Page display Back to its page after turning a page brings the pinned popup back to its place");
    // Another popup pinned while the move back still holds the place of the one it replaced
    // takes its own place with the next move, and comes back to it.
    [view lastPage:nil];
    afterMove();
    [view firstPage:nil];
    pin();
    TSLinkPreviewView *repinned = view.preview;
    NSRect repinnedLow = repinned.frame;
    repinnedLow.origin.y = NSMaxY(view.documentView.bounds) - NSHeight(repinnedLow) - 40;
    repinned.frame = repinnedLow;
    NSRect repinnedPlace = placeOnPage(view, repinned, first);
    [view goToKitPageNumber:4];
    afterMove();
    check(repinned != single && view.preview == repinned && NSIntersectsRect(repinned.frame, view.documentView.visibleRect),
          @"a popup pinned while a move back is to finish is brought into view on the page shown");
    [view firstPage:nil];
    afterMove();
    check(view.preview == repinned && samePlace(placeOnPage(view, repinned, first), repinnedPlace),
          @"a popup pinned while a move back is to finish goes back to its own place");
    [view setTestPageStyle:PDF_MULTI_PAGE_STYLE];
    view.displayMode = kPDFDisplaySinglePageContinuous;
    [view layoutDocumentView];

    // Another popup pinned while a move is still to finish is left where it was pinned: the
    // place taken before the move belongs to the popup it replaced.
    pin();
    TSLinkPreviewView *replaced = view.preview;
    [view goToKitPageNumber:3];
    pin();
    TSLinkPreviewView *replacement = view.preview;
    NSRect replacementPlace = placeOnPage(view, replacement, first);
    [view goToKitPageNumber:4];
    afterMove();
    check(replacement != replaced && view.preview == replacement && replacement.superview &&
          samePlace(placeOnPage(view, replacement, first), replacementPlace),
          @"a popup pinned while a move is to finish stays at its place on its page");
    // The move of the popup it replaced does not move it when that move is done.
    pin();
    [view goToKitPageNumber:3];
    pin();
    TSLinkPreviewView *left = view.preview;
    NSRect leftPlace = placeOnPage(view, left, first);
    [view.documentView scrollPoint:[view convertPoint:[view convertPoint:NSMakePoint(0, 800) fromPage:[doc pageAtIndex:2]] toView:view.documentView]];
    afterMove();
    check(view.preview == left && samePlace(placeOnPage(view, left, first), leftPlace),
          @"the move of a replaced popup leaves the new one where it was pinned");

    // Back and Forward keep it at its place on its page. The popup is shown from the first page
    // without going there, which would add to the history.
    void (^pinHere)(void) = ^{
        [view.documentView scrollPoint:[view convertPoint:[view convertPoint:NSMakePoint(0, 800) fromPage:first] toView:view.documentView]];
        show(view, NSEventModifierFlagOption);
        flags = 0;
    };
    [view goToPage:third];
    [view goToPage:first];
    pinHere();
    check(view.canGoBack && !view.canGoForward, @"PDFKit keeps the history");
    TSLinkPreviewView *historic = view.preview;
    NSRect historicPlace = placeOnPage(view, historic, first);
    [view goBack:nil];
    afterMove();
    check(view.preview == historic && historic.superview && samePlace(placeOnPage(view, historic, first), historicPlace),
          @"Back keeps the pinned popup at its place on its page");
    [view goForward:nil];
    afterMove();
    check(view.currentPage == first && view.preview == historic && samePlace(placeOnPage(view, historic, first), historicPlace),
          @"Forward comes back to the pinned popup at its place on its page");
    [view goToPage:third];
    [view goBack:nil];
    afterMove();
    pinHere();
    check(view.canGoForward, @"PDFKit keeps the history forward");
    historic = view.preview;
    historicPlace = placeOnPage(view, historic, first);
    [view goForward:nil];
    afterMove();
    check(view.preview == historic && historic.superview && samePlace(placeOnPage(view, historic, first), historicPlace),
          @"Forward keeps the pinned popup at its place on its page");
    // Back and Forward with nowhere to go keep it, in every display format.
    for (NSNumber *style in @[@(PDF_MULTI_PAGE_STYLE), @(PDF_SINGLE_PAGE_STYLE), @(PDF_TWO_PAGE_STYLE)]) {
        [view setTestPageStyle:style.integerValue];
        view.displayMode = style.integerValue == PDF_SINGLE_PAGE_STYLE ? kPDFDisplaySinglePage :
                           style.integerValue == PDF_TWO_PAGE_STYLE ? kPDFDisplayTwoUp : kPDFDisplaySinglePageContinuous;
        [view layoutDocumentView];
        while (view.canGoForward) [view goForward:nil];
        pin();
        while (view.canGoForward) [view goForward:nil];
        [view goForward:nil];
        check(view.preview != nil, @"Forward with nowhere to go keeps the pinned popup");
        pin();
        while (view.canGoBack) [view goBack:nil];
        pin();
        check(!view.canGoBack, @"PDFKit has no place to go back to");
        [view goBack:nil];
        check(view.preview != nil, @"Back with nowhere to go keeps the pinned popup");
    }
    [view setTestPageStyle:PDF_MULTI_PAGE_STYLE];
    view.displayMode = kPDFDisplaySinglePageContinuous;
    [view layoutDocumentView];

    // Zoom keeps it at its place on its page, growing and shrinking with the page, also where
    // that is out of view (#56).
    pin();
    preview = view.preview;
    NSTextField *scaleField = [NSTextField new];
    scaleField.integerValue = 300;
    [view setTestScaleField:scaleField];
    CGFloat widthBefore = NSWidth([view.documentView convertRect:preview.frame toView:nil]);
    NSRect placed = preview.frame;
    [view changeScale:view];
    check(approx(view.scaleFactor, 3) && view.preview == preview && preview.superview && handlers.count == 1,
          @"zoom keeps the pinned popup");
    check(fabs(NSWidth([view.documentView convertRect:preview.frame toView:nil]) - 3 * widthBefore) < 1,
          @"the pinned popup grows with the page");
    check(NSEqualRects(preview.frame, placed), @"zoom leaves the pinned popup at its place on its page");
    // A popup far out of view stays there.
    NSRect away = NSOffsetRect(placed, 0, view.documentView.isFlipped ? 3000 : -3000);
    preview.frame = away;
    check(!NSIntersectsRect(away, view.documentView.visibleRect), @"fixture: the popup is out of view");
    scaleField.integerValue = 50;
    [view changeScale:view];
    check(view.preview == preview && NSEqualRects(preview.frame, away),
          @"zoom leaves a pinned popup out of view at its place on its page");
    preview.frame = placed;
    [view setTestScaleField:nil];
    view.scaleFactor = 1;

    // Turning one page keeps it, also in Single Page display.
    for (NSNumber *style in @[@(PDF_MULTI_PAGE_STYLE), @(PDF_SINGLE_PAGE_STYLE)]) {
        [view setTestPageStyle:style.integerValue];
        view.displayMode = style.integerValue == PDF_SINGLE_PAGE_STYLE ? kPDFDisplaySinglePage : kPDFDisplaySinglePageContinuous;
        [view layoutDocumentView];
        pin();
        preview = view.preview;
        [view nextPage:nil];
        check(view.preview == preview && preview.superview, @"the next page keeps the pinned popup");
        [view previousPage:nil];
        check(view.preview == preview && preview.superview, @"the previous page keeps the pinned popup");
    }
    [view setTestPageStyle:PDF_MULTI_PAGE_STYLE];
    view.displayMode = kPDFDisplaySinglePageContinuous;
    [view doKillPopup];
    view.inLink = NO;
}
// Control reverses Link Popups for the link under the pointer: with it on, hovering with
// Control shows nothing, and with it off, hovering with Control shows the popup. The other
// keys keep their meanings: Command the larger popup, Shift above the link, Option pinned.
// Command alone shows nothing while Link Popups is off (#30).
static void testControlHover(MyPDFKitView *view, NSWindow *window) {
    [view doKillPopup];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    // In the continuous display Shift keeps the popup above the link even where it does not fit.
    PDFDisplayMode previousMode = view.displayMode;
    view.displayMode = kPDFDisplaySinglePageContinuous; view.autoScales = YES; [view layoutDocumentView];
    linkPoint = NSMakePoint(30,730);
    NSRect visible = [view.documentView convertRect:view.documentView.visibleRect toView:nil];
    NSPoint away = NSMakePoint(NSMinX(visible) + 3, NSMinY(visible) + 3);
    const NSEventModifierFlags C = NSEventModifierFlagCommand, S = NSEventModifierFlagShift,
        O = NSEventModifierFlagOption, K = NSEventModifierFlagControl;
    // The combinations without Control come first, so that the popups they give with link
    // popups on are known when Control brings the same popups with link popups off.
    NSEventModifierFlags combinations[] = {0, S, O, S|O, C, C|S, C|O, C|S|O, K, K|S, K|O, K|S|O, K|C, K|C|S, K|C|O};
    const int count = sizeof(combinations) / sizeof(combinations[0]);
    NSMutableDictionary<NSNumber *, NSValue *> *framesWithPopupsOn = [NSMutableDictionary new];
    for (NSNumber *popupsOn in @[@YES, @NO]) {
        view.skipLinks = !popupsOn.boolValue;
        for (int c = 0; c < count; c++) {
            NSEventModifierFlags m = combinations[c];
            BOOL control = (m & K) != 0;
            BOOL shows = popupsOn.boolValue != control;
            // The pointer moves onto the link with the keys held down.
            view.inLink = YES; view.handlingLink = 0;
            flags = m; eventFlags = m;
            [view mouseMoved:event(window, NSEventTypeMouseMoved, m, @"", away)];
            NSString *starts = popupsOn.boolValue
                ? (control ? @"with link popups on, hovering with Control starts no popup"
                           : @"with link popups on, hovering without Control starts a popup")
                : (control ? @"with link popups off, hovering with Control starts a popup"
                           : ((m & C) ? @"with link popups off, hovering with Command alone starts no popup"
                                      : @"with link popups off, hovering without Control starts no popup"));
            check((view.handlingLink == 1) == shows, starts);
            if (!shows) {
                // Nor does a popup that is somehow pending appear while the keys are held.
                view.handlingLink = 1;
                [view handleLink:showTimer(view)];
                check(!view.preview && !view.handlingLink,
                      popupsOn.boolValue ? @"with link popups on, no popup appears with Control"
                                         : @"with link popups off, no popup appears without Control");
                flags = 0; eventFlags = 0;
                continue;
            }
            [view handleLink:showTimer(view)];
            check(view.handlingLink == 2 && view.preview.superview == view.documentView,
                  popupsOn.boolValue ? @"with link popups on, hovering without Control shows the popup"
                                     : @"with link popups off, hovering with Control shows the popup");
            check(view.preview.pinned == ((m & O) != 0), @"Option pins a popup, also one shown with Control");
            NSRect frame = view.preview.frame;
            if (popupsOn.boolValue)
                framesWithPopupsOn[@(m)] = [NSValue valueWithRect:frame];
            else
                check(NSEqualRects(frame, framesWithPopupsOn[@(m & ~K)].rectValue),
                      @"with link popups off, Control and the other keys give the popup those keys give with link popups on");
            flags = 0; eventFlags = 0;
            if (m & O) {
                // A pinned popup keeps new popups away, whatever the keys.
                view.inLink = YES;
                flags = m; eventFlags = m;
                [view mouseMoved:event(window, NSEventTypeMouseMoved, m, @"", away)];
                flags = 0; eventFlags = 0;
                check(view.preview && view.handlingLink == 2 && view.globalLongTerm,
                      @"a pinned popup keeps new popups away, also with Control");
                [view doKillPopup];
            } else {
                // Moving on within the link keeps the popup once the keys are released;
                // leaving the link dismisses it.
                [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", away)];
                check(view.preview && view.handlingLink == 2, @"moving within the link keeps a popup after the keys are released");
                view.inLink = NO;
                [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", away)];
                check(!view.preview && !view.handlingLink && !handlers.count,
                      popupsOn.boolValue ? @"leaving the link dismisses the popup"
                                         : @"leaving the link dismisses a popup shown with Control");
            }
        }
    }
    NSRect plain = framesWithPopupsOn[@0].rectValue, larger = framesWithPopupsOn[@(C)].rectValue,
        above = framesWithPopupsOn[@(S)].rectValue;
    check(NSWidth(larger) > NSWidth(plain) && NSHeight(larger) > NSHeight(plain), @"Command gives the larger popup");
    check(view.documentView.isFlipped ? NSMinY(above) < NSMinY(plain) : NSMinY(above) > NSMinY(plain),
          @"Shift puts the popup above the link");

    // With link popups on, Control pressed after the pointer reaches the link, before the
    // popup appears, keeps it away; with Control released and the pointer moved on, it comes.
    view.skipLinks = NO; view.inLink = YES; view.handlingLink = 0;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", away)];
    NSTimer *pending = showTimer(view);
    flags = K; eventFlags = K;
    [view handleLink:pending];
    check(!view.preview && !view.handlingLink, @"with link popups on, pressing Control before the popup appears keeps it away");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K, @"", away)];
    check(!view.handlingLink, @"moving on with Control held starts no popup");
    flags = 0; eventFlags = 0;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", away)];
    check(view.handlingLink == 1, @"moving on after Control is released starts the popup");
    [view handleLink:showTimer(view)];
    check(view.preview != nil, @"the popup appears without Control");
    [view doKillPopup];

    // With link popups off, Control released before the popup appears leaves it out; pressing
    // it again over the link brings it, and it goes like any other popup.
    view.skipLinks = YES; view.inLink = YES; view.handlingLink = 0;
    flags = K; eventFlags = K;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K, @"", away)];
    pending = showTimer(view);
    flags = 0; eventFlags = 0;
    [view handleLink:pending];
    check(!view.preview && !view.handlingLink, @"releasing Control before the popup appears shows none");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", away)];
    check(!view.handlingLink, @"moving on without Control starts no popup");
    flags = K; eventFlags = K;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K, @"", away)];
    check(view.handlingLink == 1, @"pressing Control again over the link starts the popup");
    [view handleLink:showTimer(view)];
    flags = 0; eventFlags = 0;
    check(view.preview != nil, @"the popup appears with Control held");
    [view killPopup:timeout(view)];
    check(!view.preview && !view.handlingLink && !handlers.count, @"a popup shown with Control goes off its link");
    // Option pins it once it is shown, as with link popups on.
    flags = K; eventFlags = K;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K, @"", away)];
    [view handleLink:showTimer(view)];
    flags = NSEventModifierFlagOption; eventFlags = 0;
    NSEvent *(^handler)(NSEvent *) = handlers.lastObject;
    handler(event(window, NSEventTypeFlagsChanged, NSEventModifierFlagOption, @"", NSZeroPoint));
    flags = 0;
    check(view.preview.pinned && view.globalLongTerm, @"Option pins a popup shown with Control");
    [view killPopup:timeout(view)];
    check(view.preview != nil, @"a pinned popup shown with Control stays after its time");
    check(handler(event(window, NSEventTypeKeyDown, 0, @"\033", NSZeroPoint)) == nil && !view.preview,
          @"Escape dismisses a pinned popup shown with Control");
    // Switching link popups on and off again closes such a pinned popup, as before.
    flags = K|O; eventFlags = K|O;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K|O, @"", away)];
    [view handleLink:showTimer(view)];
    flags = 0; eventFlags = 0;
    [view changeLinkPopups];
    check(view.preview && !view.skipLinks, @"switching link popups on keeps a popup shown with Control");
    [view changeLinkPopups];
    check(!view.preview && !handlers.count && view.skipLinks, @"switching link popups off closes it");
    // The Select PDF tool shows no popups, also with Control.
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_PDF];
    flags = K; eventFlags = K;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, K, @"", away)];
    flags = 0; eventFlags = 0;
    check(!view.handlingLink, @"the Select PDF tool shows no popups, also with Control");
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    view.inLink = NO; view.skipLinks = NO;
    [view doKillPopup];
    view.displayMode = previousMode; [view layoutDocumentView];
}
// In a split window both parts follow the document's Link Popups. With it off, Control shows
// a popup in the part under the pointer only; with it on, Control keeps it away there (#30).
static void testSplitControlHover(MyPDFKitView *view, MyPDFKitView *second, NSWindow *window) {
    TestDocument *document = [TestDocument new];
    view.myDocument = document; second.myDocument = document;
    document.myPDFKitView = view; document.myPDFKitView2 = second;
    for (NSNumber *popupsOn in @[@NO, @YES]) {
        document.linkPopups = popupsOn.boolValue;
        check(view.skipLinks == !popupsOn.boolValue && second.skipLinks == !popupsOn.boolValue,
              @"both parts follow Link Popups");
        [view doKillPopup]; [second doKillPopup];
        for (MyPDFKitView *pane in @[view, second]) {
            MyPDFKitView *other = pane == view ? second : view;
            NSRect visible = [pane.documentView convertRect:pane.documentView.visibleRect toView:nil];
            NSPoint inside = NSMakePoint(NSMinX(visible) + 3, NSMinY(visible) + 3);
            pane.inLink = YES; other.inLink = NO;
            NSEventModifierFlags still = popupsOn.boolValue ? NSEventModifierFlagControl : 0;
            NSEventModifierFlags brings = popupsOn.boolValue ? 0 : NSEventModifierFlagControl;
            flags = still; eventFlags = still;
            [pane mouseMoved:event(window, NSEventTypeMouseMoved, still, @"", inside)];
            flags = 0; eventFlags = 0;
            check(!pane.handlingLink, popupsOn.boolValue ? @"in a split window, no popup appears with Control"
                                                         : @"in a split window, no popup appears without Control");
            flags = brings; eventFlags = brings;
            [pane mouseMoved:event(window, NSEventTypeMouseMoved, brings, @"", inside)];
            [pane handleLink:showTimer(pane)];
            flags = 0; eventFlags = 0;
            check(pane.preview && !other.preview && !other.handlingLink,
                  @"in a split window, the popup appears in the part under the pointer");
            pane.inLink = NO;
            [pane mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", inside)];
            check(!pane.preview, @"in a split window, leaving the link dismisses that popup");
        }
    }
    view.myDocument = nil; second.myDocument = nil;
}
// A table of contents: links one below the other, touching, so that the pointer goes from one to
// the next without leaving them. Going on to the next link closes the popup shown by hovering and
// starts the wait for the next link's popup; moving inside one link keeps its popup. A pinned
// popup stays. With link popups off, the next link shows a popup only with Control.
static void testAdjacentLinks(MyPDFKitView *view, NSWindow *window) {
    [view doKillPopup];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    for (NSUInteger i = 0; i < 3; i++) [doc insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    PDFPage *first = [doc pageAtIndex:0];
    PDFAnnotation *upper = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    PDFAnnotation *lower = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,700,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    upper.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
    lower.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)];
    [first addAnnotation:upper]; [first addAnnotation:lower];
    view.document = doc; view.displayMode = kPDFDisplaySinglePage; view.autoScales = NO; view.scaleFactor = 1;
    [view layoutDocumentView]; [view goToPage:first];
    NSPoint (^at)(NSPoint) = ^NSPoint(NSPoint onPage) { return [view convertPoint:[view convertPoint:onPage fromPage:first] toView:nil]; };
    NSPoint inUpper = NSMakePoint(40,730), elsewhereInUpper = NSMakePoint(180,724), inLower = NSMakePoint(40,710);
    view.skipLinks = NO; view.inLink = YES; flags = 0; eventFlags = 0;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inUpper))];
    check(view.handlingLink == 1, @"next link: hovering over the first link starts its popup");
    linkPoint = inUpper;
    NSTimer *upperTimer = showTimer(view);
    [view handleLink:upperTimer];
    TSLinkPreviewView *upperPopup = view.transientPreview;
    check(view.handlingLink == 2 && upperPopup.superview == view.documentView, @"next link: the first link shows its popup");
    NSInteger shownNumber = view.timerNumber;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(elsewhereInUpper))];
    check(view.transientPreview == upperPopup && upperPopup.superview && view.handlingLink == 2 && view.timerNumber == shownNumber,
          @"next link: moving inside the same link keeps its popup");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inLower))];
    check(!upperPopup.superview && !view.transientPreview, @"next link: going on to the link below closes the popup of the link above");
    check(view.handlingLink == 1 && view.timerNumber != shownNumber, @"next link: going on to the link below starts the wait for its popup");
    [view handleLink:upperTimer];
    check(!view.transientPreview, @"next link: the wait of the link above shows nothing any more");
    [view killPopup:[NSTimer timerWithTimeInterval:4 target:view selector:@selector(killPopup:) userInfo:@[@(shownNumber)] repeats:NO]];
    check(view.handlingLink == 1, @"next link: the timeout of the popup above leaves the wait for the link below");
    linkPoint = inLower;
    [view handleLink:showTimer(view)];
    TSLinkPreviewView *lowerPopup = view.transientPreview;
    check(view.handlingLink == 2 && lowerPopup.superview == view.documentView && lowerPopup.shownPages.firstObject == [doc pageAtIndex:2],
          @"next link: the link below shows its own popup");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inUpper))];
    check(!lowerPopup.superview && view.handlingLink == 1, @"next link: going back up closes the popup below and waits again");
    [view doKillPopup];
    // A link broken over two lines: one annotation per line, going to the same place.
    PDFAnnotation *secondLine = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,680,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    secondLine.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)];
    [first addAnnotation:secondLine];
    NSPoint inSecondLine = NSMakePoint(40,690);
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inLower))];
    linkPoint = inLower;
    [view handleLink:showTimer(view)];
    lowerPopup = view.transientPreview;
    shownNumber = view.timerNumber;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inSecondLine))];
    check(lowerPopup.superview && view.transientPreview == lowerPopup && view.handlingLink == 2 && view.timerNumber == shownNumber,
          @"next link: the next line of a link broken over lines keeps its popup");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inUpper))];
    check(!lowerPopup.superview && view.handlingLink == 1, @"next link: a link to another place after a broken link closes its popup");
    [first removeAnnotation:secondLine];
    // The lines of a broken link a little apart, as hyperref puts them (#308 on RC6): the pointer
    // crosses the gap between them, which is no link, and the popup stays. A wider gap, a gap to a
    // link going elsewhere and the room beside the lines are not part of the link.
    PDFAnnotation *wrapped = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,677,120,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    wrapped.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)];
    PDFAnnotation *elsewhere = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,654,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    elsewhere.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
    PDFAnnotation *farLine = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,640,30,8) forType:PDFAnnotationSubtypeLink withProperties:nil];
    farLine.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)];
    for (PDFAnnotation *a in @[wrapped, elsewhere, farLine]) [first addAnnotation:a];
    void (^showLower)(void) = ^{
        [view doKillPopup];
        view.inLink = YES;
        [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inLower))];
        linkPoint = inLower;
        [view handleLink:showTimer(view)];
    };
    showLower();
    lowerPopup = view.transientPreview;
    view.inLink = NO;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(60,698.5)))];
    check(lowerPopup.superview && view.transientPreview == lowerPopup && view.handlingLink == 2,
          @"next link: the gap between the lines of a broken link keeps its popup");
    view.inLink = YES;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(60,687)))];
    check(lowerPopup.superview && view.transientPreview == lowerPopup, @"next link: the next line after the gap keeps the popup");
    view.inLink = NO;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(100,675.5)))];
    check(!lowerPopup.superview && view.handlingLink == 0, @"next link: the gap to a link going elsewhere closes the popup");
    showLower(); lowerPopup = view.transientPreview;
    view.inLink = NO;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(30,651)))];
    check(!lowerPopup.superview && view.handlingLink == 0, @"next link: a gap wider than leading closes the popup");
    showLower(); lowerPopup = view.transientPreview;
    view.inLink = NO;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(230,698.5)))];
    check(!lowerPopup.superview && view.handlingLink == 0, @"next link: beside the lines of a broken link the popup closes");
    [view doKillPopup];
    view.inLink = YES;
    for (PDFAnnotation *a in @[wrapped, elsewhere, farLine]) [first removeAnnotation:a];
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inUpper))];
    // A popup pinned with Option stays when the pointer goes on to the next link (#35).
    linkPoint = inUpper;
    flags = NSEventModifierFlagOption;
    [view handleLink:showTimer(view)];
    flags = 0;
    TSLinkPreviewView *pinned = view.preview;
    check(pinned.pinned && view.globalLongTerm, @"next link: Option pins the popup of the link above");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inLower))];
    check(view.handlingLink == 1, @"next link: a pinned popup does not keep the link below from waiting for its popup");
    linkPoint = inLower;
    [view handleLink:showTimer(view)];
    lowerPopup = view.transientPreview;
    check(lowerPopup.superview && lowerPopup != pinned, @"next link: the link below shows its popup beside the pinned one");
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inUpper))];
    check(!lowerPopup.superview && pinned.superview == view.documentView && view.preview == pinned,
          @"next link: going on to another link closes the popup shown by hovering and keeps the pinned one");
    [view doKillPopup];
    // Link popups off: Control shows the popup; the next link without Control shows none.
    view.skipLinks = YES;
    flags = eventFlags = NSEventModifierFlagControl;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, NSEventModifierFlagControl, @"", at(inUpper))];
    linkPoint = inUpper;
    [view handleLink:showTimer(view)];
    upperPopup = view.transientPreview;
    check(view.handlingLink == 2 && upperPopup.superview, @"next link: with link popups off, Control shows the popup");
    flags = eventFlags = 0;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(inLower))];
    check(!upperPopup.superview && view.handlingLink == 0, @"next link: with link popups off, the next link without Control closes the popup and shows none");
    flags = eventFlags = NSEventModifierFlagControl;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, NSEventModifierFlagControl, @"", at(inUpper))];
    [view handleLink:showTimer(view)];
    upperPopup = view.transientPreview;
    [view mouseMoved:event(window, NSEventTypeMouseMoved, NSEventModifierFlagControl, @"", at(inLower))];
    check(!upperPopup.superview && view.handlingLink == 1, @"next link: with link popups off, the next link with Control waits for its popup");
    flags = eventFlags = 0;
    [view doKillPopup];
    view.skipLinks = NO; view.inLink = NO;
}
// The popup stays as long as the pointer rests on its link, and goes soon after the pointer is
// elsewhere although no mouseMoved: came (#131). The timer of the product runs here.
static void testPopupStaysOnLink(MyPDFKitView *view, NSWindow *window) {
    [view doKillPopup];
    [view setTestMouseMode:NEW_MOUSE_MODE_SELECT_TEXT];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    for (NSUInteger i = 0; i < 3; i++) [doc insertPage:[[PDFPage alloc] initWithImage:image] atIndex:i];
    PDFPage *first = [doc pageAtIndex:0];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    PDFAnnotation *line = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,697,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    PDFAnnotation *other = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(300,720,200,20) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
    line.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
    other.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:2] atPoint:NSMakePoint(20,600)];
    for (PDFAnnotation *a in @[link, line, other]) [first addAnnotation:a];
    view.document = doc; view.displayMode = kPDFDisplaySinglePage; view.autoScales = NO; view.scaleFactor = 1;
    [view layoutDocumentView]; [view goToPage:first];
    view.skipLinks = NO; flags = eventFlags = 0;
    NSPoint (^at)(NSPoint) = ^NSPoint(NSPoint onPage) { return [view convertPoint:[view convertPoint:onPage fromPage:first] toView:nil]; };
    void (^point)(NSPoint) = ^(NSPoint inWindow) { testMouse = [window convertPointToScreen:inWindow]; };
    void (^pass)(NSTimeInterval) = ^(NSTimeInterval time) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:time]]; };
    NSPoint onLink = NSMakePoint(40,730);
    TSLinkPreviewView *(^hover)(void) = ^TSLinkPreviewView *{
        [view doKillPopup];
        testTopWindow = window.windowNumber;
        point(at(onLink)); view.inLink = YES;
        [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(onLink))];
        [view handleLink:[NSTimer timerWithTimeInterval:.2 target:view selector:@selector(handleLink:) userInfo:@[@(view.timerNumber),
            [NSValue valueWithPoint:testMouse], event(window, NSEventTypeMouseMoved, 0, @"", at(onLink))] repeats:NO]];
        check(view.handlingLink == 2 && view.transientPreview.superview, @"resting pointer: the link shows its popup");
        return view.transientPreview;
    };
    void (^gone)(TSLinkPreviewView *, NSString *) = ^(TSLinkPreviewView *popup, NSString *message) {
        pass(0.8);
        check(!popup.superview && !view.transientPreview && !view.handlingLink, message);
    };
    TSLinkPreviewView *popup = hover();
    pass(4.6);
    check(popup.superview && view.transientPreview == popup && view.handlingLink == 2, @"resting pointer: the popup stays after more than four seconds");
    point(at(NSMakePoint(40,706)));
    pass(0.8);
    check(popup.superview && view.handlingLink == 2, @"resting pointer: the next line of the same link keeps the popup");
    view.inLink = NO; point(at(NSMakePoint(40,718.5)));
    pass(0.8);
    check(popup.superview && view.handlingLink == 2, @"resting pointer: the gap between the lines of a link keeps the popup");
    point(at(NSMakePoint(40,400)));
    gone(popup, @"resting pointer: the popup goes when the pointer is off the link without a move, as after scrolling");
    popup = hover();
    point(at(NSMakePoint(320,730)));
    gone(popup, @"resting pointer: the popup goes when another link is under the pointer");
    popup = hover();
    testTopWindow = window.windowNumber + 1;
    gone(popup, @"resting pointer: the popup goes when another window covers the link");
    popup = hover();
    point([view convertPoint:NSMakePoint(NSMinX(view.bounds) - 5, NSMidY(view.bounds)) toView:nil]);
    gone(popup, @"resting pointer: the popup goes when the pointer is outside the view");
    // A link broken over three lines is one link, whatever the order of its annotations; a reference to
    // the same place further down the page or on another page, scrolled under the resting pointer, is another.
    PDFAnnotation *(^same)(PDFPage *, NSRect) = ^(PDFPage *page, NSRect bounds) {
        PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:bounds forType:PDFAnnotationSubtypeLink withProperties:nil];
        a.destination = [[PDFDestination alloc] initWithPage:[doc pageAtIndex:1] atPoint:NSMakePoint(20,600)];
        [page addAnnotation:a];
        return a;
    };
    [first removeAnnotation:line];
    PDFAnnotation *third = same(first, NSMakeRect(20,630,200,20)), *secondLine = same(first, NSMakeRect(20,675,200,20));
    PDFAnnotation *farther = same(first, NSMakeRect(20,400,200,20)), *otherPage = same([doc pageAtIndex:2], NSMakeRect(20,720,200,20));
    popup = hover();
    point(at(NSMakePoint(40,640)));
    pass(0.8);
    check(popup.superview && view.handlingLink == 2, @"resting pointer: the third line of a broken link keeps the popup");
    point(at(NSMakePoint(40,410)));
    gone(popup, @"resting pointer: a link to the same place further down closes the popup");
    popup = hover();
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(40,410)))];
    check(!popup.superview && view.handlingLink == 1, @"resting pointer: going on to a link to the same place further down waits for its own popup");
    PDFAnnotation *piece = same(first, NSMakeRect(222,720,40,20)), *beside = same(first, NSMakeRect(520,720,60,20));
    popup = hover();
    point(at(NSMakePoint(240,730)));
    pass(0.8);
    check(popup.superview && view.handlingLink == 2, @"resting pointer: the next piece of a link on its line keeps the popup");
    point(at(NSMakePoint(550,730)));
    gone(popup, @"resting pointer: a link to the same place on the same line closes the popup");
    popup = hover();
    [view mouseMoved:event(window, NSEventTypeMouseMoved, 0, @"", at(NSMakePoint(550,730)))];
    check(!popup.superview && view.handlingLink == 1, @"resting pointer: going on to a link to the same place on the same line waits for its own popup");
    for (PDFAnnotation *a in @[piece, beside]) [first removeAnnotation:a];
    popup = hover();
    [view goToPage:[doc pageAtIndex:2]];
    check(view.currentPage == [doc pageAtIndex:2], @"resting pointer: fixture, the other page is shown");
    testMouse = [window convertPointToScreen:[view convertPoint:[view convertPoint:onLink fromPage:[doc pageAtIndex:2]] toView:nil]];
    gone(popup, @"resting pointer: a link to the same place on another page closes the popup");
    [view goToPage:first];
    for (PDFAnnotation *a in @[third, secondLine, farther]) [first removeAnnotation:a];
    [[doc pageAtIndex:2] removeAnnotation:otherPage];
    // Pinned in the meantime, the popup no longer follows the pointer.
    popup = hover();
    flags = NSEventModifierFlagOption;
    ((NSEvent *(^)(NSEvent *))handlers.lastObject)(event(window, NSEventTypeFlagsChanged, NSEventModifierFlagOption, @"", NSZeroPoint));
    flags = 0; view.inLink = NO; point(at(NSMakePoint(40,400)));
    pass(0.8);
    check(view.preview == popup && popup.pinned && popup.superview, @"resting pointer: a popup pinned with Option stays off the link");
    [view doKillPopup];
    testMouse = NSZeroPoint; testTopWindow = 0; view.inLink = NO;
}
int main(void) { @autoreleasepool {
    TSInstallAppKitIsolation(); [NSApplication sharedApplication];
    // FactoryDefaults.plist shows the page number in link popups.
    [SUD registerDefaults:@{LinkPopupPageLabelKey:@YES}];
    installFakeToolTip();
    handlers = [NSMutableArray new];
    TSReplaceTestMethod(class_getClassMethod(NSEvent.class,@selector(modifierFlags)), (IMP)currentFlags);
    TSReplaceTestMethod(class_getClassMethod(NSEvent.class,@selector(mouseLocation)), (IMP)currentMouse);
    TSReplaceTestMethod(class_getClassMethod(NSWindow.class,@selector(windowNumberAtPoint:belowWindowWithWindowNumber:)), (IMP)windowUnderPointer);
    TSReplaceTestMethod(class_getInstanceMethod(NSApplication.class,@selector(currentEvent)), (IMP)currentEvent);
    TSReplaceTestMethod(class_getClassMethod(NSEvent.class,@selector(addLocalMonitorForEventsMatchingMask:handler:)), (IMP)addMonitor);
    TSReplaceTestMethod(class_getClassMethod(NSEvent.class,@selector(removeMonitor:)), (IMP)removeMonitor);
    testPasteboard = [NSPasteboard pasteboardWithUniqueName];
    TSReplaceTestMethod(class_getClassMethod(NSPasteboard.class,@selector(generalPasteboard)), (IMP)generalPasteboard);
    TestPreviewWindow *window = [[TestPreviewWindow alloc] initWithContentRect:NSMakeRect(0,0,650,850) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSWindow *otherWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,650,850) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO; otherWindow.releasedWhenClosed = NO;
    MyPDFKitView *view = [[MyPDFKitView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:view];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(600,800)];
    [image lockFocus]; [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(0,0,600,800)); [image unlockFocus];
    PDFDocument *doc = [PDFDocument new];
    PDFPage *page = [[PDFPage alloc] initWithImage:image]; [doc insertPage:page atIndex:0];
    PDFAnnotation *link = [[PDFAnnotation alloc] initWithBounds:NSMakeRect(20,720,100,25) forType:PDFAnnotationSubtypeLink withProperties:nil];
    link.destination = [[PDFDestination alloc] initWithPage:page atPoint:NSMakePoint(20,600)]; [page addAnnotation:link];
    view.document = doc; view.autoScales = YES; [view layoutDocumentView];
    testInteraction(view, window);
    testTools(view, window, textDocument());
    testCursorOutside(view, window);
    // The same in a window whose content runs under the title bar and the toolbar (#44).
    if (TSDocumentWindowsUseFullSizeContent()) {
        TestPreviewWindow *barred = [[TestPreviewWindow alloc] initWithContentRect:NSMakeRect(0,0,650,850)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        barred.releasedWhenClosed = NO;
        barred.toolbarStyle = NSWindowToolbarStyleExpanded;
        TestToolbar *toolbarDelegate = [TestToolbar new];
        NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"pinned-popup-test"];
        toolbar.delegate = toolbarDelegate; barred.toolbar = toolbar;
        MyPDFKitView *under = [[MyPDFKitView alloc] initWithFrame:barred.contentView.bounds];
        under.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [barred.contentView addSubview:under];
        TSDocumentWindowPrepare(barred);
        under.autoScales = YES;
        [barred layoutIfNeeded];
        check(NSHeight(barred.contentView.frame) - NSMaxY(barred.contentLayoutRect) > 20, @"the toolbar lies over the content of the second window");
        testCursorOutside(under, barred);
        testLinksUnderToolbar(under, barred);
        [under doKillPopup];
        [under removeFromSuperview];
    }
    testPageLabelAndToolTips(view, window, textDocument());
    testDocumentLinkPopups(view, window, doc);
    view.document = doc; [view layoutDocumentView];
    testControlHover(view, window);
    testHoverWhilePinned(view, window);
    testJumps(view, window);
    view.document = doc; view.autoScales = YES; [view layoutDocumentView];
    {
        // A second pane beside the first, as when the window is split.
        NSRect bounds = window.contentView.bounds;
        view.frame = NSMakeRect(0, 0, NSWidth(bounds) / 2, NSHeight(bounds));
        MyPDFKitView *second = [[MyPDFKitView alloc] initWithFrame:NSMakeRect(NSWidth(bounds) / 2, 0, NSWidth(bounds) / 2, NSHeight(bounds))];
        [window.contentView addSubview:second];
        second.document = doc; second.autoScales = YES; [view layoutDocumentView]; [second layoutDocumentView];
        testKeepingPinned(view, second, window);
        testSplitEscape(view, second, window);
        testSplitControlHover(view, second, window);
        [second removeFromSuperview];
        testSplitCopy(window);
        view.frame = bounds; [view layoutDocumentView];
    }
    testPopupSide(view, window);
    testNextPage(view, window);
    show(view, 0);
    for (NSNumber *modifier in @[@0,@(NSEventModifierFlagOption)]) {
        NSEvent *escape = event(window,NSEventTypeKeyDown,modifier.unsignedIntegerValue,@"\033",NSZeroPoint);
        NSEvent *(^normalHandler)(NSEvent *) = handlers.lastObject;
        check(normalHandler(escape) == escape && view.preview, @"ordinary popup leaves Escape for editor and search");
    }
    flags = NSEventModifierFlagOption;
    check(!view.globalLongTerm, @"ordinary hover is not pinned");
    [view killPopup:timeout(view)];
    check(!view.preview && !view.handlingLink && !handlers.count, @"leaving the link removes overlay and monitor");
    show(view, 0);
    [view mouseMoved:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
    check(!view.preview, @"ordinary move away dismisses");
    show(view, NSEventModifierFlagOption);
    flags = 0;
    check(view.globalLongTerm, @"Option at show pins");
    NSInteger oldNumber = view.timerNumber;
    for (NSNumber *inLink in @[@NO,@YES]) {
        view.inLink = inLink.boolValue;
        [view mouseMoved:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
        check(view.globalLongTerm && view.preview, @"pinned popup survives pointer on or off links");
    }
    [view killPopup:timeoutOf(view, oldNumber)]; check(view.preview != nil, @"pin survives timeout and modifier release");
    NSEvent *(^handler)(NSEvent *) = handlers.lastObject;
    NSEvent *foreignEscape = event(otherWindow,NSEventTypeKeyDown,0,@"\033",NSZeroPoint);
    check(handler(foreignEscape) == foreignEscape && view.preview, @"other windows retain Escape");
    for (NSNumber *modifier in @[@(NSEventModifierFlagOption),@(NSEventModifierFlagCommand),@(NSEventModifierFlagControl),@(NSEventModifierFlagShift)]) {
        NSEvent *escape = event(window,NSEventTypeKeyDown,modifier.unsignedIntegerValue,@"\033",NSZeroPoint);
        check(handler(escape) == escape && view.preview, @"modified Escape is not consumed even when pinned");
    }
    NSEvent *ordinaryKey = event(window,NSEventTypeKeyDown,0,@"a",NSZeroPoint);
    check(handler(ordinaryKey) == ordinaryKey, @"ordinary keys pass through");
    check(handler(event(window,NSEventTypeKeyDown,0,@"\033",NSZeroPoint)) == nil, @"Escape consumed in owner window");
    check(!view.preview && !view.globalLongTerm && !handlers.count, @"Escape clears state and monitor");
    show(view, 0);
    [view killPopup:timeoutOf(view, oldNumber)]; check(view.preview != nil, @"old timer cannot dismiss newer popup");
    handler = handlers.lastObject;
    NSEvent *option = event(window,NSEventTypeFlagsChanged,NSEventModifierFlagOption,@"",NSZeroPoint);
    check(handler(option) == option && view.globalLongTerm, @"Option after show pins without consuming modifier");
    handler(event(window,NSEventTypeFlagsChanged,0,@"",NSZeroPoint));
    check(view.globalLongTerm, @"releasing Option leaves pin");
    [view changeLinkPopups]; check(!view.preview && !handlers.count && view.skipLinks, @"disabling popups clears pin");
    [view changeLinkPopups];
    view.handlingLink = 1;
    NSTimer *pending = showTimer(view);
    [view doKillPopup]; [view handleLink:pending];
    check(!view.preview && !view.handlingLink, @"cancelled pending timer cannot recreate popup");
    show(view,NSEventModifierFlagOption);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:otherWindow];
    check(view.preview != nil, @"other window closing has no effect");
    // A closed Preview keeps its pinned popup, so that Command-1 shows it again as it was (#70).
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:window];
    check(view.globalLongTerm && view.preview.superview == view.documentView && handlers.count == 1,
          @"owner close keeps the pinned popup and its monitor");
    [view doKillPopup];
    show(view,0);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:window];
    check(!view.preview && !view.handlingLink && !handlers.count, @"owner close cleans a hovering popup and its monitor");
    show(view,NSEventModifierFlagOption);
    view.document = doc;
    check(!view.preview && !handlers.count, @"PDF reload clears popup and monitor");
    show(view,NSEventModifierFlagOption);
    [view cleanupMarquee:YES];
    check(!view.preview && !view.handlingLink && !view.globalLongTerm && !handlers.count, @"cleanupMarquee clears popup state and monitor");
    flags=0; view.inLink=YES;
    [view mouseMoved:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
    check(view.handlingLink == 1, @"hover resumes after cleanupMarquee");
    [view handleLink:showTimer(view)];
    check(view.preview != nil, @"next hover displays overlay after cleanupMarquee");
    [view doKillPopup];
    show(view,0);
    [view mouseDown:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
    check(!view.preview && !view.handlingLink && !handlers.count, @"click clears an ordinary popup and monitor before annotation handling");
    show(view,NSEventModifierFlagOption);
    cleanupInClick = YES;
    [view mouseDown:event(window,NSEventTypeMouseMoved,0,@"",NSZeroPoint)];
    cleanupInClick = NO;
    check(view.preview && view.preview.superview && view.globalLongTerm && handlers.count == 1,
          @"click outside keeps a pinned popup, also through the marquee cleanup");
    [view cleanupMarquee:YES];
    check(!view.preview && !handlers.count, @"cleanup outside a click still clears a pinned popup");
    show(view,NSEventModifierFlagOption);
    [SUD registerDefaults:@{LinkPopupsKey:@YES}];
    [view initializeDisplay];
    check(!view.preview && !view.handlingLink && !handlers.count, @"initializeDisplay clears popup and monitor");
    // The Settings switch is the default that a newly shown preview starts with.
    check(!view.skipLinks, @"a preview starts with link popups on by default");
    [SUD setBool:NO forKey:LinkPopupsKey]; [view initializeDisplay];
    check(view.skipLinks, @"a preview starts with link popups off when the setting is off");
    [SUD removeObjectForKey:LinkPopupsKey]; [view initializeDisplay];
    view.handlingLink=1; NSTimer *beforeInitialize=showTimer(view);
    [view initializeDisplay];
    view.handlingLink=1; [view handleLink:beforeInitialize];
    check(!view.preview, @"initializeDisplay invalidates pending timer");
    testAdjacentLinks(view, window);
    testPopupStaysOnLink(view, window);
    view.document = doc; view.autoScales = YES; [view layoutDocumentView];
    linkPoint = NSMakePoint(30,730);
    [view doKillPopup];
    show(view,NSEventModifierFlagOption);
    [view removeFromSuperview];
    check(!view.preview && !handlers.count, @"detaching view clears popup");
    [testPasteboard releaseGlobally];
    printf("PASS: %lu popup event/lifecycle checks\n", (unsigned long)checks);
    return 0;
}}
'''.replace('DOCUMENTMETHODS', document_methods).replace('METHODS', methods)
with tempfile.TemporaryDirectory(prefix='texshop-pinned-link-') as directory:
    temporary = Path(directory)
    native = temporary / 'probe.m'
    native.write_text(program)
    preview_file = temporary / 'TSLinkPreviewView.m'
    preview_file.write_text(preview_source)
    exe = temporary / 'probe'
    subprocess.run(['xcrun','clang','-fobjc-arc','-framework','Cocoa','-framework','Quartz','-framework','PDFKit',
                    *include_args(root),'-I'+str(root/'Tests'),str(native),
                    str(root/'Sources/Preview/OverView.m'),str(root/'Tests/PageBoxOutlineStubs.m'),str(preview_file),str(root/'Sources/Preview/TSPreviewScrollerKeeper.m'), str(root/'Sources/Preview/TSAnnotationSharpness.m'),str(root/'Sources/Preview/TSContentWidth.m'),str(root/'Sources/Preview/TSExternalPDFSnapshot.m'),
                    str(root/'Sources/Windows/TSDocumentWindowGlass.m'),'-o',str(exe)],check=True)
    home = temporary/'home'
    (home/'Library/Preferences').mkdir(parents=True)
    # Two empty pages with a PageLabels tree: i, then 157.
    objects = [b'<< /Type /Catalog /Pages 2 0 R /PageLabels << /Nums [0 << /S /r >> 1 << /S /D /St 157 >>] >> >>',
               b'<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
               b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << >> >>',
               b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << >> >>']
    pdf = bytearray(b'%PDF-1.4\n'); offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(pdf)); pdf += b'%d 0 obj\n' % number + body + b'\nendobj\n'
    xref = len(pdf)
    pdf += b'xref\n0 %d\n0000000000 65535 f \n' % (len(objects) + 1) + b''.join(b'%010d 00000 n \n' % o for o in offsets)
    pdf += b'trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n' % (len(objects) + 1, xref)
    (temporary / 'labeled.pdf').write_bytes(bytes(pdf))
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TS_LABELED_PDF=str(temporary / 'labeled.pdf'))
    result = subprocess.run([str(exe)], env=env, capture_output=True, text=True, timeout=90)
    print(result.stdout, end='')
    if args.mutation:
        expected = {'move-dismisses':('pinned popup survives', 'edge of the popup shows a resize cursor', 'leaving the link keeps the pinned popup'), 'stale-timer':('old timer cannot dismiss', 'pinning leaves the pointer over its link without another popup after the timeout'),
                    'other-window':'other windows retain Escape', 'cleanup-state':('cleanupMarquee clears', 'after a failed click, cleanup outside a click dismisses'),
                    'ordinary-escape':('ordinary popup leaves Escape', 'an ordinary popup in the active part leaves Escape'), 'modified-escape':'modified Escape is not consumed',
                    'click-cleanup':'click clears an ordinary popup', 'initialize-cleanup':'initializeDisplay clears popup',
                    'click-kills-pin':('click outside keeps a pinned popup', 'clicking the preview keeps the popup'),
                    'cleanup-in-click-kills-pin':('click outside keeps a pinned popup', 'clicking the preview keeps the popup'),
                    'cursor-not-restored':"leaving the popup shows the tool's cursor", 'hand-selects':'with the hand tool the whole popup moves',
                    'no-selection':'dragging over text selects it', 'move-confined':'moved popup keeps only a small part',
                    'copy-ignores-popup':'Copy copies the popup selection',
                    'toggle-keeps-popup':'switching link popups off closes a pinned popup',
                    'link-popups-per-view':('a pane added by splitting matches', 'the first PDF uses the value from when the document was opened'),
                    'reads-settings-again':'the first PDF uses the value from when the document was opened',
                    'tool-change-kills-pin':'changing the tool keeps a pinned popup', 'flag-not-restored':'after a failed click',
                    'click-keeps-focus':'clicking the popup makes its preview the active view', 'click-keeps-selection':'a click away from text clears',
                    'no-page-label':'page label is drawn in the lower right corner', 'label-in-page-points':'page label stays the size it has on screen',
                    'tooltip-kept':'internal link gets no PDFKit tool tip', 'tooltip-trusts-data':'user data that is not the link',
                    'label-from-index':'popup shows the label of the linked page',
                    'label-ignores-setting':'with the page number switched off, the popup has no page label', 'tooltip-always-hidden':'tool tip stays when link popups are off',
                    'unpinned-interactive':'hovering popup leaves the mouse', 'pinned-transparent':'pinned popup takes clicks',
                    'scroll-chains':'scrolling the popup leaves the preview', 'scroll-moves-frame':'scrolling leaves the popup in place', 'option-not-forwarded':'Option while shown makes',
                    'kill-leaves-view':'closing removes the popup view', 'cursor-overridden':'shows an open hand',
                    'resize-scales':'resizing keeps the text size',
                    'magnifier-kills-pin':'a click with the magnifying glass keeps a pinned popup',
                    'switch-kills-pin':('another window becoming main keeps a pinned popup', 'zoom keeps the pinned popup', 'in Single Page display a page number brings the pinned popup into view on the page shown'),
                    'keep-marquee':'another window becoming main still removes the marquee',
                    'contains-unpinned':'an ordinary popup is not moved',
                    'contains-hidden-part':'the hidden part of a pinned popup is not taken for a click',
                    'detach-keeps-state':'the pane that gives up its popup is left without one',
                    'attach-keeps-old-tool':'the moved popup follows the tool of its new pane',
                    'attach-replaces-pin':'a pane keeps its own pinned popup',
                    'not-kept-in-view':('a pinned popup outside the pane comes back into view', 'after zoom the pinned popup is in view'),
                    'drag-cursor-stays':'releasing the edge over the toolbar shows the arrow',
                    'hidden-part-cursor':'releasing a moved popup over the toolbar shows the arrow',
                    'no-exit-tracking':'the popup watches the pointer leave it',
                    'exit-ignored':'leaving the popup straight onto the toolbar shows the arrow',
                    'outside-always-arrow':"releasing a drag in the preview outside the popup shows the tool's cursor",
                    'visible-beyond-bounds':'releasing the edge over the toolbar shows the arrow',
                    'popup-under-toolbar':'the popup of a link stays away once the pointer has gone on to the toolbar',
                    'outside-on-toolbar-tool-cursor':('releasing the edge over the toolbar shows the arrow', 'leaving the popup straight onto the toolbar shows the arrow'),
                    'under-toolbar-counts-as-seen':('the top edge stops below the toolbar', 'the hidden part of the popup shows no cursor of its own'),
                    'escape-ignores-active-part':'Escape dismisses the pinned popup of the active part',
                    'escape-falls-to-other-part':'with none in the active part, Escape leaves the pinned popup of the other part',
                    'escape-closes-hover':'Escape dismisses the pinned popup and leaves the one shown by hovering',
                    'pinned-blocks-hover':('while a popup is pinned, hovering over a link starts its popup', 'leaving the link keeps the pinned popup'),
                    'pin-keeps-old':'pinning another popup replaces the one pinned before',
                    'over-pin-keeps-hover':'moving onto the pinned popup dismisses the popup shown by hovering',
                    'pin-times-out':'pinning leaves the pointer over its link without another popup after the timeout',
                    'link-closes-pin':'following an internal link keeps the pinned popup at its place on its page',
                    'outline-closes-pin':'the outline keeps the pinned popup at its place on its page',
                    'empty-outline-kills-pin':'an outline item without a target keeps the pinned popup',
                    'back-closes-pin':('Back keeps the pinned popup at its place on its page', 'in Single Page display Back to its page after turning a page brings the pinned popup back to its place'),
                    'forward-closes-pin':('Forward keeps the pinned popup at its place on its page', 'Forward comes back to the pinned popup at its place on its page'),
                    'stuck-back-kills-pin':('Forward with nowhere to go keeps the pinned popup', 'Forward comes back to the pinned popup at its place on its page'),
                    'stuck-single-page-kills-pin':('Forward with nowhere to go keeps the pinned popup', 'Back with nowhere to go keeps the pinned popup', 'in Single Page display Back to its page after turning a page brings the pinned popup back to its place'),
                    'page-number-closes-pin':'a page number keeps the pinned popup at its place on its page',
                    'last-page-closes-pin':'going to the last page keeps the pinned popup at its place on its page',
                    'sync-closes-pin':'a sync from the source keeps the pinned popup at its place on its page',
                    'single-page-first-kills-pin':'in Single Page display going to the first page keeps the pinned popup',
                    'away-forgets-place':'in Single Page display the pinned popup goes back to its place when its page is shown again',
                    'replaced-pin-moved':'the move of a replaced popup leaves the new one where it was pinned',
                    'repin-not-taken':('a popup pinned while a move back is to finish is brought into view on the page shown', 'a popup pinned while a move back is to finish goes back to its own place'),
                    'page-turn-forgets-place':('in Single Page display a page number back to its page after turning a page brings the pinned popup back to its place', 'in Single Page display Back to its page after turning a page brings the pinned popup back to its place'),
                    'page-turn-stays-away':('in Single Page display turning pages back to its page brings the pinned popup back to its place', 'a page number keeps the pinned popup at its place on its page', 'the outline keeps the pinned popup at its place on its page'),
                    'move-not-restored':('in Single Page display a page number brings the pinned popup into view on the page shown',),
                    'zoom-kills-pin':'zoom keeps the pinned popup',
                    'zoom-moves-into-view':('zoom leaves the pinned popup at its place on its page', 'zoom leaves a pinned popup out of view at its place on its page'),
                    'next-page-kills-pin':('the next page keeps the pinned popup', 'in Single Page display turning to a smaller page brings the pinned popup into view'),
                    'popup-side-fitted':('in the continuous displays the popup stays below the link, or above it with Shift', 'Shift puts the popup above the link'),
                    'popup-side-always-kept':'in Single Page and Double Page display a popup that does not fit moves to the other side',
                    'no-next-page':'in the continuous displays the popup goes on with the next page',
                    'selection-first-page':('the text of the next page shows an I-beam', 'text can be selected across the two pages'),
                    'control-ignored-when-off':('with link popups off, hovering with Control starts a popup', 'with link popups off, Control leaves out the tool tip'),
                    'control-ignored-when-on':('with link popups on, hovering with Control starts no popup', 'with link popups on, Control lets the tool tip through'),
                    'command-still-shows':('with link popups off, hovering with Command alone starts no popup', 'with link popups off, Command alone keeps the tool tip'),
                    'control-popup-stays':'leaving the link dismisses a popup shown with Control',
                    'timer-ignores-release':('with link popups on, pressing Control before the popup appears keeps it away', 'releasing Control before the popup appears shows none'),
                    'tooltip-ignores-control':'with link popups off, Control leaves out the tool tip',
                    'tooltip-back-under-popup':'a popup shown with Control keeps the tool tip away',
                    'copy-at-window-place':'split copy: the same place on the same page',
                    'copy-kept-in-view':'split copy: the same place on the same page',
                    'close-kills-pin':'owner close keeps the pinned popup', 'close-keeps-hover':'owner close cleans a hovering popup',
                    'next-link-keeps-popup':'next link: going on to the link below closes the popup of the link above',
                    'next-link-no-wait':'next link: going on to the link below starts the wait for its popup',
                    'next-link-ignores-control':'next link: with link popups off, the next link without Control closes the popup and shows none',
                    'broken-link-switches':'next link: the next line of a link broken over lines keeps its popup',
                    'same-place-other-page':'next link: going on to the link below closes the popup of the link above',
                    'gap-closes':'next link: the gap between the lines of a broken link keeps its popup',
                    'gap-any-link':'next link: the gap to a link going elsewhere closes the popup',
                    'gap-any-height':('next link: a gap wider than leading closes the popup', 'next link: the gap to a link going elsewhere closes the popup'),
                    'gap-any-width':'next link: beside the lines of a broken link the popup closes',
                    'popup-times-out':'resting pointer: the popup stays after more than four seconds',
                    'popup-outlives-link':('the popup shown by hovering goes off its link', 'leaving the link removes overlay', 'a popup shown with Control goes off its link', 'resting pointer: the popup goes when the pointer is off the link'),
                    'popup-under-other-window':'resting pointer: the popup goes when another window covers the link',
                    'popup-beyond-view':'resting pointer: the popup goes when the pointer is outside the view',
                    'same-target-far-away':'resting pointer: a link to the same place further down',
                    'same-target-same-line':'resting pointer: a link to the same place on the same line',
                    'same-line-other-page':'resting pointer: a link to the same place on another page',
                    'pieces-of-a-line':'resting pointer: the next piece of a link on its line',
                    'only-next-line':'resting pointer: the third line',
                    'timer-once':'resting pointer: the popup goes when the pointer is off the link'}[args.mutation]
        if isinstance(expected, str): expected = (expected,)
        assert result.returncode == 1 and any(message in result.stderr for message in expected), result.stderr
        print('PASS: detected mutation ' + args.mutation)
    else:
        if result.returncode: print(result.stderr)
        result.check_returncode()
