"""Host-only mux proof: synthetic video and the second translated cue rendered with stock voice."""
import subprocess,json,hashlib
from pathlib import Path
from tempfile import TemporaryDirectory
def execute(*params):
    return subprocess.run(params,check=True,capture_output=True).stdout
def run(*args):
    return execute('ffmpeg','-v','error','-nostdin','-y',*args)
def packets(path):
    return json.loads(execute('ffprobe','-v','error','-select_streams','v:0','-show_packets','-show_entries',
        'packet=pts_time,dts_time,duration_time,data_hash','-show_data_hash','sha256','-of','json',path))['packets']
with TemporaryDirectory() as td:
    base=Path(td)
    src=base/'source.mp4'
    sub=base/'sub.srt'
    out=Path('.private/mux-test.mp4')
    timing,phrase=Path('.private/test-D.srt').read_text().strip().split('\n\n')[1].split('\n')[1:]
    tts=json.loads(Path('conversion_report.json').read_text())['tts']
    assert phrase==tts['phrase'] and timing=='00:00:04,125 --> 00:00:06,000'
    assert hashlib.sha256(Path('.private/arabic-test.wav').read_bytes()).hexdigest()==tts['waveSHA256']
    assert tts['frames']*256/24000<=1.875
    sub.write_text('1\n'+timing+'\n'+phrase+'\n\n')
    run('-f','lavfi','-i','testsrc2=s=320x180:rate=25:duration=7','-c:v','libx264','-pix_fmt','yuv420p',src)
    run('-i',src,'-i','.private/arabic-test.wav','-i',sub,'-map','0:v','-map','1:a','-map','2:s',
        '-af','adelay=4125:all=1,apad=whole_dur=7','-c:v','copy','-c:a','aac','-c:s','mov_text','-metadata:s:s:0','language=ara',out)
    source,final=packets(src),packets(out)
    assert len(final)==175 and source==final
    assert phrase in run('-i',out,'-map','0:s','-f','srt','-').decode()
    run('-i',out,'-map','0:v','-map','0:a','-f','null','-')
    proof=dict(scope='FFmpeg Linux synthetic 7 s, one manually vowelled stock Arabic sentence. No iPhone, separation or cloning.',videoPackets=len(final),
        equalVideoPTS_DTS_duration_hash=True,selectableCaptionRoundtrip=True,trackLanguage='ara',
        outputSHA256=hashlib.sha256(out.read_bytes()).hexdigest())
    Path('docs/media-test.json').write_text(json.dumps(proof,indent=2)+'\n')
    print(proof)
