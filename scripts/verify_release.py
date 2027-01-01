"""Verify local, non-published evidence without accepting a partial release."""
from pathlib import Path
from package_models import verify,out,sha
from check_ipa import check
import json,sys,subprocess,zipfile,hashlib
import jsonschema
catalog=json.loads(Path('models_manifest.json').read_text())
jsonschema.validate(catalog,json.loads(Path('models_manifest.schema.json').read_text()))
reports=json.loads(Path('conversion_report.json').read_text())
lock=json.loads(Path('conversion/models.lock.json').read_text())
if len(catalog['packs'])!=len(lock) or {p['role'] for p in catalog['packs']}!=set(lock):raise ValueError('role mismatch')
if sha(out/'models_manifest.json')!=sha(Path('models_manifest.json')):raise ValueError('catalog mismatch')
for pack in catalog['packs']:
    verify(pack,out)
    k=pack['role']
    if pack['revision']!=lock[k]['revision'] or reports[k]['source']['files']!=lock[k]['files']:raise ValueError('source mismatch')
    if sorted(reports[k]['components'])!=pack['components']:raise ValueError(k)
    actual={n:c.get('precision','FP16') for n,c in reports[k]['components'].items()}
    declared=pack.get('componentPrecision',{n:pack['precision'] for n in pack['components']})
    if actual!=declared or (pack['precision']=='mixed')!=(len(set(actual.values()))>1):raise ValueError('precision mismatch')
    for name,component in reports[k]['components'].items():
        for file,info in component['files'].items():
            if dict(name=name+'.mlpackage/'+file,**info) not in pack['files']:raise ValueError(file)
print('Verified catalog, original lock, exported file inventory and all pack bytes.')
if '--local' in sys.argv:sys.exit(0)
if catalog['status']!='qualified' or any(report['nativePrediction']!='passed' for report in reports.values()):
    sys.exit('Rejected for publication: missing Core ML prediction and release qualification')
if any(source.get('redistribution')!='approved' for source in lock.values()):
    sys.exit('Rejected for publication: unresolved model redistribution review')
folder=Path('.build')
check(folder/'Resona-unsigned.ipa',subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip())
with zipfile.ZipFile(folder/'Resona-unsigned.ipa') as ipa:
    if ipa.testzip() or ipa.read('Payload/Resona.app/models_manifest.json')!=Path('models_manifest.json').read_bytes():raise ValueError('IPA')
    if not ipa.read('Payload/Resona.app/Resona'):raise ValueError('missing executable')
with zipfile.ZipFile(folder/'Resona-Xcode.zip') as source:
    if source.testzip() or set(source.namelist()).difference(n for n in source.namelist() if n.endswith('/'))!=set(subprocess.check_output(['git','ls-files'],text=True).splitlines()):raise ValueError('source inventory')
    for name in source.namelist():
        if not name.endswith('/') and source.read(name)!=Path(name).read_bytes():raise ValueError(name)
