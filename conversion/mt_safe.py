"""Compare the upstream SFconvertbot file to the original on a supported host."""
import json,sys
from pathlib import Path
from fetch import P,fetch,digest

REV='b401ad68936c9f199a3d9cb3888547ba0af1d52b'
URL=f'https://huggingface.co/Helsinki-NLP/opus-mt-en-ar/resolve/{REV}/model.safetensors'
SHA='bbaab02ca243b6bee164ed43566e0649faca538657422527e37ee087d2a5bc48'
ALIASES={'model.encoder.embed_tokens.weight':'model.shared.weight',
         'model.decoder.embed_tokens.weight':'model.shared.weight'}

def obtain(out):
    if not out.exists() or digest(out)!=SHA:
        fetch((URL,out,dict(sha256=SHA)))
    if digest(out)!=SHA:
        raise ValueError('Unexpected safetensors file')

def verify(out):
    import torch
    from safetensors.torch import load_file
    from packaging.version import Version
    if Version(torch.__version__)<Version('2.6'):
        raise RuntimeError('Check the original on a current Torch host')
    lock=json.loads(Path('conversion/models.lock.json').read_text())['mt']
    src=P/'mt/pytorch_model.bin'
    original=lock['files'][src.name]['sha256']
    if digest(src)!=original:
        raise ValueError('Unexpected source checkpoint')
    obtain(out)
    torch.set_num_threads(2)
    a=torch.load(src,weights_only=True,map_location='cpu')
    b=load_file(out,device='cpu')
    if set(a)!=set(b)|set(ALIASES) or len(a)!=258 or len(b)!=256:
        raise ValueError('Unexpected tensor inventory')
    for key,tensor in a.items():
        other=b[ALIASES.get(key,key)]
        if tensor.dtype!=other.dtype or not torch.equal(tensor,other):
            raise ValueError(key)
    report=dict(role='mt',originalSHA256=original,source=URL,revision=REV,
                sha256=SHA,validatedWith=torch.__version__,matchCount=len(a),
                independentTensors=len(b),aliases=ALIASES)
    Path('docs/evidence/marian-safe.json').write_text(json.dumps(report,indent=2)+'\n')
    print('Verified all',len(a),'original weights including tied tensors')

if __name__=='__main__':
    verify(Path(sys.argv[1]) if len(sys.argv)>1 else P/'experiments'/'mt.safetensors')
