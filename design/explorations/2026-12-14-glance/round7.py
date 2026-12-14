# Round 7: variations of round 6's B (bottom status lights), in three states.
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import ell, INK
from round6 import badges, topbar, GROUND, OK, WAIT, BAD, OFF, opt_b

STATES = [dict(gps='ok', trip=True), dict(gps='wait', trip=False), dict(gps='bad', trip=True)]
GPS_TXT = {'ok': ('GPS', OK), 'wait': ('NO FIX', WAIT), 'bad': ('NO GPS', BAD)}
TRIP_REC = (245, 245, 245)  # white, so red stays for faults


def strip(c, y0, h, st, px, dist=False, lamp=12, word=True):
    c.rect((0, y0, W, y0 + h), INK)
    cy = y0 + h / 2
    t, col = GPS_TXT[st['gps']]
    ell(c, (8, cy - lamp / 2, 8 + lamp, cy + lamp / 2), col)
    c.text((13 + lamp, cy + 1), t, px, WHITE, anchor='lm')
    x = 100 if not word else (86 if not dist else 88)
    if st['trip']:
        ell(c, (x, cy - lamp / 2, x + lamp, cy + lamp / 2), TRIP_REC)
        c.text((x + lamp + 5, cy + 1), 'TRIP 2:14' if (word and not dist) else '2:14', px, WHITE, anchor='lm')
        if dist:
            c.text((W - 3, cy + 1), '8.4KM', px - 4, (190, 200, 196), anchor='rm')
    else:
        ell(c, (x, cy - lamp / 2, x + lamp, cy + lamp / 2), OFF)
        c.text((x + lamp + 5, cy + 1), 'HOME', px, OFF, anchor='lm')


def b(st):  # as picked
    c = Canvas(GROUND); topbar(c); badges(c, 92, 132, 58); strip(c, H - 30, 30, st, 15)
    return c.done()


def b1(st):  # bigger strip and writing, badges a touch smaller
    c = Canvas(GROUND); topbar(c); badges(c, 88, 124, 54); strip(c, H - 38, 38, st, 18, lamp=14, word=False)
    return c.done()


def b2(st):  # the trip line also gives the distance
    c = Canvas(GROUND); topbar(c); badges(c, 92, 132, 58); strip(c, H - 30, 30, st, 15, dist=True)
    return c.done()


def b3(st):  # the lights move up under the clock, so all the status is together at the top
    c = Canvas(GROUND); topbar(c); strip(c, 26, 26, st, 15)
    c.rect((0, 51, W, 52), (40, 56, 50))
    badges(c, 120, 132, 58)
    return c.done()


if __name__ == '__main__':
    opts = [('B  as picked', b), ('B1  Bigger lights', b1), ('B2  Plus distance', b2), ('B3  Lights at top', b3)]
    labels = ['On a trip, GPS locked', 'At home, still finding a fix', 'GPS not answering (red), on a trip']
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
