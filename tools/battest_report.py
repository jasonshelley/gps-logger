#!/usr/bin/env python3
"""Days per charge from the logger's battery test (src/battest.h).

Usage: python tools/battest_report.py battest.csv

battest.csv is on the card's top folder (or 'cat battest.csv' on the console
and save what it prints). For each test day it prints the battery at the
start and at bedtime, the time awake and the presses, then the gauge's fall
per day and the days a full charge would last at that rate: to 0% (3.30 V,
where the logger's 3.3 V rail starts to sag) and to the test's stop level.

The percentage is the logger's gauge (src/battery_gauge.h): from the voltage,
through a Li-ion curve at the logger's load, so the fall per day is close to
the share of the capacity used per day.
"""

import csv
import sys
from collections import OrderedDict


def main(path):
    with open(path, newline="") as f:
        rows = [r for r in csv.DictReader(f) if r.get("event")]
    if not rows:
        sys.exit("No rows in " + path)

    tests = []  # one list of rows per test_start
    for r in rows:
        if r["event"] == "test_start" or not tests:
            tests.append([])
        tests[-1].append(r)

    for n, test in enumerate(tests, 1):
        start = next((r for r in test if r["event"] == "test_start"), test[0])
        print(f"Test {n}: started {start['time_utc'] or '(clock not set)'} at "
              f"{start['battery_mv']} mV, {start['percent']}%  {start['detail']}")
        days = OrderedDict()
        for r in test:
            d = int(r["day"] or 0)
            if d:
                days.setdefault(d, []).append(r)
        print(f"{'day':>4} {'start':>13} {'bedtime':>13} {'awake h':>8} {'presses':>8} {'used %':>7}")
        first_pct = None
        last_pct = None
        full_days = 0
        for d, rs in days.items():
            s = next((r for r in rs if r["event"] == "day_start"), rs[0])
            e = next((r for r in reversed(rs) if r["event"] in ("sleep", "test_done", "test_stop")), rs[-1])
            sp, ep = int(s["percent"]), int(e["percent"])
            if first_pct is None:
                first_pct = sp
            last_pct = ep
            if e["event"] == "sleep":
                full_days += 1
            awake = int(e["day_min"]) / 60
            print(f"{d:>4} {s['battery_mv']:>6} mV {sp:>3}% {e['battery_mv']:>6} mV {ep:>3}% "
                  f"{awake:>8.1f} {e['presses_today']:>8} {sp - ep:>7}"
                  + ("" if e["event"] == "sleep" else f"  ({e['event']} {e['detail']})"))
        done = next((r for r in test if r["event"] == "test_done"), None)
        if first_pct is None or not days:
            print("  No test days yet.\n")
            continue
        last_day = list(days.values())[-1]
        # A day still under way counts as the share of its logging hours done so far.
        partial = 0.0
        if last_day[-1]["event"] != "sleep":
            try:
                on_h = float(start["detail"].split("on ")[1].split(" h")[0])
            except (IndexError, ValueError):
                on_h = 6.0
            partial = min(1.0, int(last_day[-1]["day_min"]) / 60 / on_h)
        n_days = round(full_days + partial, 2)
        used = first_pct - last_pct
        if used < 1 or n_days <= 0:
            print("  Too little used yet to say.\n")
            continue
        per_day = used / n_days
        print(f"  {used}% used over {n_days:g} day(s): {per_day:.1f}% a day")
        print(f"  A full charge: about {100 / per_day:.1f} days to 0% (3.30 V)")
        stop = int(start["detail"].split("stop ")[-1].rstrip("%")) if "stop " in start["detail"] else 50
        print(f"  From full to {stop}%: about {(100 - stop) / per_day:.1f} days")
        if done:
            print(f"  Test finished: {done['detail']} on day {done['day']}")
        print()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
