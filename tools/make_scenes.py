#!/usr/bin/env python3
"""Draws the logger's pixel-art catch scenes and outlined count digits, and
writes them as LVGL images to src/scene_assets.c (plus PNG previews).

    python tools/make_scenes.py PressStart2P.ttf [preview_dir]

The scenes are original pixel art drawn here in code, 2 screen pixels per art
pixel: a green lake under hills with a pine (angler 1), a wooden jetty strip,
and golden sunset water with cattails (angler 2). The digits are Press Start 2P
(SIL OFL) in white with a black outline and a drop shadow, as 2-bit indexed
images. Re-run after changing anything here; the output is checked in.
"""
import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

W = 166            # the page inside the 3 px border
S = 2              # screen pixels per art pixel
LAKE_H, JETTY_H, SUNSET_H = 124, 20, 144
GW = W // S        # art grid width (83)


def hexc(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def grid(h):
    return Image.new('RGB', (GW, h // S))


def upscale(img):
    return img.resize((img.width * S, img.height * S), Image.NEAREST)


def lake():
    rnd = random.Random(7)
    gh = LAKE_H // S
    im = grid(LAKE_H)
    px = im.load()
    sky_top, sky_bot = hexc('#d8f7a8'), hexc('#a9e98c')
    horizon = 26
    for y in range(gh):
        for x in range(GW):
            if y < horizon:
                px[x, y] = lerp(sky_top, sky_bot, y / horizon)
            else:
                t = (y - horizon) / (gh - horizon)
                px[x, y] = lerp(hexc('#45d394'), hexc('#0c7f57'), t ** 0.8)
    # Hills: a far pale range and a nearer darker one, each a random walk.
    for colour, base, rough in (('#8cc98a', 15, 1), ('#5c9f6a', 20, 1), ('#3f8258', 24, 1)):
        h = base + rnd.randint(-2, 2)
        for x in range(GW):
            h += rnd.choice((-1, 0, 0, 1)) * rough
            h = max(base - 6, min(base + 3, h))
            for y in range(h, horizon):
                px[x, y] = hexc(colour)
    # A pine and a bush on a little point on the right, with reeds.
    for y in range(horizon - 1, horizon + 2):
        for x in range(58, GW):
            px[x, y] = hexc('#2f6b3c')
    # The pine: tiers that widen downwards, each with a lighter left edge.
    cx, top = 69, 3
    tiers = [(0, 5, 2), (4, 10, 4), (9, 16, 5), (14, 23, 6)]  # (start row, end row, half-width at the bottom)
    for r0, r1, half in tiers:
        for row in range(r0, r1):
            hw = max(0, round(half * (row - r0 + 1) / (r1 - r0)))
            for x in range(cx - hw, cx + hw + 1):
                if 0 <= x < GW:
                    px[x, top + row] = hexc('#2d7a48') if x < cx - hw + 2 else hexc('#1b4d30')
    for y in range(top + 23, horizon):
        px[cx, y] = hexc('#4a3020')
    for x in range(74, 82):
        for y in range(horizon - 5 + abs(78 - x) // 2, horizon):
            px[x, y] = hexc('#2f7d3e')
    for x in range(56, GW, 2):
        for y in range(horizon - rnd.randint(2, 4), horizon + 1):
            px[x, y] = hexc('#6a8f3a') if y < horizon - 1 else hexc('#3c6a2a')
    # The point's reflection, darker, broken by ripples.
    for y in range(horizon + 2, horizon + 16):
        for x in range(60, 80):
            if (y + x) % 3 and rnd.random() < 0.6:
                px[x, y] = lerp(px[x, y], hexc('#0b5a3c'), 0.5)
    # Light streaks across the water.
    for _ in range(70):
        y = rnd.randint(horizon + 1, gh - 1)
        x = rnd.randint(-4, GW)
        n = rnd.randint(2, 6)
        for i in range(n):
            if 0 <= x + i < GW:
                px[x + i, y] = lerp(px[x + i, y], hexc('#b8ffd8'), 0.55)
    return upscale(im)


def jetty():
    rnd = random.Random(3)
    gh = JETTY_H // S
    im = grid(JETTY_H)
    px = im.load()
    x = 0
    while x < GW:
        w = rnd.randint(5, 7)
        tone = lerp(hexc('#8a5a34'), hexc('#a46d40'), rnd.random())
        for xx in range(x, min(GW, x + w)):
            for y in range(gh):
                c = tone
                if xx == x:
                    c = hexc('#3f2715')
                elif y == 0:
                    c = lerp(tone, hexc('#d9a46a'), 0.5)
                elif y >= gh - 2:
                    c = lerp(tone, hexc('#2a180c'), 0.6 if y == gh - 1 else 0.3)
                elif y in (3, 6) and (xx * 7 + y) % 5 < 3:  # grain
                    c = lerp(tone, hexc('#5a361d'), 0.45)
                px[xx, y] = c
        if w > 5:  # a nail
            px[x + 2, 2] = hexc('#3a3a3a')
            px[x + 2, gh - 3] = hexc('#3a3a3a')
        x += w
    return upscale(im)


def sunset():
    rnd = random.Random(11)
    gh = SUNSET_H // S
    im = grid(SUNSET_H)
    px = im.load()
    for y in range(gh):
        t = y / gh
        for x in range(GW):
            px[x, y] = lerp(hexc('#ffd84a'), hexc('#e39a00'), t ** 0.9)
    # The sun's reflection: bright dashes in a column on the right, more near the top.
    for _ in range(90):
        y = int(rnd.random() ** 1.6 * gh * 0.7)
        cx = 60 + rnd.randint(-8, 8)
        n = rnd.randint(3, 9)
        for i in range(n):
            x = cx - n // 2 + i
            if 0 <= x < GW:
                px[x, y] = lerp(px[x, y], hexc('#fff6c2'), 0.75)
    # Darker swell lines across the water.
    for _ in range(55):
        y = rnd.randint(2, gh - 1)
        x = rnd.randint(-4, GW)
        n = rnd.randint(3, 8)
        for i in range(n):
            if 0 <= x + i < GW:
                px[x + i, y] = lerp(px[x + i, y], hexc('#b87400'), 0.35)
    # Cattails in both bottom corners: leaves, stems and brown heads.
    def cattail(x0, h, lean):
        for i in range(h):
            x = x0 + round(lean * i / h)
            y = gh - 1 - i
            px[x, y] = hexc('#3b7a2b')
        hx = x0 + round(lean)
        for i in range(6):
            for dx in (0, 1):
                y = gh - h - 6 + i
                if 0 <= hx + dx < GW and y >= 0:
                    px[hx + dx, y] = hexc('#7a4720') if i else hexc('#3b7a2b')
                    if i == 2 and dx == 0:
                        px[hx, y] = hexc('#9a6030')
    def leaf(x0, h, lean):
        for i in range(h):
            x = x0 + round(lean * (i / h) ** 2)
            if 0 <= x < GW:
                px[x, gh - 1 - i] = hexc('#4f9a35') if i % 4 else hexc('#3e7f2a')
    for x0, h, lean in ((3, 26, 2), (8, 20, -1), (12, 30, 3)):
        cattail(x0, h, lean)
    for x0, h, lean in ((70, 24, -2), (75, 30, 1), (79, 19, -1)):
        cattail(x0, h, lean)
    for x0, h, lean in ((1, 16, 4), (6, 22, 5), (10, 14, -4), (15, 12, 3), (2, 10, 6),
                        (68, 14, -4), (73, 18, -5), (77, 12, 4), (81, 16, -3), (66, 10, -5)):
        leaf(x0, h, lean)
    return upscale(im)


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


def c_rgb565(name, img):
    w, h = img.size
    data = []
    for y in range(h):
        for x in range(w):
            r, g, b = img.getpixel((x, y))
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            data += [v & 0xFF, v >> 8]
    return c_image(name, w, h, 'LV_IMG_CF_TRUE_COLOR', data)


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


def main():
    font_path = sys.argv[1]
    preview = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    root = Path(__file__).resolve().parent.parent
    scenes = {'scene_lake': lake(), 'scene_jetty': jetty(), 'scene_sunset': sunset()}
    big = digits(font_path, 64, 3, 4)
    small = digits(font_path, 40, 2, 3)
    parts = ['// Generated by tools/make_scenes.py: do not edit.\n#include <lvgl.h>\n']
    for name, img in scenes.items():
        parts.append(c_rgb565(name, img))
    for prefix, ds in (('digit_big', big), ('digit_small', small)):
        for d, (w, h, idx) in ds.items():
            parts.append(c_indexed(f'{prefix}_{d}', w, h, idx))
        parts.append(f'const lv_img_dsc_t* const {prefix}[10] = {{' +
                     ', '.join(f'&{prefix}_{d}' for d in '0123456789') + '};\n')
    (root / 'src' / 'scene_assets.c').write_text('\n'.join(parts))
    if preview:
        preview.mkdir(parents=True, exist_ok=True)
        for name, img in scenes.items():
            img.save(preview / f'{name}.png')
        pal = [(0, 0, 0, 0), (0, 0, 0, 255), (255, 255, 255, 255), (0, 0, 0, 115)]
        for prefix, ds in (('digit_big', big), ('digit_small', small)):
            for d, (w, h, idx) in ds.items():
                im = Image.new('RGBA', (w, h))
                for y in range(h):
                    for x in range(w):
                        im.putpixel((x, y), pal[idx[y][x]])
                im.save(preview / f'{prefix}_{d}.png')


if __name__ == '__main__':
    main()
