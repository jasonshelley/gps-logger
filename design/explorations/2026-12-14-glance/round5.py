# Round 5: variations of round 3's D, one change each.
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import opt_d, ell, poly, PEOPLE, INK, tag, bar, count
from round4 import ticks

RED, BLUE, GOLD = (196, 64, 44), (40, 110, 160), (230, 170, 50)


def badge(c, cy, face, ring=GOLD, edge=INK, ring_w=5):
    ell(c, (W / 2 - 66, cy - 66, W / 2 + 66, cy + 66), edge)
    ell(c, (W / 2 - 61, cy - 61, W / 2 + 61, cy + 61), ring)
    ell(c, (W / 2 - 61 + ring_w + 4, cy - 61 + ring_w + 4, W / 2 + 61 - ring_w - 4, cy + 61 - ring_w - 4), face)


def base(bgcol):
    c = Canvas(bgcol)
    bar(c, WHITE, INK)
    return c


def va():  # plain dark ground instead of stripes
    c = base((22, 40, 34))
    for i, ((name, n), face) in enumerate(zip(PEOPLE, [RED, BLUE])):
        cy = 100 + i * 146
        badge(c, cy, face)
        count(c, (W / 2, cy + 2), n, 96 if len(n) == 1 else 80)
        tag(c, W / 2, cy + 58, name)
    return c.done()


def vb():  # flat: no drop shadows, thinner outlines, square-cornered name plates
    c = base((22, 40, 34))
    for i, ((name, n), face) in enumerate(zip(PEOPLE, [RED, BLUE])):
        cy = 100 + i * 146
        badge(c, cy, face)
        c.text((W / 2, cy + 2), n, 96 if len(n) == 1 else 80, WHITE, stroke=3, sfill=INK)
        c.rect((W / 2 - 40, cy + 47, W / 2 + 40, cy + 69), INK, r=2)
        c.rect((W / 2 - 38, cy + 49, W / 2 + 38, cy + 67), (255, 244, 222), r=1)
        c.text((W / 2, cy + 59), name, 16, INK)
    return c.done()


def vc():  # deeper, earthier colours: rust and teal faces, old-gold ring
    c = base((18, 32, 28))
    for i, ((name, n), face) in enumerate(zip(PEOPLE, [(160, 70, 40), (30, 100, 100)])):
        cy = 100 + i * 146
        badge(c, cy, face, ring=(196, 152, 64))
        count(c, (W / 2, cy + 2), n, 96 if len(n) == 1 else 80)
        tag(c, W / 2, cy + 58, name, fill=(236, 224, 196))
    return c.done()


def vd():  # a few gauge ticks on the gold ring, name inside the badge
    c = base((22, 40, 34))
    for i, ((name, n), face) in enumerate(zip(PEOPLE, [RED, BLUE])):
        cy = 98 + i * 146
        badge(c, cy, face)
        ticks(c, W / 2, cy, 56, 61, 24, INK, 2)
        count(c, (W / 2, cy - 6), n, 84 if len(n) == 1 else 70)
        c.text((W / 2, cy + 36), name, 16, WHITE, stroke=2, sfill=INK)
    return c.done()


if __name__ == '__main__':
    opts = [('D  as before', opt_d()), ('Da  Plain ground', va()), ('Db  Flat', vb()),
            ('Dc  Earthier', vc()), ('Dd  Gauge ring', vd())]
    S, gap = 2, 16
    colw = W * S
    sw, sh = int(W * S * 0.42), int(H * S * 0.42)
    out = Image.new('RGB', (len(opts) * (colw + gap) + gap, 40 + H * S + 40 + H * S + 40 + sh + 20), (24, 24, 28))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(FONT, 22); f.set_variation_by_name('Bold')
    f2 = ImageFont.truetype(FONT, 18)
    for i, (n, im) in enumerate(opts):
        x = gap + i * (colw + gap)
        d.text((x + colw / 2, 20), n, font=f, fill=WHITE, anchor='mm')
        out.paste(im.resize((W * S, H * S), Image.LANCZOS), (x, 40))
        out.paste(glare(im, 0.45).resize((W * S, H * S), Image.LANCZOS), (x, 80 + H * S))
        out.paste(glare(im, 0.45).resize((sw, sh), Image.LANCZOS), (x + (colw - sw) // 2, 120 + 2 * H * S))
    d.text((gap, 60 + H * S), 'In sunlight', font=f2, fill=(200, 200, 200), anchor='lm')
    d.text((gap, 100 + 2 * H * S), 'In sunlight, at a glance from a metre away', font=f2, fill=(200, 200, 200), anchor='lm')
    out.save(sys.argv[1])
