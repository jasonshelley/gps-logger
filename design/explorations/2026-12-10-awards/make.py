import sys
A='/tmp/aw/'
FONT="@font-face{font-family:F;src:url(file:///home/user/gps-logger/app/assets/fonts/Fredoka.ttf);font-weight:100 900}"
P=[dict(name='JASE',col='#4CAF50',fish=11,aw=[(1,'HOT SPOT',2),(0,'EXPLORER',1)]),
   dict(name='MATT',col='#FFC107',fish=9,aw=[(0,'EXPLORER',1),(1,'HOT SPOT',1)])]
BASE="""*{box-sizing:border-box;margin:0}body{background:#000;width:172px;height:320px;font-family:F;font-weight:700;overflow:hidden}
.dev{position:absolute;inset:0;background:#2E9E3E;border-radius:14px}
.page{position:absolute;left:3px;top:3px;width:166px;height:314px;overflow:hidden;border-radius:11px}
.bg{position:absolute;left:0;top:26px;width:166px;height:288px;image-rendering:pixelated}
.bar{position:absolute;left:0;top:0;width:166px;height:26px;display:flex;justify-content:space-between;align-items:center;padding:0 7px;font-size:20px}
.bar .b{color:#5CD65C}
.dots{position:absolute;bottom:6px;left:0;right:0;display:flex;justify-content:center;gap:5px;align-items:center}
.dots i{display:block;width:6px;height:6px;border-radius:3px}
.dots i.on{width:16px}
"""
def dots(c_off,c_on,edge):
    s='<div class=dots>'
    for i in range(5): s+='<i class="%s" style="background:%s;outline:1px solid %s"></i>'%('on' if i==1 else '', c_on if i==1 else c_off, edge)
    return s+'</div>'
def page(css,body,bg):
    return "<!doctype html><meta charset=utf-8><style>%s%s%s</style><div class=dev><div class=page><img class=bg src='%sbg%d.png'>%s</div></div>"%(FONT,BASE,css,A,bg,body)

def optA(bg):
    css=""".bar{background:#0E3A3F;color:#EAF6F2;border-bottom:2px solid #06211F}
.title{position:absolute;top:32px;left:0;right:0;text-align:center}
.title span{display:inline-block;background:#EAF6F2;color:#0E3A3F;border:2px solid #06211F;border-radius:8px;padding:1px 10px;font-size:16px;box-shadow:0 2px 0 #06211F}
.box{position:absolute;left:8px;width:150px;height:112px;background:rgba(9,46,50,.88);border:2px solid #6EC4BA;border-radius:8px;box-shadow:0 3px 0 rgba(0,0,0,.45);padding:6px 7px}
.hd{display:flex;justify-content:space-between;align-items:center;margin-bottom:6px}
.tag{background:#EAF6F2;color:#0E3A3F;border-radius:7px;padding:0 6px;font-size:16px;display:flex;align-items:center;gap:4px}
.tag i{width:8px;height:8px;border-radius:4px;display:inline-block}
.fish{color:#9FDCD3;font-size:12px}.fish b{font-size:16px;color:#fff}
.row{display:flex;align-items:center;gap:6px;color:#fff;font-size:16px;height:26px}
.coin{width:22px;height:22px;border-radius:11px;background:#FFD24D;border:2px solid #0E3A3F;display:flex;align-items:center;justify-content:center}
.coin img{width:14px;height:14px}.x{margin-left:auto;color:#FFD24D}
"""
    b="<div class=bar><span>10:42</span><span class=b>78%</span></div><div class=title><span>AWARDS</span></div>"
    for i,p in enumerate(P):
        b+="<div class=box style='top:%dpx'><div class=hd><span class=tag><i style='background:%s'></i>%s</span><span class=fish><b>%d</b> FISH</span></div>"%(62+i*120,p['col'],p['name'],p['fish'])
        for k,n,c in p['aw']: b+="<div class=row><span class=coin><img src='%ssym_teal_%d.png'></span>%s<span class=x>%s</span></div>"%(A,k,n,'×%d'%c if c>1 else '')
        b+="</div>"
    return page(css,b+dots('#EAF6F2','#6EC4BA','#06211F'),bg)

def optB(bg):
    css=""".bar{background:#22303A;color:#F4F6F8;border-bottom:2px solid #121A20}
.title{position:absolute;top:32px;left:0;right:0;text-align:center}
.title span{display:inline-block;background:#fff;color:#22303A;border:2px solid #121A20;border-radius:8px;padding:1px 10px;font-size:16px;box-shadow:0 2px 0 #121A20}
.box{position:absolute;left:8px;width:150px;height:112px;border-radius:8px;border:2px solid;padding:6px 7px}
.hd{display:flex;justify-content:space-between;align-items:center;margin-bottom:6px}
.tag{color:#fff;border-radius:7px;padding:0 7px;font-size:16px;text-shadow:0 1px 0 rgba(0,0,0,.35)}
.fish{font-size:12px}.fish b{font-size:16px}
.row{display:flex;align-items:center;gap:6px;font-size:16px;height:26px}
.coin{width:22px;height:22px;border-radius:11px;background:#fff;border:2px solid;display:flex;align-items:center;justify-content:center}
.coin img{width:14px;height:14px}.x{margin-left:auto}
"""
    th=[('#E4F5DD','#2E7D32','#1B4D1F','green'),('#FFF4CC','#E3A400','#4A3800','amber')]
    b="<div class=bar><span>10:42</span><span class=b>78%</span></div><div class=title><span>AWARDS</span></div>"
    for i,p in enumerate(P):
        bgc,edge,ink,sym=th[i]
        b+="<div class=box style='top:%dpx;background:%s;border-color:%s;box-shadow:0 3px 0 %s;color:%s'><div class=hd><span class=tag style='background:%s'>%s</span><span class=fish><b>%d</b> FISH</span></div>"%(62+i*120,bgc,edge,edge,ink,edge,p['name'],p['fish'])
        for k,n,c in p['aw']: b+="<div class=row><span class=coin style='border-color:%s'><img src='%ssym_%s_%d.png'></span>%s<span class=x>%s</span></div>"%(edge,A,sym,k,n,'×%d'%c if c>1 else '')
        b+="</div>"
    return page(css,b+dots('#fff','#22303A','#121A20'),bg)

def optC(bg,rib='player'):
    css=""".bar{background:#15233A;color:#F4F6F8;border-bottom:2px solid #0A1220}
.half{position:absolute;left:0;width:166px;height:140px}
.tag{position:absolute;top:6px;left:50%;transform:translateX(-50%);border:2px solid #0A1220;border-radius:8px;padding:1px 8px;font-size:16px;white-space:nowrap;box-shadow:0 2px 0 #0A1220;color:#10202E}
.tag small{font-size:12px;opacity:.8;margin-left:4px}
.medals{position:absolute;top:34px;left:0;right:0;display:flex;justify-content:center;gap:12px}
.m{display:flex;flex-direction:column;align-items:center;width:58px;position:relative}
.rib{width:20px;height:22px;clip-path:polygon(0 0,100% 0,100% 100%,50% 78%,0 100%);margin-bottom:-6px;border-left:3px solid rgba(255,255,255,.35)}
.coin{width:40px;height:40px;border-radius:20px;background:#FFD24D;border:3px solid #16324A;box-shadow:0 2px 0 rgba(0,0,0,.5);display:flex;align-items:center;justify-content:center;position:relative}
.coin img{width:24px;height:24px}
.n{margin-top:5px;background:rgba(10,18,32,.72);color:#fff;font-size:12px;border-radius:5px;padding:1px 5px;white-space:nowrap}
.x{position:absolute;right:-10px;bottom:-4px;background:#fff;color:#16324A;border:2px solid #16324A;border-radius:9px;font-size:12px;padding:0 4px;line-height:14px}
"""
    tint=['#2DC653','#FFC800']
    b="<div class=bar><span>10:42</span><span class=b>78%</span></div>"
    for i,p in enumerate(P):
        b+="<div class=half style='top:%dpx'><span class=tag style='background:%s'>%s<small>%d FISH</small></span><div class=medals>"%(26+i*145,tint[i],p['name'],p['fish'])
        for k,n,c in p['aw']:
            b+="<div class=m>%s<div class=coin><img src='%ssym_navy_%d.png'>%s</div><span class=n>%s</span></div>"%(ribbon(rib,p),A,k,"<span class=x>×%d</span>"%c if c>1 else '',n)
        b+="</div></div>"
    return page(css,b+dots('#fff','#FFD24D','#0A1220'),bg)

def ribbon(rib,p):
    if rib=='none': return "<div style='height:16px'></div>"
    c={'player':p['col'],'navy':'#1E3A5F','stripe':'linear-gradient(90deg,#fff 0 30%,#1E3A5F 30% 70%,#fff 70%)'}[rib]
    return "<div class=rib style='background:%s'></div>"%c

def optD(bg):
    css=""".bar{background:#1C2B4A;color:#fff;border-bottom:2px solid #0F182B}
.card{position:absolute;left:8px;top:34px;width:150px;height:auto;background:#FFFFFF;border:2px solid #1C2B4A;border-radius:8px;box-shadow:0 3px 0 rgba(0,0,0,.45);overflow:hidden}
.head{background:#1C2B4A;color:#fff;text-align:center;font-size:16px;height:24px;line-height:23px;letter-spacing:1px}
.sec{position:relative;padding:6px 8px 4px 14px;border-bottom:2px solid #DCE3EE}
.sec:last-child{border-bottom:0}
.stripe{position:absolute;left:0;top:0;bottom:0;width:6px}
.hd{display:flex;justify-content:space-between;align-items:baseline;color:#1C2B4A;font-size:16px;margin-bottom:3px}
.fish{font-size:12px;color:#6A7890}
.row{display:flex;align-items:center;gap:6px;font-size:12px;color:#1C2B4A;height:24px}
.coin{width:20px;height:20px;border-radius:10px;background:#1C2B4A;display:flex;align-items:center;justify-content:center}
.coin img{width:13px;height:13px}.x{margin-left:auto;font-size:12px;background:#E6ECF5;border-radius:6px;padding:0 5px}.x:empty{display:none}
"""
    b="<div class=bar><span>10:42</span><span class=b>78%</span></div><div class=card><div class=head>AWARDS</div>"
    for i,p in enumerate(P):
        b+="<div class=sec><span class=stripe style='background:%s'></span><div class=hd><span>%s</span><span class=fish>%d FISH</span></div>"%(p['col'],p['name'],p['fish'])
        for k,n,c in p['aw']: b+="<div class=row><span class=coin><img src='%ssym_white_%d.png'></span>%s<span class=x>%s</span></div>"%(A,k,n,'×%d'%c if c>1 else '')
        b+="</div>"
    b+="</div>"
    return page(css,b+dots('#fff','#1C2B4A','#0F182B'),bg)

for o,f in [('C1',lambda b:optC(b,'navy')),('C2',lambda b:optC(b,'none')),('C3',lambda b:optC(b,'stripe'))]:
    for bg in (1,3):
        open('/tmp/aw/gen/%s_%d.html'%(o,bg),'w').write(f(bg))
for o,f in zip('ABCD',[optA,optB,optC,optD]):
    for bg in (1,3):
        open('/tmp/aw/gen/%s%d.html'%(o,bg),'w').write(f(bg))
