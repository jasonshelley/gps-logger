#!/usr/bin/env python3
"""Draws the award coins and the undo arrow and writes them as LVGL images to
src/coin_assets.c (plus a PNG preview sheet).

    python tools/make_coins.py [preview.png]

Needs Pillow. The look is docs/art-direction.md's: cream coins with a brown
edge and a hard shadow, and a brown symbol per award (game::Kind order).

- coin_small[k]: a whole 15 px coin with its 1 px shadow (15 x 16), for the
  Catches page's coin columns and the award lines on Scores.
- coin_symbol[k]: the symbol alone, 26 px, brown on clear. The catch sign's big
  coin is drawn by LVGL (a cream circle with a brown edge) with this on top.
- undo_arrow: the undo sign's arrow, 26 px, cream with a brown outline.

Each symbol is drawn on a 16 x 16 grid, the same shapes as the mockups in
design/explorations/2026-12-09-badges/. Drawn 8x larger and scaled down, so
the edges are smooth. Re-run after changing anything here; the output is
checked in.
"""
import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

CREAM = (0xFB, 0xEC, 0xCB)
BROWN = (0x4A, 0x2C, 0x17)
# The logger's coins (2026-12-10): gold with a navy-ink edge and symbol.
GOLD = (0xFF, 0xD2, 0x4D)
INK = (0x16, 0x32, 0x4A)
NAVY_EDGE = (0x0A, 0x12, 0x20)
S = 8  # supersampling


# ---- Symbols: lists of drawing steps on a 16 x 16 grid ----
def arc_pts(cx, cy, r, a0, a1, n=24):
    """Points along a circle from angle a0 to a1 (degrees, screen coordinates: y down)."""
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def line(pts, w):
    return ('line', pts, w)


def poly(pts):
    return ('poly', pts)


def disc(cx, cy, r):
    return ('disc', cx, cy, r)


def erase_disc(cx, cy, r):
    return ('erase', cx, cy, r)


SYMBOLS = [
    # Explorer: a compass needle (a diamond, its north half solid)
    [poly([(8, 1.5), (10.5, 8), (5.5, 8)]), line([(5.5, 8), (8, 14.5), (10.5, 8)], 1.4), disc(8, 8, 1.2)],
    # HotSpot: a target
    [disc(8, 8, 6.5), erase_disc(8, 8, 4.3), disc(8, 8, 2.3)],
    # SessionWinner: a trophy
    [poly([(4.5, 2.5), (11.5, 2.5), (11.5, 6)] + arc_pts(8, 6, 3.5, 0, 180) + [(4.5, 6)]),
     line([(8, 9.5), (8, 12)], 1.8), line([(5, 13.5), (11, 13.5)], 1.8)],
]
UNDO = [line([(5, 6), (11, 6)] + arc_pts(11, 9.5, 3.5, -90, 90) + [(6, 13)], 2.2),
        line([(7.5, 3), (4.5, 6), (7.5, 9)], 2.2)]


def mask(steps, px, inset=0.0):
    """The symbol as an 'L' mask px x px (supersampled), its 16-unit grid inset by 'inset' px."""
    size = px * S
    m = Image.new('L', (size, size), 0)
    d = ImageDraw.Draw(m)
    unit = (px - 2 * inset) * S / 16
    off = inset * S

    def p(x, y):
        return (off + x * unit, off + y * unit)

    for st in steps:
        if st[0] == 'line':
            pts = [p(x, y) for x, y in st[1]]
            w = st[2] * unit
            d.line(pts, fill=255, width=max(1, round(w)), joint='curve')
            for x, y in (pts[0], pts[-1]):  # round ends
                d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=255)
        elif st[0] == 'poly':
            d.polygon([p(x, y) for x, y in st[1]], fill=255)
        elif st[0] in ('disc', 'erase'):
            cx, cy = p(st[1], st[2])
            r = st[3] * unit
            d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255 if st[0] == 'disc' else 0)
    return m


def solid(size, rgb):
    return Image.new('RGBA', size, rgb + (255,))


def small_coin(steps):
    """A 15 px coin: gold with a 1.5 px ink edge, the symbol 10 px, a 1 px shadow below."""
    D, size = 15, 15 * S
    img = Image.new('RGBA', (size, (D + 1) * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.ellipse([0, S, size - 1, size - 1 + S], fill=NAVY_EDGE + (255,))  # the shadow
    d.ellipse([0, 0, size - 1, size - 1], fill=INK + (255,))            # the edge
    e = 1.5 * S
    d.ellipse([e, e, size - 1 - e, size - 1 - e], fill=GOLD + (255,))  # the face
    sym = mask(steps, D, inset=2.5)
    img.paste(solid(sym.size, INK), (0, 0), sym)
    return img.resize((D, D + 1), Image.LANCZOS)


def symbol(steps, px=26, rgb=INK):
    m = mask(steps, px)
    img = Image.new('RGBA', m.size, rgb + (0,))
    img.putalpha(m)
    return img.resize((px, px), Image.LANCZOS)


def undo_arrow(px=26):
    """Cream with a brown outline, so it reads on the wooden sign."""
    m = mask(UNDO, px, inset=2)
    outline = m.filter(ImageFilter.MaxFilter(2 * S + 1))
    img = Image.new('RGBA', m.size, (0, 0, 0, 0))
    img.paste(solid(m.size, BROWN), (0, 0), outline)
    img.paste(solid(m.size, CREAM), (0, 0), m)
    return img.resize((px, px), Image.LANCZOS)


def c_image(name, img):
    w, h = img.size
    data = []
    for y in range(h):
        for x in range(w):
            r, g, b, a = img.getpixel((x, y))
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            data += [v & 0xFF, v >> 8, a]
    rows = ',\n'.join('  ' + ', '.join(f'0x{b:02x}' for b in data[i:i + 24]) for i in range(0, len(data), 24))
    return (f'static LV_ATTRIBUTE_LARGE_CONST const uint8_t {name}_map[] = {{\n{rows}\n}};\n'
            f'static const lv_img_dsc_t {name} = {{\n'
            f'  .header = {{.cf = LV_IMG_CF_TRUE_COLOR_ALPHA, .always_zero = 0, .reserved = 0, .w = {w}, .h = {h}}},\n'
            f'  .data_size = sizeof({name}_map),\n  .data = {name}_map,\n}};\n')


def main():
    root = Path(__file__).resolve().parent.parent
    smalls = [small_coin(s) for s in SYMBOLS]
    syms = [symbol(s) for s in SYMBOLS]
    arrow = undo_arrow()
    parts = ['// Generated by tools/make_coins.py: do not edit.\n#include <lvgl.h>\n']
    for k, im in enumerate(smalls):
        parts.append(c_image(f'coin_small_{k}', im))
    for k, im in enumerate(syms):
        parts.append(c_image(f'coin_symbol_{k}', im))
    parts.append(c_image('undo_arrow_img', arrow).replace('static const lv_img_dsc_t undo_arrow_img', 'const lv_img_dsc_t undo_arrow'))
    n = len(SYMBOLS)
    parts.append('const lv_img_dsc_t* const coin_small[%d] = {%s};' % (n, ', '.join(f'&coin_small_{k}' for k in range(n))))
    parts.append('const lv_img_dsc_t* const coin_symbol[%d] = {%s};\n' % (n, ', '.join(f'&coin_symbol_{k}' for k in range(n))))
    (root / 'src' / 'coin_assets.c').write_text('\n'.join(parts))

    # The app draws the coins itself and puts these symbols on them: 96 px, brown
    # on clear, named by game::Kind's number (GameKind's order in the app).
    out = root / 'app' / 'assets' / 'coins'
    out.mkdir(parents=True, exist_ok=True)
    for k, s in enumerate(SYMBOLS):
        symbol(s, 96, BROWN).save(out / f'{k}.png')  # the app keeps its cabin look for now

    if len(sys.argv) > 1:
        # A preview sheet: the small coins, then the symbols on big coins, then the arrow on wood, at 4x.
        sheet = Image.new('RGBA', (n * 30 + 10, 120), (0x6B, 0x42, 0x26, 255))
        for k in range(n):
            sheet.alpha_composite(smalls[k], (5 + k * 30, 5))
            big = Image.new('RGBA', (44, 47), (0, 0, 0, 0))
            d = ImageDraw.Draw(big)
            d.ellipse([0, 3, 43, 46], fill=NAVY_EDGE + (255,))
            d.ellipse([0, 0, 43, 43], fill=INK + (255,))
            d.ellipse([3, 3, 40, 40], fill=GOLD + (255,))
            big.alpha_composite(syms[k], (9, 9))
            sheet.alpha_composite(big.resize((22, 23), Image.LANCZOS), (5 + k * 30, 30))
        sheet.alpha_composite(arrow, (5, 60))
        sheet = sheet.resize((sheet.width * 4, sheet.height * 4), Image.NEAREST)
        sheet.save(sys.argv[1])


if __name__ == '__main__':
    main()
