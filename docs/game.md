# The fishing game

The logger and Catch Log are a little game for the anglers on the boat. The
catch count is the game: anglers rank by fish, and a few awards mark things
worth bragging about. The full design (awards still to come, seasons) is in the
design doc: https://claude.ai/artifact/V71r9JfMgN9A9dpdid9nWr

## What it's built on

Decided with Jason and Matt, 2026-12-10, from experience on the water:

- **The only thing recorded out there is the button press.** Nobody enters
  anything else on the water, and anything that needs more than a press soon
  gets ignored. Species, lengths and photos added after the trip are too
  unreliable to score.
- **The exact moment of a press isn't reliable** (a fish is often logged a while
  after it's landed), so no award depends on timing.
- **Where is good to about 50 m.** They fish on drifts: drift, motor to a new
  drift, drift again. A press is placed on the drift it was made on, which is
  close enough for location awards, but the app doesn't pretend to know the
  exact spot a fish was hooked.
- **Everything is one angler's own.** No boat totals, shared scores or co-op
  awards (Matt's veto). There are no points: the count is the score.
- The part they care most about afterwards is **watching the session back** in
  the app.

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

**Drifts**: a run of at least a minute at 6 km/h or faster is motoring, and the
first catch after one starts a new drift (`game::DriftTracker` on the logger,
`assignDrifts` in the app, from the track's speeds).

| Award | Earned by | Repeats |
| --- | --- | --- |
| Explorer | Fish at 3 spots at least 500 m apart in one session | Once a session |
| Hot Spot | 3 of your fish on one drift | Once a drift |
| Session Winner | Most fish when the session ends (ties share it) | No |

## On the logger

- The session's catches (time, button, position, drift, undone) are kept in NVS
  (`src/game.cpp`) and start again whenever the trip meter starts a new session
  (`trip::serial()`), so they survive switch-offs like the session does.
- With two anglers, a catch puts a wooden sign over the catcher's half of
  Catches: CATCH!, the new count and "SAVED - HOLD TO UNDO", then each award the
  catch earned in turn as a big coin with its name and what it was for (2.5 s
  each). An undo gets a small sign with an arrow and the new count; a catch or
  undo that couldn't be written gets a red NOT SAVED sign. With one, three or
  four anglers the full-page banner does the same job.
- The main page keeps the big catch counts, and every award an angler has
  earned this session shows as a coin beside their count
  (`tools/make_coins.py` draws the coins).
- The pages go Catches > Awards > (Trip, during a trip) > Session > Details.
  With two anglers, Awards gives each angler their half of the picture: their
  name tag with the fish small beside the name, and a gold medal for each kind
  of award they've earned this session, with "x2" on it when earned more than
  once. With 1, 3 or 4 anglers it's a board per angler, ranked by fish, with
  their latest awards. Up to MAX_ANGLERS (4) anglers fit every page.
- A session ends when the logger gets back to its base (home, or where it spent
  the night). Then Session Winner is added (the WINNER medal), Awards comes up by
  itself and stays until a press.

## Demo mode

The app can switch the logger to demo mode (it takes effect at the next sync,
and the app offers that sync straight away). The logger then shows a made-up
session on every page (`src/demo.cpp`, `src/demo_session.h`): a 4-hour morning
on Sydenham Inlet at Bemm River, nine drifts blown the same way by a
west-north-west breeze and 20 fish for the first two anglers, scored by the
game's own rules, plus a distance and time on the water. It's the same session
as the app's sample trip; `tools/make_bemm_sample.py` makes both. The top bar
says DEMO instead of the time. Catch presses add to the demo session (on the
same drift) and holds undo on it, with the usual signs and awards, but nothing
is written to the card and the real session carries on untouched underneath.
The demo starts afresh each time demo mode is turned on and at every boot. The
setting stays until the app changes it; the console's `demo on|off` changes it
too.

## In the app

The trip screen opens with a scoreboard on the lake picture for the part of
the day the session started: each angler's fish and award coins, and on a
wooden strip who caught the most. Below the stats, Every award lists each award
with its coin, who earned it and when, and each catch card shows the coins that
catch earned. The home screen's lake banner shows the trip meter the same way,
with the coins added up session by session since its last reset, and each card
shows each angler's coins (`app/lib/data/trip_game.dart`). The app places
catches on drifts from the synced track, so it gives the same awards as the
logger.
