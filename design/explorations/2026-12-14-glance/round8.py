# Round 8: B with the trip as the main status and GPS as a small check light.
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import ell, INK
from round6 import badges, GROUND, OK, WAIT, BAD, OFF

STATES = [dict(gps='ok', trip=True), dict(gps='wait', trip=False), dict(gps='bad', trip=True)]
GCOL = {'ok': OK, 'wait': WAIT, 'bad': BAD}
TRIPW = (245, 245, 245)


def top(c, gps_dot=None):
    c.rect((0, 0, W, 26), INK)
    c.text((8, 14), '10:42', 20, WHITE, anchor='lm')
    c.battery(124, 6, 36, 15, 0.78, OK, WHITE)
    if gps_dot:
        ell(c, (104, 8, 114, 18), gps_dot)


def trip_strip(c, st, y0=H - 32, h=32, gps_at_end=False, edge=False):
    c.rect((0, y0, W, y0 + h), INK)
    if edge:
        c.rect((0, y0, W, y0 + 3), GCOL[st['gps']])
    cy = y0 + h / 2 + (1 if edge else 0)
    if st['trip']:
        ell(c, (8, cy - 6, 20, cy + 6), TRIPW)
        c.text((26, cy + 1), '2:14', 18, WHITE, anchor='lm')
        c.text((W - (24 if gps_at_end else 8), cy + 1), '8.4 KM', 18, WHITE, anchor='rm')
    else:
        ell(c, (8, cy - 6, 20, cy + 6), OFF)
        c.text((26, cy + 1), 'AT HOME', 18, OFF, anchor='lm')
    if gps_at_end:
        ell(c, (W - 16, cy - 5, W - 6, cy + 5), GCOL[st['gps']])


def e1(st):  # GPS light at the right end of the trip strip
    c = Canvas(GROUND); top(c); badges(c, 92, 130, 58); trip_strip(c, st, gps_at_end=True)
    return c.done()


def e2(st):  # GPS light up by the battery; the strip is all trip
    c = Canvas(GROUND); top(c, GCOL[st['gps']]); badges(c, 92, 130, 58); trip_strip(c, st)
    return c.done()


def e3(st):  # GPS as the strip's thin top edge
    c = Canvas(GROUND); top(c); badges(c, 92, 130, 58); trip_strip(c, st, edge=True)
    return c.done()


if __name__ == '__main__':
    opts = [('E1  Light at the end', e1), ('E2  Light by battery', e2), ('E3  Edge line', e3)]
    labels = ['On a trip, GPS locked', 'At home, still finding a fix', 'GPS not answering, on a trip']
    S, gap = 2, 16
    colw = W * S
    rowh = H * S + 40
    out = Image.new('RGB', (len(opts) * (colw + gap) + gap, 40 + 3 * rowh), (24, 24, 28))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(FONT, 22); f.set_variation_by_name('Bold')
    f2 = ImageFont.truetype(FONT, 18)
    for i, (n, fn) in enumerate(opts):
        x = gap + i * (colw + gap)
        d.text((x + colw / 2, 20), n, font=f, fill=WHITE, anchor='mm')
        for j, st in enumerate(STATES):
            out.paste(fn(st).resize((W * S, H * S), Image.LANCZOS), (x, 40 + j * rowh))
    for j in range(1, 3):
        d.text((gap, 40 + j * rowh - 20), labels[j], font=f2, fill=(200, 200, 200), anchor='lm')
    out.save(sys.argv[1])
