from sentencepiece import sentencepiece_model_pb2 as sp
from fetch import P
import json

def marian():
    model=sp.ModelProto.FromString((P/'mt/source.spm').read_bytes())
    assert model.trainer_spec.model_type==1 and model.normalizer_spec.name=='nmt_nfkc'
    v=json.loads((P/'mt/vocab.json').read_text())
    tokens=['']*len(v)
    for piece,index in v.items():tokens[index]=piece
    scores={p.piece:p.score for p in model.pieces if p.type==1}
    (P/'marian.json').write_text(json.dumps(dict(tokens=tokens,scores=scores),ensure_ascii=False))

if __name__=='__main__':
    marian()
    from transformers import WhisperProcessor
    proc=WhisperProcessor.from_pretrained(P/'asr',local_files_only=True)
    tok=proc.tokenizer
    import base64
    pieces=[base64.b64encode(bytes(tok.byte_decoder[c] for c in tok.convert_ids_to_tokens(i))).decode() for i in range(50257)]
    (P/'whisper.json').write_text(json.dumps(dict(pieces=pieces,filters=proc.feature_extractor.mel_filters.T.tolist())))
