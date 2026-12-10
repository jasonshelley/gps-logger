import os
D = '/tmp/oil/'
FONTS = """@font-face{font-family:F;src:url(file:///home/user/gps-logger/app/assets/fonts/Fredoka.ttf);font-weight:100 900}
@font-face{font-family:P;src:url(file:///tmp/oil/fonts/PlayfairDisplay.ttf);font-weight:400 900}"""
P = [dict(name='JASE', col='#4CAF50', mute='#6A9A50', fish=11, aw=[(0, 'EXPLORER', 1), (1, 'HOT SPOT', 2)]),
     dict(name='MATT', col='#FFC107', mute='#D9A63A', fish=9, aw=[(0, 'EXPLORER', 1), (1, 'HOT SPOT', 1)])]

BASE = """*{box-sizing:border-box;margin:0}body{background:#000;width:172px;height:320px;font-family:F;font-weight:700;overflow:hidden}
.dev{position:absolute;inset:0;background:#2E9E3E;border-radius:14px}
.page{position:absolute;left:3px;top:3px;width:166px;height:314px;overflow:hidden;border-radius:11px}
.bg{position:absolute;left:0;top:26px;width:166px;height:288px}
.bar{position:absolute;left:0;top:0;width:166px;height:26px;display:flex;justify-content:space-between;align-items:center;padding:0 7px;font-size:20px;background:#29394A;color:#F6E7D0}
.bar .b{color:#8FCB6E}
.ctr{position:absolute;left:0;right:0;display:flex;justify-content:center;align-items:center}
.tag{display:inline-flex;align-items:baseline;gap:4px;justify-content:center;font-size:16px;height:22px;line-height:22px;padding:0 10px;min-width:100px}
.tag small{font-size:12px}
.dig{font-size:86px;line-height:1;paint-order:stroke fill}
.coin{width:40px;height:40px;border-radius:20px;display:flex;align-items:center;justify-content:center;position:relative}
.coin img{width:24px;height:24px}
.coin .x{position:absolute;right:-6px;bottom:-3px;font-size:11px;padding:0 3px;border-radius:6px}
.mini{width:15px;height:15px;border-radius:8px;display:flex;align-items:center;justify-content:center;position:absolute}
.mini img{width:9px;height:9px}
.lab{font-size:12px;padding:0 4px;border-radius:4px;white-space:nowrap}
.medals{position:absolute;left:0;right:0;display:flex;justify-content:space-around;padding:0 8px}
.med{display:flex;flex-direction:column;align-items:center;gap:5px;width:72px}
.panel{position:absolute;left:8px;width:150px}
.dots{position:absolute;bottom:5px;left:0;right:0;display:flex;justify-content:center;gap:5px;align-items:center}
.dots i{display:block;width:6px;height:6px;border-radius:3px}
.dots i.on{width:16px}
.batt{display:flex;align-items:center}
.big,.unit{line-height:1}.mid{line-height:26px}.cap,.cap2,.sm{line-height:14px}
.batt .body{width:62px;height:28px;border-radius:5px;padding:3px;display:flex;gap:3px}
.batt .body i{width:15px;border-radius:2px}
.batt .nub{width:4px;height:10px;border-radius:0 2px 2px 0}
"""

def page(o, body, active):
    dots = '<div class=dots>' + ''.join('<i class="%s"></i>' % ('on' if i == active else '') for i in range(4)) + '</div>'
    return ("<!doctype html><meta charset=utf-8><style>%s%s%s</style><div class=dev><div class=page>"
            "<img class=bg src='%sbg_sunset565.png'><div class=bar><span>6:42</span><span class=b>78%%</span></div>%s%s</div></div>"
            % (FONTS, BASE, o['css'], D, body, dots))

def catches(o):
    b = ''
    for i, p in enumerate(P):
        y = 42 + i * 145
        b += "<div class=ctr style='top:%dpx'><span class=tag style='%s'>%s</span></div>" % (y, o['tagstyle'](p), p['name'])
        b += "<div class=ctr style='top:%dpx'><span class=dig>%d</span></div>" % (y + 24, p['fish'])
        for j, (k, n, c) in enumerate(p['aw']):
            b += "<span class='mini m' style='left:%dpx;top:%dpx'><img src='%ssym_%s_%d.png'></span>" % (6, y + 92 - j * 19, D, o['sym'], k)
    return page(o, b, 0)

def awards(o):
    b = ''
    for i, p in enumerate(P):
        y = 42 + i * 145
        b += "<div class=ctr style='top:%dpx'><span class=tag style='%s'>%s <small>%d FISH</small></span></div>" % (y, o['tagstyle'](p), p['name'], p['fish'])
        b += "<div class=medals style='top:%dpx'>" % (y + 44)
        for k, n, c in p['aw']:
            x = "<span class=x>x%d</span>" % c if c > 1 else ''
            b += "<div class=med><span class=coin><img src='%ssym_%s_%d.png'>%s</span><span class=lab>%s</span></div>" % (D, o['sym'], k, x, n)
        b += "</div>"
    return page(o, b, 1)

def session(o):
    t = o.get('title', 'SESSION')
    b = "<div class=ctr style='top:42px'><span class='tag title'>%s</span></div>" % t
    b += """<div class=panel style='top:72px;height:66px'><div class=ctr style='top:9px;align-items:baseline'><span class=big>12.0</span><span class=unit>&nbsp;KM</span></div>
<div class='ctr cap2' style='top:45px'>4:02 ON WATER</div></div>
<div class=panel style='top:146px;height:64px'><div style='position:absolute;left:0;width:75px;top:4px;text-align:center'><div class=mid>4.2</div><div class=cap>KM/H</div><div class=sm>NE 47</div></div>
<div style='position:absolute;left:75px;width:75px;top:4px;text-align:center'><div class=mid>9</div><div class=cap>SATS</div><div class='sm good'>HDOP 1.1</div></div></div>
<div class=panel style='top:216px;height:84px'><div class='ctr cap' style='top:8px'>BATTERY</div>
<div class=ctr style='top:26px;gap:10px'><span class=batt><span class=body><i></i><i></i><i></i></span><span class=nub></span></span><span class=mid>78%</span></div>
<div class='ctr cap2' style='top:62px'>14H LEFT</div></div>"""
    return page(o, b, 2)

OPTS = {}

# A: gilt frames. Painting navy bar, umber + gold, cream digits with umber outline.
OPTS['A'] = dict(sym='umber', css="""
.bar{border-bottom:2px solid #C9A24A}
.tag{color:#2A1E16;border:2px solid #3B2A20;border-radius:3px;box-shadow:inset 0 0 0 1px #F0D78A,0 2px 0 rgba(43,30,22,.6)}
.tag.title{background:linear-gradient(#F0D78A,#C9A24A 55%,#9C7428);min-width:96px}
.dig{color:#FFF6E6;-webkit-text-stroke:6px #3B2A20;text-shadow:2px 3px 0 rgba(59,42,32,.55)}
.coin{background:radial-gradient(circle at 40% 35%,#F7E3A0,#D9AE4E 60%,#A47A2C);border:2px solid #3B2A20;box-shadow:inset 0 0 0 2px rgba(255,240,200,.5),0 2px 0 rgba(43,30,22,.6)}
.coin .x{background:#3B2A20;color:#F0D78A}
.mini{background:#D9AE4E;border:1px solid #3B2A20}
.lab{color:#FFF6E6;background:rgba(43,30,22,.75);border:1px solid #C9A24A;border-radius:2px}
.panel{background:rgba(52,37,29,.86);border:3px solid #C9A24A;border-radius:2px;box-shadow:inset 0 0 0 1px #3B2A20,inset 0 0 0 2px rgba(240,215,138,.5),0 3px 0 rgba(30,20,15,.6);color:#FFF6E6}
.big{font-size:36px}.unit{font-size:20px;color:#F0D78A}.mid{font-size:24px}.cap{font-size:12px;color:#F0D78A}.cap2{font-size:12px;color:#F0D78A}.sm{font-size:12px}.good{color:#9FD37A}
.batt .body{border:3px solid #FFF6E6;background:#2A1E16}.batt .body i{background:#8FCB6E}.batt .nub{background:#FFF6E6}
.dots i{background:#FFF6E6;outline:1px solid #3B2A20}.dots i.on{background:#C9A24A}
""", tagstyle=lambda p: 'background:%s' % p['mute'], name='Gilt frames', line='Gold picture-frame panels on dark umber, cream numbers, muted angler colours')

# B: soft dusk. No hard outlines, plum glass panels, soft shadows.
OPTS['B'] = dict(sym='plum', css="""
.tag{color:#FFFDF8;border-radius:11px;box-shadow:0 2px 6px rgba(40,30,50,.45);text-shadow:0 1px 2px rgba(0,0,0,.35)}
.tag.title{background:rgba(74,58,85,.75)}
.dig{color:#FFFDF8;-webkit-text-stroke:4px #4A3A55;text-shadow:0 3px 8px rgba(40,30,50,.55)}
.coin{background:#E8C46A;box-shadow:inset 0 -3px 0 rgba(150,100,40,.35),inset 0 2px 0 rgba(255,250,220,.6),0 3px 8px rgba(40,30,50,.45)}
.coin .x{background:#4A3A55;color:#FFFDF8}
.mini{background:#E8C46A;box-shadow:0 1px 3px rgba(0,0,0,.35)}
.lab{color:#FFFDF8;text-shadow:0 1px 3px rgba(40,30,50,.9),0 0 6px rgba(40,30,50,.7)}
.panel{background:rgba(64,52,80,.62);border-radius:12px;box-shadow:0 3px 10px rgba(30,20,40,.35);color:#FFFDF8}
.big{font-size:36px}.unit{font-size:20px;color:#F6D8B8}.mid{font-size:24px}.cap,.cap2{font-size:12px;color:#F6D8B8}.sm{font-size:12px}.good{color:#B5E09A}
.batt .body{border:3px solid #FFFDF8;background:rgba(30,20,40,.4)}.batt .body i{background:#9ED07E}.batt .nub{background:#FFFDF8}
.dots i{background:rgba(255,253,248,.7)}.dots i.on{background:#E8C46A}
""", tagstyle=lambda p: 'background:%s' % p['mute'], name='Soft dusk', line='No hard outlines: see-through plum panels and soft shadows')

# C: canvas and ink. Cream canvas boards, dark ink digits outlined in cream.
OPTS['C'] = dict(sym='ink', css="""
.tag{color:#2B2A3F;border:2px solid #2B2A3F;border-radius:6px;box-shadow:2px 2px 0 rgba(43,42,63,.45)}
.tag.title{background:#F3EAD8}
.dig{color:#2B2A3F;-webkit-text-stroke:6px #FFF6E6;text-shadow:2px 3px 0 rgba(43,42,63,.35)}
.coin{background:#E9BE5A;border:2px solid #2B2A3F;box-shadow:inset 0 0 0 2px #F7DE9A,2px 2px 0 rgba(43,42,63,.45)}
.coin .x{background:#2B2A3F;color:#F3EAD8}
.mini{background:#E9BE5A;border:1px solid #2B2A3F}
.lab{color:#2B2A3F;background:#F3EAD8;border:1px solid #2B2A3F}
.panel{background:rgba(243,234,216,.94);border:1px solid #8C7A66;border-radius:4px;box-shadow:inset 0 0 0 3px rgba(243,234,216,1),inset 0 0 0 4px rgba(140,122,102,.6),2px 3px 0 rgba(43,42,63,.4);color:#2B2A3F}
.big{font-size:36px}.unit{font-size:20px;color:#7A5A48}.mid{font-size:24px}.cap,.cap2{font-size:12px;color:#7A5A48}.sm{font-size:12px}.good{color:#4E7D34}
.batt .body{border:3px solid #2B2A3F;background:#FFF6E6}.batt .body i{background:#6A9A50}.batt .nub{background:#2B2A3F}
.dots i{background:#F3EAD8;outline:1px solid #2B2A3F}.dots i.on{background:#2B2A3F}
""", tagstyle=lambda p: 'background:%s' % p['mute'], name='Canvas and ink', line='Cream canvas boards and dark ink, numbers dark on the pale painting')

# D: classic serif. A's gallery feel, softened, with a painted-sign serif for digits and titles.
OPTS['D'] = dict(sym='cream', css="""
.tag{color:#FFF6E6;font-family:P;font-weight:800;letter-spacing:1px;border-radius:2px;border:1px solid rgba(255,246,230,.8);box-shadow:0 0 0 2px rgba(41,57,74,.85),0 3px 4px rgba(0,0,0,.35)}
.tag.title{background:#29394A}
.tag small{font-family:F;font-weight:700;letter-spacing:0;opacity:.9}
.dig{font-family:P;font-weight:900;font-size:86px;line-height:1;color:#FFF6E6;-webkit-text-stroke:4px #29394A;text-shadow:0 3px 6px rgba(20,25,40,.5)}
.coin{background:#29394A;border:2px solid #E3C26A;box-shadow:inset 0 0 0 2px #29394A,inset 0 0 0 3px rgba(227,194,106,.6),0 3px 5px rgba(0,0,0,.35)}
.coin .x{background:#E3C26A;color:#29394A}
.mini{background:#29394A;border:1px solid #E3C26A}
.lab{color:#FFF6E6;background:rgba(41,57,74,.85);border:1px solid rgba(227,194,106,.7)}
.panel{background:rgba(41,57,74,.84);border:1px solid rgba(227,194,106,.85);border-radius:2px;box-shadow:0 0 0 2px rgba(41,57,74,.84),0 4px 6px rgba(0,0,0,.35);color:#FFF6E6}
.big{font-family:P;font-weight:900;font-size:38px}.unit{font-size:18px;color:#E3C26A}.mid{font-family:P;font-weight:800;font-size:26px}.cap,.cap2{font-size:12px;color:#E3C26A}.sm{font-size:12px}.good{color:#9FD37A}
.batt .body{border:2px solid #FFF6E6;background:transparent}.batt .body i{background:#8FCB6E}.batt .nub{background:#FFF6E6}
.dots i{background:rgba(255,246,230,.75)}.dots i.on{background:#E3C26A}
""", tagstyle=lambda p: 'background:%s;color:#1E2530;border-color:rgba(255,246,230,.9)' % p['mute'], name='Classic serif', line='Navy plaques with gold trim, painted-sign serif numbers (new font)')

if __name__ == "__main__":
  for k, o in OPTS.items():
    for n, f in (("catches", catches), ("awards", awards), ("session", session)):
        open(D + 'h_%s_%s.html' % (k, n), 'w').write(f(o))
