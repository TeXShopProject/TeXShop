#!/usr/bin/env python3
"""Exercise the production search window without opening it or writing defaults."""
from pathlib import Path
import argparse, subprocess, tempfile
from source_tree import include_args, source_file, theme_preview_sources
parser=argparse.ArgumentParser();parser.add_argument("--mutations",action="store_true");args=parser.parse_args()
r=Path(__file__).resolve().parents[1]
expected_failures={'back-clears-query': 'Back navigates while keeping search active', 'search-enables-forward': 'Search cannot enable unavailable forward navigation', 'clear-rewinds-category': 'Clearing search stays in the current pane and does not require a navigation commit', 'category-results': 'Two settings in one category produce separate results', 'highlight-first-result': 'A second result in the same pane changes the target without duplicating category history', 'search-does-not-persist': 'Search navigation persists its current category', 'category-scroll-top':'Category doorway scrolls to pane top without item highlights'}
with tempfile.TemporaryDirectory(prefix='texshop-search-navigation-') as directory:
    p=Path(directory)
    subprocess.run(['xcrun','ibtool','--compile',str(p/'SettingsWindow.nib'),str(r/'Resources/Interfaces/Base.lproj/SettingsWindow.xib')],check=True)
    sources=sorted((r/'Sources').rglob('TSSettings*.m'))+[r/'Sources/Settings/TSThemeFileStore.m',r/'Sources/Windows/TSListBottomBar.m',r/'Sources/Settings/TSPrefPaneLayout.m',r/'Sources/App/globals.m',*theme_preview_sources(r,color_support_stub=True)]
    compile_command=['xcrun','clang','-fobjc-arc','-Wall','-Wextra','-Wno-unused-parameter','-Werror','-mmacosx-version-min=14.6',*include_args(r),'-I',str(r/'Tests'),'-framework','Cocoa',str(r/'Tests/SettingsSearchNavigation.m'),*map(str,sources),'-o',str(p/'probe')]
    subprocess.run(compile_command,check=True)
    subprocess.run([str(p/'probe'),str(p/'SettingsWindow.nib')],check=True,timeout=60)
    if args.mutations:
        mutations=[
            ('category-scroll-top','TSSettingsWindowController.m','[root scrollRectToVisible:NSMakeRect(0, top, 1, 1)];','(void)top;'),
            ('back-clears-query','TSSettingsWindowController.m','    [self.history goBack]; [self displayCurrentCategory];','    if (self.searchQuery.length) { [self setSettingsSearchQuery:@""]; return; } [self.history goBack]; [self displayCurrentCategory];'),
            ('search-enables-forward','TSSettingsWindowController.m','setEnabled:self.history.forwardIdentifier != nil','setEnabled:self.searchQuery.length || self.history.forwardIdentifier != nil'),
            ('clear-rewinds-category','TSSettingsWindowController.m','    if (!effective.length) {','    if (!effective.length) { [self.history goBack]; [self displayCurrentCategory];'),
            ('category-results','TSSettingsSearch.m',' : (visualRows[entry.targetIdentifier] ?: entry.targetIdentifier);', ' : (visualRows[entry.targetIdentifier] ? category : category);'),
            ('highlight-first-result','TSSettingsWindowController.m','self.selectedSearchResult : nil;', 'self.searchResults.firstObject : nil;'),
            ('search-does-not-persist','TSSettingsWindowController.m','    [self.stateStore saveSelectedCategory:identifier];','    if (!self.searchQuery.length) [self.stateStore saveSelectedCategory:identifier];'),
        ]
        for name,filename,old,new in mutations:
            original=source_file(r, filename);text=original.read_text()
            assert text.count(old)==1,(name,text.count(old))
            changed=p/filename;changed.write_text(text.replace(old,new))
            command=[str(changed) if arg==str(original) else arg for arg in compile_command]
            subprocess.run(command,check=True)
            result=subprocess.run([str(p/'probe'),str(p/'SettingsWindow.nib')],capture_output=True,text=True,timeout=60)
            assert result.returncode and 'FAIL: '+expected_failures[name] in result.stderr,(name,result.returncode,result.stderr)
            print('DETECTED',name,result.stderr.strip(),flush=True)
        subprocess.run(compile_command,check=True)
        subprocess.run([str(p/'probe'),str(p/'SettingsWindow.nib')],check=True,timeout=60)
