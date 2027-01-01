import torch
import torch.nn.functional as F
from torch import nn
import soundfile as sf

class VoiceDetector(nn.Module):
    """Unroll the upstream 16 kHz path, including one recurrent step."""
    def __init__(self, original):
        super().__init__()
        self.register_buffer('basis',original.stft.forward_basis_buffer)
        self.encoder=nn.Sequential(*[
            nn.Conv1d(a,b,3,stride=s,padding=1) for a,b,s in
            [(129,128,1),(128,64,2),(64,64,2),(64,128,1)]])
        self.ih=nn.Linear(128,512)
        self.hh=nn.Linear(128,512)
        self.head=nn.Conv1d(128,1,1)
        params={k.replace('decoder.rnn.weight_ih','ih.weight').replace('decoder.rnn.weight_hh','hh.weight')
                .replace('decoder.rnn.bias_ih','ih.bias').replace('decoder.rnn.bias_hh','hh.bias')
                .replace('decoder.decoder.2','head').replace('stft.forward_basis_buffer','basis')
                .replace('reparam_conv.',''):v for k,v in original.state_dict().items()}
        self.load_state_dict(params,strict=True)

    def forward(self,samples,previous):
        padded=F.pad(samples.unsqueeze(1),(0,64),'reflect')
        real,imag=F.conv1d(padded,self.basis,stride=128).chunk(2,dim=1)
        x=torch.sqrt(real*real+imag*imag)
        for layer in self.encoder:
            x=torch.relu(layer(x))
        i,f,g,o=(self.ih(x[:,:,0])+self.hh(previous[0])).chunk(4,dim=1)
        c=f.sigmoid()*previous[1]+i.sigmoid()*g.tanh()
        h=o.sigmoid()*c.tanh()
        probability=self.head(h.relu().unsqueeze(2)).sigmoid().mean(2)
        return probability,torch.stack((h,c))

def build(root,report):
    original=torch.jit.load(str(root/'vad/silero_vad.jit'),map_location='cpu').eval()._model
    wrapper=VoiceDetector(original).eval()
    audio,sr=sf.read(root/'speech.flac',dtype='float32')
    assert sr==16000 and audio.ndim==1
    signal=F.pad(torch.from_numpy(audio).view(1,-1),(64,(-len(audio))%512))
    state=torch.zeros(2,1,128)
    other=state.clone()
    error=0
    values=[]
    for offset in range(0,len(audio),512):
        x=signal[:,offset:offset+576]
        y,state=original(x,state)
        z,other=wrapper(x,other)
        error=max(error,(y-z).abs().max().item(),(state-other).abs().max().item())
        values.append(y.item())
    assert error<1e-4,error
    report.update(windows=len(values),max_state_or_probability_error=error,
                  speech_windows_at_half=sum(v>=.5 for v in values),rate=sr,hop=512,context=64)
    yield 'Silero16',wrapper,dict(samples=x,previous=state),['probability','nextState']
