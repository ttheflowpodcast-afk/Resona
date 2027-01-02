"""Create a deterministic ZIP, and stage only files verified with the app's frozen catalog."""
import json
from pathlib import Path
import shutil
import sys
import tempfile
import zipfile
from stage_preview import digest, inventory, roles, stage, proof

archive_name = 'Resona-models.zip'
notices = ('docs/Apache-2.0.txt', 'docs/OpenVoice-LICENSE.txt', 'docs/Silero-LICENSE.txt',
           'docs/TorchAudio-LICENSE.txt', 'distribution/NOTICES.txt', 'models_manifest.json',
           'models_manifest.schema.json', 'distribution/Development.md')


def verify_packs(directory):
    records = json.loads(Path('models_manifest.json').read_bytes())['packs']
    allowed = {p['name']: p for p in records if p['role'] in roles}
    if set(allowed) != {role+'.resonapack' for role in roles}:
        raise ValueError('Unexpected model subset')
    for name, record in allowed.items():
        path = directory / name
        if (not path.is_file() or path.is_symlink() or path.stat().st_size != record['bytes']
                or digest(path) != record['sha256']):
            raise ValueError('Mismatched model: '+name)
    return sorted(allowed)


def bundle(folder, names):
    zip_path = folder / archive_name
    with zipfile.ZipFile(zip_path,'x',compression=zipfile.ZIP_STORED) as archive:
        for path in [Path(p) for p in notices]+[folder / name for name in names]:
            info = zipfile.ZipInfo(path.name, date_time=(2027,1,1,0,0,0))
            info.external_attr = 0o100644 << 16
            with path.open('rb') as source, archive.open(info,'w') as writer:
                shutil.copyfileobj(source, writer, 1024**2)
    return zip_path


def main():
    directory = Path('.build/preview')
    names = verify_packs(directory)
    if sys.argv[1:] == ['--inventory']:
        path = bundle(directory, names)
        print(path, path.stat().st_size, digest(path))
        return
    if sys.argv[1:] != ['--stage']:
        raise SystemExit('Choose --inventory or --stage')
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        for name in names:
            shutil.copyfile(directory/name,folder/name)
        bundle(folder, names)
        expected = json.loads(Path('distribution/preview-assets.json').read_text())
        before = inventory()
        required = set(expected) - set(names) - {archive_name}
        for name in required:
            if name not in before or before[name]['digest'] != 'sha256:'+expected[name]:
                raise ValueError('Missing or unexpected existing asset '+name)
        if not set(before).issubset(set(expected)|{'SHA256SUMS'}):
            raise ValueError('Unexpected asset in draft')
        for file in folder.iterdir():
            if digest(file) != expected[file.name]:
                raise ValueError('Unverified file: '+file.name)
        sums = ''.join(expected[k]+'  '+k+'\n' for k in sorted(expected))
        (folder/'SHA256SUMS').write_text(sums)
        stage(folder)


if __name__ == '__main__':
    main()
