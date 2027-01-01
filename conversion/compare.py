"""Controlled portable development experiment. No Apple inference or hardware claims."""
import concurrent.futures,json,statistics,time,torch
from pathlib import Path
from transformers import MarianMTModel,MarianTokenizer
from fetch import P,digest
from exporters.seq import Decoder
torch.set_num_threads(2)
torch.manual_seed(42)
model=MarianMTModel.from_pretrained(P/'mt',local_files_only=True,attn_implementation='eager').eval()
tokenizer=MarianTokenizer.from_pretrained(P/'mt',local_files_only=True)
decoder=Decoder(model).eval()
fixture=Path('tests/translation.srt')
def parse(block):
    i,timing,text=block.split('\n',2)
    batch=tokenizer('>>ara<< '+text,padding='max_length',max_length=64,return_tensors='pt')
    return i,timing,batch
def stream(buffered):
    blocks=iter(fixture.read_text().strip().split('\n\n'))
    if not buffered:
        for block in blocks:yield parse(block)
        return
    with concurrent.futures.ThreadPoolExecutor(1) as worker:
        pending=worker.submit(parse,next(blocks))
        for block in blocks:
            current=pending.result()
            pending=worker.submit(parse,block)
            yield current
        yield pending.result()
@torch.inference_mode()
def run(name):
    start=time.perf_counter()
    target=P/('test-'+name+'.srt')
    with target.open('w') as output:
        for i,timing,batch in stream(name in 'CD'):
            hidden=model.model.encoder(**batch).last_hidden_state
            ids=torch.zeros((1,64),dtype=torch.long)
            ids[0,0]=62801
            select=torch.zeros((1,1,64))
            for j in range(63):
                if name in 'BD':
                    select.zero_()
                    select[0,0,j]=1.
                    logits=decoder(ids,hidden,select,batch.attention_mask)
                else:
                    values=model.model.decoder(input_ids=ids,encoder_hidden_states=hidden,encoder_attention_mask=batch.attention_mask,use_cache=False).last_hidden_state
                    logits=(model.lm_head(values)+model.final_logits_bias)[:,j,:]
                token=int(logits[0,:62801].argmax())
                if token==0:break
                ids[0,j+1]=token
            else:raise ValueError('unresolved length')
            text=tokenizer.decode(ids[0,1:j+1],skip_special_tokens=True)
            output.write(f'{i}\n{timing}\n{text}\n\n')
    return time.perf_counter()-start,digest(target)
report=json.loads(Path('optimization_report.json').read_text())
runs={k:[] for k in 'ABCD'}
baseline=None
for order in ['ABCD','DCBA','BADC','CDAB']:
    for k in order:
        duration,sha=run(k)
        if baseline is None:baseline=sha
        assert sha==baseline
        runs[k].append(duration)
        print(k,duration,sha[:8],flush=True)
report['hostSRT']=dict(inputSHA256=digest(fixture),outputSHA256=baseline,seconds=runs,medianSeconds={k:statistics.median(v) for k,v in runs.items()},scope='Linux x86_64 FP32 PyTorch 2 threads. Three EN lines, greedy Arabic, 64 fixed positions. Warm model. No device, quality, thermal or full dubbing claims.')
Path('optimization_report.json').write_text(json.dumps(report,indent=2)+'\n')
