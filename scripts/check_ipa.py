"""Reject mismatched simulator binaries, app identity, resources and source revisions."""
import plistlib,subprocess,zipfile,struct
from pathlib import Path
def check(ipa,revision):
    prefix='Payload/Resona.app/'
    with zipfile.ZipFile(ipa) as bundle:
        if bundle.testzip() or len(set(bundle.namelist()))!=len(bundle.namelist()):raise ValueError('Invalid zip')
        info=plistlib.loads(bundle.read(prefix+'Info.plist'))
        if info['CFBundleExecutable']!='Resona' or info['CFBundleDisplayName']!='Resona':raise ValueError('App name')
        if info['CFBundleIdentifier']!='org.resona.provisional.dev.ef048191':raise ValueError('Unexpected development bundle ID')
        if info.get('DTPlatformName')!='iphoneos' or info.get('MinimumOSVersion')!='18.0':raise ValueError('Wrong platform')
        if info.get('ResonaRevision')!=revision:raise ValueError('Source revision')
        if bundle.read(prefix+'models_manifest.json')!=Path('models_manifest.json').read_bytes():raise ValueError('Model catalog')
        if not bundle.read(prefix+'Assets.car'):raise ValueError('Asset catalog')
        binary=bundle.read(prefix+'Resona')
        if len(binary)<32 or struct.unpack_from('<II',binary)!=(0xfeedfacf,0x0100000c):raise ValueError('Expected thin ARM64 Mach-O')
        if struct.unpack_from('<I',binary,12)[0]!=2:raise ValueError('Expected an executable')
        print('Checked iPhone ARM64 identity, resources, model catalog, source',revision)
if __name__=='__main__':
    check(Path('.build/Resona-unsigned.ipa'),subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip())
