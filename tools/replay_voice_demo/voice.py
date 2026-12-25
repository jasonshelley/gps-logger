# python3 demo_tts.py events.json durations.json  -> makes a wav per new line in /tmp/demo/lines
import json,os,hashlib,sys,soundfile as sf
from kokoro_onnx import Kokoro
ev=json.load(open(sys.argv[1]));df=sys.argv[2];dur=json.load(open(df)) if os.path.exists(df) else {}
k=Kokoro('/tmp/tts/kokoro.onnx','/tmp/tts/voices.bin');os.makedirs('/tmp/demo/lines',exist_ok=True)
for e in ev:
    if e['k']!='line':continue
    t=e['t'];f='/tmp/demo/lines/'+hashlib.md5(t.encode()).hexdigest()+'.wav'
    if not os.path.exists(f):
        a,sr=k.create(t.replace('–',' to '),voice='bm_george',speed=1.12,lang='en-gb');sf.write(f,a,sr)
    info=sf.info(f);dur[t]=round(info.duration,2)
json.dump(dur,open(df,'w'),indent=1);print(len(dur),'lines')
