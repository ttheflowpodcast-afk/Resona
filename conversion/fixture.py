"""Local artificial reference for conversion tests, never shipped."""
import ctypes as c
import espeakng_loader as loader
import wave
from pathlib import Path
lib=c.CDLL(loader.get_library_path())
sr=lib.espeak_Initialize(2,0,str(Path(loader.get_data_path()).parent).encode(),0)
assert sr==22050 and lib.espeak_SetVoiceByName(b'ar')==0
pcm=bytearray()
@c.CFUNCTYPE(c.c_int,c.POINTER(c.c_short),c.c_int,c.c_void_p)
def collect(samples,count,events):
    if samples and count:pcm.extend(c.string_at(samples,count*2))
    return 0
lib.espeak_SetSynthCallback(collect)
text='أهلاً وسهلاً بكم في هذا الاختبار. هذه جملة باللغة العربية لاختبار النطق والتوقيت.'.encode()
assert lib.espeak_Synth(text,len(text)+1,0,1,0,1,None,None)==0
with wave.open('.private/voice/synthetic.wav','wb') as f:
    f.setparams((1,2,sr,0,'NONE',''))
    f.writeframes(pcm)
print('artificial samples',len(pcm)//2)
