from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np
F='/tmp/oil/Fredoka-Bold.ttf'
def font(s): return ImageFont.truetype(F,s)
W,H=172,320

def T(d,xy,txt,font,fill,anchor='la',stroke_width=0,stroke_fill=None):
    im=d._image; K=4
    fb=ImageFont.truetype(F,font.size*K)
    l,t,r,b=fb.getbbox(txt,anchor=anchor,stroke_width=stroke_width*K)
    pad=8; w=r-l+2*pad; h=b-t+2*pad
    lay=Image.new('RGBA',(w,h),(0,0,0,0)); ld=ImageDraw.Draw(lay)
    ld.text((pad-l,pad-t),txt,font=fb,fill=fill,anchor=anchor,stroke_width=stroke_width*K,stroke_fill=stroke_fill)
    ox=xy[0]*K+l-pad; oy=xy[1]*K+t-pad
    # align to the 4x grid
    sx=ox%K; sy=oy%K
    big=Image.new('RGBA',(w+K*2,h+K*2),(0,0,0,0)); big.paste(lay,(int(sx),int(sy)))
    bw=(big.width+K-1)//K*K; bh=(big.height+K-1)//K*K
    b2=Image.new('RGBA',(bw,bh),(0,0,0,0)); b2.paste(big,(0,0))
    small=b2.resize((bw//K,bh//K),Image.LANCZOS)
    base=im.convert('RGBA'); base.alpha_composite(small,(int((ox-sx)//K),int((oy-sy)//K)))
    im.paste(base.convert('RGB'))
def cut(fn):
    im=np.array(Image.open(fn).convert('RGB')).astype(int)
    white=(im.min(2)>228)
    reg=np.zeros_like(white); reg[0,:]=white[0,:]; reg[-1,:]=white[-1,:]; reg[:,0]=white[:,0]; reg[:,-1]=white[:,-1]
    while True:
        g=reg.copy(); g[1:]|=reg[:-1]; g[:-1]|=reg[1:]; g[:,1:]|=reg[:,:-1]; g[:,:-1]|=reg[:,1:]; g&=white
        if (g==reg).all(): break
        reg=g
    bgm=reg
    a=np.where(bgm,0,255).astype(np.uint8)
    rgba=np.dstack([im.astype(np.uint8),a])
    out=Image.fromarray(rgba,'RGBA'); out=out.crop(out.getbbox())
    return out
ribs={'g':cut('rib_green.png'),'y':cut('rib_gold.png')}
for k,r in ribs.items(): r.save(f'cut_{k}.png'); print(k,r.size)
bg=Image.open('bg.png').convert('RGB').resize((W,H),Image.LANCZOS)
def q565(im):
    a=np.array(im.convert('RGB')).astype(int)
    a[...,0]=(a[...,0]>>3)<<3; a[...,1]=(a[...,1]>>2)<<2; a[...,2]=(a[...,2]>>3)<<3
    return Image.fromarray(a.astype(np.uint8))
def outlined(d,xy,txt,f,fill,edge,sw,anchor='mm',shadow=None):
    if shadow: T(d,(xy[0]+shadow,xy[1]+shadow),txt,font=f,fill=edge,anchor=anchor,stroke_width=sw,stroke_fill=edge)
    T(d,xy,txt,font=f,fill=fill,anchor=anchor,stroke_width=sw,stroke_fill=edge)
def topbar(im,style):
    d=ImageDraw.Draw(im)
    if style=='navy':
        d.rectangle([0,0,W,26],fill=(30,38,43))
        T(d,(10,13),'17:30',font=font(18),fill=(248,250,252),anchor='lm')
        T(d,(W-10,13),'78%',font=font(18),fill=(46,204,113),anchor='rm')
    else:
        for dx,dy in [(1,1)]:
            T(d,(14+dx,16+dy),'17:30',font=font(16),fill=(20,25,29),anchor='lm')
        T(d,(14,16),'17:30',font=font(16),fill=(248,250,252),anchor='lm')
        # battery icon at x=136
        x,y=134,10
        d.rectangle([x+1,y+1,x+25,y+13],outline=(20,25,29),width=2)
        d.rectangle([x,y,x+24,y+12],outline=(248,250,252),width=2,fill=None)
        d.rectangle([x+25,y+4,x+27,y+8],fill=(248,250,252))
        d.rectangle([x+3,y+3,x+3+int(18*0.78),y+9],fill=(46,204,113))
def border(im):
    d=ImageDraw.Draw(im); d.rounded_rectangle([0,0,W-1,H-1],radius=22,outline=(76,175,80),width=3)
    # mask corners outside border
    m=Image.new('L',(W,H),0); ImageDraw.Draw(m).rounded_rectangle([0,0,W-1,H-1],radius=22,fill=255)
    out=Image.new('RGB',(W,H),(17,17,17)); out.paste(im,(0,0),m); return out
def ribbon(im,k,cy,name,count,w=150):
    r=ribs[k]; h=round(r.height*w/r.width); rr=r.resize((w,h),Image.LANCZOS)
    x=(W-w)//2; y=cy-h//2; im.paste(rr,(x,y),rr)
    d=ImageDraw.Draw(im)
    # band centre is slightly above the ribbon's middle
    ty=y+round(h*0.36)
    ink=(59,42,32)
    f1=font(15); f2=font(10)
    w1=d.textlength(name,font=f1); w2=d.textlength(count,font=f2)
    tot=w1+4+w2; sx=W/2-tot/2
    T(d,(sx,ty),name,font=f1,fill=ink,anchor='lm')
    T(d,(sx+w1+4,ty+1),count,font=f2,fill=(122,90,72),anchor='lm')
def pill(im,cy,name,count,acc,w=128,h=20,opa=0.85):
    x0=(W-w)//2; y0=cy-h//2
    ov=Image.new('RGBA',(W,H),(0,0,0,0)); od=ImageDraw.Draw(ov)
    od.rounded_rectangle([x0,y0,x0+w,y0+h],radius=h//2,fill=(30,38,43,int(255*opa)),outline=acc+(255,),width=2)
    im.paste(Image.alpha_composite(im.convert('RGBA'),ov).convert('RGB'))
    d=ImageDraw.Draw(im)
    d.ellipse([x0+9,cy-3,x0+15,cy+3],fill=acc)
    f1=font(13); f2=font(10)
    w1=d.textlength(name,font=f1); w2=d.textlength(count,font=f2); tot=w1+4+w2; sx=W/2-tot/2+4
    T(d,(sx,cy),name,font=f1,fill=(248,250,252),anchor='lm')
    T(d,(sx+w1+4,cy+1),count,font=f2,fill=acc,anchor='lm')
def digits(im,cy,n,fill=(248,250,252),edge=(20,25,29)):
    d=ImageDraw.Draw(im); outlined(d,(W//2,cy),str(n),font(64),fill,edge,3,shadow=3)
def catches(style):
    im=bg.copy()
    topbar(im,'navy' if style!='B' else 'float')
    if style=='B':
        pill(im,58,'JASE','11 FISH',(46,204,113)); digits(im,112,11)
        pill(im,178,'MATT','9 FISH',(241,196,15)); digits(im,232,9)
    else:
        ribbon(im,'g',60,'JASE','11 FISH'); digits(im,114,11)
        ribbon(im,'y',180,'MATT','9 FISH'); digits(im,232,9)
    return border(q565(im))
def card(im,box,opa=0.85,stroke=(212,175,55)):
    ov=Image.new('RGBA',(W,H),(0,0,0,0)); od=ImageDraw.Draw(ov)
    od.rounded_rectangle(box,radius=11,fill=(30,38,43,int(255*opa)),outline=stroke+(255,),width=2)
    im.paste(Image.alpha_composite(im.convert('RGBA'),ov).convert('RGB'))
def details(style):
    im=bg.copy(); topbar(im,'navy' if style!='B' else 'float')
    d=ImageDraw.Draw(im)
    if style=='B':
        card(im,[40,34,132,56],stroke=(212,175,55)); d=ImageDraw.Draw(im)
        T(d,(86,45),'DETAILS',font=font(14),fill=(248,250,252),anchor='mm')
    else:
        r=ribs['y']; w=130; h=round(r.height*w/r.width); rr=r.resize((w,h),Image.LANCZOS); im.paste(rr,((W-w)//2,30),rr)
        d=ImageDraw.Draw(im); T(d,(W//2,30+round(h*0.36)),'DETAILS',font=font(14),fill=(59,42,32),anchor='mm')
    card(im,[10,68,W-11,292]); d=ImageDraw.Draw(im)
    rows=[('Date','Sun 07 Dec'),('Time','17:30:00'),('Satellites','9 of 12'),('HDOP','1.1'),('Lat','-37.7600'),('Lon','148.9600'),('Trip points','1,204'),('Card','OK'),('Battery','3.90 V, 78%'),('Firmware','b168')]
    y=82
    for k,v in rows:
        T(d,(20,y),k,font=font(12),fill=(212,175,55),anchor='lm')
        T(d,(W-20,y),v,font=font(12),fill=(248,250,252),anchor='rm'); y+=21
    return border(q565(im))
outs=[('A Ribbons','A'),('B Guide pills','B')]
tiles=[]
for lab,s in outs:
    tiles.append((lab+': catches',catches(s))); tiles.append((lab+': details',details(s)))
S=3; pad=30; tw=W*S; th=H*S
sheet=Image.new('RGB',(pad+len(tiles)*(tw+pad),th+pad*3),(24,28,34))
d=ImageDraw.Draw(sheet)
for i,(lab,t) in enumerate(tiles):
    x=pad+i*(tw+pad); sheet.paste(t.resize((tw,th),Image.NEAREST),(x,pad*2))
    T(d,(x+tw//2,pad),lab,font=font(28),fill=(240,240,240),anchor='mm')
    t.save(f'tile_{i}.png')
sheet.save('sheet.png'); print(sheet.size)
