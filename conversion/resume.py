"""Check input files, compiler configuration and output hashes before resuming a conversion."""
from pathlib import Path
from fetch import digest,jobs,P
from importlib.metadata import version
import json,sys,subprocess
expected={'asr':['WhisperDecoder','WhisperEncoder'],'mt':['MarianDecoder','MarianEncoder'],'vad':['Silero16'],
          'speaker':['ECAPA'],'voice':['ToneFlow','ToneReference','ToneVocoder'],'tts':['ArabicAcoustic','ArabicTiming'],'separation':['HDemucs']}
def read(path):return json.loads(path.read_text()) if path.exists() else {}
def inputs(role):
    files=['conversion/run.py','conversion/exporters/'+role+'.py','conversion/requirements.lock','conversion/models.lock.json']
    if role in ['asr','mt']:files.append('conversion/exporters/seq.py')
    if role in ['asr','speaker','separation','vad']:files.append('.private/speech.flac')
    if role=='voice':files+=['conversion/fixture.py','.private/voice/synthetic.wav','conversion/vocoder_precision.py']
    return {f:digest(f) for f in files}
def valid(role,entry):
    if sorted(entry.get('components',{}))!=expected[role]:return False
    if role=='voice' and entry['components']['ToneVocoder'].get('precision')!='FP32':return False
    if entry['torch']!=version('torch') or entry['coremltools']!=version('coremltools'):return False
    if entry['source']['files']!=read(Path('conversion/models.lock.json'))[role]['files']:return False
    for name,comp in entry['components'].items():
        folder=P/'converted'/(name+'.mlpackage')
        if {str(f.relative_to(folder)):digest(f) for f in folder.rglob('*') if f.is_file()}!={k:v['sha256'] for k,v in comp['files'].items()}:return False
    return True
if __name__=='__main__':
    for url,path,info in jobs():
        if digest(path)!=info['sha256']:raise SystemExit('Unverified source: '+path.name)
    report=Path('conversion_report.json')
    state=Path('conversion/export-state.json')
    previous=read(state)
    for role in expected:
        entry=read(report).get(role,{})
        current=inputs(role)
        if previous.get(role)==current and valid(role,entry):
            print('Verified, reused',role,flush=True)
            continue
        if '--record-existing' not in sys.argv:
            subprocess.run([sys.executable,'conversion/run.py',role],check=True)
            if role=='voice':
                subprocess.run([sys.executable,'conversion/vocoder_precision.py','--select'],check=True)
            entry=read(report)[role]
        if not valid(role,entry):raise SystemExit('Invalid export: '+role)
        previous[role]=current
        state.write_text(json.dumps(previous,indent=2,sort_keys=True)+'\n')
        print('Recorded',role,flush=True)
