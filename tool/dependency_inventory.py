"""Inventory resolved Dart dependencies and license-file hashes after flutter pub get."""
import hashlib,json,re
from pathlib import Path
from urllib.parse import unquote,urlparse
root=Path(__file__).resolve().parents[1]
config=root/'.dart_tool/package_config.json'
lock=(root/'pubspec.lock').read_text()
versions={}
for match in re.finditer(r'^  ([a-zA-Z0-9_]+):\n((?:(?!^  [a-zA-Z0-9_]+:).|\n)*)',lock,re.M):
 version=re.search(r'    version: "([^"]+)"',match[2])
 if version:versions[match[1]]=version[1]
entries=[]
for package in json.loads(config.read_text())['packages']:
 name=package['name']
 if name=='hermes_droid':continue
 uri=package['rootUri']
 path=Path(unquote(urlparse(uri).path)) if uri.startswith('file:') else (config.parent/unquote(uri)).resolve()
 license_path=next((path/n for n in ['LICENSE','LICENSE.txt','LICENSE.md','COPYING'] if (path/n).exists()),None)
 if license_path is None and name in ['flutter_localizations','flutter_test','flutter_web_plugins']:
  license_path=next((parent/'LICENSE' for parent in list(path.parents)[:3] if (parent/'LICENSE').exists()),None)
 if license_path is None:
  entries.append({'package':name,'version':versions.get(name,'SDK'),'license':'not-found'});continue
 content=license_path.read_bytes();text=content.decode(errors='replace').lower()
 kind='MIT' if 'permission is hereby granted, free of charge' in text else 'Apache-2.0' if 'apache license' in text and 'version 2.0' in text else 'BSD-style' if 'redistribution and use' in text else 'MPL-2.0' if text.startswith('mozilla public license version 2.0') else 'other'
 if kind != 'MPL-2.0' and any(x in text for x in ['gnu affero general public license','gnu general public license']):kind='review-copyleft'
 entries.append({'package':name,'version':versions.get(name,'SDK'),'license':kind,'license_sha256':hashlib.sha256(content).hexdigest()})
(root/'docs/dependencies.json').write_text(json.dumps(entries,indent=2)+'\n')
print(json.dumps({'packages':len(entries),'needs_review':[e['package'] for e in entries if e['license'] in ['not-found','other','review-copyleft']]}))
