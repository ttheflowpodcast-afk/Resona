"""Rebuild the licensed subset without copying weights into Git or staging source media."""
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/'conversion'))
from fetch import jobs, fetch, digest

roles = ('vad', 'tts', 'speaker', 'asr', 'voice', 'mt')


def rebuild():
    inputs = [job for job in jobs() if job[1].parts[1] in roles or job[1].name == 'speech.flac']
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(fetch, inputs))
    subprocess.run([sys.executable, 'conversion/fixture.py'], check=True)
    for role in roles:
        subprocess.run([sys.executable, 'conversion/run.py', role], check=True)
        if role == 'voice':
            subprocess.run([sys.executable, 'conversion/vocoder_precision.py', '--select'], check=True)
    subprocess.run([sys.executable, 'conversion/sidecars.py'], check=True)


def collect():
    from restore_layout import layout
    recipes = json.loads((root/'distribution/layout.json').read_text())
    catalog = json.loads((root/'models_manifest.json').read_text())['packs']
    out = Path('.build/preview')
    out.mkdir(exist_ok=True, parents=True)
    for pack in catalog:
        role = pack['role']
        if role not in roles:
            continue
        for component in pack['components']:
            layout(Path('.private/converted')/(component+'.mlpackage'), recipes[component])
        with tempfile.NamedTemporaryFile(dir=out, delete=False) as stream:
            temp = Path(stream.name)
            for item in pack['files']:
                name = item['name']
                if '.mlpackage/' in name:
                    source = Path('.private/converted') / name
                elif name in ('marian.json', 'whisper.json'):
                    source = Path('.private') / name
                else:
                    source = Path('.private') / role / name
                if source.stat().st_size != item['bytes'] or digest(source) != item['sha256']:
                    raise ValueError(f'Failed original file verification: {role}/{name}')
                with source.open('rb') as file:
                    shutil.copyfileobj(file, stream, 1024**2)
        if temp.stat().st_size != pack['bytes'] or digest(temp) != pack['sha256']:
            raise ValueError(f'Failed pack verification: {role}')
        temp.replace(out / pack['name'])
        print('Reproduced', pack['name'], pack['bytes'], flush=True)


if __name__ == '__main__':
    if sys.argv[1:] == ['--rebuild']:
        if root != Path.cwd() or Path('.private').exists():
            raise SystemExit('Rebuild in a fresh checkout only')
        rebuild()
    elif sys.argv[1:] != ['--verify-existing']:
        raise SystemExit('Choose --rebuild or --verify-existing')
    collect()
