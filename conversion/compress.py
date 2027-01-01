from pathlib import Path
import json
import coremltools as ct
import coremltools.optimize.coreml as opt
from fetch import P,digest
out=P/'compressed'
out.mkdir(exist_ok=True)
results={}
for folder in sorted((P/'converted').glob('*.mlpackage')):
    model=ct.models.MLModel(str(folder),skip_model_load=True,compute_units=ct.ComputeUnit.CPU_AND_NE)
    config=opt.OptimizationConfig(global_config=opt.OpLinearQuantizerConfig(mode='linear_symmetric',dtype='int8',weight_threshold=1024))
    quant=opt.linear_quantize_weights(model,config)
    dest=out/folder.name
    quant.save(str(dest))
    ops=quant.get_spec().mlProgram.functions['main'].block_specializations
    counts=sum(op.type.startswith('constexpr_') for b in ops.values() for op in b.operations)
    results[folder.stem]=dict(bytes=sum(p.stat().st_size for p in dest.rglob('*') if p.is_file()),
        weightDigest=digest(dest/'Data/com.apple.CoreML/weights/weight.bin'),constantOps=counts,quality='untested')
    Path('compression_report.json').write_text(json.dumps(results,indent=2)+'\n')
