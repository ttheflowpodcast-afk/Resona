from transformers import WhisperForConditionalGeneration,WhisperProcessor
from .seq import sequence
import soundfile as sf
def build(root,report):
    path=root/'asr'
    model,info=WhisperForConditionalGeneration.from_pretrained(path,attn_implementation='eager',local_files_only=True,output_loading_info=True)
    assert not any(info.values()),info
    model.eval()
    processor=WhisperProcessor.from_pretrained(path,local_files_only=True)
    audio,sr=sf.read(root/'speech.flac',dtype='float32')
    features=processor(audio,sampling_rate=sr,return_tensors='pt').input_features
    prompt=[model.config.decoder_start_token_id]+[t for _,t in processor.get_decoder_prompt_ids(language='english',task='transcribe',no_timestamps=False)]
    ids=model.generate(features,language='en',task='transcribe',return_timestamps=True,max_new_tokens=60)
    report.update(referenceIDs=ids[0].tolist(),sampleRate=sr)
    print(processor.batch_decode(ids,decode_with_timestamps=True),flush=True)
    yield from sequence(model,dict(mel=features),prompt,report,'Whisper')
