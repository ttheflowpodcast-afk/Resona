"""Use actual learned acoustic outputs, identical noise and reviewed synthetic Arabic speech."""
import ctypes as c, sys, json, time
from pathlib import Path
import numpy as np
import torch
from safetensors.torch import load_file
sys.path.insert(0,'conversion')
from fetch import digest
folder=Path('.private/tts')
for file,entry in json.load(open('conversion/models.lock.json'))['tts']['implementation'].items():
    if digest(folder/'tiny_voca'/file)!=entry['sha256']:raise ValueError(file)
sys.path.insert(0,str(folder.resolve()))
from tiny_voca import model
torch.set_num_threads(2)
lib=c.CDLL('.build/libfrontend.so')
array=np.ctypeslib.ndpointer(dtype=np.float32,flags='C_CONTIGUOUS')
lib.resona_synthesize.argtypes=[array,c.c_size_t]*5
@torch.inference_mode()
def run():
    m=model.TinyVoca(model.Config.from_dict(json.loads((folder/'config.json').read_text())))
    m.load_state_dict(load_file(folder/'model.safetensors'),strict=True)
    m.eval()
    record=json.load(open('conversion_report.json'))['tts']
    tok,stress=[torch.tensor([record[key]]) for key in ('phones','stress')]
    values=[]
    def save_inputs(module,args,kwargs):
        hidden,freq,_=args
        values.extend([freq,m.vocoder.harmonic(hidden),m.vocoder.noise(hidden),kwargs['noise']])
    m.vocoder.register_forward_pre_hook(save_inputs,with_kwargs=True)
    ref,_,_=m.synthesize(tok,stress,torch.tensor([tok.shape[1]]),torch.tensor([0]),seed=42)
    arrays=[v.contiguous().numpy() for v in values]
    output=np.empty_like(ref.numpy())
    args=[value for arr in arrays+[output] for value in (arr,arr.size)]
    timings=[]
    for _ in range(5):
        t=time.perf_counter()
        assert lib.resona_synthesize(*args)==0
        timings.append(1000*(time.perf_counter()-t))
    diff=output-ref.numpy()
    result=dict(scope='Linux Rust DSP vs PyTorch TinyVoca, identical noise and FP32 source model outputs',samples=output.size,
        maxError=float(np.abs(diff).max()),rmsError=float(np.sqrt(np.mean(diff**2))),renderMS=timings)
    print(result)
    assert result['maxError']<0.0001 and result['rmsError']<1e-5
    args[3]-=1
    assert lib.resona_synthesize(*args)==-1
    Path('docs/evidence/synthesis.json').write_text(json.dumps(result,indent=2)+'\n')
    np.save('.private/native-synthesis.npy',output)
run()
