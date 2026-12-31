"""Makes the map of the world's time zones that the app and the logger share.

    pip install timezonefinder tzdata rasterio scipy numpy
    python tools/make_timezones.py

Writes app/assets/timezones/zones.bin and src/tz_map_data.c, the same bytes.
Run it again when a country changes its time zone or daylight saving rules
(for the app, also update the `timezone` package, which has the clock changes).

The borders come from OpenStreetMap by way of timezone-boundary-builder (ODbL)
and the timezonefinder package. Zones whose clocks have agreed since 2000 are
one zone here. The sea belongs to the nearest zone, so a boat off the coast
keeps the time ashore.

The format, little-endian (docs/data-format.md, "Time zone map"):
    "TZM1", u8 zone count, u8 0, u16 0, u32 node count, u32 offset of the nodes
    per zone: name, NUL, POSIX TZ rule, NUL
    nodes: a quadtree over longitude -180..180 and latitude 180..-180. Each node
    is four u24 (north-west, north-east, south-west, south-east): 0x800000 +
    zone for a square that is all one zone, else the index of the node that
    splits it. The last node is the whole square. Squares split the same way
    share a node.
"""

import os
import struct
import zoneinfo
from datetime import datetime, timedelta, timezone

import numpy as np
from rasterio.features import rasterize
from rasterio.transform import from_origin
from scipy.ndimage import distance_transform_edt
from timezonefinder import TimezoneFinder

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
COARSE = 11  # squares of 360 / 2^11 degrees, about 20 km
FINE = 16  # and of about 600 m in and around Australia
AUSTRALIA = (-45.0, -9.0, 111.0, 160.0)  # south, north, west, east
MIXED = 255
# Shown for a group of zones that agree, where the group has one of these.
PREFER = ["Australia/Sydney", "Australia/Brisbane", "Australia/Adelaide", "Australia/Hobart", "Pacific/Auckland",
          "Europe/London", "America/New_York"]


def clock_changes(name):
    """The zone's offset from UTC on every day from 2000 to 2037."""
    z, t = zoneinfo.ZoneInfo(name), datetime(2000, 1, 1, 12, tzinfo=timezone.utc)
    return tuple((t + timedelta(days=d)).astimezone(z).utcoffset() for d in range(38 * 365))


def posix_rule(name):
    """The rule for years to come, from the end of the zone's TZif file."""
    import importlib.resources as r

    data = r.files("tzdata.zoneinfo").joinpath(*name.split("/")).read_bytes()
    return data.rstrip(b"\n").rsplit(b"\n", 1)[1].decode()


def raster(shapes, level, row0, col0, rows, cols):
    d = 360 / 2**level
    return rasterize(shapes, (rows, cols), transform=from_origin(-180 + col0 * d, 180 - row0 * d, d, d), fill=0,
                     dtype="uint8")


def halve(a):
    """The next level up: a square's zone if its quarters agree, else MIXED."""
    q = a[0::2, 0::2]
    same = (q == a[0::2, 1::2]) & (q == a[1::2, 0::2]) & (q == a[1::2, 1::2])
    return np.where(same, q, MIXED).astype("uint8")


def main():
    os.environ["PYTHONTZPATH"] = ""
    zoneinfo.reset_tzpath(to=[])  # tzdata's zones, not this computer's
    tf = TimezoneFinder()
    names = [n for n in tf.timezone_names if not n.startswith("Etc/")]
    groups = {}
    for n in names:
        groups.setdefault((clock_changes(n), posix_rule(n)), []).append(n)
    zones = [(next((p for p in PREFER if p in g), g[0]), rule, g) for (_, rule), g in groups.items()]
    zones.sort()
    assert len(zones) < MIXED - 1
    print(len(names), "zones,", len(zones), "after joining those that agree")

    shapes = []
    for i, (_, _, group) in enumerate(zones):
        for n in group:
            for poly in tf.get_geometry(tz_name=n, coords_as_pairs=True):
                shapes.append(({"type": "Polygon", "coordinates": [[list(p) for p in ring] for ring in poly]}, i + 1))

    n = 2**COARSE
    world = np.zeros((n, n), "uint8")
    top = n // 4  # latitude 90
    land = raster(shapes, COARSE, top, 0, n // 2, n)
    # Every square with no zone takes the nearest one's.
    near = distance_transform_edt(land == 0, return_distances=False, return_indices=True)
    world[top:top + n // 2] = land[near[0], near[1]]
    del near
    world[:top], world[top + n // 2:] = world[top], world[top + n // 2 - 1]

    # Australia again, in smaller squares.
    s, nn, w, e = AUSTRALIA
    d, k = 360 / n, 2 ** (FINE - COARSE)
    r0, r1, c0, c1 = int((180 - nn) / d), int((180 - s) / d) + 1, int((w + 180) / d), int((e + 180) / d) + 1
    fine = raster(shapes, FINE, r0 * k, c0 * k, (r1 - r0) * k, (c1 - c0) * k)
    near = distance_transform_edt(fine == 0, return_distances=False, return_indices=True)
    fine = fine[near[0], near[1]]
    del near

    levels = {FINE: fine}
    for lv in range(FINE - 1, COARSE - 1, -1):
        levels[lv] = halve(levels[lv + 1])
    world[r0:r1, c0:c1] = levels[COARSE]
    levels[COARSE] = world
    for lv in range(COARSE - 1, -1, -1):
        levels[lv] = halve(levels[lv + 1])

    nodes, index = [], {}

    def build(lv, r, c):
        """The value for a square: its zone, or the node that splits it."""
        a = levels[lv]
        v = a[r - r0 * 2 ** (lv - COARSE), c - c0 * 2 ** (lv - COARSE)] if lv > COARSE else a[r, c]
        if v != MIXED:
            return 0x800000 + int(v) - 1
        node = tuple(build(lv + 1, r * 2 + y, c * 2 + x) for y in (0, 1) for x in (0, 1))
        if node not in index:
            index[node] = len(nodes)
            nodes.append(node)
        return index[node]

    root = build(0, 0, 0)
    assert root == len(nodes) - 1
    table = b"".join(name.encode() + b"\0" + rule.encode() + b"\0" for name, rule, _ in zones)
    data = struct.pack("<4sBBHII", b"TZM1", len(zones), 0, 0, len(nodes), 16 + len(table)) + table
    data += b"".join(v.to_bytes(3, "little") for node in nodes for v in node)
    print(len(nodes), "nodes,", len(data), "bytes")

    out = os.path.join(ROOT, "app", "assets", "timezones", "zones.bin")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as f:
        f.write(data)
    with open(os.path.join(ROOT, "src", "tz_map_data.c"), "w", newline="\n") as f:
        f.write("// Made by tools/make_timezones.py. Do not edit.\n#include \"tz_map.h\"\n\n")
        f.write(f"const unsigned char tz_map_data[{len(data)}] = {{\n")
        for i in range(0, len(data), 32):
            f.write(",".join(str(b) for b in data[i:i + 32]) + ",\n")
        f.write("};\n")


if __name__ == "__main__":
    main()
