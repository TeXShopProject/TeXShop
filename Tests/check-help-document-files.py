#!/usr/bin/env python3
"""The documents that the Help menu opens are in Base.lproj, the copy that every language without
its own one uses, and the project puts them into the application."""
import json, re, subprocess, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
source = (root / 'Sources/App/HelpDocuments.m').read_text(encoding='utf-8')
calls = re.findall(r'pathForResource:\s*@"([^"]+)"\s*ofType:\s*@"pdf"([^;]*);', source)
# A document with a second lookup (inDirectory:) has its only copy elsewhere.
names = sorted({name for name, rest in calls} - {name for name, rest in calls if 'inDirectory' in rest})
project = json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(root / 'TeXShop.xcodeproj/project.pbxproj')],
                                    check=True, capture_output=True, text=True).stdout)['objects']
failures = []
if len(names) < 12:
    failures.append(f'only {len(names)} documents are found in HelpDocuments.m')
bundled = set()
application, = (o for o in project.values() if o['isa'] == 'PBXNativeTarget' and o['name'] == 'TeXShop')
for phase in (project[p] for p in application['buildPhases']):
    if phase['isa'] == 'PBXResourcesBuildPhase':
        bundled.update(project[f].get('fileRef') for f in phase['files'])
for name in names:
    file = root / 'Resources/Interfaces/Base.lproj' / (name + '.pdf')
    if not file.is_file() or file.read_bytes()[:5] != b'%PDF-':
        failures.append(f'Base.lproj has no {name}.pdf')
    copies = {k for k, o in project.items() if o['isa'] == 'PBXFileReference' and o.get('path', '').endswith(f'Base.lproj/{name}.pdf')}
    if not any(b in copies or copies & set(project[b].get('children', [])) for b in bundled):
        failures.append(f'the project does not put the Base copy of {name}.pdf into the application')
for failure in failures:
    print('FAIL:', failure)
if failures:
    sys.exit(1)
print(f'PASS: the {len(names)} documents of the Help menu are in Base.lproj and in the project')
