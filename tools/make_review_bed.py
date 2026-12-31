#!/usr/bin/env python3
"""Writes app/assets/review/bed-*.webp and beds.json: the bottom of a lake or bay
with the water taken away, for the TV review (docs/tv-review.md).

    pip install numpy scipy rasterio pyproj pillow
    python tools/make_review_bed.py            # every place below
    python tools/make_review_bed.py yarra-bay  # just one

Each picture is the middle value of many Sentinel-2 satellite pictures, which
takes out waves, cloud and glare and leaves what doesn't move: sand, channels,
weed and rock. Pale is shallow sand; dark is deeper water or weed, and it can't
tell those two apart. The pixels are 10 m on the ground. The pictures come from
the open bucket sentinel-cogs on AWS, free to use with the credit in beds.json.

Only the place goes in, never a track or a fish.
"""
import json
import os
import re
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

os.environ.update(GDAL_DISABLE_READDIR_ON_OPEN='EMPTY_DIR', GDAL_HTTP_MULTIPLEX='YES', GDAL_HTTP_TIMEOUT='30',
                  GDAL_HTTP_MAX_RETRY='3', CPL_VSIL_CURL_ALLOWED_EXTENSIONS='.tif')
import numpy as np
import rasterio
from PIL import Image
from pyproj import Transformer
from rasterio.windows import from_bounds
from scipy.ndimage import binary_erosion, binary_opening, gaussian_filter, label, map_coordinates

# name: the satellite's tile, the box (west, south, east, north), the months to use, and the part they fish, which sets
# what counts as pale and dark (the open sea beside it is much darker or brighter).
# A place can be here more than once: the review takes the one nearest in time to the session, as sand moves.
PLACES = {
    'bemm-2023': ('55HFU', (148.948, -37.806, 149.040, -37.722), ('2022-11', '2023-05'), (148.950, -37.779, 149.012, -37.747)),
    'bemm-2026': ('55HFU', (148.948, -37.806, 149.040, -37.722), ('2026-04', '2026-12'), (148.950, -37.779, 149.012, -37.747)),
    'yarra-bay-2026': ('56HLH', (151.185, -34.008, 151.245, -33.962), ('2026-04', '2026-12'), (151.205, -33.992, 151.236, -33.972)),
}
# Northings where the satellite's own processing leaves a faint step right across the water, and over how
# many rows.
SEAMS = {'55HFU': (5817720, 14)}
OUT = Path(__file__).resolve().parent.parent / 'app/assets/review'
BUCKET = 'https://sentinel-cogs.s3.us-west-2.amazonaws.com/'
METRES = 5
RAMP = np.array([[5, 18, 36], [13, 64, 92], [64, 128, 140], [237, 222, 178]], float)  # deep to pale sand


def months(a, b):
    y, m = map(int, a.split('-'))
    while f'{y}-{m:02d}' <= b:
        yield y, m
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)


def scenes(tile, span):
    out = []
    for y, m in months(*span):
        u = f'{BUCKET}?list-type=2&prefix=sentinel-s2-l2a-cogs/{int(tile[:2])}/{tile[2]}/{tile[3:]}/{y}/{m}/&delimiter=/'
        out += re.findall(r'<Prefix>(sentinel-s2-l2a-cogs/[^<]*_L2A)/<', urllib.request.urlopen(u).read().decode())
    return out


def read(path, band, box):
    with rasterio.open(f'/vsicurl/{BUCKET}{path}/{band}.tif') as r:
        t = Transformer.from_crs(4326, r.crs, always_xy=True)
        xs, ys = zip(*[t.transform(x, y) for x in box[::2] for y in box[1::2]])
        # whole 20 m pixels, so that every band lines up
        s = 20
        w = from_bounds(min(xs) // s * s - 60, min(ys) // s * s - 60, max(xs) // s * s + 60, max(ys) // s * s + 60, r.transform)
        return r.read(1, window=w), r.window_transform(w), r.crs


def composite(tile, box, span, focus):
    """The middle value of the clear days, and what's water."""
    def one(path):
        try:
            scl = read(path, 'SCL', box)[0]
            seen, cloud = (scl > 0).mean(), np.isin(scl, (3, 8, 9, 10)).mean()
            if seen < .99 or cloud > .06:
                return None
            bands = [read(path, b, box) for b in ('B04', 'B03', 'B02', 'B08')]
            return path, np.stack([b[0] for b in bands]).astype('f4'), scl == 6, bands[0][1:]
        except Exception as e:  # a scene that won't read is left out
            print('  left out', path[-24:], str(e)[:80])
            return None

    with ThreadPoolExecutor(12) as pool:
        got = [g for g in pool.map(one, scenes(tile, span)) if g]
    if len(got) < 5:
        raise SystemExit(f'only {len(got)} clear pictures')
    wet = np.mean([g[2] for g in got], 0).repeat(2, 0).repeat(2, 1)
    A = np.stack([g[1] for g in got])
    h, w = min(wet.shape[0], A.shape[2]), min(wet.shape[1], A.shape[3])
    wet, A = wet[:h, :w], A[..., :h, :w]
    core = wet > .8
    nir = np.median(A[:, 3], 0)
    edge = (np.median(nir[core]) + np.median(nir[wet < .1])) / 2
    water = binary_opening((wet > .15) & (nir < edge))
    n, _ = label(water)
    size = np.bincount(n.ravel())
    water &= size[n] > 40
    t, crs = got[0][3]
    cc, rr = np.meshgrid(np.arange(w) + .5, np.arange(h) + .5)
    lon, lat = Transformer.from_crs(crs, 4326, always_xy=True).transform(*(t * (cc, rr)))
    here = (lon > focus[0]) & (lat > focus[1]) & (lon < focus[2]) & (lat < focus[3])
    core &= here
    good = []
    for a in A:
        # rough or hazy days would only blur it
        if np.percentile(a[3][core], 90) > np.median(nir[core]) * 2 + 150:
            continue
        s = []
        for i in range(3):
            v = a[i]
            m = np.median(v[core])
            q = np.percentile(v[core], 75) - np.percentile(v[core], 25)
            s.append((v - m) / max(q, 15))
        good.append(np.stack(s))
    print(f'  {len(got)} clear, {len(good)} used')
    C = np.median(good, 0)
    if tile in SEAMS:
        at, wide = SEAMS[tile]
        r0 = round((t.f - at) / 10) - wide // 2
        for a in C:
            on = here[1:] & here[:-1] & water[1:] & water[:-1]
            for r in range(r0, r0 + wide):
                a[r + 1:] -= np.median((a[r + 1] - a[r])[on[r]])
    return C, water, binary_erosion(water, iterations=2) & here, got[0][3]


def picture(C, water, main, transform, crs, box):
    """The bottom in one plain range of colours, on the map's own (Mercator) grid, clear where there's land."""
    lat = (box[1] + box[3]) / 2
    W = round((box[2] - box[0]) * 111320 * np.cos(np.radians(lat)) / METRES)
    my = lambda la: np.degrees(np.log(np.tan(np.pi / 4 + np.radians(la) / 2)))
    H = round(W * (my(box[3]) - my(box[1])) / (box[2] - box[0]))
    lo = box[0] + (np.arange(W) + .5) / W * (box[2] - box[0])
    yy = my(box[3]) - (np.arange(H) + .5) / H * (my(box[3]) - my(box[1]))
    la = np.degrees(2 * np.arctan(np.exp(np.radians(yy))) - np.pi / 2)
    e, n = Transformer.from_crs(4326, crs, always_xy=True).transform(*np.meshgrid(lo, la))
    c, r = ~transform * (e, n)
    at = lambda a, order=3: map_coordinates(a, [r - .5, c - .5], order=order, mode='nearest')
    k = gaussian_filter(water.astype(float), .8)
    band = []
    for i in range(3):
        a = gaussian_filter(np.where(water, C[i], 0), .8) / np.maximum(k, 1e-3)
        # half of the water is darker than the middle blue, and only the palest is sand
        p, m, q = np.percentile(a[main], [1, 50, 94])
        band.append(np.interp(at(a), [p, m, q], [0, .42, 1]))
    band = np.stack(band, -1)
    g = band.mean(-1)
    ramp = np.stack([np.interp(g, [0, .35, .65, 1], RAMP[:, j]) for j in range(3)], -1)
    own = (g[..., None] + (band - g[..., None]) * .55) * 255
    rgb = .75 * ramp + .25 * own
    alpha = np.clip(at(gaussian_filter(water.astype(float), .7)) * 2 - .6, 0, 1)
    # and it fades out towards the picture's own edges
    x, y = np.arange(W) * METRES, np.arange(H) * METRES
    rim = np.minimum(np.minimum(x, x[::-1])[None], np.minimum(y, y[::-1])[:, None]) / 150
    return Image.fromarray(np.dstack([rgb, alpha * np.clip(rim, 0, 1) * 255]).round().clip(0, 255).astype('uint8'), 'RGBA')


def run():
    for name, (tile, box, span, focus) in PLACES.items():
        if len(sys.argv) > 1 and name not in sys.argv[1:]:
            continue
        print(name)
        C, water, main, (transform, crs) = composite(tile, box, span, focus)
        im = picture(C, water, main, transform, crs, box)
        out = OUT / f'bed-{name}.webp'
        im.save(out, quality=82, alpha_quality=80, method=6)
        print('  ', im.size, out.stat().st_size // 1024, 'KB')
    beds = []
    for name, (_, box, span, _) in PLACES.items():
        if (OUT / f'bed-{name}.webp').exists():
            years = '–'.join(sorted({span[0][:4], span[1][:4]}))
            beds.append({'src': f'bed-{name}.webp', 'box': box, 'from': span[0], 'to': span[1],
                         'credit': f'Contains modified Copernicus Sentinel data {years}'})
    (OUT / 'beds.json').write_text(json.dumps(beds, ensure_ascii=False, separators=(',', ':')) + '\n')


if __name__ == '__main__':
    run()
