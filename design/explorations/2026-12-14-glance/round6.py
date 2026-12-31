# Round 6: Da (plain ground badges) plus GPS lock and trip state.
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import ell, poly, PEOPLE, INK, tag, count
from round5 import badge, RED, BLUE

GROUND = (22, 40, 34)
OK, WAIT, BAD, OFF = (60, 210, 100), (255, 150, 40), (230, 60, 50), (120, 130, 126)
CREAM = (255, 244, 222)
STATES = [dict(lock=True, trip=True), dict(lock=False, trip=False)]


def badges(c, top, gap, r=66):
    for i, ((name, n), face) in enumerate(zip(PEOPLE, [RED, BLUE])):
        cy = top + i * gap
        s = r / 66
        ell(c, (W / 2 - r, cy - r, W / 2 + r, cy + r), INK)
        ell(c, (W / 2 - r + 5 * s, cy - r + 5 * s, W / 2 + r - 5 * s, cy + r - 5 * s), (230, 170, 50))
        ell(c, (W / 2 - r + 14 * s, cy - r + 14 * s, W / 2 + r - 14 * s, cy + r - 14 * s), face)
        count(c, (W / 2, cy + 2), n, int((96 if len(n) == 1 else 80) * s))
        tag(c, W / 2, cy + r * 0.88, name)


def topbar(c, bg=INK):
    c.rect((0, 0, W, 26), bg)
    c.text((8, 14), '10:42', 20, WHITE, anchor='lm')
    c.battery(124, 6, 36, 15, 0.78, OK, WHITE)


def gps_icon(c, x, y, col, r=7):
    ell(c, (x - r, y - r, x + r, y + r), None, outline=col, w=2)
    ell(c, (x - 2.5, y - 2.5, x + 2.5, y + 2.5), col)
    for dx, dy in [(0, -1), (0, 1), (-1, 0), (1, 0)]:
        c.d.line([((x + dx * (r - 3)) * K, (y + dy * (r - 3)) * K), ((x + dx * (r + 3)) * K, (y + dy * (r + 3)) * K)], fill=col, width=2 * K)


def opt_a(st):  # keep the coloured border; a trip pill between the badges
    c = Canvas(GROUND)
    col = OK if st['lock'] else WAIT
    c.rect((0, 0, W, H), col, r=14)
    c.rect((4, 4, W - 4, H - 4), GROUND, r=11)
    c.rect((4, 4, W - 4, 28), INK)
    c.text((12, 17), '10:42', 20, WHITE, anchor='lm')
    c.battery(120, 9, 36, 15, 0.78, OK, WHITE)
    badges(c, 94, 144, 56)
    if st['trip']:
        c.rect((W / 2 - 46, 158, W / 2 + 46, 180), INK, r=11)
        ell(c, (W / 2 - 38, 163, W / 2 - 26, 175), BAD)
        c.text((W / 2 + 8, 170), 'TRIP 2:14', 15, WHITE)
    else:
        c.rect((W / 2 - 40, 158, W / 2 + 40, 180), INK, r=11)
        c.text((W / 2, 170), 'AT HOME', 15, OFF)
    return c.done()


def opt_b(st):  # a status strip along the bottom with two labelled lights
    c = Canvas(GROUND)
    topbar(c)
    badges(c, 92, 132, 58)
    c.rect((0, H - 30, W, H), INK)
    gcol = OK if st['lock'] else WAIT
    ell(c, (8, H - 21, 20, H - 9), gcol)
    c.text((25, H - 14), 'GPS' if st['lock'] else 'NO FIX', 15, WHITE, anchor='lm')
    if st['trip']:
        ell(c, (88, H - 21, 100, H - 9), BAD)
        c.text((105, H - 14), 'TRIP 2:14', 15, WHITE, anchor='lm')
    else:
        ell(c, (88, H - 21, 100, H - 9), OFF)
        c.text((105, H - 14), 'HOME', 15, OFF, anchor='lm')
    return c.done()


def opt_c(st):  # both in the top bar: GPS target icon, trip clock; badges get the rest
    c = Canvas(GROUND)
    c.rect((0, 0, W, 30), INK)
    gps_icon(c, 14, 15, OK if st['lock'] else WAIT)
    if st['trip']:
        ell(c, (30, 10, 40, 20), BAD)
        c.text((44, 16), '2:14', 20, WHITE, anchor='lm')
    else:
        c.text((32, 16), 'HOME', 16, OFF, anchor='lm')
    c.text((122, 16), '10:42', 16, (200, 200, 200), anchor='rm')
    c.battery(130, 9, 30, 13, 0.78, OK, WHITE)
    badges(c, 100, 146, 64)
    return c.done()


def opt_d(st):  # the ground itself: deep green on a trip, slate at home; GPS as a corner lamp
    c = Canvas((18, 52, 38) if st['trip'] else (34, 38, 44))
    topbar(c)
    gps_icon(c, 100, 13, OK if st['lock'] else WAIT, 6)
    badges(c, 92, 136, 60)
    c.text((W / 2, H - 12), 'ON A TRIP  2:14' if st['trip'] else 'AT HOME', 15,
           WHITE if st['trip'] else OFF)
    return c.done()


if __name__ == '__main__':
    opts = [('A  Border + pill', opt_a), ('B  Bottom lights', opt_b),
            ('C  All in top bar', opt_c), ('D  Ground colour', opt_d)]
    labels = ['On a trip, GPS locked', 'At home, no GPS fix yet']
    S, gap = 2, 16
    colw = W * S
    sw, sh = int(W * S * 0.42), int(H * S * 0.42)
    out = Image.new('RGB', (len(opts) * (colw + gap) + gap, 40 + 2 * (H * S + 40) + sh + 20), (24, 24, 28))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(FONT, 22); f.set_variation_by_name('Bold')
    f2 = ImageFont.truetype(FONT, 18)
    for i, (n, fn) in enumerate(opts):
        x = gap + i * (colw + gap)
        d.text((x + colw / 2, 20), n, font=f, fill=WHITE, anchor='mm')
        for j, st in enumerate(STATES):
            im = fn(st)
            out.paste(im.resize((W * S, H * S), Image.LANCZOS), (x, 40 + j * (H * S + 40)))
        im = fn(STATES[0])
        out.paste(glare(im, 0.45).resize((sw, sh), Image.LANCZOS), (x + (colw - sw) // 2, 40 + 2 * (H * S + 40)))
    d.text((gap, 40 + H * S + 20), labels[1] + ' (above: ' + labels[0].lower() + ')', font=f2, fill=(200, 200, 200), anchor='lm')
    d.text((gap, 40 + 2 * (H * S + 40) - 20), 'On a trip, in sunlight, at a glance', font=f2, fill=(200, 200, 200), anchor='lm')
    out.save(sys.argv[1])
