# Round 2: a total rethink of the Catches page for reading at a glance.
# Run: python3 rethink.py out.png   (needs glance_mock.py from round 1 beside it)
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glance_mock import *

GREY = (150, 150, 150)
INK = (12, 12, 12)


def opt_a():  # two big numbers on black, nothing else but a quiet time/battery line
    c = Canvas(BLACK)
    c.text((8, 13), '10:42', 20, GREY, anchor='lm')
    c.text((W - 8, 13), '78%', 20, GREY, anchor='rm')
    for i, (name, n) in enumerate([('JASE', '5'), ('MATT', '12')]):
        top = 28 + i * 146
        c.text((W / 2, top + 14), name, 22, GREY)
        c.text((W / 2, top + 86), n, 140 if len(n) == 1 else 124, WHITE)
    c.rect((40, 173, W - 40, 175), (70, 70, 70))
    return c.done()


def opt_b():  # paper: black on white, like a printed tide chart
    PAPER = (250, 250, 246)
    c = Canvas(PAPER)
    c.text((8, 13), '10:42', 20, (90, 90, 90), anchor='lm')
    c.text((W - 8, 13), '78%', 20, (90, 90, 90), anchor='rm')
    for i, (name, n) in enumerate([('JASE', '5'), ('MATT', '12')]):
        top = 28 + i * 146
        c.text((W / 2, top + 14), name, 22, (90, 90, 90))
        c.text((W / 2, top + 86), n, 140 if len(n) == 1 else 124, INK)
    c.rect((40, 173, W - 40, 175), (200, 200, 200))
    return c.done()


def opt_c():  # scoreboard rows: initial + number side by side, big clock at the bottom
    c = Canvas(BLACK)
    for i, (ini, n) in enumerate([('J', '5'), ('M', '12')]):
        top = 6 + i * 110
        c.text((10, top + 52), ini, 56, GREY, anchor='lm')
        c.text((W - 8, top + 52), n, 104, WHITE, anchor='rm')
        c.rect((8, top + 106, W - 8, top + 108), (60, 60, 60))
    c.text((W / 2, 262), '10:42', 48, WHITE)
    c.battery(56, 294, 54, 18, 0.78, (120, 200, 120), GREY)
    return c.done()


def opt_d():  # one quiet flat scene: dark water and a single hill line, numbers on top
    NAVY = (14, 28, 44)
    c = Canvas(NAVY)
    d = c.d
    pts = [(0, 270), (30, 255), (70, 262), (110, 246), (150, 258), (172, 252), (172, 320), (0, 320)]
    d.polygon([(x * K, y * K) for x, y in pts], fill=(24, 46, 56))
    d.rectangle([0, 284 * K, W * K, 320 * K], fill=(20, 40, 60))
    c.text((8, 13), '10:42', 20, (190, 200, 210), anchor='lm')
    c.text((W - 8, 13), '78%', 20, (190, 200, 210), anchor='rm')
    for i, (name, n) in enumerate([('JASE', '5'), ('MATT', '12')]):
        top = 26 + i * 122
        c.text((W / 2, top + 14), name, 22, (190, 200, 210))
        c.text((W / 2, top + 72), n, 116 if len(n) == 1 else 104, WHITE)
    return c.done()


if __name__ == '__main__':
    sheet = Image.open('/mnt/project-files/screenshots/ribbons-built-2026-12-11.png').convert('RGB')
    current = sheet.crop((372, 44, 716, 684)).resize((W, H), Image.LANCZOS)
    opts = [('Now', current), ('A  Just numbers', opt_a()), ('B  Paper', opt_b()),
            ('C  Scoreboard rows', opt_c()), ('D  One quiet scene', opt_d())]
    S, gap = 2, 16
    colw = W * S
    small = 0.42
    sw, sh = int(W * S * small), int(H * S * small)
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
