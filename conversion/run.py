import sys,json,platform,time,os
from pathlib import Path
import torch, numpy as np, coremltools as ct
from fetch import digest,P
import soundfile as sf
torch.set_num_threads(2)
torch.manual_seed(42)
lock=json.loads(Path('conversion/models.lock.json').read_text())
dest=P/'converted'
dest.mkdir(exist_ok=True)
def inventory(folder):
    return {str(p.relative_to(folder)):{'bytes':p.stat().st_size,'sha256':digest(p)} for p in sorted(folder.rglob('*')) if p.is_file()}
def write():
    tmp=Path('conversion_report.tmp')
    tmp.write_text(json.dumps(reports,indent=2,sort_keys=True)+'\n')
    tmp.replace('conversion_report.json')
@torch.inference_mode()
def export(role):
    for name,info in lock[role]['files'].items():
        if digest(P/role/Path(name).name)!=info['sha256']:raise ValueError(name)
    entry=reports[role]=dict(source=lock[role],torch=torch.__version__,coremltools=ct.__version__,
            platform=platform.system()+' '+platform.machine(),nativePrediction='untested',
            command='python conversion/run.py '+role, components={})
    if role in ['asr','vad']:entry['speechFixtureSHA256']=digest(P/'speech.flac')
    build=__import__('exporters.'+role,fromlist=['build']).build
    for key,model,inputs,outputs in build(P,entry):
        start=time.monotonic()
        model.eval()
        args=tuple(inputs.values())
        traced=torch.jit.trace(model,args,strict=True,check_trace=False)
        def as_tuple(x):return x if isinstance(x,tuple) else (x,)
        ref=as_tuple(model(*args))
        pred=as_tuple(traced(*args))
        for a,b in zip(ref,pred,strict=True):torch.testing.assert_close(a,b,atol=1e-5,rtol=1e-5)
        spec=[ct.TensorType(name=k,shape=tuple(v.shape),dtype=np.int32 if v.dtype==torch.int32 else np.float32)
              for k,v in inputs.items()]
        cm=ct.convert(traced,inputs=spec,outputs=[ct.TensorType(name=n,dtype=np.float32) for n in outputs],
            convert_to='mlprogram',minimum_deployment_target=ct.target.iOS18,
            compute_precision=ct.precision.FLOAT16,compute_units=ct.ComputeUnit.CPU_AND_NE,skip_model_load=True)
        path=dest/(key+'.mlpackage')
        cm.save(str(path))
        checked=ct.models.MLModel(str(path),skip_model_load=True,compute_units=ct.ComputeUnit.CPU_AND_NE).get_spec()
        assert checked.WhichOneof('Type')=='mlProgram'
        assert [o.name for o in checked.description.output]==outputs
        def contract(features):
            return {f.name:dict(shape=list(f.type.multiArrayType.shape),dtype=f.type.multiArrayType.dataType) for f in features}
        files=inventory(path)
        entry['components'][key]=dict(inputs=contract(checked.description.input),outputs=contract(checked.description.output),
           seconds=time.monotonic()-start,files=files,bytes=sum(v['bytes'] for v in files.values()),
           traceMaxError=max((x-y).abs().max().item() for x,y in zip(ref,pred)))
        write()
        print(key,entry['components'][key]['bytes'],flush=True)
        del traced,cm,checked
if __name__=='__main__':
    out=Path('conversion_report.json')
    reports=json.loads(out.read_text()) if out.exists() else {}
    for role in sys.argv[1:]:
        export(role)
