"""Export an isolated FP32 vocoder candidate, leaving the baseline untouched."""
import json,sys,time,shutil
from pathlib import Path
import torch
import numpy as np
import coremltools as ct
from fetch import P
from exporters.voice import build
from run import inventory

@torch.inference_mode()
def main():
    reports=json.loads(Path('conversion_report.json').read_text())
    report=reports['voice']
    start=time.monotonic()
    expected=report['components']['ToneVocoder']
    for key,net,inputs,names in build(P,report):
        if key!='ToneVocoder':
            continue
        assert names==['audio'] and list(inputs)==['latent']
        latent=inputs['latent']
        assert expected['inputs']['latent']['shape']==list(latent.shape)
        net.eval()
        traced=torch.jit.trace(net,(latent,),strict=True,check_trace=False)
        torch.testing.assert_close(net(latent),traced(latent),atol=1e-5,rtol=1e-5)
        candidate=ct.convert(traced,convert_to='mlprogram',minimum_deployment_target=ct.target.iOS18,
            compute_units=ct.ComputeUnit.CPU_AND_NE,compute_precision=ct.precision.FLOAT32,skip_model_load=True,
            inputs=[ct.TensorType(name='latent',shape=tuple(latent.shape),dtype=np.float32)],
            outputs=[ct.TensorType(name='audio',dtype=np.float32)])
        folder=P/'experiments'/'fp32'/'ToneVocoder.mlpackage'
        folder.parent.mkdir(exist_ok=True,parents=True)
        if folder.exists():
            shutil.rmtree(folder)
        candidate.save(str(folder))
        outputs=candidate.get_spec().description.output
        assert len(outputs)==1 and outputs[0].name=='audio'
        sizes=inventory(folder)
        size=sum(entry['bytes'] for entry in sizes.values())
        print('FP32 candidate bytes',size)
        if '--select' in sys.argv:
            # Only the final voice decoder changes. Keep all other learned stages at FP16.
            actual=candidate.get_spec().description
            for group,features in [('inputs',actual.input),('outputs',actual.output)]:
                interface={v.name:{'shape':list(v.type.multiArrayType.shape),'dtype':v.type.multiArrayType.dataType} for v in features}
                if interface!=expected[group]:
                    raise ValueError('Candidate interface differs')
            destination=P/'converted'/'ToneVocoder.mlpackage'
            backup=P/'experiments'/'vocoder-backups'/str(time.time_ns())
            backup.mkdir(parents=True)
            destination.rename(backup/destination.name)
            try:
                folder.rename(destination)
                expected.update(precision='FP32',seconds=time.monotonic()-start,files=sizes,bytes=size,
                    traceMaxError=float((net(latent)-traced(latent)).abs().max()),
                    command='python conversion/vocoder_precision.py --select')
                report['nativePrediction']='untested'
                temp=Path('conversion_report.tmp')
                temp.write_text(json.dumps(reports,indent=2,sort_keys=True)+'\n')
                temp.replace('conversion_report.json')
            except BaseException:
                if destination.exists():
                    destination.rename(folder)
                (backup/destination.name).rename(destination)
                raise
        return
    raise RuntimeError('Vocoder was not present')

if __name__=='__main__':
    main()
