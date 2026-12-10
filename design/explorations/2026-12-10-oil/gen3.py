import re
from PIL import Image
import gen, paint

D = '/tmp/oil/'
gen.P[:] = [dict(gen.P[0], mute='#589450'), dict(gen.P[1], mute='#D8B450')]
BUILT = """
.tag{color:#2B2A3F;border:2px solid #2B2A3F;border-radius:6px;box-shadow:0 2px 0 rgba(43,42,63,.5)}
.tag.title{background:#FBECCB}
.dig{color:#FFF6E6;-webkit-text-stroke:6px #3B2A20;text-shadow:3px 3px 0 rgba(59,42,32,.55)}
.bar{background:#15233A;border-bottom:2px solid #0A1220}
.panel{background:none}
.pimg{position:absolute;left:-5px;top:-5px}
.coin{background:none;border:none;box-shadow:none}
.coin>img.m{position:absolute;left:-3px;top:-3px;width:46px;height:46px}
.coin .x{background:#3B2A20;color:#F6DC8C;z-index:2}
.lab{background-size:100% 100%;padding:1px 6px;border-radius:0}
.big{font-size:36px}.unit{font-size:20px}.mid{font-size:24px}.cap,.cap2,.sm{font-size:12px}
.batt .body i{background:#7DB860}
"""
syms = {}
for k in range(3):
    syms[k] = Image.open(D + 'sym_umber_%d.png' % k).convert('RGBA')

OPTS = {
    'A': dict(name='Painted boards', base='#3A2C33', light=0.3, alpha=1.0, frame=None, ink='#FFF6E6', cap='#E9C98E',
              good='#9FD37A', batt='#FFF6E6', lab=('#3A2C33', 1.0)),
    'B': dict(name='Primed canvas', base='#EDE0C6', light=0.2, alpha=1.0, frame=None, ink='#2B2A3F', cap='#7A5A48',
              good='#4E7D34', batt='#2B2A3F', lab=('#EDE0C6', 1.0), shadow=True),
    'C': dict(name='Glaze', base='#3D3350', light=0.0, alpha=0.66, frame=None, ink='#FFF6E6', cap='#F6D8B8',
              good='#B5E09A', batt='#FFF6E6', lab=('#3D3350', 0.7)),
    'D': dict(name='Gilt-framed', base='#2E2228', light=0.0, alpha=1.0, frame=('#C9A24A', 3), ink='#FFF6E6', cap='#E3C26A',
              good='#9FD37A', batt='#FFF6E6', lab=('#2E2228', 1.0)),
}

for key, o in OPTS.items():
    seed = ord(key) * 10
    def pan(w, h, s, **kw):
        im = paint.panel(w, h, o['base'], seed=s, light=o['light'], alpha=o['alpha'], frame=o['frame'], **kw)
        p = D + 'pn_%s_%d_%d_%d.png' % (key, w, h, s)
        im.save(p)
        return p
    for k in range(3):
        paint.medal(40, seed=seed + k, sym=syms[k]).save(D + 'md_%s_%d.png' % (key, k))
    lab = paint.panel(70, 14, o['lab'][0], seed=seed + 7, alpha=o['lab'][1], pad=1, frame=None)
    lab.save(D + 'lb_%s.png' % key)
    css = gen.BASE.replace('', '') and ''
    css = BUILT + """
.panel{color:%(ink)s}.unit,.cap,.cap2{color:%(cap)s}.good{color:%(good)s}
.batt .body{border:3px solid %(batt)s;background:transparent}.batt .nub{background:%(batt)s}
.lab{color:%(ink)s;background-image:url(%(lb)s)}
.dots i{background:#FFF6E6;outline:1px solid #3B2A20}.dots i.on{background:#D9A640}
""" % dict(o, lb=D + 'lb_%s.png' % key)
    if o.get('shadow'):
        css += ".pimg{filter:drop-shadow(1px 3px 2px rgba(40,30,30,.45))}"
    oo = dict(css=css, sym='umber', tagstyle=lambda p: 'background:%s' % p['mute'])
    s = gen.session(oo)
    n = [0]
    def rp(m):
        n[0] += 1
        top, h = int(m.group(1)), int(m.group(2))
        return m.group(0) + "<img class=pimg src='%s'>" % pan(150, h, seed + n[0])
    s = re.sub(r"<div class=panel style='top:(\d+)px;height:(\d+)px'>", rp, s)
    open(D + 'h3_%s_session.html' % key, 'w').write(s)
    a = gen.awards(oo)
    a = re.sub(r"<span class=coin><img src='[^']*sym_umber_(\d)\.png'>",
               lambda m: "<span class=coin><img class=m src='%smd_%s_%s.png'>" % (D, key, m.group(1)), a)
    open(D + 'h3_%s_awards.html' % key, 'w').write(a)
