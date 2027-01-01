"""Screen real Silero compression candidates on Linux without claiming Core ML inference."""
import os
for name in ('MKL_NUM_THREADS','OMP_NUM_THREADS','OPENBLAS_NUM_THREADS'):
    os.environ[name]='1'
import collections, json, time
from pathlib import Path
import numpy as np, soundfile as sf, torch
import coremltools as ct
from coremltools.optimize import coreml as opt
from exporters.vad import VoiceDetector
from fetch import digest,P

work=P/'experiments'
work.mkdir(exist_ok=True)
original=P/'converted/Silero16.mlpackage'
detector=VoiceDetector(torch.jit.load(str(P/'vad/silero_vad.jit'),map_location='cpu').eval()._model).eval()
keymap={k.replace('.','_')+'_to_fp16':k for k,v in detector.state_dict().items() if v.numel()>1024}
audio,sr=sf.read(P/'speech.flac',dtype='float32')
assert audio.ndim==1 and sr==16000
signal=torch.nn.functional.pad(torch.from_numpy(audio)[None],(64,(-len(audio))%512))
def load(path):
    return ct.models.MLModel(str(path),skip_model_load=True,compute_units=ct.ComputeUnit.CPU_AND_NE)

@torch.inference_mode()
def predict(net):
    state=torch.zeros(2,1,128)
    probabilities=[]
    for j in range(0,len(audio),512):
        y,state=net(signal[:,j:j+576],state)
        probabilities.append(y.item())
    return np.array(probabilities)

def compare(x,y):
    return dict(maxAbsoluteProbabilityError=float(abs(x-y).max()),meanAbsoluteProbabilityError=float(abs(x-y).mean()),
                flippedAtHalf=int(np.count_nonzero((x>=.5)!=(y>=.5))))

def score(path,expanded):
    weights=opt.get_weights_metadata(expanded,weight_threshold=1024)
    # Decompressing generates fresh constant names. Resolve each tensor by shape
    # and distance to the original, including the two equal-sized recurrent matrices.
    state=detector.state_dict()
    assigned={}
    for meta in weights.values():
        array=meta.val.astype(np.float32)
        matches={k:np.linalg.norm(array-state[k].numpy())/np.linalg.norm(state[k].numpy())
                 for k in keymap.values() if tuple(state[k].shape)==array.shape}
        key=min(matches,key=matches.get)
        assert matches[key]<.5 and key not in assigned,(key,matches)
        assigned[key]=torch.from_numpy(array)
    assert set(assigned)==set(keymap.values()),weights.keys()
    candidate=VoiceDetector(torch.jit.load(str(P/'vad/silero_vad.jit'),map_location='cpu').eval()._model).eval()
    candidate.load_state_dict({**state,**assigned})
    return predict(candidate)

def run():
    np.random.seed(42)
    ref=predict(detector)
    base=score(original,load(original))
    output=dict(platform='Linux, PyTorch FP32 math with seven large weights read from each ML program; small weights and biases unchanged',
        nativePrediction='untested',fixtureSha256=digest(P/'speech.flac'),windows=len(ref),
        sourceToExtractedFP16=compare(ref,base),baselineBytes=sum(p.stat().st_size for p in original.rglob('*') if p.is_file()),
        referenceSpeechWindows=int((ref>=.5).sum()),candidates={})
    for name in ('INT8','W4A16','LUT6','LUT8','LUT6_keep_basis','LUT6_recurrent_only'):
        path=work/(name+'.mlpackage')
        t=time.monotonic()
        if name.startswith('LUT'):
            op=opt.OpPalettizerConfig(mode='kmeans',nbits=int(name[3]),weight_threshold=1024,num_kmeans_workers=1)
            selected=[key for key in keymap if (name.endswith('only') and key.startswith(('hh_','ih_'))) or
                      (not name.endswith('only') and not (name.endswith('basis') and key.startswith('basis')))]
            config=opt.OptimizationConfig(op_name_configs={key:op for key in selected})
            model=opt.palettize_weights(load(original),config)
        else:
            options=dict(dtype='int4',granularity='per_block',block_size=32) if name=='W4A16' else dict(dtype='int8')
            op=opt.OpLinearQuantizerConfig(mode='linear_symmetric',weight_threshold=1024,**options)
            model=opt.linear_quantize_weights(load(original),opt.OptimizationConfig(global_config=op))
        model.save(str(path))
        saved=load(path)
        counts=collections.Counter(op.type for block in saved.get_spec().mlProgram.functions['main'].block_specializations.values()
                                   for op in block.operations if op.type.startswith('constexpr_'))
        assert counts,name
        result=score(path,opt.decompress_weights(saved))
        info=dict(bytes=sum(p.stat().st_size for p in path.rglob('*') if p.is_file()),
                  weightSha256=digest(path/'Data/com.apple.CoreML/weights/weight.bin'),ops=counts,
                  againstExtractedFP16=compare(result,base),experimentSeconds=round(time.monotonic()-t,3))
        print(name,info,flush=True)
        output['candidates'][name]=info
        (work/'vad.json').write_text(json.dumps(output,indent=2)+'\n')
    Path('docs/evidence/vad-compression.json').write_text(json.dumps(output,indent=2)+'\n')

if __name__=='__main__': run()
