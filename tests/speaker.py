"""Synthetic speech only. Validate production DSP across the speaker and voice conditioning interfaces."""
import ctypes as c,json
from pathlib import Path
import torch,torchaudio,soundfile as sf,numpy as np
from speechbrain.lobes.features import Fbank
from speechbrain.lobes.models.ECAPA_TDNN import ECAPA_TDNN
torch.set_num_threads(2)
lib=c.CDLL('.build/libfrontend.so')
array=np.ctypeslib.ndpointer(dtype=np.float32,flags='C_CONTIGUOUS')
lib.resona_speaker.argtypes=lib.resona_tone_spectrum.argtypes=[array,c.c_size_t]*2
@torch.inference_mode()
def run():
    audio,sr=sf.read('.private/voice/synthetic.wav',dtype='float32')
    assert sr==22050
    report=dict(scope='Linux synthetic eSpeak NG Arabic, no real voice')
    for frames in (128,256):
        x=audio[:frames*256]
        y=np.empty(frames*513,dtype=np.float32)
        assert lib.resona_tone_spectrum(x,x.size,y,y.size)==0
        padded=torch.nn.functional.pad(torch.from_numpy(x)[None],(384,384),mode='reflect')
        spec=torch.stft(padded,1024,256,window=torch.hann_window(1024),center=False,return_complex=True)
        expected=(spec.abs().square()+1e-6).sqrt()[0].numpy()
        if frames==256:expected=expected.T
        error=float(np.abs(y-expected.flatten()).max())
        assert error<1e-4,error
        report['toneMaxError'+str(frames)]=error
    signal=torchaudio.functional.resample(torch.from_numpy(audio),sr,16000)[:48000].contiguous()
    features=Fbank(n_mels=80).eval()(signal[None])
    features-=features.mean(1,keepdim=True)
    actual=np.empty((1,301,80),dtype=np.float32)
    assert lib.resona_speaker(signal.numpy(),48000,actual,actual.size)==0
    delta=np.abs(features.numpy()-actual)
    report.update(maxFeatureDelta=float(delta.max()),meanFeatureDelta=float(delta.mean()))
    model=ECAPA_TDNN(input_size=80,channels=[1024]*4+[3072],kernel_sizes=[5,3,3,3,1],dilations=[1,2,3,4,1],attention_channels=128,lin_neurons=192)
    model.load_state_dict(torch.load('.private/speaker/embedding_model.ckpt',map_location='cpu',weights_only=True),strict=True)
    model.eval()
    a=model(features)
    b=model(torch.from_numpy(actual))
    report['embeddingCosine']=float(torch.nn.functional.cosine_similarity(a.double(),b.double(),dim=2).item())
    print(report)
    assert report['embeddingCosine']>.9999 and report['meanFeatureDelta']<.001
    Path('docs/evidence/speaker.json').write_text(json.dumps(report,indent=2)+'\n')
run()
