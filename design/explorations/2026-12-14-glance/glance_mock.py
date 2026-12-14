from PIL import Image, ImageDraw, ImageFont, ImageEnhance, ImageFilter
import numpy as np, sys
FONT = '/home/user/gps-logger/app/assets/fonts/Fredoka.ttf'
W, H = 172, 320
K = 4  # supersample


def font(px):
    f = ImageFont.truetype(FONT, px * K)
    try:
        f.set_variation_by_name('Bold')
    except Exception:
        pass
    return f


def q565(im):
    a = np.array(im.convert('RGB')).astype(int)
    a[..., 0] = (a[..., 0] >> 3) << 3
    a[..., 1] = (a[..., 1] >> 2) << 2
    a[..., 2] = (a[..., 2] >> 3) << 3
    return Image.fromarray(a.astype(np.uint8))


class Canvas:
    def __init__(self, bg):
        if isinstance(bg, Image.Image):
            self.im = bg.convert('RGB').resize((W * K, H * K), Image.LANCZOS)
        else:
            self.im = Image.new('RGB', (W * K, H * K), bg)
        self.d = ImageDraw.Draw(self.im)

    def rect(self, box, fill, r=0):
        b = [v * K for v in box]
        if r:
            self.d.rounded_rectangle(b, r * K, fill=fill)
        else:
            self.d.rectangle(b, fill=fill)

    def text(self, xy, s, px, fill, anchor='mm', stroke=0, sfill=None, shadow=0):
        f = font(px)
        x, y = xy[0] * K, xy[1] * K
        if shadow:
            self.d.text((x + shadow * K, y + shadow * K), s, font=f, fill=sfill, anchor=anchor,
                        stroke_width=stroke * K, stroke_fill=sfill)
        self.d.text((x, y), s, font=f, fill=fill, anchor=anchor, stroke_width=stroke * K, stroke_fill=sfill)

    def battery(self, x, y, w, h, pct, col, fg):
        b = lambda *v: [t * K for t in v]
        self.d.rounded_rectangle(b(x, y, x + w, y + h), 2 * K, outline=fg, width=2 * K)
        self.d.rectangle(b(x + w + 1, y + h * 0.3, x + w + 3, y + h * 0.7), fill=fg)
        self.d.rectangle(b(x + 3, y + 3, x + 3 + (w - 6) * pct, y + h - 3), fill=col)

    def done(self):
        return q565(self.im.resize((W, H), Image.LANCZOS))


GREEN = (46, 204, 113)
GOLD = (241, 196, 15)
WHITE = (255, 255, 255)
BLACK = (0, 0, 0)


def topbar(c, fg=WHITE, bg=None, h=30):
    if bg:
        c.rect((0, 0, W, h), bg)
    c.text((8, h / 2 + 1), '10:42', 26, fg, anchor='lm')
    c.battery(112, h / 2 - 9, 44, 18, 0.78, GREEN if fg == WHITE else BLACK, fg)


def opt_a():  # black scoreboard
    c = Canvas(BLACK)
    topbar(c, WHITE, (0, 0, 0))
    c.rect((0, 31, W, 33), (60, 60, 60))
    for i, (name, n, col) in enumerate([('JASE', '5', GREEN), ('MATT', '12', GOLD)]):
        top = 34 + i * 143
        c.text((W / 2, top + 16), name, 28, col)
        c.text((W / 2, top + 88), n, 128 if len(n) == 1 else 118, WHITE)
        if i == 0:
            c.rect((10, top + 141, W - 10, top + 143), (60, 60, 60))
    return c.done()


def opt_b():  # solid colour halves, black digits
    c = Canvas(BLACK)
    topbar(c, WHITE, BLACK)
    for i, (name, n, col) in enumerate([('JASE', '5', GREEN), ('MATT', '12', GOLD)]):
        top = 32 + i * 144
        c.rect((0, top, W, top + 142), col)
        c.text((W / 2, top + 17), name, 28, BLACK)
        c.text((W / 2, top + 88), n, 128 if len(n) == 1 else 118, BLACK)
    return c.done()


def opt_c(bgimg):  # keep the picture, darkened, bigger digits
    pic = ImageEnhance.Brightness(ImageEnhance.Color(bgimg).enhance(0.55)).enhance(0.38)
    pic = pic.filter(ImageFilter.GaussianBlur(1.2))
    c = Canvas(pic)
    topbar(c, WHITE, (0, 0, 0))
    for i, (name, n, col) in enumerate([('JASE', '5', GREEN), ('MATT', '12', GOLD)]):
        top = 34 + i * 143
        c.rect((36, top + 3, W - 36, top + 31), col, r=8)
        c.text((W / 2, top + 17), name, 24, BLACK)
        c.text((W / 2, top + 88), n, 120 if len(n) == 1 else 108, WHITE, stroke=4, sfill=BLACK, shadow=3)
    return c.done()


def glare(im, amount):
    """Sunlight on the glass: reflected light adds a grey veil and lifts the blacks."""
    a = np.array(im).astype(float) / 255
    a = a * (1 - amount) + amount * 0.92
    return Image.fromarray((a * 255).clip(0, 255).astype(np.uint8))


def label(im, txt, w):
    out = Image.new('RGB', (w, 30), (24, 24, 28))
    d = ImageDraw.Draw(out)
    d.text((w / 2, 15), txt, font=ImageFont.truetype(FONT, 18), fill=WHITE, anchor='mm')
    return out


if __name__ == '__main__':
    sheet = Image.open('/mnt/project-files/screenshots/ribbons-built-2026-12-11.png').convert('RGB')
    current = sheet.crop((372, 44, 716, 684)).resize((W, H), Image.LANCZOS)
    bg = Image.open('/home/user/gps-logger/design/explorations/2026-12-11-ribbons/source/background.png').convert('RGB')
    # crop the background to the screen's shape
    bw, bh = bg.size
    cw = int(bh * W / H)
    bg = bg.crop(((bw - cw) // 2, 0, (bw - cw) // 2 + cw, bh))
    opts = [('Now', current), ('A  Scoreboard', opt_a()), ('B  Colour halves', opt_b()),
            ('C  Darkened picture', opt_c(bg))]
    for n, im in opts:
        im.save(f'/tmp/glance/{n.split()[0]}.png')
    S = 2
    gap = 16
    colw = W * S
    rows = [('Indoors, full size', lambda im: im.resize((W * S, H * S), Image.NEAREST)),
            ('Outdoors, sun on the glass', lambda im: glare(im, 0.45).resize((W * S, H * S), Image.NEAREST)),
            ]
    # top: full size with labels; bottom: glare
    out_w = len(opts) * (colw + gap) + gap
    small = 0.42  # roughly the real size at arm's length on a phone screen
    sw, sh = int(W * S * small), int(H * S * small)
    out_h = 40 + H * S + 40 + H * S + 40 + sh + 20
    out = Image.new('RGB', (out_w, out_h), (24, 24, 28))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(FONT, 22)
    try:
        f.set_variation_by_name('Bold')
    except Exception:
        pass
    y = 6
    for i, (n, im) in enumerate(opts):
        x = gap + i * (colw + gap)
        d.text((x + colw / 2, y + 14), n, font=f, fill=WHITE, anchor='mm')
        out.paste(im.resize((W * S, H * S), Image.LANCZOS), (x, 40))
        g = glare(im, 0.45)
        out.paste(g.resize((W * S, H * S), Image.LANCZOS), (x, 40 + H * S + 40))
        sm = glare(im, 0.45).resize((sw, sh), Image.LANCZOS)
        out.paste(sm, (x + (colw - sw) // 2, 40 + H * S + 40 + H * S + 40))
    f2 = ImageFont.truetype(FONT, 18)
    d.text((gap, 40 + H * S + 20), 'In sunlight (glare veil, blacks lifted to grey)', font=f2, fill=(200, 200, 200), anchor='lm')
    d.text((gap, 40 + H * S + 40 + H * S + 20), 'In sunlight, at a glance from a metre away', font=f2, fill=(200, 200, 200), anchor='lm')
    out.save(sys.argv[1] if len(sys.argv) > 1 else '/tmp/glance/sheet.png')
