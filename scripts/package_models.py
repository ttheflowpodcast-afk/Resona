"""Build local development packs. File order and boundaries come solely from trusted catalog."""
import json,hashlib,itertools,shutil
from pathlib import Path
root=Path('.private')
out=root/'packs'
out.mkdir(exist_ok=True)
def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def record(path,name):
    return dict(name=name,bytes=path.stat().st_size,sha256=sha(path))
def assemble(role,details,sidecars):
    components=sorted(details['components'])
    files=[]
    for component in components:
        folder=root/'converted'/(component+'.mlpackage')
        for name,expected in sorted(details['components'][component]['files'].items()):
            path=folder/name
            assert path.is_file() and not path.is_symlink() and sha(path)==expected['sha256']
            files.append((path,folder.name+'/'+name))
    files.extend((root/name,Path(name).name) for name in sidecars)
    archive=out/(role+'.resonapack')
    with archive.open('wb') as writer:
        for path,_ in files:
            with path.open('rb') as reader:shutil.copyfileobj(reader,writer,1024*1024)
    assert archive.stat().st_size<=1_900_000_000
    asset=record(archive,archive.name)
    return dict(role=role,source=details['source']['model'],revision=details['source']['revision'],
        license=json.loads(Path('conversion/models.lock.json').read_text())[role]['license'],precision='FP16',contract=1,minimumIOS='18.0',
        components=components,files=[record(p,n) for p,n in files],parts=[dict(number=1,**asset)],**asset)
def verify(pack,folder):
    archive=folder/pack['name']
    if pack['parts'] != [dict(number=1,**record(archive,archive.name))]:raise ValueError('part')
    if record(archive,archive.name)!={k:pack[k] for k in ['bytes','sha256','name']}:raise ValueError('archive')
    with archive.open('rb') as reader:
        for item in pack['files']:
            h=hashlib.sha256()
            left=item['bytes']
            while left:
                b=reader.read(min(left,1024*1024))
                if not b:raise ValueError('short')
                left-=len(b)
                h.update(b)
            if h.hexdigest()!=item['sha256']:raise ValueError('hash')
        if reader.read(1):raise ValueError('trailing')
if __name__=='__main__':
    reports=json.loads(Path('conversion_report.json').read_text())
    packs=[]
    for role,sidecars in dict(mt=['marian.json','mt/source.spm','mt/target.spm','mt/vocab.json'],
            vad=['vad/LICENSE'],asr=['asr/tokenizer.json','asr/generation_config.json','asr/preprocessor_config.json','whisper.json'],
            speaker=['speaker/hyperparams.yaml'],separation=[],voice=['voice/config.json'],tts=['tts/config.json','tts/LICENSE']).items():
        if role not in reports:continue
        pack=assemble(role,reports[role],sidecars)
        verify(pack,out)
        print(role,pack['bytes'])
        packs.append(pack)
    manifest=dict(schema=1,format='ordered-raw-v1',status='development',repository='ttheflowpodcast-afk/Resona',packs=packs)
    Path('models_manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
    shutil.copy('models_manifest.json',out)
