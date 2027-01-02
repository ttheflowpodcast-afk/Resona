"""Verify the six permitted development packs independently of the full production gate."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile
from preview_models import archive_name, verify_packs, notices, digest
from check_ipa import check


def verify(directory):
    expected = json.loads(Path('distribution/preview-assets.json').read_text())
    if set(p.name for p in directory.iterdir()) != set(expected) | {'SHA256SUMS'}:
        raise ValueError('File inventory')
    sums = ''.join(expected[k]+'  '+k+'\n' for k in sorted(expected))
    if (directory/'SHA256SUMS').read_bytes() != sums.encode():
        raise ValueError('Expected checksum file')
    for name, sha in expected.items():
        if digest(directory/name) != sha:
            raise ValueError('Unexpected digest '+name)
    proof = json.loads(Path('docs/evidence/apple-build.json').read_text())
    check(directory/'Resona-unsigned.ipa',proof['revision'])
    with zipfile.ZipFile(directory/'Resona-Xcode.zip') as archive:
        if archive.testzip() or archive.read('models_manifest.json') != (directory/'models_manifest.json').read_bytes():
            raise ValueError('Invalid source archive')
    names = verify_packs(directory)
    with zipfile.ZipFile(directory/archive_name) as archive:
        expected_names = set(names) | {Path(p).name for p in notices}
        if set(archive.namelist()) != expected_names or len(expected_names) != len(archive.namelist()):
            raise ValueError('Unexpected model ZIP entry')
        for name in names:
            with archive.open(name) as source:
                if hashlib.file_digest(source, 'sha256').hexdigest() != expected[name]:
                    raise ValueError('Different model ZIP contents')
        for name in notices:
            if archive.read(Path(name).name) != Path(name).read_bytes():
                raise ValueError('Unexpected metadata in ZIP')
    print('Verified 23 downloads including 6 individual models, combined ZIP, IPA, Xcode and checksum list')


if __name__=='__main__':
    verify(Path(sys.argv[1]))
