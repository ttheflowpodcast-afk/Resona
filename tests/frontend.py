import json,ctypes,torch,numpy as np,soundfile as sf
from transformers import WhisperProcessor
from pathlib import Path
torch.set_num_threads(2)
proc=WhisperProcessor.from_pretrained('.private/asr',local_files_only=True)
x,sr=sf.read('.private/speech.flac',dtype='float32')
ref=proc(x,sampling_rate=sr,return_tensors='np').input_features
weights=np.ascontiguousarray(proc.feature_extractor.mel_filters.T,dtype=np.float32)
result=np.zeros_like(ref)
lib=ctypes.CDLL('.build/libfrontend.so')
array=np.ctypeslib.ndpointer(dtype=np.float32,flags='C_CONTIGUOUS')
lib.resona_mel.argtypes=[array,ctypes.c_size_t]*3
assert lib.resona_mel(x,x.size,weights,weights.size,result,result.size)==0
delta=np.abs(ref-result)
print('Rust vs Python mel',float(delta.max()),float(delta.mean()))
assert delta.max()<.002 and delta.mean()<.00001
