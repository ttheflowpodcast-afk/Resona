"""Place verified Resona packs in an unsigned app, before it is provisioned and signed."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import tempfile
import zipfile
from check_ipa import check

PUBLIC = ('asr', 'mt', 'speaker', 'tts', 'vad', 'voice')
PERSONAL = PUBLIC + ('separation',)
APP = 'Payload/Resona.app/'
FOLDER = APP + 'EmbeddedModels/'
NOTICE = ['distribution/NOTICES.txt', 'docs/Apache-2.0.txt', 'docs/OpenVoice-LICENSE.txt',
          'docs/Silero-LICENSE.txt', 'docs/TorchAudio-LICENSE.txt', 'distribution/Whisper-LICENSE.txt']


def sha(stream):
    h = hashlib.sha256()
    while True:
        chunk = stream.read(1048576)
        if not chunk:
            return h.hexdigest()
        h.update(chunk)


def packs(roles):
    catalog = json.loads(Path('models_manifest.json').read_text())
    items = {p['role']: p for p in catalog['packs']}
    if set(items) != set(PERSONAL) or any(items[r]['name'] != r+'.resonapack' for r in roles):
        raise ValueError('Unexpected catalog')
    return [items[r] for r in roles]


def validate(pack, stream):
    total = hashlib.sha256()
    count = 0
    for member in pack['files']:
        h = hashlib.sha256()
        left = member['bytes']
        while left:
            buf = stream.read(min(1048576, left))
            if not buf:
                raise ValueError('Truncated '+member['name'])
            left -= len(buf)
            count += len(buf)
            h.update(buf)
            total.update(buf)
        if h.hexdigest() != member['sha256']:
            raise ValueError('Damaged '+member['name'])
    if stream.read(1) or count != pack['bytes'] or total.hexdigest() != pack['sha256']:
        raise ValueError('Invalid '+pack['name'])


def extract(archive, destination):
    expected = json.loads(Path('distribution/preview-assets.json').read_text())['Resona-models.zip']
    with archive.open('rb') as stream:
        if sha(stream) != expected:
            raise ValueError('Unexpected release archive')
    destination.mkdir(exist_ok=True, parents=True)
    with zipfile.ZipFile(archive) as src:
        for pack in packs(PUBLIC):
            target = destination/pack['name']
            with src.open(pack['name']) as stream:
                validate(pack, stream)
            if target.exists():
                with target.open('rb') as stream:
                    validate(pack, stream)
                continue
            with src.open(pack['name']) as stream, target.open('xb') as out:
                shutil.copyfileobj(stream, out, 1048576)
            print('Prepared', target.name, flush=True)


def verify(ipa, roles, revision):
    check(ipa, revision)
    with zipfile.ZipFile(ipa) as z:
        info = plistlib.loads(z.read(APP+'Info.plist'))
        if info['CFBundleShortVersionString'] != '0.2.0' or info['CFBundleVersion'] != '2':
            raise ValueError('Unexpected application version')
        if any('_CodeSignature/' in name or name.endswith('.mobileprovision') for name in z.namelist()):
            raise ValueError('Expected unsigned payload')
        expected = {FOLDER+p['name'] for p in packs(roles)}
        if expected != {n for n in z.namelist() if n.endswith('.resonapack')}:
            raise ValueError('Incorrect embedded model list')
        for pack in packs(roles):
            with z.open(FOLDER+pack['name']) as stream:
                validate(pack,stream)
        for file in NOTICE:
            if z.read(FOLDER+Path(file).name) != Path(file).read_bytes():
                raise ValueError('License mismatch')
    print('Verified all embedded packs:', ', '.join(roles),flush=True)


def package(base, source, destination, roles, revision):
    if 'separation' in roles and os.environ.get('GITHUB_ACTIONS'):
        raise ValueError('No separation weights on the public runner')
    check(base, revision)
    if destination.exists():
        raise FileExistsError(destination)
    destination.parent.mkdir(exist_ok=True,parents=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        result = Path(temp)/destination.name
        with zipfile.ZipFile(base) as src, zipfile.ZipFile(result,'x') as dst:
            for entry in src.infolist():
                if entry.filename.endswith('.resonapack') or '_CodeSignature/' in entry.filename:
                    raise ValueError('Expected an unsigned base without model packs')
                dst.writestr(entry,src.read(entry))
            def add(name,stream):
                entry = zipfile.ZipInfo(FOLDER+name, date_time=(2027,1,1,0,0,0))
                entry.external_attr = 0o100644 << 16
                entry.compress_type = zipfile.ZIP_DEFLATED
                with dst.open(entry,'w') as out:
                    shutil.copyfileobj(stream,out,1048576)
            for permanent in NOTICE:
                with open(permanent,'rb') as stream:
                    add(Path(permanent).name,stream)
            for pack in packs(roles):
                path = source/pack['name']
                if path.is_symlink():
                    raise ValueError('Expected a regular pack')
                with path.open('rb') as stream:
                    validate(pack,stream)
                    stream.seek(0)
                    add(path.name,stream)
                print('Embedded',pack['name'],flush=True)
        verify(result,roles,revision)
        result.rename(destination)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    sub=parser.add_subparsers(dest='mode',required=True)
    prepare=sub.add_parser('extract')
    prepare.add_argument('archive',type=Path)
    prepare.add_argument('folder',type=Path)
    for mode in ('package','verify'):
        task=sub.add_parser(mode)
        task.add_argument('ipa',type=Path)
        task.add_argument('--revision',required=True)
        task.add_argument('--personal',action='store_true')
        if mode=='package':
            task.add_argument('--base',type=Path,required=True)
            task.add_argument('--folder',type=Path,required=True)
    args=parser.parse_args()
    if args.mode=='extract':
        extract(args.archive, args.folder)
    elif args.mode=='package':
        package(args.base,args.folder,args.ipa,PERSONAL if args.personal else PUBLIC,args.revision)
    else:
        verify(args.ipa,PERSONAL if args.personal else PUBLIC,args.revision)
