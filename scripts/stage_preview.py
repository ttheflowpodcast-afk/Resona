"""Stage only the verified development files. Never publish, delete or replace a release."""
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

repo = 'ttheflowpodcast-afk/Resona'
url = 'repos/' + repo
tag = 'v0.1.0-dev.1'
release = url + '/releases/507465887'
revision = '23e08ac288c17421b0d0506a0711a4fec9c33f82f07162aec379bdd56954f0de'
artifact = '18430710638'
proof = json.loads(Path('docs/evidence/apple-build.json').read_text())
roles = ('vad', 'tts', 'speaker', 'asr', 'voice', 'mt')


def digest(file):
    with file.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def api(path):
    return json.loads(subprocess.check_output(['gh','api',path]))


def inventory():
    data = api(release)
    if not (data['draft'] and data['prerelease'] and data['tag_name'] == tag
            and data['target_commitish'] == revision):
        raise ValueError('Wrong release or no longer a draft')
    return {asset['name']: asset for asset in data['assets']}


def stage(folder):
    assets = inventory()
    for path in sorted(folder.iterdir()):
        name = path.name
        expected = 'sha256:' + digest(path)
        if name not in assets:
            subprocess.run(['gh','release','upload',tag,str(path),'--repo',repo],check=True)
            assets = inventory()
        asset = assets[name]
        if (asset['state'] != 'uploaded' or asset['size'] != path.stat().st_size
                or asset['digest'] != expected):
            raise ValueError('Conflicting remote asset: ' + name)
        print('Verified', name, asset['size'], flush=True)


def recover_app(folder):
    if proof['revision'] != revision or str(proof['artifactId']) != artifact:
        raise ValueError('Unexpected app revision')
    bundle = folder.parent/'build.zip'
    with bundle.open('xb') as stream:
        subprocess.run(['gh','api',url+'/actions/artifacts/'+artifact+'/zip'],stdout=stream,check=True)
    if digest(bundle) != proof['artifact']:
        raise ValueError('Build archive digest mismatch')
    with zipfile.ZipFile(bundle) as z:
        for name in ('Resona-unsigned.ipa', 'Resona-Xcode.zip'):
            item = folder/name
            item.write_bytes(z.read(name))
            if digest(item) != proof['inventory'][name]['sha256']:
                raise ValueError(name)
    with zipfile.ZipFile(folder/'Resona-unsigned.ipa') as z:
        if z.read('Payload/Resona.app/models_manifest.json') != Path('models_manifest.json').read_bytes():
            raise ValueError('Different embedded manifest')
    for path in ('models_manifest.json', 'models_manifest.schema.json', 'conversion_report.json',
                 'optimization_report.json', 'compression_report.json', 'docs/Apache-2.0.txt',
                 'docs/OpenVoice-LICENSE.txt', 'docs/TorchAudio-LICENSE.txt',
                 'docs/Silero-LICENSE.txt', 'distribution/NOTICES.txt', 'docs/evidence/apple-build.json',
                 'docs/evidence/macos-srt.json', 'docs/evidence/translation-quality.json'):
        shutil.copyfile(path, folder/Path(path).name)


def main():
    if sys.argv[1:] != ['app']:
        raise SystemExit('Expected app')
    inventory()
    if all(name in inventory() for name in proof['inventory']):
        print('Original application already staged')
        return
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)/'assets'
        folder.mkdir()
        recover_app(folder)
        stage(folder)


if __name__ == '__main__':
    main()
