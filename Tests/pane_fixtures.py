"""Build isolated bundles from shared settings nibs and their real translations."""
from pathlib import Path
import contextlib, plistlib, shutil, subprocess
from source_tree import source_file

NAMES = ('Source','Editor','Preview','Console','Typesetting','Engines','MiscOne','MiscTwo','Themes')

def sources(root, names=NAMES):
    return [source_file(root, ('TSPref'+n+'Controller.m')) for n in (*names,'Pane')] + [root/'Sources/Settings/TSPrefPaneLayout.m']

# The key binding list that Settings › Keyboard embeds, the list of dropped files that Settings › Editor embeds, and
# what they use.
def key_binding_sources(root):
    return [root/'Sources/Settings/TSKeyBindingsController.m', root/'Sources/Settings/TSDroppedFileListController.m', root/'Sources/Editor/TSDroppedFileInsertions.m', root/'Sources/App/GlobalData.m', root/'Sources/Editor/TSMarkMenu.m', root/'Sources/Utilities/TSHelpAnchor.m', root/'Sources/Editor/TSPlaceholderToken.m', *latexpanel_sources(root)]

# Settings › LaTeX Panel and the store, catalog and layout it shares with the panel; its sheet of icons, and its test
# document with what it inserts by (the source's look comes with theme_preview_sources).
def latexpanel_sources(root):
    return [root/'Sources/Settings/TSLaTeXPanelPaneController.m', root/'Sources/Settings/TSLaTeXPanelButtonGrid.m', root/'Sources/Settings/TSLaTeXPanelIconPicker.m',
            *(root/'Sources/Panels'/(n+'.m') for n in ['TSLaTeXPanelStore','TSLaTeXPanelCatalog','TSLaTeXPanelButton','TSLaTeXPanelPage','TSLaTeXPanelLayout']),
            root/'Sources/Editor/TSTestDocumentView.m', *(root/'Sources/Utilities'/n for n in ['TSSpecialInsertion.m','NSMutableString-Extras.m','NSText-Extras.m'])]

@contextlib.contextmanager
def forgotten_icons(folder):
    """Launch Services remembers an application whose icon was drawn; forget those below the folder before it is removed."""
    try:
        yield
    finally:
        applications=[str(p) for p in Path(folder).rglob('*.app') if not p.is_symlink()]
        if applications:subprocess.run(['/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister','-u',*applications],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)

def bundles(root, temp, names=NAMES, product=None, dock=False):
    compiled=temp/'compiled';compiled.mkdir()
    for name in names:
        target=compiled/('Settings'+name+'.nib')
        if product:
            src=product/'Contents/Resources/Base.lproj'/target.name
            if src.is_dir():shutil.copytree(src,target)
            else:shutil.copy2(src,target)
        else:
            subprocess.run(['xcrun','ibtool','--compile',str(target),str(root/'Resources/Interfaces/Base.lproj'/('Settings'+name+'.xib'))],check=True)
    # The colors of the current Dock icon are compiled when TeXShop is built.
    if dock:
        colors=product/'Contents/Resources/DockIconColors' if product else temp/'DockIconColors'
        if not product:subprocess.run([str(root/'Scripts/build-dock-icon-colors.sh'),str(root/'Artwork/DockIconColors'),str(colors),'14.6','org.texshop.tests.panes'],check=True)
    result=[]
    for loc in sorted((root/'Resources/Interfaces').glob('*.lproj')):
        if not (loc/'SettingsCategories.strings').exists():continue
        language=loc.stem;bundle=temp/(language+'.bundle');resources=bundle/'Contents/Resources';resources.mkdir(parents=True)
        shutil.copytree(compiled,resources/'Base.lproj')
        (bundle/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.texshop.tests.panes','CFBundlePackageType':'BNDL','CFBundleDevelopmentRegion':language if language!='Base' else 'en','CFBundleLocalizations':[language if language!='Base' else 'en']}))
        destination=resources/loc.name;destination.mkdir(exist_ok=True)
        for name in [*('Settings'+n for n in names),'SettingsCategories','SettingsDock']:
            src=(product/'Contents/Resources'/loc.name if product else loc)/(name+'.strings')
            if src.exists():shutil.copy2(src,destination/src.name)
        localization = 'en.lproj' if language == 'Base' else loc.name
        localized = resources/localization; localized.mkdir(exist_ok=True)
        original = (product/'Contents/Resources'/localization if product else root/'Resources/Interfaces'/localization)/'Localizable.strings'
        if original.exists():shutil.copy2(original,localized/original.name)
        # The catalog of the LaTeX Panel's buttons, where TeXShop has it (TSLaTeXPanelCatalog sharedCatalog).
        catalog=(product/'Contents/Resources/LaTeXPanel' if product else root/'Resources/LaTeXPanel')/'DefaultButtons.plist'
        (resources/'LaTeXPanel').mkdir(exist_ok=True);shutil.copy2(catalog,resources/'LaTeXPanel'/catalog.name)
        if dock:
            artwork=product/'Contents/Resources/DockIcons' if product else root/'Resources/DockIcons'
            (resources/'DockIcons').symlink_to(artwork,target_is_directory=True)
            (resources/'DockIconColors').symlink_to(colors,target_is_directory=True)
        result.append(bundle)
    assert len(result)==12
    return result
