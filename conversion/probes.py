"""Render local FP32 fixtures from pinned checkpoints for native Swift comparison."""
import importlib,json,sys,subprocess
from pathlib import Path
from fetch import P,digest,jobs

target=P/'probes'
target.mkdir(exist_ok=True)
reports=json.loads(Path('conversion_report.json').read_text())

def generate(role):
    import torch,numpy as np
    torch.set_num_threads(2)
    torch.manual_seed(42)
    spec=reports[role]
    meta=dict(source=spec['source'])
    builder=importlib.import_module('exporters.'+role).build
    with torch.inference_mode():
        for name,net,inputs,names in builder(P,meta):
            contract=spec['components'][name]
            out=target/name
            out.mkdir(exist_ok=True)
            result=net.eval()(*inputs.values())
            if not isinstance(result,tuple):result=(result,)
            outputs=dict(zip(names,result,strict=True))
            tensors={}
            for group,table in [('inputs',inputs),('outputs',outputs)]:
                assert set(contract[group])==set(table)
                tensors[group]={}
                for field,value in table.items():
                    label=contract[group][field]
                    array=value.detach().cpu().contiguous().numpy()
                    assert array.dtype=={65568:np.float32,131104:np.int32}[label['dtype']],(name,field,label,array.dtype)
                    assert list(array.shape)==label['shape'] and np.isfinite(array).all()
                    path=out/(field+'.raw')
                    array.tofile(path)
                    tensors[group][field]=dict(**label,sha256=digest(path),bytes=path.stat().st_size)
            if 'logits' in outputs:
                first=int(outputs['logits'].argmax())
                assert first==spec['firstRawToken']
                tensors['firstRawToken']=first
            tensors['package']=contract['files']
            (out/'reference.json').write_text(json.dumps(tensors,indent=2)+'\n')
            print('Reference',name,flush=True)

if __name__=='__main__':
    if len(sys.argv)==2:
        generate(sys.argv[1])
    else:
        for url,path,info in jobs():
            if digest(path)!=info['sha256']:raise ValueError(path.name)
        summary={}
        for role,spec in reports.items():
            subprocess.run([sys.executable,__file__,role],check=True)
            for name in spec['components']:
                path=target/name/'reference.json'
                summary[name]=dict(role=role,referenceSHA256=digest(path))
        assert len(summary)==12
        Path('docs/evidence/references.json').write_text(json.dumps(dict(
            sourcePrecision='FP32',nativePrediction='untested',entries=summary),indent=2)+'\n')
