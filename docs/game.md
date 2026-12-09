# The fishing game

The logger and Catch Log are a little game for the anglers on the boat. The
catch count stays the main number on the screen; **points come only from
achievements**, and a Scores page ranks the anglers by them. The full
design (the catalogue of achievements still to come, seasons and tours) is in
the design doc: https://claude.ai/artifact/V71r9JfMgN9A9dpdid9nWr

## Sessions and trips

Decided with Jason and Matt, 2026-12-09:

- A **session** is one outing: it starts when the logger leaves its base and
  ends when it's back. Awards are per session.
- The **base** is where the logger spent the night (`src/base_spot.*`). Once a
  night (nights turn at 4 am), between sessions, the logger takes the spot
  where it has stayed within 50 m for 5 minutes as its base, so being switched
  on already out on the water doesn't count. At home the base is the home area
  set from the app. If a session is still under way on a new night (left on
  while driving to the cabin), it takes 2 hours without moving instead, and
  coming back inside the home area makes home the base straight away.
- A **trip** is several days away: consecutive nights with the base in the same
  place (within 1 km), other than home. It counts from the first night there and
  is a trip from the second (`trip::away()`). A session from home belongs to no
  trip.

(In the code, `trip::` and "trip" in older comments still mean the session.)

## How it's scored

Everything is worked out again from the session's catches each time, so an undo
takes back whatever that catch earned. The logger (`src/game_rules.cpp`) and the
app (`app/lib/core/game.dart`) have the same rules; both run the shared cases in
`test-data/game_cases.txt`. Change one, change the other, and add a case.

| Achievement | Earned by | Points | Repeats |
| --- | --- | --- | --- |
| First Blood | First fish of the session | 25 | No |
| Night Owl | A fish after dark (the logger's night background) | 10 | Yes |
| Hot Streak | 3 fish in 15 min; the next needs 3 more | 25 | Yes |
| On Fire | 5 fish in 45 min | 50 | Once per angler |
| Hat Trick | 3 in a row with no one else catching between | 25 | Yes |
| Drought Breaker | First fish in the boat after a dry hour (or an hour after the start) | 15 | Yes |
| Double Hookup | Two anglers catch within 5 min: both get it | 20 | Yes |
| Session Winner | Most fish when the session ends (ties share it) | 50 | No |
| Last Cast | The last fish of the session | 25 | No |

The time-based ones need the clock; a catch made before the GPS gave the time
only counts for the order-based ones (First Blood, Hat Trick).
Sun times come from the catch's own position.

## On the logger

- The trip's catches (time, button, position, undone) are kept in NVS
  (`src/game.cpp`) and start again whenever the trip meter starts a new trip
  (`trip::serial()`), so they survive switch-offs like the trip does.
- With two anglers, a catch puts a wooden sign over the catcher's half of
  Catches: CATCH!, the new count and "SAVED - HOLD TO UNDO", then each award the
  catch earned in turn as a big coin with its name and points (2.5 s each). An
  undo gets a small sign with an arrow and the new count; a catch or undo that
  couldn't be written gets a red NOT SAVED sign. With one, three or four anglers
  the full-page banner does the same job.
- The main page keeps the big catch counts. Under each count are that angler's
  points on a wooden plank, and every award they've earned this trip shows as a
  coin, stacking up both sides of the count (`tools/make_coins.py` draws the
  coins).
- The pages go Catches > Scores > Boat > Trip > Details. Scores ranks the
  anglers by points, then fish, with each one's latest three awards (just the
  latest with 3 or 4 anglers). Boat shows the boat's fish, points and awards,
  fish an hour, time since the last fish (orange after an hour), Double
  Hookups and the top scorer. Up to MAX_ANGLERS (4) anglers fit every page.
- A session ends when the logger gets back to its base (home, or where it spent
  the night). Then the session-end awards are added, the page says FINAL, and it comes up by itself and
  stays until a press.

## Demo mode

The app can switch the logger to demo mode (⋮ menu, **Demo mode on the logger**;
it takes effect at the next sync, and the app offers that sync straight away).
The logger then shows a made-up trip on every page (`src/demo.cpp`): a morning on
Sydney Harbour with twelve catches for the first two anglers, scored by the
game's own rules, plus a distance and time on the water. The top bar says DEMO
instead of the time. Catch presses add to the demo trip and holds undo on it,
with the usual signs and awards, but nothing is written to the card and the real
trip and game carry on untouched underneath. The demo trip starts afresh each
time demo mode is turned on and at every boot. The setting stays until the app
changes it; the console's `demo on|off` changes it too.

## In the app

The trip screen opens with a scoreboard on the lake picture for the part of
the day the trip started: each angler's fish, points and award coins, and on a
wooden strip who won on points ("wins on points" when someone else caught the
most fish). Below the stats, Every award lists each award with its coin, who
earned it, when and its points, and each catch card shows the coins that catch
earned. The home screen's lake banner shows the trip meter the same way, with
the points and coins added up trip by trip since its last reset, and each trip
card shows each angler's points and coins (`app/lib/data/trip_game.dart`). The
app treats a synced trip as over, and starts it at its first record, so its
Drought Breaker can differ slightly from the logger's when the
logger left home a while before the first point.
