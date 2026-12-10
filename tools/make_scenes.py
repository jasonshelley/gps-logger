#!/usr/bin/env python3
"""Draws the catch page's count digits and writes them as LVGL images to
src/scene_assets.c (plus PNG previews).

    python tools/make_scenes.py Fredoka-Bold.ttf [preview_dir]

The digits are Fredoka Bold (SIL OFL), cream with an umber outline and a soft
shadow, as RGB565+alpha images, so they read on the painting. (The
backgrounds themselves come from tools/convert_backgrounds.py.) Re-run after
changing anything here; the output is checked in.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

def digits(font_path, size, outline, shadow):
    """Each digit as (w, h, rows of palette indices): 0 clear, 1 outline, 2 white, 3 shadow."""
    font = ImageFont.truetype(font_path, size)
    out = {}
    for d in '0123456789':
        glyph = Image.new('L', (size * 2, size * 2), 0)
        dr = ImageDraw.Draw(glyph)
        dr.fontmode = '1'
        dr.text((size // 2, size // 2), d, font=font, fill=255)
        box = glyph.getbbox()
        g = glyph.crop(box)
        gw, gh = g.size
        W2, H2 = gw + 2 * outline + shadow, gh + 2 * outline + shadow
        idx = [[0] * W2 for _ in range(H2)]
        gp = g.load()
        on = [(x, y) for y in range(gh) for x in range(gw) if gp[x, y] > 127]
        def stamp(dx, dy, v, only_clear):
            for x, y in on:
                X, Y = x + outline + dx, y + outline + dy
                if 0 <= X < W2 and 0 <= Y < H2 and (not only_clear or idx[Y][X] == 0):
                    idx[Y][X] = v
        # Shadow: the outlined shape again, offset down and right.
        for dy in range(-outline, outline + 1):
            for dx in range(-outline, outline + 1):
                stamp(dx + shadow, dy + shadow, 3, False)
        for dy in range(-outline, outline + 1):
            for dx in range(-outline, outline + 1):
                stamp(dx, dy, 1, False)
        stamp(0, 0, 2, False)
        out[d] = (W2, H2, idx)
    return out


def c_indexed(name, w, h, idx):
    # Palette: clear, black, white, shadow (black at 45%), as lv_color32_t (B, G, R, A).
    data = [0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255, 0, 0, 0, 115]
    for row in idx:
        byte, bits = 0, 0
        for v in row:
            byte = (byte << 2) | v
            bits += 2
            if bits == 8:
                data.append(byte)
                byte, bits = 0, 0
        if bits:
            data.append(byte << (8 - bits))
    return c_image(name, w, h, 'LV_IMG_CF_INDEXED_2BIT', data)


def c_image(name, w, h, cf, data):
    lines = [f'static LV_ATTRIBUTE_LARGE_CONST const uint8_t {name}_map[] = {{']
    for i in range(0, len(data), 24):
        lines.append('  ' + ','.join(f'0x{b:02x}' for b in data[i:i + 24]) + ',')
    lines.append('};')
    lines.append(f'const lv_img_dsc_t {name} = {{')
    lines.append(f'  .header = {{.cf = {cf}, .always_zero = 0, .reserved = 0, .w = {w}, .h = {h}}},')
    lines.append(f'  .data_size = sizeof({name}_map),')
    lines.append(f'  .data = {name}_map,')
    lines.append('};')
    return '\n'.join(lines) + '\n'


# The big numbers' colours (docs/art-direction.md, 2026-12-10 oil-painting look):
# cream with a dark umber outline, and an umber shadow at 55%.
FILL = (0xFF, 0xF6, 0xE6)
EDGE = (0x3B, 0x2A, 0x20)
SHADOW_A = 140


def digits_smooth(font_path, cap, outline, shadow):
    """Each digit as an RGBA image: cream, anti-aliased, with an umber outline
    'outline' px wide and a soft umber shadow 'shadow' px down and right. The font
    is sized so a digit stands 'cap' px tall."""
    size = cap
    for _ in range(4):  # find the size that gives the cap height
        font = ImageFont.truetype(font_path, size)
        box = font.getbbox('0')
        size = round(size * cap / (box[3] - box[1]))
    font = ImageFont.truetype(font_path, size)
    out = {}
    for d in '0123456789':
        x0, y0, x1, y1 = font.getbbox(d, stroke_width=outline)
        w, h = x1 - x0 + shadow, y1 - y0 + shadow
        img = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        sh = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        ImageDraw.Draw(sh).text((-x0 + shadow, -y0 + shadow), d, font=font, fill=EDGE + (SHADOW_A,),
                                stroke_width=outline, stroke_fill=EDGE + (SHADOW_A,))
        fg = Image.new('RGBA', (w, h), (0, 0, 0, 0))
        ImageDraw.Draw(fg).text((-x0, -y0), d, font=font, fill=FILL + (255,),
                                stroke_width=outline, stroke_fill=EDGE + (255,))
        img = Image.alpha_composite(sh, fg)
        out[d] = img
    return out


def c_argb(name, img):
    # LV_IMG_CF_TRUE_COLOR_ALPHA with 16-bit colour: RGB565 little-endian, then alpha.
    w, h = img.size
    data = []
    for y in range(h):
        for x in range(w):
            r, g, b, a = img.getpixel((x, y))
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            data += [v & 0xFF, v >> 8, a]
    return c_image(name, w, h, 'LV_IMG_CF_TRUE_COLOR_ALPHA', data)


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('font')
    ap.add_argument('preview', nargs='?')
    ap.add_argument('--pixel', action='store_true', help='hard-edged pixel digits (a pixel font)')
    ap.add_argument('--cap', type=int, default=58, help='big digit height, px')
    args = ap.parse_args()
    preview = Path(args.preview) if args.preview else None
    root = Path(__file__).resolve().parent.parent
    parts = ['// Generated by tools/make_scenes.py: do not edit.\n#include <lvgl.h>\n']
    if args.pixel:
        big = digits(args.font, 64, 3, 4)
        small = digits(args.font, 40, 2, 3)
        for prefix, ds in (('digit_big', big), ('digit_small', small)):
            for d, (w, h, idx) in ds.items():
                parts.append(c_indexed(f'{prefix}_{d}', w, h, idx))
    else:
        big = digits_smooth(args.font, args.cap, 3, 3)
        small = digits_smooth(args.font, args.cap * 2 // 3, 2, 2)
        for prefix, ds in (('digit_big', big), ('digit_small', small)):
            for d, img in ds.items():
                parts.append(c_argb(f'{prefix}_{d}', img))
                if preview:
                    preview.mkdir(parents=True, exist_ok=True)
                    img.save(preview / f'{prefix}_{d}.png')
    for prefix in ('digit_big', 'digit_small'):
        parts.append(f'const lv_img_dsc_t* const {prefix}[10] = {{' +
                     ', '.join(f'&{prefix}_{d}' for d in '0123456789') + '};\n')
    (root / 'src' / 'scene_assets.c').write_text('\n'.join(parts))


if __name__ == '__main__':
    main()
