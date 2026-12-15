#!/usr/bin/env python3
# Terada: Verify preserved connections, removal of WebKit internals, and tab content bounds.
from pathlib import Path
import subprocess, sys, xml.etree.ElementTree as ET
root=Path(__file__).resolve().parents[1]
bundle=Path(sys.argv[1]) if len(sys.argv)>1 else None
ORIGINAL_SOURCES='db040b9'  # Initial import of the original TeXShop 5.58 sources
# Connections of the 5.58 document window that were wrong and have been corrected
# (#42 and the localized nib audit, run-localized-nibs.py). Each entry names the exact
# connection removed and added; every other connection must stay as in 5.58.
def outlet(prop,dest,ident):return ('outlet',(('destination',dest),('id',ident),('property',prop)))
def action(sel,ident,target='-2'):return ('action',(('id',ident),('selector',sel),('target',target)))
CORRECTED={
    # #42: the editor outlet pointed to the text annotation panel, whose outlet was missing.
    # (The text annotation panel itself left the nib in 6.00; see PANELS.)
    'ro.lproj':([outlet('textView','RAn-kp-SNH','Jbj-v1-ByF')],
                [outlet('textView','21','Jbj-v1-ByF')]),
    # Previous pointed to the log window's content view.
    'es.lproj':([outlet('previousButton','1606','qdu-yl-BAe')],
                [outlet('previousButton','393','qdu-yl-BAe')]),
    # (The text annotation choices, which lacked the strikeout button, left the nib in 6.00; see PANELS.)
    'fr.lproj':([],[outlet('tLog','LqC-fO-238','VgR-V5-IfL')]),
    'ko.lproj':([action('lockDocument:','NLs-gZ-1iV')],[action('gotoURL:','NLs-gZ-1iV')]),
    'pt-PT.lproj':([action('convertTiff:','yKe-Uz-9qP')],
                   [action('doTag:','yKe-Uz-9qP'),outlet('showFullPathButton','3921','Bcb-fn-oGM'),outlet('slabels','OUv-dr-rDM','bJm-TP-SIA')]),
    # The split window's AutoComplete button was added with its connections (and the Color Index button,
    # which left the nib in 6.00; see INDEX_COLOR).
    'zh_CN.lproj':([action('lockDocument:','LJq-e2-BPE')],
                   [action('gotoURL:','LJq-e2-BPE'),outlet('autoCompleteSplitButton','oCL-rZ-3aW','2wM-qZ-cUD'),
                    action('changeAutoComplete:','9Wv-gf-ygw')]),
}
# The former Statistics panel left the document nib in 6.00 (Text Statistics is a popover of the
# status bar): its outlets and its button's action are no longer there in any language.
STATISTICS=('statisticsPanel','statisticsForm','statisticsWords','statisticsLines','statisticsCharacters')
# The Color Index check boxes of the two toolbars left the document nib in 6.00 (index highlighting is
# Source > Highlight Index Entries): their outlets and their action are gone in every language.
INDEX_COLOR=('indexColorBox','indexColorSplitBox')
# The Annotation Panel and the Text panel left the document nib in 6.00 (Issue #49: the annotation
# toolbar and its text popover are made in code): their outlets and every connection inside them
# are gone in every language. Nothing else may change.
PANELS=('annotationChoices','EditModeCheckBox','SaveAllCheckBox','stringWindow','stringWindowTextView','stringLeft','stringCenter','stringRight')
PANEL_WINDOWS=('annotationChoices','stringWindow')
# Objects that nothing shows left the document nib in 6.01: the second Save accessory (its view,
# pop-ups and label, whose file type pop-up sent setSaveExtension:), and controls that sat in no
# window and had no outlet: a search field in every language and, in Base, a URL field, a Typeset
# button and a mouse mode matrix. Their connections are gone; every other connection stays.
OLD_SAVE=('openSaveViewHS','openSaveBoxHS','saveFormatLabel','saveFormatMenu')
SPARE={'Base.lproj':('8W3-p7-SAX','AKU-ek-32B','TRp-Nk-bcA','gvx-Yv-xuc'),'de.lproj':('fbR-gs-4iW',),
       'es.lproj':('Dpx-kQ-hU1',),'fr.lproj':('aXi-1q-bwt',),'it.lproj':('K1G-aK-qiF',),'ja.lproj':('Yrn-Mf-JaW',),
       'ko.lproj':('u0R-h5-Vbf',),'nl.lproj':('nuh-yz-rqT',),'pt-PT.lproj':('TWC-qQ-X89',),'pt.lproj':('P2x-Nd-GWq',),
       'ro.lproj':('2Ds-vd-cPV',),'zh_CN.lproj':('XZq-aB-iP1',)}
# The window of Fullscreen (Old Method) left the document nib in 6.00 with the menu item: the outlets to it
# and its PDF view, and its own outlet to the document, are gone in every language.
FULLSCREEN=('fullscreenWindow','fullscreenPDFView')
FULLSCREEN_WINDOWS=('fullscreenWindow',)
# The arrows of the Scale view of the image window (the PDFView window of JPEG, TIFF and PNG files)
# had no action in 5.58: they did nothing. In 6.00 they send doStepper: to the view whose field they
# sit next to, in every language.
def image_scale_arrows(r):
    """The doStepper: action of the arrows of the image window's Scale view, and the target of its field."""
    ids={e.get('id'):e for e in r.iter() if e.get('id')}
    for o in r.iter('outlet'):
        if o.get('property')=='magnificationOutlet' and o.get('destination') in ids:
            box=ids[o.get('destination')]
            arrows=[a for st in box.iter('stepper') for a in st.iter('action')]
            field=[a.get('target') for tf in box.iter('textField') for a in tf.iter('action') if a.get('selector')=='changeScale:']
            return arrows, field
    return [], []
def inside_panels(r):
    """The connection elements inside the two panel windows and the old full screen window of a nib
    (none once they are gone)."""
    ids={e.get('id'):e for e in r.iter() if e.get('id')}
    inside=set()
    for o in r.iter('outlet'):
        if o.get('property') in PANEL_WINDOWS+FULLSCREEN_WINDOWS and o.get('destination') in ids:
            for e in ids[o.get('destination')].iter():
                if e.tag in ('outlet','action'): inside.add(id(e))
    return inside
for kind in ('TSDocument',):
    for path in sorted((root/'Resources/Interfaces').glob(f'*/{kind}.nib/designable.nib')):
        relative=path.relative_to(root)
        current=ET.parse(path).getroot()
        language=path.parent.parent.name
        def connections(r):
            result=[]
            panel_connections=inside_panels(r) if kind=='TSDocument' else set()
            if kind=='TSDocument': panel_connections|={id(a) for a in image_scale_arrows(r)[0]}
            for e in r.findall('.//connections/*'):
                attrs=dict(e.attrib)
                if kind=='TSDocument' and (id(e) in panel_connections or attrs.get('property') in PANELS+FULLSCREEN): continue
                if kind=='TSDocument' and (attrs.get('property') in STATISTICS or attrs.get('selector')=='updateStatistics:' or e.tag=='accessibilityConnection'): continue
                if kind=='TSDocument' and (attrs.get('property') in INDEX_COLOR or attrs.get('selector')=='showIndexColor:'): continue
                if kind=='TSDocument' and (attrs.get('property') in OLD_SAVE or attrs.get('selector')=='setSaveExtension:' or attrs.get('id') in SPARE[language]): continue
                if kind=='TSDocument' and attrs.get('property')=='htmlView': attrs['property']='htmlViewContainer'
                result.append((e.tag,tuple(sorted(attrs.items()))))
            return sorted(result)
        if kind=='TSDocument':
            # The document window keeps the connections of the original 5.58 sources.
            original=ET.fromstring(subprocess.check_output(['git','show',f'{ORIGINAL_SOURCES}:{relative}'],cwd=root))
            expected=connections(original)
            removed,added=CORRECTED.get(path.parent.parent.name,([],[]))
            for item in removed:
                assert item in expected,(path,'corrected connection is not in 5.58',item)
                expected.remove(item)
            assert not set(added)&set(expected),(path,'added connection was already in 5.58')
            expected=sorted(expected+added)
            assert expected==connections(current),path
            arrows,field=image_scale_arrows(current)
            assert [a.get('selector') for a in arrows]==['doStepper:'] and field and arrows[0].get('target')==field[0],(path,'image window Scale arrows')
            assert not [e for e in current.iter('outlet') if e.get('property') in STATISTICS],path
            assert not [e for e in current.iter('outlet') if e.get('property') in PANELS],path
            assert not [e for e in current.iter('outlet') if e.get('property') in INDEX_COLOR],path
            assert not [e for e in current.iter('outlet') if e.get('property') in FULLSCREEN],path
            assert not [e for e in current.iter('outlet') if e.get('property') in OLD_SAVE],path
            assert not [e for e in current.iter('action') if e.get('selector')=='setSaveExtension:' or e.get('id') in SPARE[language]],path
            assert not [w for w in current.iter('window') if w.get('customClass')=='TSFullscreenWindow'],path
            assert not [e for e in current.iter('action') if e.get('selector')=='showIndexColor:'],path
            assert not [w for w in current.iter('window') if w.get('identifier')=='TextPanel'],path
            assert not [e for e in current.iter('action') if e.get('selector')=='updateStatistics:'],path
            assert current.find('.//form') is None,path
            outlet=current.find('.//outlet[@property="htmlViewContainer"]')
            assert outlet is not None,path
            assert current.find(f'.//customView[@id="{outlet.get("destination")}"]') is not None,path
            assert current.find('.//wkWebView') is None,path
            binaries=list(path.parent.glob('keyedobjects*.nib'))
            if bundle:
                bn=bundle/'Contents/Resources'/path.parent.parent.name/f'{kind}.nib'
                if not bn.exists() and path.parent.parent.name=='Base.lproj': bn=bundle/'Contents/Resources/en.lproj'/f'{kind}.nib'
                assert bn.exists(),bn
                binaries+=list(bn.glob('keyedobjects*.nib')) if bn.is_dir() else [bn]
            for binary in binaries:
                data=binary.read_bytes()
                assert b'WKColorExtensionView' not in data and b'WKWebView' not in data,binary
                assert b'htmlViewContainer' in data,binary
        else:
            for view in current.findall('.//tabViewItem/view'):
                frame=view.find('rect');w=float(frame.get('width'));h=float(frame.get('height'))
                tops=[]
                for child in view.findall('./subviews/*'):
                    f=child.find('rect')
                    if f is None:continue
                    x,y,cw,ch=(float(f.get(k,'0')) for k in ('x','y','width','height'))
                    assert x>=0 and y>=0 and x+cw<=w+.01 and y+ch<=h+.01,(path,child.get('id'),f.attrib,w,h)
                    tops.append(y+ch)
                assert abs(h-max(tops)-12)<.01,(path,view.get('id'))
            assert not any('name' in f.attrib for f in current.findall('.//font')),path
        print(path.parent.parent.name,kind,'OK')

subprocess.run([sys.executable,str(root/"Tests/run-settings-panes.py"),*(["--app",str(bundle)] if bundle else [])],check=True)
