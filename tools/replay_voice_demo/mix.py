import json,hashlib,numpy as np,soundfile as sf,subprocess,sys
ev=json.load(open('/tmp/demo/ev2.json'));sr=48000
rec=[e['ts'] for e in ev if e['k']=='rec'][0]
dur=float(subprocess.check_output(['ffprobe','-v','error','-show_entries','format=duration','-of','csv=p=0','/tmp/demo/v2.mp4']))
out=np.zeros(int((dur+1)*sr),np.float32);voice=np.zeros_like(out)
def whistle(n):
    L=int(.32*sr);t=np.arange(L)/sr;env=np.minimum(1,np.minimum(t/.015,(.32-t)/.05)).clip(0)
    one=np.sin(2*np.pi*3100*t)*(0.5+0.5*np.sin(2*np.pi*42*t))*env*.22
    res=np.zeros(int((.42*(n-1)+.4)*sr),np.float32)
    for k in range(n):res[int(k*.42*sr):int(k*.42*sr)+L]+=one
    return res
def horn(lengths):
    parts=[]
    for ln in lengths:
        L=int(ln*sr);t=np.arange(L)/sr;env=np.minimum(1,np.minimum(t/.09,(ln-t)/.18)).clip(0);x=np.zeros(L)
        for f in[311.1,370,415.3,493.9,622.3]:
            ff=f*(0.94+0.06*np.minimum(1,t/.14));ph=2*np.pi*np.cumsum(ff)/sr;d=np.random.uniform(-.003,.003)
            for h in range(1,int(1600/f)+1):x+=np.sin(h*ph*(1+d))/h*(1 if h*f<1200 else .4)
        parts.append((x/np.abs(x).max()*.33*env).astype(np.float32));parts.append(np.zeros(int(.22*sr),np.float32))
    return np.concatenate(parts)
def put(buf,x,at):
    i=int(at*sr);j=min(len(buf),i+len(x));buf[i:j]+=x[:j-i]
lines=[e for e in ev if e['k']=='line']
for n,e in enumerate(lines):
    at=(e['ts']-rec)/1000
    if at<0:continue
    a,s0=sf.read('/tmp/demo/lines/'+hashlib.md5(e['t'].encode()).hexdigest()+'.wav',dtype='float32')
    a=np.interp(np.arange(int(len(a)*sr/s0))*s0/sr,np.arange(len(a)),a).astype(np.float32)
    if n+1<len(lines):
        nxt=(lines[n+1]['ts']-rec)/1000-at
        if nxt*sr<len(a):cut=int(nxt*sr);a=a[:cut];f=min(len(a),int(.03*sr));a[-f:]*=np.linspace(1,0,f)
    a=a/max(1e-6,np.abs(a).max())*.8
    put(voice,a,at+.05)
for e in ev:
    at=(e['ts']-rec)/1000
    if at<0:continue
    if e['k']=='whistle':put(out,whistle(e['n']),at+.05)
    if e['k']=='horn':put(out,horn(e['n']),at+.05)
# duck the effects a touch under the voice
mix=out*np.where(np.abs(voice)>0,0.7,1.0)+voice
mix=np.clip(mix,-1,1)
sf.write('/tmp/demo/mix.wav',mix,sr);print('mixed',len(lines),'lines',dur)
