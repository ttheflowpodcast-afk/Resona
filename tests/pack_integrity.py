import sys,json,tempfile,copy
from pathlib import Path
sys.path.insert(0,'scripts')
from package_models import verify,out
manifest=json.loads(Path('models_manifest.json').read_text())
assert Path('models_manifest.json').read_bytes()==(out/'models_manifest.json').read_bytes()
for p in manifest['packs']:
    verify(p,out)
    print('PASS',p['role'],p['bytes'])
pack=next(p for p in manifest['packs'] if p['role']=='vad')
def rejected(candidate,folder):
    try:verify(candidate,folder)
    except (ValueError,FileNotFoundError):return
    raise RuntimeError('corruption accepted')
with tempfile.TemporaryDirectory() as folder:
    base=Path(folder)
    path=base/pack['name']
    data=(out/pack['name']).read_bytes()
    rejected(pack,base)
    for corrupted in [data[:-1],data+b'!',bytes([data[0]^1])+data[1:]]:
        path.write_bytes(corrupted)
        rejected(pack,base)
    path.write_bytes(data)
    for field in ('parts','files'):
        invalid=copy.deepcopy(pack)
        invalid[field][0]['sha256']='0'*64
        rejected(invalid,base)
    invalid=copy.deepcopy(pack)
    invalid['files'].reverse()
    rejected(invalid,base)
    verify(pack,base)
print('PASS missing, truncated, trailing, bit flip, invalid part and file digests, reordered files and restored copy')
