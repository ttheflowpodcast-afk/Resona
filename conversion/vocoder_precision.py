"""Export an isolated FP32 vocoder candidate, leaving the baseline untouched."""
import json
from pathlib import Path
import torch
import numpy as np
import coremltools as ct
from fetch import P
from exporters.voice import build
from run import inventory

@torch.inference_mode()
def main():
    report=json.loads(Path('conversion_report.json').read_text())['voice']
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
        candidate.save(str(folder))
        outputs=candidate.get_spec().description.output
        assert len(outputs)==1 and outputs[0].name=='audio'
        sizes=inventory(folder)
        print('FP32 candidate bytes',sum(entry['bytes'] for entry in sizes.values()))
        return
    raise RuntimeError('Vocoder was not present')

if __name__=='__main__':
    main()
