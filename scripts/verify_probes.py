"""Check local test vectors against the frozen conversion inventory."""
from pathlib import Path
from package_models import sha,root
import json,math
reports=json.loads(Path('conversion_report.json').read_text())
index=json.loads(Path('docs/evidence/references.json').read_text())['entries']
expected={name:role for role,report in reports.items() for name in report['components']}
assert len(expected)==12 and expected=={k:v['role'] for k,v in index.items()}
count=0
for name,entry in index.items():
    folder=root/'probes'/name
    path=folder/'reference.json'
    assert sha(path)==entry['referenceSHA256']
    ref=json.loads(path.read_text())
    spec=reports[entry['role']]['components'][name]
    assert ref['package']==spec['files']
    for local,info in spec['files'].items():
        assert sha(root/'converted'/(name+'.mlpackage')/local)==info['sha256']
    for group in ['inputs','outputs']:
        assert ref[group].keys()==spec[group].keys()
        for key,item in ref[group].items():
            shape=spec[group][key]
            tensor=folder/(key+'.raw')
            assert dict(**shape,bytes=4*math.prod(shape['shape']),sha256=sha(tensor))==item
            assert tensor.stat().st_size==item['bytes']
            count+=1
    if name.endswith('Decoder'):assert ref['firstRawToken']==reports[entry['role']]['firstRawToken']
print('Verified',len(index),'Core ML package inventories and',count,'local reference tensors. No native predictions performed.')
