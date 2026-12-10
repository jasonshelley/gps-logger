#!/usr/bin/env python3
"""Writes the demo session at Bemm River, used in two places:
  - app/assets/samples/bemm_river.csv, the app's sample trip, in the logger's
    log format (docs/data-format.md, the gpsYYYYMMDD.csv layout the app imports);
  - src/demo_session.h, the catches the logger's demo mode (src/demo.cpp) shows.

    python tools/make_bemm_sample.py

A made-up 4-hour morning on Sydenham Inlet with 20 fish for Jase and Matt. The
boat leaves the Bemm River ramp and fishes nine drifts, all pushed the same way
by a west-north-west breeze, motoring back upwind to start each new one, then
goes home. Some drifts are hot (three of one angler's fish: Hot Spot), some are
empty, and the drifts spread over the inlet (Explorer). Fixed random seed, so
the files only change when this script does.
"""
import math
import random
from datetime import datetime, timedelta, timezone
from pathlib import Path

random.seed(11)
STEP_S = 10
START = datetime(2026, 12, 5, 19, 30, tzinfo=timezone.utc)  # 6:30 am AEDT, Sun 6 Dec
RAMP = (-37.761711, 148.968033)    # Bemm River ramp
WIND_TO = 112                      # the drift's heading: blown toward the east-south-east
MOTOR_KMH = 18

# The drifts: where each starts, how long it lasts (minutes) and its catches
# (minutes into the drift, angler). All on the inlet, whose middle is about
# -37.7646, 148.9804.
LANES = [-37.7605, -37.7625, -37.7645, -37.7665, -37.7685]  # latitudes ~220 m apart
WEST, EAST = 148.9735, 148.9835                                # two columns ~880 m apart
DRIFTS = [
    ((LANES[0], WEST), 23, [(6, 'Jase'), (15, 'Matt')]),
    ((LANES[1], WEST), 25, [(4, 'Matt'), (9, 'Matt'), (17, 'Matt')]),   # Matt's Hot Spot
    ((LANES[2], WEST), 21, []),                                          # nothing doing
    ((LANES[3], WEST), 25, [(7, 'Jase'), (16, 'Matt')]),
    ((LANES[3], EAST), 23, [(5, 'Jase'), (11, 'Jase'), (17, 'Jase')]),  # Jase's Hot Spot
    ((LANES[2], EAST), 21, [(12, 'Matt')]),
    ((LANES[1], EAST), 25, [(3, 'Jase'), (10, 'Matt'), (18, 'Jase')]),
    ((LANES[0], EAST), 21, [(8, 'Matt'), (14, 'Jase')]),
    ((LANES[1], WEST), 29, [(4, 'Matt'), (10, 'Jase'), (16, 'Jase'), (23, 'Jase')]),  # back to the good drift
]
ANGLER = {'Jase': 0, 'Matt': 1}


def offset(p, metres, course):
    dn = metres * math.cos(math.radians(course)) / 111320.0
    de = metres * math.sin(math.radians(course)) / (111320.0 * math.cos(math.radians(p[0])))
    return (p[0] + dn, p[1] + de)


def bearing(a, b):
    dn = (b[0] - a[0]) * 111320.0
    de = (b[1] - a[1]) * 111320.0 * math.cos(math.radians(a[0]))
    return math.hypot(dn, de), (math.degrees(math.atan2(de, dn)) + 360) % 360


def main():
    t, pos = START, RAMP
    pts = []      # (time, lat, lon, speed km/h, course)
    catches = []  # (time, lat, lon, angler, drift number)

    def stay(n, speed=0.3):
        nonlocal t
        for _ in range(n):
            pts.append((t, pos[0] + random.gauss(0, 2e-6), pos[1] + random.gauss(0, 2e-6), speed, 0.0))
            t += timedelta(seconds=STEP_S)

    def motor(dest):
        nonlocal t, pos
        dist, course = bearing(pos, dest)
        n = max(1, round(dist / (MOTOR_KMH / 3.6 * STEP_S)))
        start = pos
        for i in range(1, n + 1):
            f = i / n
            pos = (start[0] + (dest[0] - start[0]) * f, start[1] + (dest[1] - start[1]) * f)
            pts.append((t, pos[0], pos[1], MOTOR_KMH + random.uniform(-1.5, 1.5), course))
            t += timedelta(seconds=STEP_S)

    stay(4 * 60 // STEP_S)  # launching
    for d, (start, mins, fish) in enumerate(DRIFTS, 1):
        motor(start)
        drift_start = t
        speed = random.uniform(1.1, 1.7)  # km/h, the breeze changes a little drift to drift
        head = WIND_TO + random.uniform(-8, 8)
        for _ in range(mins * 60 // STEP_S):
            c = head + random.gauss(0, 6)
            v = max(0.4, speed + random.gauss(0, 0.15))
            pos = offset(pos, v / 3.6 * STEP_S, c)
            pts.append((t, pos[0], pos[1], v, c % 360))
            t += timedelta(seconds=STEP_S)
        for m, who in fish:
            ct = drift_start + timedelta(minutes=m, seconds=random.randint(0, 50))
            _, lat, lon, _, _ = min(pts, key=lambda p: abs((p[0] - ct).total_seconds()))
            catches.append((ct, lat, lon, ANGLER[who], d))
    motor(RAMP)
    stay(3 * 60 // STEP_S, 0.2)  # back on the trailer

    root = Path(__file__).resolve().parent.parent
    rows = []
    for tt, lat, lon, v, c in pts:
        sats = random.randint(9, 12)
        rows.append((tt, f'track,{tt:%Y-%m-%dT%H:%M:%SZ},{lat:.6f},{lon:.6f},{random.uniform(0.5, 3.0):.2f},{v:.2f},'
                         f'{c:.2f},{random.choice([0.8, 0.9, 1.0, 1.1, 1.3])},{sats},{sats + random.randint(1, 3)},1,A,,'))
    names = {v: k for k, v in ANGLER.items()}
    for ct, lat, lon, a, _ in catches:
        sats = random.randint(9, 12)
        rows.append((ct, f'catch,{ct:%Y-%m-%dT%H:%M:%SZ},{lat:.6f},{lon:.6f},{random.uniform(0.5, 3.0):.2f},0.50,0.00,'
                         f'0.9,{sats},{sats + 2},1,A,0,{names[a]} catch'))
    rows.sort(key=lambda r: r[0])
    head = ('type,time_utc,lat,lon,alt_m,speed_kmh,course_deg,hdop,sats_tracked,sats_visible,'
            'fix_quality,fix_mode,fix_age_s,comment')
    csv = root / 'app' / 'assets' / 'samples' / 'bemm_river.csv'
    csv.write_text('\n'.join([head] + [r for _, r in rows]) + '\n')

    # The logger's demo: seconds after the start, angler, drift and position.
    dist = sum(bearing(pts[i][1:3], pts[i + 1][1:3])[0] for i in range(len(pts) - 1))
    lines = ['// Generated by tools/make_bemm_sample.py: do not edit.',
             '// The demo session at Bemm River: each catch\'s time after the start, angler,',
             '// drift and position (the same as the app\'s sample trip).',
             '#pragma once',
             '#include <stdint.h>',
             '',
             'namespace demo {',
             f'static const int64_t kStartUtc = {int(START.timestamp())};  // {START:%Y-%m-%d %H:%M} UTC',
             f'static const float kDistanceM = {dist:.0f};',
             f'static const uint32_t kWaterS = {int((pts[-1][0] - START).total_seconds())};',
             'struct Planned {',
             '  uint16_t second;',
             '  uint8_t angler;',
             '  uint8_t drift;',
             '  float lat, lon;',
             '};',
             'static const Planned kPlan[] = {']
    for ct, lat, lon, a, d in sorted(catches):
        lines.append(f'    {{{int((ct - START).total_seconds())}, {a}, {d}, {lat:.6f}f, {lon:.6f}f}},')
    lines += ['};', '}  // namespace demo', '']
    (root / 'src' / 'demo_session.h').write_text('\n'.join(lines))
    print(csv, len(pts), 'points,', len(catches), 'catches, ends', pts[-1][0], f'{dist / 1000:.1f} km')


if __name__ == '__main__':
    main()
