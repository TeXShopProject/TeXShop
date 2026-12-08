"""Locate files in the Sources tree, which is split into subdirectories."""
from pathlib import Path


def source_dirs(root):
    base = Path(root) / 'Sources'
    return [base, *sorted(p for p in base.rglob('*') if p.is_dir())]


def include_args(root):
    return [arg for d in source_dirs(root) for arg in ('-I', str(d))]


def source_file(root, name):
    matches = sorted((Path(root) / 'Sources').rglob(str(name)))
    if len(matches) != 1:
        raise FileNotFoundError('Sources/**/%s: %d matches' % (name, len(matches)))
    return matches[0]


def git_show(root, rev, path):
    """Show a source file at an older revision, where Sources/ may still be flat."""
    import subprocess
    try:
        return subprocess.check_output(['git', 'show', '%s:%s' % (rev, path)], cwd=root, text=True,
                                       stderr=subprocess.DEVNULL)
    except subprocess.CalledProcessError:
        if not str(path).startswith('Sources/'):
            raise
        flat = 'Sources/' + Path(path).name
        return subprocess.check_output(['git', 'show', '%s:%s' % (rev, flat)], cwd=root, text=True)


def advanced_find_syntax_sources(root):
    """What the Advanced Find panel's files need from outside Sources/Find: the shared syntax coloring (Sources/Syntax),
    the highlighter, the color scheme and the TeX scanner of the fields with "Regular expression" off, with a stand-in
    for the application's TSColorSupport, which the color scheme looks themes up with, and the bar under a list
    (Sources/Windows/TSListBottomBar.m), which the Multiple Replace window shares with the macro editor."""
    root = Path(root)
    return [root / 'Sources/Syntax' / name for name in ('TSSyntaxScanner.m', 'TSSyntaxHighlighter.m', 'TSSyntaxColorScheme.m', 'TSSyntaxTeXOptions.m',
                                                         'TSSyntaxTeXScanner.m', 'TSSyntaxXMLScanning.m')] + \
        [root / 'Tests/TSColorSupportStub.m', root / 'Sources/Windows/TSListBottomBar.m']


def theme_preview_sources(root, color_support_stub=False):
    """What the Quick Look of a theme in Settings (Sources/Settings/TSSettingsThemePreview.m, which the theme list
    TSSettingsThemeList.m shows) needs from outside Sources/Settings: how the source shows a theme
    (Sources/Find/TSAdvancedFindFieldStyle.m), the source's layout manager, which draws the marker of the tab in the
    sample (Sources/Editor/TSLayoutManager.m, and the highlights of the Advanced Find panel it draws,
    Sources/Find/TSAdvancedFindHighlights.m), and the shared syntax coloring (Sources/Syntax). With color_support_stub,
    also the stand-in for the application's TSColorSupport, for a test that does not compile the application's."""
    root = Path(root)
    return [root / 'Sources/Find/TSAdvancedFindFieldStyle.m', root / 'Sources/Editor/TSLayoutManager.m', root / 'Sources/Find/TSAdvancedFindHighlights.m'] + \
        [root / 'Sources/Syntax' / name for name in ('TSSyntaxScanner.m', 'TSSyntaxHighlighter.m', 'TSSyntaxColorScheme.m', 'TSSyntaxTeXOptions.m',
                                                     'TSSyntaxTeXScanner.m', 'TSSyntaxXMLScanning.m')] + \
        ([root / 'Tests/TSColorSupportStub.m'] if color_support_stub else [])


def factory_default(root, key):
    """The value of key in Resources/Defaults/FactoryDefaults.plist, which TSAppDelegate registers at launch, as the
    Objective-C literal of the value it has there (a string such as @"YES", or a number)."""
    import plistlib
    value = plistlib.loads((Path(root) / 'Resources/Defaults/FactoryDefaults.plist').read_bytes())[key]
    if isinstance(value, bool):
        return '@YES' if value else '@NO'
    if isinstance(value, (int, float)):
        return '@(%r)' % value
    return '@"%s"' % value
