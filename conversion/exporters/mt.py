from transformers import MarianMTModel,MarianTokenizer
from .seq import sequence
def build(root,report):
    path=root/'mt'
    tokenizer=MarianTokenizer.from_pretrained(path,local_files_only=True)
    model,info=MarianMTModel.from_pretrained(path,local_files_only=True,attn_implementation='eager',output_loading_info=True)
    assert not any(info.values()),info
    model.eval()
    text='>>ara<< I did not buy three tickets.'
    batch=tokenizer(text,return_tensors='pt',padding='max_length',max_length=64)
    generated=model.generate(**batch,max_new_tokens=40,num_beams=1)
    report.update(test=text,referenceIDs=generated[0].tolist(),reference=tokenizer.decode(generated[0],skip_special_tokens=True),
                  firstInputIDs=batch.input_ids[0,:10].tolist())
    print(report['reference'],flush=True)
    yield from sequence(model,dict(tokens=batch.input_ids.int(),mask=batch.attention_mask.int()),[model.config.decoder_start_token_id],report,'Marian')
