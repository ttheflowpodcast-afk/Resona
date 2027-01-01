"""OpenVoice V2 conditioned tone conversion, not text synthesis. Exercise on artificial speech only."""
import sys,json,torch,soundfile as sf
from torch import nn

class Conversion(nn.Module):
    def __init__(self,m):
        super().__init__()
        self.enc=m.enc_q
        self.flow=m.flow
    def forward(self,spectrum,source,target,noise):
        mask=torch.ones_like(spectrum[:,:1,:])
        x=self.enc.enc(self.enc.pre(spectrum),mask,g=torch.zeros_like(source))
        mean,logs=self.enc.proj(x).chunk(2,dim=1)
        z=mean+noise*logs.exp()
        base=self.flow(z,mask,g=source)
        return self.flow(base,mask,g=target,reverse=True)

class Vocoder(nn.Module):
    def __init__(self,model):
        super().__init__()
        self.decoder=model.dec
        self.register_buffer('neutral',torch.zeros(1,256,1))
    def forward(self,latent):
        return self.decoder(latent,g=self.neutral)

def build(root,report):
    folder=root/'voice'
    sys.path.insert(0,str(folder.resolve()))
    from fetch import digest
    for file,entry in report["source"]["implementation"].items():
        if digest(folder/"openvoice"/file)!=entry["sha256"]:raise ValueError(file)
    from openvoice.models import SynthesizerTrn
    config=json.loads((folder/'config.json').read_text())
    assert config['model']['zero_g'] and config['data']['n_speakers']==0
    m=SynthesizerTrn(0,513,n_speakers=0,**config['model'])
    ckpt=torch.load(folder/'checkpoint.pth',map_location='cpu',weights_only=True)
    m.load_state_dict(ckpt['model'],strict=True)
    m.eval()
    audio,sr=sf.read(folder/'synthetic.wav',dtype='float32')
    assert sr==22050 and len(audio)>=65536
    y=torch.from_numpy(audio[:65536]).unsqueeze(0)
    padded=torch.nn.functional.pad(y,(384,384),mode='reflect')
    spec=torch.stft(padded,1024,256,window=torch.hann_window(1024),center=False,return_complex=True)
    spec=(spec.abs().square()+1e-6).sqrt()
    ref=spec.transpose(1,2).contiguous()
    speaker=m.ref_enc(ref).unsqueeze(-1)
    converter=Conversion(m).eval()
    synth=Vocoder(m).eval()
    # Deterministic identity pass with zero sampling temperature.
    signal=spec[:,:,:128].contiguous()
    args=dict(spectrum=signal,source=speaker,target=speaker.clone(),noise=torch.zeros(1,192,128))
    truth=m.voice_conversion(signal,torch.tensor([128]),speaker,speaker,tau=0.)[0]
    from openvoice import commons
    def static_gate(a,b,channels):
        left,right=(a+b).chunk(2,dim=1)
        return left.tanh()*right.sigmoid()
    commons.fused_add_tanh_sigmoid_multiply=static_gate
    report["rewrite"]="intimplicit in WN gate replaced with equal channel split"
    latent=converter(*args.values())
    pred=synth(latent)
    error=(truth-pred).abs().max().item()
    assert error<1e-4,error
    report.update(reference='eSpeak NG artificial Arabic, identity pass, no real speaker',sourceSplitError=error,
            sampleRate=22050,hop=256,nfft=1024)
    yield 'ToneReference',m.ref_enc,dict(reference=ref),['conditioning']
    yield 'ToneFlow',converter,args,['latent']
    yield 'ToneVocoder',synth,dict(latent=latent),['audio']
