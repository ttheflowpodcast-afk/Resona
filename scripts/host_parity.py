"""Re-export public checkpoints on a disposable Mac. Publish only numeric diagnostics.

Run one role at a time so a failed conversion or prediction is isolated. Models,
reference inputs and captured Python output stay in an ephemeral working directory.
"""
import argparse, json, os, platform, shutil, subprocess, sys, tempfile
from importlib.metadata import version
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/'conversion'))
from fetch import jobs, fetch, digest
from mt_safe import obtain, SHA

def read(path):
    return json.loads(Path(path).read_text())

def compare_files(expected, actual):
    return {path: expected.get(path)==actual.get(path) for path in sorted(set(expected)|set(actual))}

def run_step(args, name, timeout=600):
    with open(name+'.log','wb') as out:
        result = subprocess.run(args, stdout=out, stderr=subprocess.STDOUT, timeout=timeout)
    if result.returncode:
        # Print exception class and diagnostic without logging model content or signed URLs.
        log=Path(name+'.log').read_text(errors='replace').splitlines()
        for line in reversed(log):
            if any(word in line for word in ('Error:', 'Exception:', 'error:', 'failure:', 'Fatal error:')) and 'http' not in line:
                print(name, line[:300], flush=True)
                break
        raise RuntimeError(f'{name} exited {result.returncode}')

def prepare_role(role, retest):
    for url, path, info in jobs():
        if path.parts[1] == role or (path.name == 'speech.flac' and role in {'asr','vad','speaker','separation'}):
            fetch((url,path,info))
    if role == 'mt' and (retest or platform.machine()=='x86_64'):
        verified=read(root/'docs/evidence/marian-safe.json')
        if verified['sha256']!=SHA or verified['matchCount']!=258 or digest(Path('.private/mt/pytorch_model.bin'))!=verified['originalSHA256']:
            raise ValueError('Translation equivalence check unavailable')
        obtain(Path('.private/mt/model.safetensors'))
    if role == 'voice':
        run_step([sys.executable,'conversion/fixture.py'],'synthetic')
    run_step([sys.executable,'conversion/run.py',role],'export-'+role)
    run_step([sys.executable,'conversion/probes.py',role],'reference-'+role)

def select_vocoder_candidate(spec):
    # This is called only within a temporary working directory, after the
    # original source reference was generated. Do not change any reference tensor.
    run_step([sys.executable,'conversion/vocoder_precision.py'],'vocoder-fp32')
    name='ToneVocoder'
    new=Path('.private/experiments/fp32/ToneVocoder.mlpackage')
    files={str(path.relative_to(new)):{'sha256':digest(path),'bytes':path.stat().st_size}
           for path in new.rglob('*') if path.is_file()}
    if set(files)!=set(spec['files']):
        raise ValueError('Candidate file list differs')
    active=Path('.private/converted/ToneVocoder.mlpackage')
    active.rename(active.with_suffix('.baseline'))
    new.rename(active)
    reference=Path('.private/probes')/name/'reference.json'
    ref=read(reference)
    ref['package']=files
    reference.write_text(json.dumps(ref,indent=2)+'\n')
    spec['files']=files

def compare_component(name, baseline, candidate, native):
    folder=Path('.private/probes')/name
    path=folder/'reference.json'
    ref=read(path)
    if ref['package'] != candidate['files']:
        raise ValueError('Reference and export are not the same model')
    for filename, record in candidate['files'].items():
        if digest(Path('.private/converted')/(name+'.mlpackage')/filename) != record['sha256']:
            raise ValueError('Model content changed')
    for group in ('inputs','outputs'):
        if candidate[group] != baseline[group]:
            raise ValueError(f'Incompatible {group}')
        for key, item in ref[group].items():
            if digest(folder/(key+'.raw')) != item['sha256']:
                raise ValueError(f'Fixture changed: {key}')
    matches=compare_files(baseline['files'], candidate['files'])
    record=dict(exactFiles=matches, samePackage=all(matches.values()), referenceSHA256=digest(path),
                runtime='untested', outputs=[])
    if not native:
        return record
    index={'entries':{name:{'referenceSHA256':record['referenceSHA256']}}}
    Path('docs/evidence/references.json').write_text(json.dumps(index))
    report=Path('.build/single.json')
    report.unlink(missing_ok=True)
    try:
        run_step(['.build/native-probe','--single'],'swift-'+name,240)
        record['runtime']='passed'
    except (RuntimeError,subprocess.TimeoutExpired) as error:
        print(str(error),flush=True)
        record['runtime']='failed'
    if report.exists():
        output=read(report)
        results=output['comparisons']
        if output['allowGPU'] or not results or {x['output'] for x in results} != set(candidate['outputs']) or any(x['component']!=name for x in results):
            raise ValueError('Prediction report mismatch')
        record['outputs']=results
        if not all(x['passed'] for x in results):
            record['runtime']='failed'
    elif record['runtime']=='passed':
        raise ValueError('Missing prediction report')
    return record

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--verify-inputs',action='store_true',help='Read and check existing local test vectors only')
    parser.add_argument('--retest',action='store_true',help='Only retest MT and voice with a separate FP32 vocoder')
    args=parser.parse_args()
    if args.verify_inputs and args.retest:
        parser.error('The retest requires fresh, isolated conversions')
    roles=('mt','voice') if args.retest else ('vad','mt','asr','speaker','tts','voice','separation')
    native=not args.verify_inputs
    baseline=read(root/'conversion_report.json')
    public=read(root/'conversion/models.lock.json')
    if native and platform.system()!='Darwin':
        raise SystemExit('Native inference requires macOS')
    summary={'host':platform.system()+' '+platform.machine(),'macOS':platform.mac_ver()[0],
             'computePolicy':'cpuAndNeuralEngine','components':{},'errors':{},
             'versions': {k:version(k) for k in ('coremltools','torch','torchaudio','numpy','transformers','sentencepiece')}}
    with tempfile.TemporaryDirectory() as temp:
        if native:
            os.chdir(temp)
            shutil.copytree(root/'conversion', 'conversion', ignore=shutil.ignore_patterns('__pycache__'))
            for directory in ('.build','.private','docs/evidence'):
                Path(directory).mkdir(parents=True)
            subprocess.run(['xcrun','swiftc','-O','-swift-version','6','-parse-as-library',
                str(root/'ios_app/Sources/CoreML/ModelFactory.swift'), str(root/'scripts/NativeProbe.swift'),
                '-o','.build/native-probe'],check=True)
        else:
            os.chdir(root)
        for role in roles:
            try:
                print('Checking',role,flush=True)
                if native:
                    prepare_role(role,args.retest)
                item=read('conversion_report.json')[role]
                keys=('model','revision','files','implementation')
                if any(item['source'].get(k)!=public[role].get(k) or
                       baseline[role]['source'].get(k)!=public[role].get(k) for k in keys):
                    raise ValueError('Unexpected source revision')
                expected=baseline[role]['components']
                if set(item['components'])!=set(expected):
                    raise ValueError('Unexpected components')
                for key, component in item['components'].items():
                    fp32=key=='ToneVocoder' and (args.retest or expected[key].get('precision')=='FP32')
                    if fp32 and native:
                        select_vocoder_candidate(component)
                    result=compare_component(key,expected[key],component,native)
                    result['precision']='FP32' if fp32 else 'FP16'
                    result['packageBytes']=sum(item['bytes'] for item in component['files'].values())
                    if role=='mt' and native and Path('.private/mt/model.safetensors').exists():
                        result['safeInputSHA256']=SHA
                    summary['components'][key]=result
                    print(key,result['runtime'],'exact package:',result['samePackage'],flush=True)
            except Exception as error:
                summary['errors'][role]=type(error).__name__
                print('Failed at',role,type(error).__name__,flush=True)
            finally:
                if native:
                    print('PARITY',json.dumps({role:{k:v for k,v in summary['components'].items() if k in baseline[role]['components']}}),flush=True)
        os.chdir(root)
    if native:
        Path('.build').mkdir(exist_ok=True)
        Path('.build/host-parity.json').write_text(json.dumps(summary,indent=2)+'\n')
    entries=summary['components']
    if summary['errors'] or len(entries)!=sum(len(baseline[r]['components']) for r in roles) or any((s['runtime']!='passed' if native else not s['samePackage']) for s in entries.values()):
        raise SystemExit('Incomplete checks. See individual role results.')
    print('Native comparison only. Release qualification requires exact package bytes and full quality checks.' if native else 'All twelve local inventories and test vectors match. Native prediction not executed.')

if __name__=='__main__':
    main()
