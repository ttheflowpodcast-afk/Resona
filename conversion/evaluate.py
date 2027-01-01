"""Development-only CPU comparison of the 64-token projection, no phone claims."""
import json,time,statistics,torch
from pathlib import Path
from transformers import MarianMTModel,MarianTokenizer
from exporters.seq import Decoder
from fetch import P
torch.set_num_threads(2)
torch.manual_seed(42)
@torch.inference_mode()
def compare():
    model=MarianMTModel.from_pretrained(P/'mt',attn_implementation='eager').eval()
    tok=MarianTokenizer.from_pretrained(P/'mt')
    source=tok('>>ara<< I did not buy three tickets.',return_tensors='pt',padding='max_length',max_length=64)
    encoded=model.model.encoder(**source).last_hidden_state
    ids=torch.zeros(1,64,dtype=torch.long)
    ids[0,0]=model.config.decoder_start_token_id
    pick=torch.zeros(1,1,64)
    pick[0,0,0]=1.
    def full():
        h=model.model.decoder(input_ids=ids,encoder_hidden_states=encoded,encoder_attention_mask=source.attention_mask,use_cache=False).last_hidden_state
        return (model.lm_head(h)+model.final_logits_bias)[:,0]
    module=Decoder(model).eval()
    def selected():
        return module(ids,encoded,pick,source.attention_mask)
    torch.testing.assert_close(full(),selected(),atol=0.0001,rtol=0.0001)
    samples={'full':[],'selected':[]}
    for i in range(16):
        pair=[('full',full),('selected',selected)]
        for name,fn in pair[::(-1 if i%2 else 1)]:
            start=time.perf_counter_ns()
            logits=fn()
            samples[name].append((time.perf_counter_ns()-start)/1e6)
    return dict(scope='Linux CPU development fixture, FP32, warm first-token decode only',samplesMS=samples,
       medianMS={k:statistics.median(v) for k,v in samples.items()},firstToken=int(logits.argmax()),
       jointDeviceRuns='untested')
if __name__=='__main__':
    Path('optimization_report.json').write_text(json.dumps(compare(),indent=2)+'\n')
