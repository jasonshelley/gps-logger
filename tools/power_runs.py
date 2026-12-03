#!/usr/bin/env python3
"""Battery runs from the logger's data streams (docs/data-format.md).

Usage: python tools/power_runs.py DIR

DIR holds the streams, either as on the card (data/power/2026/20261201.csv,
data/power/undated.csv, ...) or as the app keeps them (streams/power/20261201.csv,
streams/power/undated.csv, ...). Every *.csv under a folder named power, events
or track is read; rows whose check column doesn't match are skipped.

For each boot it prints how long it ran, on what supply, the battery voltage
at the start and the end, how much of the time the screen was bright or the
logger was in Transfer mode, and whether the GPS had a fix (track points
logged). A boot that ran on battery to its last reading with no shutdown
event is a run to empty: for those it also prints the voltage at each hour
and the hours that were left from each voltage, which is the curve the app
will learn the time-remaining figure from.
"""

import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path


def crc16(s: bytes) -> int:
    crc = 0xFFFF
    for b in s:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def rows(path: Path, columns):
    """Checked rows of one stream file, as dicts by the given column names."""
    for raw in path.read_bytes().split(b"\n"):
        line = raw.rstrip(b"\r")
        if not line or line.startswith(b"time_utc,"):
            continue
        comma = line.rfind(b",")
        if comma < 0 or len(line) - comma != 5:
            continue
        body = line[:comma]
        try:
            if crc16(body) != int(line[comma + 1:], 16):
                continue
        except ValueError:
            continue
        f = body.decode("latin-1").split(",")
        if columns[0] == "time_utc" and len(f) == len(columns) - 1 and "name" in columns:
            f.insert(6, "")  # firmware a0e22d2's short event rows
        if len(f) != len(columns):
            continue
        yield dict(zip(columns, f))


POWER = ["time_utc", "boot", "uptime_ms", "battery_mv", "source", "mode", "backlight_pct"]
EVENTS = ["time_utc", "boot", "uptime_ms", "type", "button", "person_id", "name", "lat", "lon", "fix_age_s", "detail"]
TRACK = ["time_utc", "lat", "lon", "alt_m", "speed_kmh", "course_deg", "hdop", "sats_tracked", "sats_visible",
         "fix_quality", "fix_mode"]


def utc(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp() if s else None


def files(root: Path, stream: str):
    return sorted(p for p in root.rglob("*.csv") if stream in p.parts)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    root = Path(sys.argv[1])

    power = defaultdict(dict)  # boot -> uptime -> row
    for p in files(root, "power"):
        for r in rows(p, POWER):
            if r["boot"] and r["uptime_ms"]:
                power[int(r["boot"])][int(r["uptime_ms"])] = r
    events = defaultdict(list)
    for p in files(root, "events"):
        for r in rows(p, EVENTS):
            if r["boot"]:
                events[int(r["boot"])].append(r)
    track_times = sorted(t for p in files(root, "track") for r in rows(p, TRACK) if (t := utc(r["time_utc"])))

    if not power:
        sys.exit(f"No power rows under {root}")

    print("boot  hours  supply    start_mV end_mV  bright%  transfer%  fixes  ended")
    runs = []
    for boot in sorted(power):
        rs = [power[boot][u] for u in sorted(power[boot])]
        ev = events.get(boot, [])
        clock = next((e for e in ev if e["type"] == "clock" and e["time_utc"]), None)
        shutdown = any(e["type"] in ("shutdown", "power_off") for e in ev)
        up0, up1 = int(rs[0]["uptime_ms"]), int(rs[-1]["uptime_ms"])
        hours = (up1 - up0) / 3.6e6
        supplies = {r["source"] for r in rs}
        on_batt = [r for r in rs if r["source"] == "battery"]
        # Time-weighted shares, each reading standing for the time until the next.
        bright = transfer = total = 0.0
        for a, b in zip(rs, rs[1:]):
            dt = int(b["uptime_ms"]) - int(a["uptime_ms"])
            total += dt
            if a["backlight_pct"] and int(a["backlight_pct"]) > 20:
                bright += dt
            if a["mode"] == "transfer":
                transfer += dt
        fixes = 0
        if clock:
            t0 = utc(clock["time_utc"]) - (int(clock["uptime_ms"]) - up0) / 1000
            t1 = t0 + (up1 - up0) / 1000
            fixes = sum(1 for t in track_times if t0 <= t <= t1)
        to_empty = supplies == {"battery"} and not shutdown and hours > 1
        ended = "shutdown" if shutdown else ("ran to empty?" if to_empty else "")
        print(f"{boot:4d} {hours:6.1f}  {'+'.join(sorted(supplies)):8s} {rs[0]['battery_mv']:>8s} {rs[-1]['battery_mv']:>6s}"
              f"  {100 * bright / total if total else 0:6.1f}  {100 * transfer / total if total else 0:8.1f}"
              f"  {fixes:5d}  {ended}")
        if to_empty:
            runs.append((boot, on_batt))

    for boot, rs in runs:
        end = int(rs[-1]["uptime_ms"])
        print(f"\nBoot {boot}: {len(rs)} readings, {(end - int(rs[0]['uptime_ms'])) / 3.6e6:.1f} h on battery")
        print("  at hour   mV    hours left")
        next_h = 0.0
        for r in rs:
            h = (int(r["uptime_ms"]) - int(rs[0]["uptime_ms"])) / 3.6e6
            if h >= next_h:
                print(f"  {h:7.1f}  {r['battery_mv']:>5s}  {(end - int(r['uptime_ms'])) / 3.6e6:8.1f}")
                next_h += 1
        last = rs[-12:]
        print("  last readings (mV):", " ".join(r["battery_mv"] for r in last))


if __name__ == "__main__":
    main()
