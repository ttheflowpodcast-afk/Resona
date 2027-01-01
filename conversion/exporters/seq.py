from torch import nn
import torch

class Encoder(nn.Module):
    def __init__(self,model):
        super().__init__()
        self.encoder=model.model.encoder
    def forward(self,x,mask=None):
        return self.encoder(x,attention_mask=mask,return_dict=False)[0]

class Decoder(nn.Module):
    """Fixed causal window, last active row projected into the vocabulary."""
    def __init__(self,model):
        super().__init__()
        self.decoder=model.model.decoder
        self.mt=hasattr(model,'lm_head')
        self.head=model.lm_head if self.mt else model.proj_out
        if self.mt:self.register_buffer('bias',model.final_logits_bias)
    def forward(self,ids,encoded,selector,mask=None):
        args={'encoder_attention_mask':mask} if self.mt else {}
        hidden=self.decoder(input_ids=ids,encoder_hidden_states=encoded,
                             use_cache=False,return_dict=False,**args)[0]
        last=torch.matmul(selector,hidden).squeeze(1)
        logits=self.head(last)
        return logits+self.bias if self.mt else logits

def sequence(model,encoder_inputs,prompt,report,name):
    enc=Encoder(model).eval()
    hidden=enc(*encoder_inputs.values())
    yield name+'Encoder',enc,encoder_inputs,['encoded']
    dec=Decoder(model).eval()
    ids=torch.zeros(1,64,dtype=torch.int32)
    ids[0,:len(prompt)]=torch.tensor(prompt,dtype=torch.int32)
    selector=torch.zeros(1,1,64)
    selector[0,0,len(prompt)-1]=1
    args=dict(ids=ids,encoded=hidden,selector=selector)
    kw={}
    if 'mask' in encoder_inputs:
        args['mask']=kw['attention_mask']=encoder_inputs['mask']
    expected=model(next(iter(encoder_inputs.values())),decoder_input_ids=ids[:,:len(prompt)].long(),use_cache=False,**kw).logits[:,-1,:]
    actual=dec(*args.values())
    delta=float((expected-actual).abs().max())
    assert delta<.002 and actual.argmax()==expected.argmax(),delta
    report.update(decoderPrompt=prompt,firstRawToken=int(actual.argmax()),firstLogitMaxDelta=delta,
                  parameters=sum(x.numel() for x in model.parameters()))
    yield name+'Decoder',dec,args,['logits']
