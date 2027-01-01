import torch,sys,json
import soundfile as sf
from torch import nn
from safetensors.torch import load_file
from fetch import digest

class Timing(nn.Module):
    def __init__(self,m):
        super().__init__()
        self.m=m
    def forward(self,phones,stress,length):
        hidden,mask=self.m.encode(phones,stress,length,torch.zeros_like(length))
        return hidden,self.m.duration(hidden,mask)

class Acoustic(nn.Module):
    def __init__(self,m):
        super().__init__()
        self.m=m
    def forward(self,owners,positions,length,vowels):
        mask=torch.arange(384)[None]<length[:,None]
        frames=owners+self.m.frame_position(positions)+self.m.frame_voices(torch.zeros_like(length))[:,None]
        h,p=self.m.predict_prosody(frames*mask[...,None],mask)
        voice=torch.where(vowels>0,p[...,1].clamp_min(2.),p[...,1])
        p=torch.stack((p[...,0],voice,p[...,2]),-1)
        acoustic=self.m.decode(h,self.m.hard_prosody(p),mask)
        return self.m.frequency(p[...,0]),self.m.vocoder.harmonic(acoustic),self.m.vocoder.noise(acoustic)

def build(root,report):
    folder=root/'tts'
    for file,entry in report['source']['implementation'].items():
        if digest(folder/'tiny_voca'/file)!=entry['sha256']:raise ValueError(file)
    sys.path.insert(0,str(folder.resolve()))
    from tiny_voca import model,text
    m=model.TinyVoca(model.Config.from_dict(json.loads((folder/'config.json').read_text())))
    m.load_state_dict(load_file(folder/'model.safetensors'),strict=True)
    m.eval()
    # Manual pronunciation fixture, avoids using an unconverted diacritizer.
    text._cache={'القطار متأخر':'الْقِطَارُ مُتَأَخِّرٌ'}
    ph=text.phonemize('القطار متأخر')
    def padded(vals):return torch.tensor([list(vals)+[0]*(64-len(vals))],dtype=torch.int32)
    ids,stress=padded(ph.ids),padded(ph.stress)
    length=torch.tensor([len(ph.ids)],dtype=torch.int32)
    speaker=torch.zeros_like(length)
    wave,samples,extra=m.synthesize(ids,stress,length,speaker,seed=42)
    assert torch.isfinite(wave).all() and wave.abs().max()>0.01
    sf.write(root/'arabic-test.wav',wave[0].numpy(),24000)
    d=extra['durations'][0]
    n=int(d.sum())
    assert n<=384
    report.update(sampleRate=24000,frames=n,phones=ph.ids,stress=ph.stress,phrase='القطار متأخر',
       fixture='manual diacritics, stock voice, seed 42',peak=float(wave.abs().max()),waveSHA256=digest(root/'arabic-test.wav'))
    timing=Timing(m).eval()
    hidden,_=timing(ids,stress,length)
    yield 'ArabicTiming',timing,dict(phones=ids,stress=stress,length=length),['hidden','durationScores']
    ends=d.cumsum(0)
    steps=torch.arange(384)
    index=torch.searchsorted(ends,steps,right=True).clamp_max(63)
    count=d[index].clamp_min(1)
    rel=(steps-ends[index]+d[index]+0.5)/count
    pos=torch.stack((rel,1-rel,count.float().log1p()/4),dim=-1)[None]
    owners=hidden[:,index]
    vowels=m.vowel_tokens[ids.long()][:,index].int()
    acoustic=Acoustic(m).eval()
    args=dict(owners=owners,positions=pos,length=torch.tensor([n],dtype=torch.int32),vowels=vowels)
    freq,harmonic,noise=acoustic(*args.values())
    frames,mask,_=m.expand(hidden,d[None],torch.arange(64)[None]<length[:,None],speaker)
    z,_=m.predict_prosody(frames,mask)
    p=extra['prosody']
    a=m.decode(z,m.hard_prosody(p),mask)
    delta=max(float((b[:,:n]-r).abs().max()) for b,r in [(freq,m.frequency(p[...,0])),(harmonic,m.vocoder.harmonic(a)),(noise,m.vocoder.noise(a))])
    assert delta<.005,delta
    report['splitMaxError']=delta
    yield 'ArabicAcoustic',acoustic,args,['frequency','harmonic','noise']
