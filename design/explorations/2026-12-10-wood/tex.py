# Pixel-art plank tiles (64 x 48: three 16 px planks), tileable horizontally and vertically.
import random, math
from PIL import Image
def hexc(h): return tuple(int(h[i:i+2],16) for i in (1,3,5))
def plank_tile(base, light, dark, seam, seed, knots=True, W=64, H=48, P=16, chip=None):
    random.seed(seed)
    img=Image.new('RGB',(W,H)); px=img.load()
    B,L,D,S=map(hexc,(base,light,dark,seam))
    for p in range(H//P):
        off=random.randint(0,W)
        # grain: per-row wavy lines
        phase=[random.random()*6.28 for _ in range(P)]
        kx,ky=random.randint(8,W-8),random.randint(4,P-5)
        for y in range(P):
            for x in range(W):
                yy=p*P+y
                g=math.sin((x+off)*0.11+phase[y])*0.5+math.sin((x*0.035+y*0.9+p))*0.5
                c=B
                if g>0.7: c=L
                elif g<-0.75: c=D
                if knots and p!=1:
                    dx,dy=(x-kx)/3.2,(y-ky)/1.6
                    r=dx*dx+dy*dy
                    if r<1: c=D
                    elif r<2.4: c=L
                if y==0: c=L if c!=D else B      # lit top edge
                if y==P-1: c=S                   # seam
                if y==P-2: c=D
                if chip and y==P-3: c=c
                px[x,yy]=c
        # plank joint
        jx=(off*7)%W
        for y in range(P-1): px[jx,p*P+y]=S
    return img
def painted_tile(paint, paintL, paintD, wood, seam, seed, W=64,H=48,P=16):
    random.seed(seed)
    img=plank_tile(wood,'#C99A62','#7A5230',seam,seed,knots=False)
    px=img.load(); A,Lc,Dc=map(hexc,(paint,paintL,paintD))
    for p in range(H//P):
        chips=[(random.randint(0,W-1),random.randint(2,P-4),2)] if p==1 else []
        for y in range(P-1):
            for x in range(W):
                yy=p*P+y
                inchip=any(abs(x-cx)<cw and abs(y-cy)<2 for cx,cy,cw in chips)
                if inchip: continue
                c=A
                g=math.sin(x*0.13+y*1.7+p*3)
                if g>0.8: c=Lc
                elif g<-0.85: c=Dc
                if y==0: c=Lc
                if y==P-2: c=Dc
                px[x,yy]=c
    return img
T={
 'A_honey': plank_tile('#B87D45','#D49A5E','#8E5A2E','#4A2A12',3),
 'B_drift': plank_tile('#A39C8E','#C4BEB1','#7D766A','#3E3A33',5),
 'C_painted': painted_tile('#1F3A5C','#2D4F78','#152A45','#A87443','#2A1A0C',7),
 'D_redgum': plank_tile('#8E3F2A','#B0573A','#6A2C1C','#2E120A',9),
}
for k,v in T.items():
    v.save(k+'.png'); v.resize((v.width*4,v.height*4),Image.NEAREST).save(k+'_x4.png')
W=Image.new('RGB',(4*260,200),'white')
for i,k in enumerate(T): W.paste(T[k].resize((256,192),Image.NEAREST),(i*260,0))
W.save('tiles.png')
