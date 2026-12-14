# Round 9: E3 (GPS edge line) with a trip light that changes colour.
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import ell, INK
from round6 import badges, GROUND, OK, WAIT, BAD, OFF
from round8 import top, GCOL

STATES = [dict(gps='ok', trip=True), dict(gps='wait', trip=False), dict(gps='bad', trip=True), dict(gps='ok', trip=False)]
BLUE = (70, 170, 255)


def strip(c, st, light):
    y0, h = H - 32, 32
    c.rect((0, y0, W, y0 + h), INK)
    c.rect((0, y0, W, y0 + 3), GCOL[st['gps']])
    cy = y0 + h / 2 + 1
    ell(c, (8, cy - 6, 20, cy + 6), light(st))
    if st['trip']:
        c.text((26, cy + 1), '2:14', 18, WHITE, anchor='lm')
        c.text((W - 8, cy + 1), '8.4 KM', 18, WHITE, anchor='rm')
    else:
        c.text((26, cy + 1), 'AT HOME', 18, OFF, anchor='lm')


def make(light):
    def f(st):
        c = Canvas(GROUND); top(c); badges(c, 92, 130, 58); strip(c, st, light)
        return c.done()
    return f


OPTS = [
    ('T1  Follows the GPS', lambda st: GCOL[st['gps']] if st['trip'] else OFF),
    ('T2  Green on a trip', lambda st: OK if st['trip'] else OFF),
    ('T3  Blue on a trip', lambda st: BLUE if st['trip'] else OFF),
    ('T4  Red, like a recorder', lambda st: BAD if st['trip'] else OFF),
]

if __name__ == '__main__':
    labels = ['On a trip, GPS locked', 'At home, still finding a fix', 'GPS not answering, on a trip', 'At home, GPS locked']
    S, gap = 2, 16
    colw = W * S
    rowh = H * S + 40
    out = Image.new('RGB', (len(OPTS) * (colw + gap) + gap, 40 + len(STATES) * rowh), (24, 24, 28))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(FONT, 22); f.set_variation_by_name('Bold')
    f2 = ImageFont.truetype(FONT, 18)
    for i, (n, light) in enumerate(OPTS):
        x = gap + i * (colw + gap)
        d.text((x + colw / 2, 20), n, font=f, fill=WHITE, anchor='mm')
        for j, st in enumerate(STATES):
            out.paste(make(light)(st).resize((W * S, H * S), Image.LANCZOS), (x, 40 + j * rowh))
    for j in range(1, len(STATES)):
        d.text((gap, 40 + j * rowh - 20), labels[j], font=f2, fill=(200, 200, 200), anchor='lm')
    out.save(sys.argv[1])
