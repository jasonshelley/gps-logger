# Round 4: variations of round 3's D (tackle badges), less like a game.
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
from round3 import opt_d, ell, poly, PEOPLE, INK

CREAM = (240, 232, 214)


def ticks(c, cx, cy, r0, r1, n, col, w=1.5, major=None, r_major=None):
    for k in range(n):
        a = 2 * math.pi * k / n
        rr = r_major if (major and k % major == 0) else r0
        x0, y0 = cx + rr * math.sin(a), cy - rr * math.cos(a)
        x1, y1 = cx + r1 * math.sin(a), cy - r1 * math.cos(a)
        c.d.line([(x0 * K, y0 * K), (x1 * K, y1 * K)], fill=col, width=int(w * K))


def topbar(c, fg, bg):
    c.rect((0, 0, W, 26), bg)
    c.text((8, 14), '10:42', 20, fg, anchor='lm')
    c.battery(124, 6, 36, 15, 0.78, (110, 190, 120), fg)


def plate(c, cx, cy, name, fill, fg, edge):
    w = 80
    c.rect((cx - w / 2, cy - 12, cx + w / 2, cy + 12), edge, r=3)
    c.rect((cx - w / 2 + 2, cy - 10, cx + w / 2 - 2, cy + 10), fill, r=2)
    c.text((cx, cy + 1), name, 16, fg)


def plain_count(c, xy, n, px, col):
    c.text(xy, n, px, col)


def v1():  # boat instrument: black dial, steel ring with ticks, plain white digits
    c = Canvas((18, 20, 22))
    topbar(c, (220, 220, 220), (8, 9, 10))
    for i, (name, n) in enumerate(PEOPLE):
        cy = 98 + i * 146
        ell(c, (W / 2 - 68, cy - 68, W / 2 + 68, cy + 68), (150, 156, 162))
        ell(c, (W / 2 - 64, cy - 64, W / 2 + 64, cy + 64), (8, 9, 10))
        ticks(c, W / 2, cy, 56, 61, 60, (110, 116, 122), 1, major=5, r_major=52)
        plain_count(c, (W / 2, cy - 4), n, 84 if len(n) == 1 else 72, WHITE)
        c.text((W / 2, cy + 40), name, 16, (240, 180, 60))
    return c.done()


def v2():  # enamel pin: muted faces, cream rim, plain dark ground, flat (no shadows)
    c = Canvas((30, 44, 38))
    topbar(c, CREAM, (20, 30, 26))
    faces = [(150, 58, 46), (40, 78, 110)]
    for i, (name, n) in enumerate(PEOPLE):
        cy = 100 + i * 146
        ell(c, (W / 2 - 66, cy - 66, W / 2 + 66, cy + 66), CREAM)
        ell(c, (W / 2 - 58, cy - 58, W / 2 + 58, cy + 58), faces[i])
        c.text((W / 2, cy + 2), n, 88 if len(n) == 1 else 74, CREAM, stroke=3, sfill=(24, 26, 28))
        plate(c, W / 2, cy + 58, name, CREAM, (30, 34, 36), (24, 26, 28))
    return c.done()


def v3():  # brass and navy, like a ship's clock: brass ring, navy face, cream digits
    c = Canvas((14, 22, 36))
    topbar(c, CREAM, (8, 12, 22))
    BRASS, BRASS_D = (200, 158, 72), (120, 88, 36)
    for i, (name, n) in enumerate(PEOPLE):
        cy = 98 + i * 146
        ell(c, (W / 2 - 68, cy - 68, W / 2 + 68, cy + 68), BRASS_D)
        ell(c, (W / 2 - 66, cy - 66, W / 2 + 66, cy + 66), BRASS)
        ell(c, (W / 2 - 58, cy - 58, W / 2 + 58, cy + 58), BRASS_D)
        ell(c, (W / 2 - 56, cy - 56, W / 2 + 56, cy + 56), (22, 38, 66))
        ticks(c, W / 2, cy, 50, 54, 12, BRASS, 2)
        plain_count(c, (W / 2, cy - 4), n, 82 if len(n) == 1 else 70, CREAM)
        c.text((W / 2, cy + 36), name, 16, BRASS)
    return c.done()


if __name__ == '__main__':
    opts = [('D  as before', opt_d()), ('D1  Boat instrument', v1()),
            ('D2  Enamel pin', v2()), ('D3  Ship\'s clock', v3())]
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
