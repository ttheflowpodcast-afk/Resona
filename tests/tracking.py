"""Cross-language tracking exercise using only artificial voices, never cloning."""
import ctypes as c
import json
from pathlib import Path
import torch,numpy as np,torchaudio,espeakng_loader
from speechbrain.lobes.models.ECAPA_TDNN import ECAPA_TDNN
torch.set_num_threads(2)
lib=c.CDLL(espeakng_loader.get_library_path())
rate=lib.espeak_Initialize(2,0,str(Path(espeakng_loader.get_data_path()).parent).encode(),0)
assert rate==22050
pcm=bytearray()
@c.CFUNCTYPE(c.c_int,c.POINTER(c.c_short),c.c_int,c.c_void_p)
def callback(samples,n,events):
    if samples and n>0:pcm.extend(c.string_at(samples,n*2))
    return 0
lib.espeak_SetSynthCallback(callback)
def render(voice,text):
    pcm.clear()
    assert lib.espeak_SetVoiceByName(voice.encode())==0
    b=text.encode()
    assert lib.espeak_Synth(b,len(b)+1,0,1,0,1,None,None)==0
    audio=torch.tensor(np.frombuffer(bytes(pcm),dtype='<i2').astype(np.float32)/32768)
    signal=torchaudio.functional.resample(audio,rate,16000)
    assert len(signal)>=48000
    return signal[:48000].contiguous().numpy()
array=np.ctypeslib.ndpointer(dtype=np.float32,flags='C_CONTIGUOUS')
native=c.CDLL('.build/libfrontend.so')
native.resona_speaker.argtypes=[array,c.c_size_t]*2
@torch.inference_mode()
def run():
    model=ECAPA_TDNN(input_size=80,channels=[1024]*4+[3072],kernel_sizes=[5,3,3,3,1],dilations=[1,2,3,4,1],attention_channels=128,lin_neurons=192)
    model.load_state_dict(torch.load('.private/speaker/embedding_model.ckpt',map_location='cpu',weights_only=True),strict=True)
    model.eval()
    clips=[('en-us+m3','The train is late. We have to wait for fifteen more minutes.'),
           ('ar+f2','سوف أذهب إلى المحطة ثم أتصل بك بعد وصول القطار.'),
           ('en-us+m3','I did not buy three tickets. My friend has already bought them.')]
    feats=np.empty((3,301,80),np.float32)
    for j,(voice,line) in enumerate(clips):
        x=render(voice,line)
        assert native.resona_speaker(x,x.size,feats[j],feats[j].size)==0
    embeddings=model(torch.from_numpy(feats))[:,0].numpy()
    normalized=embeddings/np.linalg.norm(embeddings,axis=1,keepdims=True)
    scores=normalized@normalized.T
    print(scores)
    folder=Path('.private')
    (folder/'synthetic-embeddings.json').write_text(json.dumps(embeddings.tolist()))
    (folder/'synthetic-scores.json').write_text(json.dumps(scores.tolist()))
run()
