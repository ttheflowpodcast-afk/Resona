import torch,soundfile as sf
from speechbrain.lobes.features import Fbank
from speechbrain.lobes.models.ECAPA_TDNN import ECAPA_TDNN
class FullWindowPool(torch.nn.Module):
    def __init__(self,pool):
        super().__init__()
        self.tdnn,self.conv=pool.tdnn,pool.conv
    def forward(self,x,lengths=None):
        def stats(weights):
            mean=(weights*x).sum(2,keepdim=True)
            variance=(weights*(x-mean).square()).sum(2,keepdim=True)
            return mean,variance.clamp_min(1e-12).sqrt()
        m,s=stats(1.0/301)
        features=torch.cat((x,m.expand_as(x),s.expand_as(x)),1)
        a=self.conv(torch.tanh(self.tdnn(features))).softmax(dim=2)
        return torch.cat(stats(a),1)

def build(root,report):
    model=ECAPA_TDNN(input_size=80,channels=[1024]*4+[3072],kernel_sizes=[5,3,3,3,1],dilations=[1,2,3,4,1],attention_channels=128,lin_neurons=192)
    model.load_state_dict(torch.load(root/'speaker/embedding_model.ckpt',map_location='cpu',weights_only=True),strict=True)
    model.eval()
    audio,sr=sf.read(root/'speech.flac',dtype='float32')
    assert sr==16000
    fbank=Fbank(n_mels=80).eval()
    features=fbank(torch.from_numpy(audio[:48000]).unsqueeze(0))
    features=features-features.mean(1,keepdim=True)
    report.update(sampleRate=sr,windowSamples=48000,frontend='SpeechBrain Fbank 80, subtract sentence mean')
    expected=model(features)
    model.asp=FullWindowPool(model.asp).eval()
    delta=(model(features)-expected).abs().max().item()
    assert delta<1e-4,delta
    report.update(fullWindowMaxError=delta)
    yield 'ECAPA',model,dict(features=features),['embedding']
