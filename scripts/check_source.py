from pathlib import Path
import subprocess,sys
blocked={'.mlmodel','.safetensors','.zip','.mp4','.mp3','.m4a','.flac','.pt','.pth','.wav','.onnx','.key','.p12','.bin','.ipa','.resonapack','.ckpt','.jit','.mobileprovision','.a','.raw','.mlmodelc','.pcm','.mpg','.caf','.mov','.mkv','.npy','.npz'}
for name in subprocess.check_output(['git','ls-files','-z']).decode().split('\0'):
    if not name:continue
    p=Path(name)
    if p.is_symlink() or p.suffix.lower() in blocked or any(part in {'.private','.build','target','.env'} or part.endswith(('.mlpackage','.mlmodelc')) for part in p.parts) or p.stat().st_size>2000000:
        sys.exit('Unsafe source file '+name)
print('Source inventory OK')
