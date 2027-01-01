"""Time/frequency split of Torchaudio 2.7.1 HDemucs. Keep STFT and iSTFT in DSP."""
import torch,torchaudio,soundfile as sf
from torch import nn

class Hybrid(nn.Module):
    def __init__(self,network):
        super().__init__()
        self.net=network
    def forward(self,wave,magnitude):
        net=self.net
        fm,fs=magnitude.mean((1,2,3),keepdim=True),magnitude.std((1,2,3),keepdim=True)
        tm,ts=wave.mean((1,2),keepdim=True),wave.std((1,2),keepdim=True)
        x=(magnitude-fm)/(fs+1e-5)
        t=(wave-tm)/(ts+1e-5)
        spectral,temporal=[],[]
        freq_lengths,time_lengths=[],[]
        for i,layer in enumerate(net.freq_encoder):
            freq_lengths.append(x.shape[-1])
            side=None
            if i<len(net.time_encoder):
                branch=net.time_encoder[i]
                time_lengths.append(t.shape[-1])
                t=branch(t)
                if branch.empty:side=t
                else:temporal.append(t)
            x=layer(x,side)
            if i==0:
                positions=torch.arange(x.shape[-2],device=x.device)
                x=x+net.freq_emb_scale*net.freq_emb(positions).t()[None,:,:,None]
            spectral.append(x)
        x=torch.zeros_like(x)
        offset=net.depth-len(net.time_decoder)
        for i,layer in enumerate(net.freq_decoder):
            x,pre=layer(x,spectral.pop(),freq_lengths.pop())
            if i>=offset:
                branch=net.time_decoder[i-offset]
                length=time_lengths.pop()
                if branch.empty:t,_=branch(pre[:,:,0],None,length)
                else:t,_=branch(t,temporal.pop(),length)
        # Retain vocals. Background is the synchronized residual in the application.
        return x[:,12:16]*fs+fm,t[:,6:8]*ts+tm

def build(root,report):
    net=torchaudio.models.hdemucs_high(sources=['drums','bass','other','vocals'])
    net.load_state_dict(torch.load(root/'separation/hdemucs_high_musdbhq_only.pt',map_location='cpu',weights_only=True),strict=True)
    net.eval()
    data,sr=sf.read(root/'speech.flac',dtype='float32')
    wave=torchaudio.functional.resample(torch.from_numpy(data[:32000]),sr,44100)[:65536].view(1,1,-1).repeat(1,2,1)
    features=net._magnitude(net._spec(wave))
    wrapper=Hybrid(net).eval()
    expected=net(wave)[:,3:4]
    z,t=wrapper(wave,features)
    actual=net._ispec(net._mask(z[:,None].contiguous()),65536)+t[:,None]
    err=(expected-actual).abs().max().item()
    assert err<1e-5,err
    report.update(splitError=err,sampleRate=44100,channels=2,nfft=4096,hop=1024,window=65536)
    yield 'HDemucs',wrapper,dict(wave=wave,magnitude=features),['spectrum','timeBranch']
