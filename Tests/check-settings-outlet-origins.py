#!/usr/bin/env python3
"""The outlets of the Settings panes keep the objects of the settings window that the Settings
window of 6.00 replaced, read from git: each one exactly once, with the same id."""
from pathlib import Path
import subprocess, xml.etree.ElementTree as ET
root=Path(__file__).resolve().parents[1]
PREFERENCES='Resources/Interfaces/Base.lproj/Preferences.nib/designable.nib'
# The settings window before 6.00 is read from the commit before the one that removed it, found by
# path so that TetsuTeXShop, which has its own commits, finds its own.
removed=subprocess.check_output(['git','rev-list','-1','HEAD','--',PREFERENCES],cwd=root,text=True).strip()
LAST_PREFERENCES=f'{removed}^'
# Each outlet of the Settings panes that the old settings window had goes to the same object
# of the same id, exactly once. (run-settings-panes.py verifies the typed objects and forwarding
# through each pane controller.)
base=ET.ElementTree(ET.fromstring(subprocess.check_output(['git','show',f'{LAST_PREFERENCES}:{PREFERENCES}'],cwd=root)))
old={o.get('property'):o.get('destination') for o in base.findall(".//customObject[@id='-2']/connections/outlet")}
# Outlets added after the migration have no legacy counterpart.
added={'EditorHighlightZenkakuSymbolColorWell','EditorHighlightZenkakuSymbolBackgroundColorWell','linkPopupsButton','scrollPageTurnButton','arrowKeysPageButton','findPanelFloatsButton','highlightFullwidthSymbolsButton','fullScreenKeepsDisplayButton','linkPopupPageLabelButton','indexColorStartButton','SourceInsertionPointSystemColorButton','SourceSelectionColorWell','SourceSelectionSystemColorButton','findHistoryLimitPopup','documentFontDefaultButton'}
new={}
for p in [x for x in (root/'Resources/Interfaces/Base.lproj').glob('Settings*.xib') if x.name != 'SettingsWindow.xib']:
 tree=ET.parse(p)
 for outlet in tree.findall(".//customObject[@id='-2']/connections/outlet"):
  name=outlet.get('property')
  if name=='view' or name in added:continue
  original=name if name in old else '_'+name
  assert original in old and old[original]==outlet.get('destination'),(p,name)
  assert original not in new,(p,name)
  new[original]=p.name
missing=set(old)-set(new)
# _scrollButton ("Do not scroll" with page buttons), _distillerMatrix and _antialiasButton were removed.
# _engineTextField and _alternateEngineTextField gave way to menus built in code; _savePSButton
# (Save PostScript File), _useTransparencyButton (-dALLOWPSTRANSPARENCY) and _saveRelatedButton
# (Save related files) were removed. EditingStyle (the menu of the theme to edit), stylePanel and styleTitle (the
# theme name sheet) gave way to the list of themes in Settings › Themes. _syntaxColorButton (Syntax Coloring of
# Editor) left Settings when it became the hidden setting SyntaxColoringEnabled. _openEmptyButton (Open Empty Document)
# gave way to the When Nothing Else Is Open menu built in code.
assert missing <= {'_prefsWindow','_tabView','_samplePanel','_fontTextView','_scrollButton','_distillerMatrix','_antialiasButton','_engineTextField','_alternateEngineTextField','_savePSButton','_useTransparencyButton','_saveRelatedButton','EditingStyle','stylePanel','styleTitle','_syntaxColorButton','_openEmptyButton'},missing
# 162 until Syntax Coloring left Settings, 161 until Open Empty Document became a menu built in code.
assert len(new)==160
print(f'PASS: {len(new)} used outlets each migrate exactly once into shared panes')
