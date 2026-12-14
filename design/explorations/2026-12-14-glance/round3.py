# Round 3: between "too detailed" and "too plain": character from a few big, bold shapes, no fine detail.
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *
import math

INK = (16, 24, 36)
CREAM = (255, 244, 222)
PEOPLE = [('JASE', '5'), ('MATT', '12')]


def poly(c, pts, fill):
    c.d.polygon([(x * K, y * K) for x, y in pts], fill=fill)


def ell(c, box, fill, outline=None, w=0):
    c.d.ellipse([v * K for v in box], fill=fill, outline=outline, width=w * K)


def bar(c, fg=WHITE, bg=None):
    if bg:
        c.rect((0, 0, W, 26), bg)
    c.text((8, 14), '10:42', 20, fg, anchor='lm')
    c.battery(124, 6, 36, 15, 0.78, (90, 210, 120), fg)


def count(c, xy, n, px=None):
    px = px or (104 if len(n) == 1 else 92)
    c.text(xy, n, px, WHITE, stroke=5, sfill=INK, shadow=4)


def tag(c, cx, cy, name, fill=CREAM, fg=INK):
    w = 84
    c.rect((cx - w / 2, cy - 13, cx + w / 2, cy + 13), INK, r=8)
    c.rect((cx - w / 2 + 2, cy - 11, cx + w / 2 - 2, cy + 11), fill, r=7)
    c.text((cx, cy + 1), name, 18, fg)


def opt_a():  # vintage poster: flat bold lake at sunset, 5 colours
    c = Canvas((250, 140, 70))
    poly(c, [(0, 0), (W, 0), (W, 120), (0, 120)], (247, 120, 66))
    ell(c, (36, 70, 136, 170), (255, 214, 102))
    poly(c, [(0, 150), (30, 120), (64, 140), (104, 104), (140, 132), (172, 112), (172, 172), (0, 172)], (120, 52, 70))
    poly(c, [(0, 172), (W, 172), (W, H), (0, H)], (36, 62, 104))
    for y, x0, x1 in [(178, 56, 116), (284, 66, 106)]:
        c.rect((x0, y, x1, y + 4), (255, 214, 102), r=2)
    poly(c, [(0, 300), (W, 292), (W, H), (0, H)], (22, 36, 60))
    bar(c, WHITE, INK)
    tag(c, W / 2, 46, 'JASE'); count(c, (W / 2, 108), '5')
    tag(c, W / 2, 188, 'MATT'); count(c, (W / 2, 250), '12')
    return c.done()


def fish(c, cx, cy, w, h, body, belly, facing=1):
    # body, tail and eye: facing +1 swims right (eye at the front, forked tail at the back)
    tx = cx - facing * w / 2
    poly(c, [(tx + facing * 6, cy), (tx - facing * 24, cy - h * 0.42), (tx - facing * 14, cy), (tx - facing * 24, cy + h * 0.42)], body)
    ell(c, (cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2), body)
    ell(c, (cx - w / 2 + 10, cy, cx + w / 2 - 12, cy + h / 2 - 4), belly)
    poly(c, [(cx - 10, cy - h / 2 + 4), (cx + 6, cy - h / 2 - 12), (cx + 18, cy - h / 2 + 6)], body)
    ex = cx + facing * (w / 2 - 18)
    ell(c, (ex - 7, cy - 18, ex + 7, cy - 4), WHITE); ell(c, (ex - 3, cy - 14, ex + 4, cy - 7), INK)


def opt_b():  # big fish: the count sits in a chunky cartoon fish, one each
    c = Canvas((22, 70, 110))
    for y in range(40, H, 34):
        c.rect((0, y, W, y + 2), (32, 86, 130))
    bar(c, WHITE, INK)
    for i, ((name, n), col, bel, f) in enumerate([(PEOPLE[0], (240, 150, 60), (255, 206, 120), 1),
                                                  (PEOPLE[1], (90, 170, 220), (170, 220, 245), -1)]):
        top = 30 + i * 146
        tag(c, W / 2, top + 16, name)
        fish(c, W / 2 + f * 6, top + 88, 136, 92, col, bel, f)
        count(c, (W / 2 + f * 2, top + 90), n, 84 if len(n) == 1 else 72)
    return c.done()


def opt_c():  # 70s stripes: bold sunset bands and a sun, numbers big over them
    bands = [(250, 210, 90), (248, 170, 70), (238, 120, 60), (210, 74, 64), (150, 48, 70), (80, 36, 70)]
    c = Canvas(bands[0])
    h = H / len(bands)
    for i, col in enumerate(bands):
        c.rect((0, i * h, W, (i + 1) * h + 1), col)
    ell(c, (118, 112, 198, 192), (255, 236, 170))
    bar(c, WHITE, INK)
    for i, (name, n) in enumerate(PEOPLE):
        top = 30 + i * 146
        c.text((14, top + 16), name, 22, INK, anchor='lm')
        count(c, (W / 2, top + 88), n, 112 if len(n) == 1 else 100)
    return c.done()


def opt_d():  # tackle-box badges: a big round badge per angler on dark green
    c = Canvas((24, 52, 40))
    for x in range(-W, W * 2, 18):
        poly(c, [(x, 26), (x + 8, 26), (x + 8 + H, H), (x + H, H)], (28, 60, 46))
    bar(c, WHITE, INK)
    for i, (name, n) in enumerate(PEOPLE):
        cy = 100 + i * 146
        ell(c, (W / 2 - 66, cy - 66, W / 2 + 66, cy + 66), INK)
        ell(c, (W / 2 - 61, cy - 61, W / 2 + 61, cy + 61), (230, 170, 50))
        ell(c, (W / 2 - 52, cy - 52, W / 2 + 52, cy + 52), (196, 64, 44) if i == 0 else (40, 110, 160))
        count(c, (W / 2, cy + 2), n, 96 if len(n) == 1 else 80)
        tag(c, W / 2, cy + 58, name)
    return c.done()


if __name__ == '__main__':
    opts = [('A  Sunset poster', opt_a()), ('B  Big fish', opt_b()),
            ('C  70s stripes', opt_c()), ('D  Tackle badges', opt_d())]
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
