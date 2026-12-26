#!/usr/bin/env python3
"""Writes app/assets/review/ground.json: the map shapes built into the TV
review (docs/tv-review.md), so it works with no signal at the cabin.

    pip install pyarrow shapely
    python tools/make_review_ground.py

  - inlet: Sydenham Inlet at Bemm River in detail (water, wood, wetland, sand);
  - coast: south-east Australia's coastline and big lakes, for the season map;
  - places: names of towns and villages near the coast or a lake, to name a trip.

The data is Overture Maps' (OpenStreetMap contributors and others), read from
its public bucket. Shapes are in Web Mercator, scaled: x = (merc_x - ox) * k,
where merc_x runs 0 to 1 across the world.
"""
import json
import math
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pyarrow.fs as pafs
import pyarrow.parquet as pq
import shapely
from shapely.ops import unary_union

RELEASE = '2026-12-16.0'
INLET = (148.78, -37.90, 149.22, -37.64)
COAST = (139.0, -40.2, 154.5, -31.0)
WORLD_M = 40075016.686

fs = pafs.S3FileSystem(anonymous=True, region='us-west-2', proxy_options=os.environ.get('HTTPS_PROXY'),
                       tls_ca_file_path=os.environ.get('SSL_CERT_FILE') or None)


def read(theme, kind, box, keep):
    """The features of one Overture type inside [box] that pass keep(row)."""
    x0, y0, x1, y1 = box
    want = ['geometry', 'bbox', 'subtype', 'class', 'names']

    def one(path):
        f = pq.ParquetFile(fs.open_input_file(path))
        m = f.metadata
        col = {m.schema.column(i).path: i for i in range(len(m.schema))}
        out = []
        for g in range(m.num_row_groups):
            s = lambda c: m.row_group(g).column(col[c]).statistics
            if s('bbox.xmin').min > x1 or s('bbox.xmax').max < x0 or s('bbox.ymin').min > y1 or s('bbox.ymax').max < y0:
                continue
            for r in f.read_row_group(g, columns=[c for c in want if c in f.schema_arrow.names]).to_pylist():
                b = r['bbox']
                if b['xmin'] <= x1 and b['xmax'] >= x0 and b['ymin'] <= y1 and b['ymax'] >= y0 and keep(r):
                    r['geometry'] = shapely.clip_by_rect(shapely.from_wkb(r['geometry']), x0, y0, x1, y1)
                    out.append(r)
        return out

    files = [f.path for f in fs.get_file_info(pafs.FileSelector(f'overturemaps-us-west-2/release/{RELEASE}/theme={theme}/type={kind}/'))]
    with ThreadPoolExecutor(16) as pool:
        return [r for rows in pool.map(one, files) for r in rows]


def merc(a):
    lon, lat = a[:, 0], a[:, 1]
    import numpy as np
    return np.stack([(lon + 180) / 360, (1 - np.log(np.tan(np.pi / 4 + np.radians(lat) / 2)) / np.pi) / 2], axis=1)


def layer(box, metres):
    """Origin and scale of a layer whose unit is about [metres] in its middle."""
    o = merc(shapely.get_coordinates(shapely.points([[box[0], box[3]]])))[0]
    lat = math.radians((box[1] + box[3]) / 2)
    return {'ox': float(o[0]), 'oy': float(o[1]), 'k': WORLD_M * math.cos(lat) / metres, 'box': list(box)}


def path(rows, lay, tol, min_area):
    polys = [r['geometry'].buffer(0) for r in rows if r['geometry'].geom_type.endswith('Polygon')]
    if not polys:
        return ''
    g = shapely.transform(unary_union(polys), lambda a: (merc(a) - [lay['ox'], lay['oy']]) * lay['k']).simplify(tol)
    out = ''
    for p in getattr(g, 'geoms', [g]):
        if p.geom_type != 'Polygon' or p.area < min_area:
            continue
        for ring in [p.exterior, *(i for i in p.interiors if shapely.Polygon(i).area >= min_area)]:
            out += 'M' + 'L'.join(f'{x:.1f},{y:.1f}' for x, y in list(ring.coords)[:-1]) + 'Z'
    return out.replace('.0,', ',').replace('.0L', 'L').replace('.0Z', 'Z')


def main():
    inlet = layer(INLET, 4)
    water = read('base', 'water', INLET, lambda r: r['subtype'] != 'physical' and r['class'] != 'basin')
    land = read('base', 'land', INLET, lambda r: r['subtype'] in ('forest', 'wetland', 'sand'))
    inlet['water'] = path(water, inlet, 1.2, 300)
    for key, sub in (('wood', 'forest'), ('wet', 'wetland'), ('sand', 'sand')):
        inlet[key] = path([r for r in land if r['subtype'] == sub], inlet, 1.8, 600)

    coast = layer(COAST, 150)
    width = lambda r: r['bbox']['xmax'] - r['bbox']['xmin']
    sea = read('base', 'water', COAST, lambda r: r['subtype'] == 'ocean' or (r['subtype'] in ('lake', 'water', 'lagoon', 'reservoir') and width(r) > .035))
    coast['water'] = path(sea, coast, 2.2, 120)

    # Names: only those within about 6 km of the coast or a big lake.
    shore = unary_union([r['geometry'].buffer(0) for r in sea]).simplify(.005).buffer(.06)
    shapely.prepare(shore)
    names = {}
    for r in read('divisions', 'division', COAST, lambda r: r['subtype'] in ('locality', 'neighborhood') and (r['names'] or {}).get('primary')):
        p = r['geometry']
        if p.geom_type == 'Point' and shore.contains(p):
            names.setdefault((r['names']['primary'], round(p.x, 1), round(p.y, 1)), [r['names']['primary'], round(p.x, 3), round(p.y, 3)])
    out = {'inlet': inlet, 'coast': coast, 'places': sorted(names.values())}
    f = Path(__file__).resolve().parent.parent / 'app/assets/review/ground.json'
    f.write_text(json.dumps(out, separators=(',', ':'), ensure_ascii=False))
    print(f, f.stat().st_size, {k: len(v) for k, v in inlet.items() if isinstance(v, str)}, len(coast['water']), len(names))


if __name__ == '__main__':
    main()
