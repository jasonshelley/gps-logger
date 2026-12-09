#!/usr/bin/env python3
"""Writes the app's sample trip, app/assets/samples/bemm_river.csv: a made-up
4-hour morning on Sydenham Inlet at Bemm River with 15 catches for Jase and
Matt, in the logger's log format (docs/data-format.md, the gpsYYYYMMDD.csv
layout the app imports).

    python tools/make_bemm_sample.py

The boat leaves the Bemm River ramp, fishes three spots on the inlet at least
500 m apart (drifting slowly), and comes back. The catches are placed so the
sample earns a few awards: a double hookup, a hot streak and a drought breaker.
Fixed random seed, so the file only changes when this script does.
"""
import math
import random
from datetime import datetime, timedelta, timezone
from pathlib import Path

random.seed(7)
STEP_S = 10
START = datetime(2026, 12, 5, 19, 30, tzinfo=timezone.utc)  # 6:30 am AEDT, Sun 6 Dec
RAMP = (-37.761711, 148.968033)  # Bemm River ramp
# Spots on the inlet (its middle is about -37.7646, 148.9804).
SPOTS = {'A': (-37.7625, 148.9765), 'B': (-37.7668, 148.9832), 'C': (-37.7618, 148.9878)}

# The plan: (what, where, minutes). 'go' motors to a spot, 'fish' drifts there.
PLAN = [('go', 'A', 0), ('fish', 'A', 70), ('go', 'B', 0), ('fish', 'B', 85),
        ('go', 'C', 0), ('fish', 'C', 70), ('go', 'RAMP', 0)]

# Catches: (minutes after the start, angler). 15 in all.
CATCHES = [
    (14, 'Jase'), (31, 'Matt'), (33, 'Jase'),             # first fish, double hookup
    (52, 'Jase'),
    (118, 'Matt'),                                         # after a dry hour: drought breaker
    (126, 'Matt'), (131, 'Matt'), (139, 'Jase'),          # Matt's hot streak (3 in 15 min)
    (158, 'Jase'), (171, 'Matt'),
    (189, 'Jase'), (196, 'Jase'), (204, 'Matt'),
    (221, 'Jase'), (233, 'Matt'),                         # last cast
]


def metres_to_deg(lat, dn, de):
    return dn / 111320.0, de / (111320.0 * math.cos(math.radians(lat)))


def bearing(a, b):
    dn = (b[0] - a[0]) * 111320.0
    de = (b[1] - a[1]) * 111320.0 * math.cos(math.radians(a[0]))
    return math.hypot(dn, de), (math.degrees(math.atan2(de, dn)) + 360) % 360


def track():
    """(time, lat, lon, speed km/h, course) every STEP_S seconds."""
    t, pos, out = START, RAMP, []
    # A few minutes at the ramp, launching.
    for _ in range(4 * 60 // STEP_S):
        out.append((t, pos[0] + random.gauss(0, 2e-6), pos[1] + random.gauss(0, 2e-6), 0.3, 0.0))
        t += timedelta(seconds=STEP_S)
    for what, where, mins in PLAN:
        dest = RAMP if where == 'RAMP' else SPOTS[where]
        if what == 'go':
            dist, course = bearing(pos, dest)
            n = max(1, round(dist / (16 / 3.6 * STEP_S)))  # 16 km/h
            for i in range(1, n + 1):
                f = i / n
                p = (pos[0] + (dest[0] - pos[0]) * f, pos[1] + (dest[1] - pos[1]) * f)
                out.append((t, p[0], p[1], 16 + random.uniform(-1.5, 1.5), course))
                t += timedelta(seconds=STEP_S)
            pos = dest
        else:
            # Drift with the breeze, nudged back toward the spot now and then.
            drift = random.uniform(0, 360)
            for _ in range(mins * 60 // STEP_S):
                d, back = bearing(pos, dest)
                c = back if d > 120 else (drift + random.gauss(0, 15)) % 360
                v = random.uniform(0.4, 1.4) if d <= 120 else 3.0  # km/h
                m = v / 3.6 * STEP_S
                dn, de = metres_to_deg(pos[0], m * math.cos(math.radians(c)), m * math.sin(math.radians(c)))
                pos = (pos[0] + dn, pos[1] + de)
                out.append((t, pos[0], pos[1], v, c))
                t += timedelta(seconds=STEP_S)
            pos = pos
    # Back on the trailer for a few minutes.
    for _ in range(3 * 60 // STEP_S):
        out.append((t, RAMP[0], RAMP[1], 0.2, 0.0))
        t += timedelta(seconds=STEP_S)
    return out


def iso(t):
    return t.strftime('%Y-%m-%dT%H:%M:%SZ')


def main():
    pts = track()
    rows = []  # (time, row), in time order like the logger writes them
    for t, lat, lon, v, c in pts:
        sats = random.randint(9, 12)
        rows.append((t, f'track,{iso(t)},{lat:.6f},{lon:.6f},{random.uniform(0.5, 3.0):.2f},{v:.2f},{c:.2f},'
                    f'{random.choice([0.8, 0.9, 1.0, 1.1, 1.3])},{sats},{sats + random.randint(1, 3)},1,A,,'))
    for mins, who in CATCHES:
        t = START + timedelta(minutes=mins, seconds=random.randint(0, 50))
        _, lat, lon, _, _ = min(pts, key=lambda p: abs((p[0] - t).total_seconds()))
        sats = random.randint(9, 12)
        rows.append((t, f'catch,{iso(t)},{lat:.6f},{lon:.6f},{random.uniform(0.5, 3.0):.2f},0.50,0.00,'
                    f'0.9,{sats},{sats + 2},1,A,0,{who} catch'))
    out = Path(__file__).resolve().parent.parent / 'app' / 'assets' / 'samples' / 'bemm_river.csv'
    rows.sort(key=lambda r: r[0])
    head = ('type,time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,'
            'fix_quality,fix_mode,fix_age_s,comment')
    out.write_text('\n'.join([head] + [r for _, r in rows]) + '\n')
    print(out, len(pts), 'points,', len(CATCHES), 'catches, ends', iso(pts[-1][0]))


if __name__ == '__main__':
    main()
