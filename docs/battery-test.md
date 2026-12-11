# Battery test: how many days a charge lasts

The logger can run a test on its own, day after day, until the battery gauge
reads 50%. Each test day it:

1. logs as usual for 6 hours (GPS on, screen dim),
2. brightens the screen 20 times, about every 18 minutes, as a button press
   does (real presses still work and come on top),
3. turns Bluetooth on for the daily sync (Transfer mode). Sync from the app
   then if you like; either way it goes back once no phone has been
   connected for 10 minutes (at most 30 minutes),
4. switches itself off and wakes on a timer 24 hours after the day started.

Auto-off at home is held off while the test runs. When the gauge reads 50% or
less (on battery, with the screen dim), the test ends and the logger switches
off.

## Running it

Charge the cells, fit them, switch on, then on the USB console:

    battest start                 # 6 h a day, 20 presses, 24 h days, stop at 50%
    battest start 6 20 24 30      # the same, but stop at 30%
    battest start 0.1 3 0.25 50   # a quick check: 6 min on, 3 presses, 15 min days

Unplug the USB cable afterwards, or the battery isn't being drained. Then:

    battest          # where it's up to and the days per charge so far
    battest stop     # end it early (the logger carries on as usual)
    cat battest.csv  # every step

The test is kept in the logger's memory, so a reset or a switch-off by the
power button doesn't end it: the day carries on at the next switch-on. A
button press while it sleeps turns it on as usual and starts the next day
early; a knock that doesn't turn it on keeps the timer.

## Results

`/battest.csv` on the card has a row for the start of each day, each press,
the sync, bedtime, a check every 15 minutes and the end, with the battery
voltage and gauge percentage. The events stream (synced by the app) has the
same as `battest` events, and the power stream has the voltage every minute.

    python tools/battest_report.py battest.csv

prints each day's start and bedtime battery, then the percent used a day and
how many days a full charge lasts to 0% (3.30 V) and to the stop level.
`tools/power_runs.py` still reads the power stream for the voltage curve.
