# The fishing game

The logger and Catch Log are a little game for the anglers on the boat. The
catch count stays the main number on the screen; **points come only from
achievements**, and a Leaderboard page ranks the anglers by them. The full
design (the catalogue of achievements still to come, seasons and tours) is in
the design doc: https://claude.ai/artifact/V71r9JfMgN9A9dpdid9nWr

## How it's scored

Everything is worked out again from the trip's catches each time, so an undo
takes back whatever that catch earned. The logger (`src/game_rules.cpp`) and the
app (`app/lib/core/game.dart`) have the same rules; both run the shared cases in
`test-data/game_cases.txt`. Change one, change the other, and add a case.

| Achievement | Earned by | Points | Repeats |
| --- | --- | --- | --- |
| First Blood | First fish of the trip | 25 | No |
| Early Bird | A fish within 30 min of leaving home (trips from home only) | 10 | Once per angler |
| Golden Hour | A fish within 45 min of sunrise or sunset | 10 | Yes |
| Night Owl | A fish after dark (the logger's night background) | 10 | Yes |
| Hot Streak | 3 fish in 20 min; the next needs 3 more | 25 | Yes |
| On Fire | 5 fish in 45 min | 50 | Once per angler |
| Hat Trick | 3 in a row with no one else catching between | 25 | Yes |
| Drought Breaker | First fish on the boat after a dry hour (or an hour after the start) | 15 | Yes |
| Double Hookup | Two anglers catch within 5 min: both get it | 20 | Yes |
| Equaliser | Your catch ties you with the leader | 10 | Yes |
| Lead Change | Your catch puts you in front on your own | 10 | Yes |
| Everyone Scores | Every angler has a fish in the first hour: all get it | 25 | No |
| Trip Winner | Most fish when the trip ends (ties share it) | 50 | No |
| Last Cast | The last fish of the trip | 25 | No |
| Comeback | Win the trip after trailing by 3 or more | 50 | No |

The time-based ones need the clock; a catch made before the GPS gave the time
only counts for the order-based ones (First Blood, Hat Trick, the count race).
Sun times come from the catch's own position.

## On the logger

- The trip's catches (time, button, position, undone) are kept in NVS
  (`src/game.cpp`) and start again whenever the trip meter starts a new trip
  (`trip::serial()`), so they survive switch-offs like the trip does.
- A catch's awards show on the catch banner in place of "SAVED", with their
  points; several take turns every 2.5 s.
- The main page keeps the big catch counts, with each angler's score small
  beside their count.
- The pages go Catches > Scores > Boat > Trip > Details. Scores ranks the
  anglers by points, then fish, with each one's latest three awards (just the
  latest with 3 or 4 anglers). Boat shows the boat's fish, points and awards,
  fish an hour, time since the last fish (orange after an hour), Double
  Hookups and the top scorer. Up to MAX_ANGLERS (4) anglers fit every page.
- A trip ends when the logger gets back inside the home area. Then the
  trip-end awards are added, the page says FINAL, and it comes up by itself and
  stays until a press.

## In the app

The trip screen has a Match report: the standings, a line when the points
winner didn't catch the most fish, and every award with its catch time. The
app treats a synced trip as over, and starts it at its first record, so its
Early Bird and Drought Breaker can differ slightly from the logger's when the
logger left home a while before the first point.
