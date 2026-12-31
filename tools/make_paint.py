#!/usr/bin/env python3
"""Draws the painted pieces that sit on the logger's pages and writes them to
src/paint_assets.c (plus PNG previews):

    python tools/make_paint.py [preview_dir]

- canvas_tile: a seamless 96 x 48 patch of primed canvas (cream paint in soft,
  mostly horizontal strokes over a faint weave). Boards and signs tile it.
- canvas_end_l / canvas_end_r: 10 x 48 strips with alpha, centred on a board's
  left and right edges, so it ends like brush strokes (ragged, one offset per
  stroke band) and fades into the canvas with no seam. They tile down the edge.
- medal_paint[k]: each award's medal as a flat painted gold coin (brush strokes,
  no light or glint), 46 x 46 with alpha, with its symbol (tools/make_coins.py) in umber.

Since 2026-12-11 the boards are slate cards drawn by the logger (Jason's style
guide) and only the medals are written; set PAINT_CANVAS (a hex colour) to write
the canvas pieces too.

Picked by Jason on 2026-12-10 ("let's try B": design/explorations/2026-12-10-oil/,
painted2-*). Re-run after changing anything here; the output is checked in.
"""
import math
import random
import sys
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_coins  # noqa: E402

import os
_c = int(os.environ.get('PAINT_CANVAS', 'EDE0C6'), 16)  # to try other boards
CANVAS = (_c >> 16, (_c >> 8) & 0xFF, _c & 0xFF)
TILE_W, TILE_H = 96, 48
END_W = 10
S = 4  # supersampling

GOLD = (0xD9, 0xA6, 0x40)
RIM = (0x3B, 0x2A, 0x20)
MEDAL = 40
MEDAL_PAD = 3


def soft_strokes_wrapped(w, h, seed, n):
    """Soft brush strokes (value -1..1) on a torus, so the patch tiles."""
    rnd = random.Random(seed)
    c = np.zeros((h * S, w * S), np.float32)
    for _ in range(n):
        x, y = rnd.uniform(0, w), rnd.uniform(0, h)
        L, a = rnd.uniform(14, 40), rnd.uniform(-0.15, 0.15)
        bw = rnd.uniform(2.5, 6)
        v = rnd.choice([-1, 1]) * rnd.uniform(0.4, 1)
        for ox in (-w, 0, w):
            for oy in (-h, 0, h):
                p0 = (int((x + ox) * S), int((y + oy) * S))
                p1 = (int((x + ox + L * math.cos(a)) * S), int((y + oy + L * math.sin(a)) * S))
                cv2.line(c, p0, p1, v, int(bw * S), cv2.LINE_AA)
    # wrap-aware blur: blur a 3x3 tiling and keep the middle
    big = np.tile(c, (3, 3))
    big = cv2.GaussianBlur(big, (0, 0), 1.1 * S)
    c = big[h * S:2 * h * S, w * S:2 * w * S]
    c = cv2.resize(c, (w, h), interpolation=cv2.INTER_AREA)
    return c / (np.abs(c).max() + 1e-6)


def canvas_tile():
    rnd = np.random.default_rng(11)
    strokes = soft_strokes_wrapped(TILE_W, TILE_H, 5, 30)
    # streaks along the strokes (bristle marks), wrapped
    n = rnd.standard_normal((TILE_H, TILE_W)).astype(np.float32)
    big = cv2.GaussianBlur(np.tile(n, (3, 3)), (0, 0), sigmaX=6, sigmaY=0.6)
    streak = big[TILE_H:2 * TILE_H, TILE_W:2 * TILE_W]
    streak /= streak.std() + 1e-6
    # a faint weave: alternate pixels a touch lighter and darker
    ys, xs = np.mgrid[0:TILE_H, 0:TILE_W]
    weave = (((xs // 1 + ys // 2) % 2) * 2 - 1).astype(np.float32)
    base = np.array(CANVAS, np.float32) / 255
    col = base[None, None, :] + (strokes * 0.045 + streak * 0.018 + weave * 0.008)[..., None]
    return np.clip(col, 0, 1)


def end_strip(tile, right, seed):
    """A board's left or right end, END_W wide, centred on the board's edge. The
    outer half is the ragged end of the strokes (one offset per stroke band of
    4-7 rows; the bands add up to the tile height so it tiles down the edge). The
    inner half lies over the board's own canvas and fades out, so there's no seam
    where the two meet. Its colour is each row's average, so it matches any
    column of the canvas."""
    rnd = random.Random(seed)
    heights = []
    while sum(heights) < TILE_H - 7:
        heights.append(rnd.randint(4, 7))
    heights.append(TILE_H - sum(heights))
    half = END_W // 2
    offs = np.zeros(TILE_H * S, np.float32)
    y = 0
    for hgt in heights:
        offs[y * S:(y + hgt) * S] = rnd.uniform(0, 1) ** 1.2 * half
        y += hgt
    k = 2 * S + 1
    offs = np.convolve(np.concatenate([offs[-k:], offs, offs[:k]]), np.ones(k) / k, mode='same')[k:-k]
    # distance outward from the board's edge, per column (left strip: col 0 is outermost)
    xs = (np.arange(END_W * S, dtype=np.float32) + 0.5) / S
    out = half - xs  # > 0 outside the board
    a = (out[None, :] < (half - offs[:, None])).astype(np.float32)  # ragged: how far each stroke reaches
    a = cv2.resize(a, (END_W, TILE_H), interpolation=cv2.INTER_AREA)
    inner = np.clip((np.arange(END_W) + 0.5 - half) / half, 0, 1)  # 0 at the edge .. 1 inside
    a = a * (1 - inner[None, :])
    row = tile.mean(axis=1, keepdims=True)
    rgb = np.repeat(row, END_W, axis=1)
    if right:
        a, rgb = a[:, ::-1], rgb[:, ::-1]
    return np.dstack([rgb, a])


def medal(kind, seed):
    W = MEDAL + 2 * MEDAL_PAD
    ys, xs = np.mgrid[0:W, 0:W].astype(np.float32)
    c = (W - 1) / 2
    ang = np.arctan2(ys - c, xs - c)
    rnd = np.random.default_rng(seed)
    k = rnd.standard_normal(6)
    rr = MEDAL / 2 + 0.5 * sum(k[i] * np.cos((i + 2) * ang + k[i] * 3) for i in range(3)) * 0.45
    dist = np.sqrt((xs - c) ** 2 + (ys - c) ** 2)
    m = np.clip(rr - dist + 0.5, 0, 1)
    base = np.array(GOLD, np.float32) / 255
    col = base * np.ones_like(xs)[..., None]  # flat, like the boards: no light or glint
    strokes = soft_strokes_wrapped(W, W, seed + 4, 16)
    col = col + strokes[..., None] * 0.09
    ring = np.clip(m - np.clip(rr - 2.4 - dist + 0.5, 0, 1), 0, 1)
    rim = np.array(RIM, np.float32) / 255
    col = col * (1 - ring[..., None]) + rim * (1 + strokes[..., None] * 0.1) * ring[..., None]
    img = Image.fromarray((np.dstack([np.clip(col, 0, 1), m]) * 255 + 0.5).astype(np.uint8), 'RGBA')
    sym = make_coins.symbol(make_coins.SYMBOLS[kind], 24, RIM)
    img.alpha_composite(sym, ((W - sym.width) // 2, (W - sym.height) // 2))
    return img


def to_img(a):
    return Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8), 'RGBA' if a.shape[2] == 4 else 'RGB')


def c_image(name, img, alpha):
    w, h = img.size
    data = []
    for y in range(h):
        for x in range(w):
            px = img.getpixel((x, y))
            r, g, b = px[:3]
            v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            data += [v & 0xFF, v >> 8] + ([px[3]] if alpha else [])
    cf = 'LV_IMG_CF_TRUE_COLOR_ALPHA' if alpha else 'LV_IMG_CF_TRUE_COLOR'
    lines = [f'static const uint8_t {name}_map[] = {{']
    for i in range(0, len(data), 24):
        lines.append('  ' + ','.join(f'0x{b:02x}' for b in data[i:i + 24]) + ',')
    lines.append('};')
    lines.append(f'const lv_img_dsc_t {name} = {{')
    lines.append(f'  .header = {{.cf = {cf}, .always_zero = 0, .reserved = 0, .w = {w}, .h = {h}}},')
    lines.append(f'  .data_size = sizeof({name}_map),')
    lines.append(f'  .data = {name}_map,')
    lines.append('};\n')
    return '\n'.join(lines)


def main():
    preview = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    root = Path(__file__).resolve().parent.parent
    pieces = []
    if os.environ.get('PAINT_CANVAS'):  # the canvas boards, retired on 2026-12-11
        tile = canvas_tile()
        pieces = [('canvas_tile', to_img(tile), False),
                  ('canvas_end_l', to_img(end_strip(tile, False, 21)), True),
                  ('canvas_end_r', to_img(end_strip(tile, True, 22)), True)]
    kinds = len(make_coins.SYMBOLS)
    for k in range(kinds):
        pieces.append((f'medal_paint_{k}', medal(k, 70 + k), True))
    parts = ['// Generated by tools/make_paint.py: do not edit.\n#include <lvgl.h>\n']
    for name, img, alpha in pieces:
        parts.append(c_image(name, img, alpha))
        if preview:
            preview.mkdir(parents=True, exist_ok=True)
            img.save(preview / f'{name}.png')
    parts.append('const lv_img_dsc_t* const medal_paint[%d] = {%s};\n'
                 % (kinds, ', '.join(f'&medal_paint_{k}' for k in range(kinds))))
    out = Path(os.environ.get('PAINT_OUT', root / 'src' / 'paint_assets.c'))
    out.write_text('\n'.join(parts))


if __name__ == '__main__':
    main()
