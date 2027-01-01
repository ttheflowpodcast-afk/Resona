"""Integrity-checked private source cache. Never refresh lock entries implicitly."""
import hashlib,json,subprocess,concurrent.futures
from pathlib import Path
P=Path('.private')
def digest(path):
    with open(path,'rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def fetch(item):
    url,out,info=item
    out.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
    if not out.is_file() or digest(out)!=info['sha256']:
        tmp=out.with_name(out.name+'.partial')
        subprocess.run(['curl','--retry','2','-fsSL',url,'-o',str(tmp)],check=True)
        if digest(tmp)!=info['sha256']:raise ValueError(out)
        tmp.replace(out)
    print('Verified',out.name,out.stat().st_size,flush=True)
def jobs():
    lock=json.loads(Path('conversion/models.lock.json').read_text())
    for role,source in lock.items():
        model,rev=source['model'],source['revision']
        for file,entry in source['files'].items():
            url=f'https://huggingface.co/{model}/resolve/{rev}/{file}'
            if role=='vad':url=f'https://raw.githubusercontent.com/{model}/{rev}/{file}'
            if role=='separation':url=source['url']
            yield url,P/role/Path(file).name,entry
        for file,entry in source.get('implementation',{}).items():
            yield entry['url'],P/role/('tiny_voca' if role=='tts' else 'openvoice')/file,entry
    yield 'https://huggingface.co/datasets/Narsil/asr_dummy/resolve/main/1.flac',P/'speech.flac',dict(sha256='30885601173f96b0d8ddd020dc959b055c6c1582b85a33e3fcab8c4b08ed94c2')
if __name__=='__main__':
    P.mkdir(mode=0o700,exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(3) as pool:list(pool.map(fetch,jobs()))
