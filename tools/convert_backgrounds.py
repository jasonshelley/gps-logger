#!/usr/bin/env python3
"""Sizes the four time-of-day catch backgrounds for the screen and writes them,
with where their pills and jetty fall, to src/backgrounds.c.

    python tools/convert_backgrounds.py [preview_dir]

Sources: assets/backgrounds/{morning,daytime,evening,night}.jpg, each a lake
scene in two halves with a jetty between them, a dark top bar and blank name
pills. For each one: the baked-in top bar is cut off (the logger draws its own),
the pills are painted out (the logger draws its own with the angler's name, in
the colour sampled here), then the picture is scaled and cropped to the page
below the logger's top bar (166 x 288) and stored as RGB565.
"""
import sys
from pathlib import Path

import cv2
import numpy as np

PAGE_W, HUD_H, PAGE_H = 166, 26, 314
OUT_H = PAGE_H - HUD_H  # 288

# Per picture: the top bar's height, the two pills (x, y, w, h) and the jetty's
# rows (top, bottom), all in the source picture's pixels, measured by eye.
SOURCES = {
    'morning': dict(bar=45, pills=[(247, 81, 259, 59), (238, 778, 274, 74)], jetty=(622, 728)),
    'daytime': dict(bar=92, pills=[(270, 122, 210, 70), (270, 833, 210, 70)], jetty=(635, 797)),
    'evening': dict(bar=92, pills=[(262, 193, 228, 57), (262, 876, 227, 58)], jetty=(675, 797)),
    'night': dict(bar=127, pills=[(307, 179, 283, 67), (303, 737, 290, 80)], jetty=(587, 687)),
}


def paint_out(im, x0, y0, x1, y1, band=24, gap=6):
    """Fills the box with the picture either side of it, row by row: its left half
    from a narrow strip just left of it, its right half from one just right of
    it, mirrored back and forth. The sky behind the pills is horizontal bands, so
    this keeps its streaks crisp where a general inpaint would leave a blur. The
    strips start 'gap' px out, clear of the pill's soft edge, and are narrow so
    trees further out don't get copied in."""
    w = im.shape[1]
    mid = (x0 + x1) // 2

    def bounce(k):  # 0, 1, ... band-1, band-1, ... 0, 0, 1, ...
        j = k % (2 * band)
        return j if j < band else 2 * band - 1 - j

    for y in range(y0, y1):
        for x in range(x0, mid):
            im[y, x] = im[y, max(0, x0 - gap - 1 - bounce(x - x0))]
        for x in range(mid, x1):
            im[y, x] = im[y, min(w - 1, x1 + gap + bounce(x1 - 1 - x))]


def painted(name, src):
    """The picture with its top bar cut off and its pills painted out, at full
    size, and the pills' colours."""
    im = cv2.imread(str(src))
    cfg = SOURCES[name]
    # Sample each pill's colour (the median, so baked-in text doesn't count), then paint it out.
    colours = []
    for x, y, pw, ph in cfg['pills']:
        inner = im[y + ph // 4:y + 3 * ph // 4, x + pw // 4:x + 3 * pw // 4].reshape(-1, 3)
        b, g, r = np.median(inner, axis=0)
        colours.append((int(r), int(g), int(b)))
        paint_out(im, x - 12, y - 12, x + pw + 12, y + ph + 12)
    return im, colours


def convert(name, src):
    im, colours = painted(name, src)
    cfg = SOURCES[name]
    h, w = im.shape[:2]
    # Cut the bar off, scale to the page's width (or, for a wider picture, to its
    # height), and crop what's over: the top for a tall one, both sides for a wide one.
    im = im[cfg['bar']:]
    h, w = im.shape[:2]
    # Both anglers get the same share of the page (docs/art-direction.md): crop so
    # the jetty's middle is the middle of the page below the top bar. If the
    # picture is too short for that at the page's width, scale it up a little more
    # (and crop the sides) until it fits.
    jetty_mid = (cfg['jetty'][0] + cfg['jetty'][1]) / 2 - cfg['bar']
    scale = max(PAGE_W / w, OUT_H / h)
    while True:
        cy = round(jetty_mid * scale - OUT_H / 2)
        if 0 <= cy <= round(h * scale) - OUT_H:
            break
        scale *= 1.01
    sw, sh = round(w * scale), round(h * scale)
    small = cv2.resize(im, (sw, sh), interpolation=cv2.INTER_AREA)
    cx = (sw - PAGE_W) // 2
    small = small[cy:cy + OUT_H, cx:cx + PAGE_W]

    def to_page_y(y):  # a source row to a page row (the page includes the logger's top bar)
        return round((y - cfg['bar']) * scale) - cy + HUD_H

    def to_page_x(x):
        return round(x * scale) - cx

    pills = [(to_page_x(x), to_page_y(y), to_page_x(x + pw), to_page_y(y + ph)) for x, y, pw, ph in cfg['pills']]
    jetty = (to_page_y(cfg['jetty'][0]), to_page_y(cfg['jetty'][1]))
    return small, pills, jetty, colours


def c_array(name, img):
    rgb = cv2.cvtColor(img, cv2.COLOR_BGR2RGB).astype(np.uint16)
    v = ((rgb[..., 0] >> 3) << 11) | ((rgb[..., 1] >> 2) << 5) | (rgb[..., 2] >> 3)
    data = v.astype('<u2').tobytes()
    lines = [f'static LV_ATTRIBUTE_LARGE_CONST const uint8_t {name}_map[] = {{']
    for i in range(0, len(data), 24):
        lines.append('  ' + ','.join(f'0x{b:02x}' for b in data[i:i + 24]) + ',')
    lines.append('};')
    lines.append(f'static const lv_img_dsc_t {name} = {{')
    lines.append(f'  .header = {{.cf = LV_IMG_CF_TRUE_COLOR, .always_zero = 0, .reserved = 0, '
                 f'.w = {img.shape[1]}, .h = {img.shape[0]}}},')
    lines.append(f'  .data_size = sizeof({name}_map),')
    lines.append(f'  .data = {name}_map,')
    lines.append('};')
    return '\n'.join(lines) + '\n'


def main():
    root = Path(__file__).resolve().parent.parent
    preview = Path(sys.argv[1]) if len(sys.argv) > 1 else None
    parts = ['// Generated by tools/convert_backgrounds.py from assets/backgrounds: do not edit.',
             '#include "backgrounds.h"\n']
    table = []
    for name in ('morning', 'daytime', 'evening', 'night'):
        img, pills, jetty, colours = convert(name, root / 'assets' / 'backgrounds' / f'{name}.jpg')
        parts.append(c_array(f'bg_{name}', img))
        boxes = ', '.join(f'{{{x0}, {y0}, {x1 - x0}, {y1 - y0}}}' for x0, y0, x1, y1 in pills)
        hexes = ', '.join(f'0x{r:02X}{g:02X}{b:02X}' for r, g, b in colours)
        table.append(f'  {{&bg_{name}, {{{boxes}}}, {jetty[0]}, {jetty[1]}, {{{hexes}}}}},  // {name}')
        print(name, 'pills', pills, 'jetty', jetty, 'colours', colours)
        if preview:
            preview.mkdir(parents=True, exist_ok=True)
            cv2.imwrite(str(preview / f'{name}.png'), img)
    parts.append('const Background kBackgrounds[4] = {')
    parts += table
    parts.append('};\n')
    (root / 'src' / 'backgrounds.c').write_text('\n'.join(parts))

    # The same pictures for the app (its home banner and trip scoreboard): full
    # size, the top bar cut off and the pills painted out, with each one's size
    # and where its jetty starts, so the app can show the lake above the jetty.
    out = root / 'app' / 'assets' / 'backgrounds'
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for name in ('morning', 'daytime', 'evening', 'night'):
        im, _ = painted(name, root / 'assets' / 'backgrounds' / f'{name}.jpg')
        cfg = SOURCES[name]
        im = im[cfg['bar']:]
        cv2.imwrite(str(out / f'{name}.jpg'), im, [cv2.IMWRITE_JPEG_QUALITY, 88])
        h, w = im.shape[:2]
        rows.append(f"  '{name}': ({w}, {h}, {cfg['jetty'][0] - cfg['bar']}),")
    dart = ('// Generated by tools/convert_backgrounds.py: do not edit.\n'
            '// Each lake picture in assets/backgrounds: (width, height, the jetty\'s top row).\n'
            'const lakePictureSizes = <String, (int, int, int)>{\n' + '\n'.join(rows) + '\n};\n')
    (root / 'app' / 'lib' / 'ui' / 'lake_picture_sizes.dart').write_text(dart)


if __name__ == '__main__':
    main()
