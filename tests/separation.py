"""Compare both native spectral boundaries and the residual on a real speech block."""
import ctypes as c,sys,json
import numpy as np
import torch,torchaudio,soundfile as sf
from pathlib import Path
sys.path.insert(0,'conversion')
from exporters.separation import Hybrid
torch.set_num_threads(2)
lib=c.CDLL('.build/libfrontend.so')
array=np.ctypeslib.ndpointer(dtype=np.float32,flags='C_CONTIGUOUS')
lib.resona_demucs_analysis.argtypes=[array,c.c_size_t]*2
lib.resona_demucs_inverse.argtypes=[array,c.c_size_t]*3
@torch.inference_mode()
def run():
    net=torchaudio.models.hdemucs_high(sources=['drums','bass','other','vocals'])
    net.load_state_dict(torch.load('.private/separation/hdemucs_high_musdbhq_only.pt',map_location='cpu',weights_only=True),strict=True)
    net.eval()
    data,sr=sf.read('.private/speech.flac',dtype='float32')
    mono=torchaudio.functional.resample(torch.from_numpy(data[:32000]),sr,44100)
    wave=torch.stack([mono[:65536],mono[200:65736]*.75])[None]
    x=wave.numpy()
    ref=net._magnitude(net._spec(wave)).numpy()
    features=np.empty(ref.shape,np.float32)
    assert lib.resona_demucs_analysis(x,x.size,features,features.size)==0
    assert lib.resona_demucs_analysis(x,x.size,features,features.size-1)==-1
    delta=np.abs(features-ref)
    assert delta.max()<1e-5,delta.max()
    target=net(wave)[:,3].numpy()
    z,t=Hybrid(net).eval()(wave,torch.from_numpy(features))
    spec=z.contiguous().numpy()
    branch=t.contiguous().numpy()
    out=np.empty_like(x)
    assert lib.resona_demucs_inverse(spec,spec.size,branch,branch.size,out,out.size)==0
    result=dict(scope='Linux PyTorch HDemucs with Rust frontend and inverse, 44100 Hz stereo speech with shifted right channel',maxFeatureError=float(delta.max()),maxWaveError=float(np.max(np.abs(out-target))),maxReconstructionError=float(np.max(np.abs((x-out)+out-x))))
    print(result)
    assert result['maxWaveError']<1e-4 and result['maxReconstructionError']<1e-6
    Path('docs/evidence/separation.json').write_text(json.dumps(result,indent=2)+'\n')
run()
