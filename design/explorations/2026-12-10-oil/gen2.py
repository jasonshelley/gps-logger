import gen
OVR = """
.tag{color:#2B2A3F;border:2px solid #2B2A3F;border-radius:6px;box-shadow:0 2px 0 rgba(43,42,63,.5);font-family:F;font-weight:700;letter-spacing:0}
.tag small{font-family:F;opacity:1}
.tag.title{background:#FBECCB}
.dig{font-family:F;font-weight:700;color:#FFF6E6;-webkit-text-stroke:6px #3B2A20;text-shadow:3px 3px 0 rgba(59,42,32,.55)}
.bar{background:#15233A;border-bottom:2px solid #0A1220}
.big,.mid{font-family:F;font-weight:700}
"""
P2 = [dict(gen.P[0], mute='#589450'), dict(gen.P[1], mute='#D8B450')]
gen.P[:] = P2
for k, o in gen.OPTS.items():
    o2 = dict(o, css=o['css'] + OVR, tagstyle=lambda p: 'background:%s' % p['mute'])
    for n, f in (('awards', gen.awards), ('session', gen.session)):
        open('/tmp/oil/h2_%s_%s.html' % (k, n), 'w').write(f(o2))
