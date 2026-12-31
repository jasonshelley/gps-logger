#!/usr/bin/env python3
"""Sizes the four time-of-day catch backgrounds for the screen and writes them,
with where their halves and name tags fall, to src/backgrounds.c.

    python tools/convert_backgrounds.py [preview_dir]

Sources: assets/backgrounds/{morning,daytime,evening,night}.jpg (made in Gemini,
2026-12-09), each two stacked scenes split by a thin dark line: an open,
yellow-toned estuary above and a green gum-tree creek below, most with a dark
strip across the top. For each one the strip is cut off (the logger draws its
own top bar), each scene is scaled to its half of the page below the logger's
top bar (166 x 288, centre-cropped at the sides), with a dark line between
them, and the result is stored as RGB565.

Since 2026-12-10 the logger uses one painting instead (PAINTING below), relit
for each time of day by regrade(): now assets/backgrounds/painted/eucalypt.jpg.
The two-scene pictures still feed the app.

Which scene goes in which half is HALF_ORDER: button 1's angler gets the top
half. The creek (green) goes on top to match the earlier pictures, where the
top half was the green lake.
"""
import sys
from pathlib import Path

import cv2
import numpy as np

PAGE_W, HUD_H, PAGE_H = 166, 26, 314
OUT_H = PAGE_H - HUD_H  # 288
LINE_H = 3                # the dark line between the halves
TOP_H = (OUT_H - LINE_H) // 2
BOTTOM_H = OUT_H - LINE_H - TOP_H
TAG_W, TAG_H = 96, 24     # where the logger's name tag goes, near the top of each half

# Per picture, in source pixels: the rows of the upper scene (estuary) and the
# lower scene (creek), measured from the pictures (the top strip and the line
# between the scenes are dark, flat rows).
SOURCES = {
    'morning': dict(estuary=(60, 572), creek=(584, 1152)),
    'daytime': dict(estuary=(60, 572), creek=(584, 1152)),
    'evening': dict(estuary=(60, 574), creek=(584, 1152)),
    'night': dict(estuary=(60, 574), creek=(584, 1152)),
}
HALF_ORDER = ('creek', 'estuary')  # top, bottom
LINE_BGR = (51, 35, 26)            # the pictures' own dark line, #1A2333


def fit(im, w, h, bottom=False):
    """Scales 'im' to height 'h' (or width 'w' if it's narrower) and crops the
    middle 'w' x 'h' (or, with 'bottom', keeps the bottom rows)."""
    ih, iw = im.shape[:2]
    scale = max(w / iw, h / ih)
    sw, sh = round(iw * scale), round(ih * scale)
    small = cv2.resize(im, (sw, sh), interpolation=cv2.INTER_AREA)
    x, y = (sw - w) // 2, (sh - h if bottom else (sh - h) // 2)
    return small[y:y + h, x:x + w]


# Each half is graded toward its button's colour (ANGLER_BUTTON_COLOURS in
# include/config.h) so the player's colour reads at a glance: 'mix' of the
# picture is replaced by the same picture recoloured in that hue at the same
# brightness, which keeps the time of day's light and dark.
BUTTON_RGB = (0x00C853, 0xFFD600)  # top half, bottom half
GRADE_MIX = float(__import__('os').environ.get('BG_MIX', '0'))
GRADE_WATER_ONLY = __import__('os').environ.get('BG_WATER') == '1'
# Where the water starts in each scene, as a share of its height.
WATER_FROM = {'creek': 0.56, 'estuary': 0.47}


def grade(im, rgb, mix, water_from=None):
    if mix <= 0:
        return im
    if water_from is not None:  # fade in from the waterline, so the sky keeps the time of day
        h = im.shape[0]
        ramp = np.clip((np.arange(h) / h - water_from) / 0.08 + 0.5, 0, 1).astype(np.float32)
        mix = mix * ramp[:, None, None]
    f = im.astype(np.float32) / 255.0  # BGR
    t = np.array([(rgb & 0xFF), (rgb >> 8) & 0xFF, rgb >> 16], np.float32) / 255.0
    w = np.array([0.114, 0.587, 0.299], np.float32)
    lum = (f * w).sum(axis=2, keepdims=True)
    tint = np.clip(t * (lum / (t * w).sum()), 0, 1)
    # A brighter-than-the-colour pixel goes toward white rather than past it.
    over = np.clip(lum - (t * w).sum(), 0, None) / max(1e-3, 1 - (t * w).sum())
    tint = tint + (1 - tint) * np.clip(over, 0, 1)
    out = f * (1 - mix) + tint * mix
    return np.clip(out * 255 + 0.5, 0, 255).astype(np.uint8)


GRADE_WARM = float(__import__('os').environ.get('BG_WARM', '0'))


def warm(im, amount):
    """Pulls the picture toward the cabin's warm wood: a little less blue, a
    little more red, and slightly softer colour."""
    if amount <= 0:
        return im
    f = im.astype(np.float32) / 255.0
    grey = f.mean(axis=2, keepdims=True)
    f = f + (grey - f) * (0.25 * amount)
    f = f * (1 + amount * np.array([-0.22, -0.02, 0.10], np.float32))
    return np.clip(f * 255 + 0.5, 0, 255).astype(np.uint8)


_env = __import__('os').environ
CREEK_LIGHT = float(_env.get('BG_CREEK_LIGHT', '0'))  # how much of the estuary's sky light falls on the creek
CREEK_SOFT = int(_env.get('BG_CREEK_SOFT', '0'))      # smooths the busy leaves (filter size, 0 = off)
CREEK_FROM = float(_env.get('BG_CREEK_FROM', '0'))    # share of the creek scene cut off its top


def sky_light(estuary):
    """The colour of the estuary's sky (its top quarter), scaled so a mid-grey
    sky is 1: what the light at that time of day does to a picture."""
    sky = estuary[:estuary.shape[0] // 4].reshape(-1, 3).astype(np.float32).mean(axis=0) / 255.0
    return sky / 0.62


def light_creek(creek, light, amount, soft):
    f = creek
    if soft:
        f = cv2.bilateralFilter(f, soft, 40, 40)
        f = cv2.medianBlur(f, 3)
    f = f.astype(np.float32) / 255.0
    lit = f * light[None, None, :]
    # Keep some of the original so day stays bright and night isn't black.
    f = f * (1 - amount) + np.clip(lit, 0, 1) * amount
    return np.clip(f * 255 + 0.5, 0, 255).astype(np.uint8)


def scenes(name, src):
    im = warm(cv2.imread(str(src)), GRADE_WARM)
    cfg = SOURCES[name]
    raw = {k: im[cfg[k][0]:cfg[k][1]] for k in HALF_ORDER}
    if CREEK_FROM:
        raw['creek'] = raw['creek'][int(raw['creek'].shape[0] * CREEK_FROM):]
    if CREEK_LIGHT or CREEK_SOFT:
        raw['creek'] = light_creek(raw['creek'], sky_light(raw['estuary']), CREEK_LIGHT, CREEK_SOFT)
    water = {k: (WATER_FROM[k] - (CREEK_FROM if k == 'creek' else 0)) / (1 - (CREEK_FROM if k == 'creek' else 0))
             for k in HALF_ORDER}
    return [grade(raw[k], BUTTON_RGB[i], GRADE_MIX, water[k] if GRADE_WATER_ONLY else None)
            for i, k in enumerate(HALF_ORDER)]


# Since 2026-12-10 the logger shows one painting behind both counts (the name
# tags carry each angler's colour). Since 2026-12-11 it is Jason's eucalypt
# creek at golden hour with a rowboat at the bottom (painted/eucalypt.jpg; before
# that the oil-painting sunset estuary, painted/sunset.jpg). The other times of
# day are the same picture relit by regrade(). The page is cut from the bottom of
# the picture, so the boat stays whole.
PAINTING = 'painted/eucalypt.jpg'
# Where the logger's halves and name tags go on the painting (page rows, from the
# top of the screen below the border, top bar included), from Jason's style
# guide: the tags centred at 55 and 175; the halves meet at 150-156.
PAINT_TAG_MID = (55, 175)
PAINT_JETTY = (150, 156)
# The painting's sky ends at the far hills, and its open water, as shares of its height.
SKY_TO = 0.50
WATER_ROWS = (0.565, 0.97)


def regrade(im, part):
    """im BGR uint8 (the golden-hour painting). Returns it relit for 'part'."""
    f = im.astype(np.float32) / 255.0
    h = f.shape[0]
    rows = (np.arange(h, dtype=np.float32) / h)[:, None, None]
    lum = (f * np.array([0.114, 0.587, 0.299], np.float32)).sum(axis=2, keepdims=True)
    if part == 'evening':
        return im
    if part == 'daytime':
        # Sky = pixels close to their row's sky colour (the open middle of the row),
        # above the far hills, so the trees in front keep their own colours.
        w = f.shape[1]
        ref = np.median(f[:, int(w * 0.42):int(w * 0.58)], axis=1, keepdims=True)
        dist = np.sqrt(((f - ref) ** 2).sum(axis=2, keepdims=True))
        sky = np.clip((SKY_TO - rows) / 0.03, 0, 1) * np.clip((0.16 - dist) / 0.08, 0, 1)
        sky = cv2.GaussianBlur(sky[..., 0], (0, 0), 1.2)[..., None]
        top = np.array([0xE6, 0xC4, 0x94], np.float32) / 255  # BGR light blue #94C4E6
        hor = np.array([0xEE, 0xE2, 0xD8], np.float32) / 255  # pale near the horizon #D8E2EE
        t = np.clip(rows / SKY_TO, 0, 1)
        skyc = top * (1 - t) + hor * t
        skyc = skyc * (0.75 + 0.35 * lum / lum.mean())
        g = f * np.array([1.18, 1.04, 0.86], np.float32)      # cooler, less orange
        g = (g - lum) * 1.15 + lum + 0.04                     # a little more colour, brighter
        out = g * (1 - sky * 0.9) + skyc * sky * 0.9
        # The open water reflects the blue sky.
        water = np.clip((rows - WATER_ROWS[0]) / 0.04, 0, 1) * np.clip((WATER_ROWS[1] - rows) / 0.06, 0, 1) * np.clip((0.18 - dist) / 0.08, 0, 1)
        water = cv2.GaussianBlur(water[..., 0], (0, 0), 1.2)[..., None]
        blue = np.array([0xD8, 0xB0, 0x84], np.float32) / 255 * (0.55 + 0.6 * lum / lum.mean())
        out = out * (1 - water * 0.45) + blue * water * 0.45
    elif part == 'morning':
        g = f * np.array([1.12, 1.02, 0.90], np.float32)
        haze = np.array([0xEC, 0xE0, 0xF4], np.float32) / 255  # soft pink-white #F4E0EC
        out = g * 0.80 + haze * 0.20 + 0.03
    elif part == 'night':
        g = (f - lum) * 0.35 + lum                             # most colour gone
        g = g * (0.55 + 0.45 * lum)                            # bright trunks don't glow
        out = g * np.array([0.62, 0.40, 0.30], np.float32) + np.array([0.10, 0.05, 0.03], np.float32)
        out = out * (0.9 + 0.25 * np.clip((0.5 - np.abs(rows - 0.45)) * 2, 0, 1))
    return np.clip(out * 255 + 0.5, 0, 255).astype(np.uint8)


def convert(name, src):
    if PAINTING:
        page = fit(regrade(cv2.imread(str(src.parent / PAINTING)), name), PAGE_W, OUT_H, bottom=True)
        tx = (PAGE_W - TAG_W) // 2
        pills = [(tx, m - TAG_H // 2, TAG_W, TAG_H) for m in PAINT_TAG_MID]
        return page, pills, PAINT_JETTY
    else:
        top, bottom = scenes(name, src)
        page = np.zeros((OUT_H, PAGE_W, 3), np.uint8)
        page[:TOP_H] = fit(top, PAGE_W, TOP_H)
        page[TOP_H:TOP_H + LINE_H] = LINE_BGR
        page[TOP_H + LINE_H:] = fit(bottom, PAGE_W, BOTTOM_H)
    jetty = (HUD_H + TOP_H, HUD_H + TOP_H + LINE_H)
    tx = (PAGE_W - TAG_W) // 2
    pills = [(tx, HUD_H + 6, TAG_W, TAG_H), (tx, jetty[1] + 6, TAG_W, TAG_H)]
    return page, pills, jetty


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
        img, pills, jetty = convert(name, root / 'assets' / 'backgrounds' / f'{name}.jpg')
        parts.append(c_array(f'bg_{name}', img))
        boxes = ', '.join(f'{{{x}, {y}, {w}, {h}}}' for x, y, w, h in pills)
        table.append(f'  {{&bg_{name}, {{{boxes}}}, {jetty[0]}, {jetty[1]}, {{0xFFF4DC, 0xFFF4DC}}}},  // {name}')
        print(name, 'tags', pills, 'line', jetty)
        if preview:
            preview.mkdir(parents=True, exist_ok=True)
            cv2.imwrite(str(preview / f'{name}.png'), img)
    parts.append('const Background kBackgrounds[4] = {')
    parts += table
    parts.append('};\n')
    (root / 'src' / 'backgrounds.c').write_text('\n'.join(parts))

    # The same pictures for the app (its home banner and trip scoreboard): still the
    # two-scene pictures, until the app gets the painted look too. The two
    # scenes stacked in the logger's order at full width, with each picture's size
    # and the row where the top scene ends, so the app can show the top scene.
    out = root / 'app' / 'assets' / 'backgrounds'
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for name in ('morning', 'daytime', 'evening', 'night'):
        top, bottom = scenes(name, root / 'assets' / 'backgrounds' / f'{name}.jpg')
        line = np.zeros((6, top.shape[1], 3), np.uint8)
        line[:] = LINE_BGR
        im = np.vstack([top, line, bottom])
        cv2.imwrite(str(out / f'{name}.jpg'), im, [cv2.IMWRITE_JPEG_QUALITY, 88])
        h, w = im.shape[:2]
        rows.append(f"  '{name}': ({w}, {h}, {top.shape[0]}),")
    dart = ('// Generated by tools/convert_backgrounds.py: do not edit.\n'
            '// Each lake picture in assets/backgrounds: (width, height, where its top scene ends).\n'
            'const lakePictureSizes = <String, (int, int, int)>{\n' + '\n'.join(rows) + '\n};\n')
    (root / 'app' / 'lib' / 'ui' / 'lake_picture_sizes.dart').write_text(dart)


if __name__ == '__main__':
    main()
