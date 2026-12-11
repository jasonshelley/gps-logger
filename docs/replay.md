# Session replay link

The trip screen's **Send replay** button shares a link that plays the session in any phone's browser. It's for anglers who don't have the app (Matt is on an iPhone). Jason asked for it on 2026-12-11, after he and Matt agreed that watching the session afterwards is the part that keeps it fun. The look and the pacing come from the mock that Jason approved that day.

## What the page shows

`web/replay/index.html` is one static file. It shows:

- **Scoreboard:** each angler's name ribbon in their logger button's colour (green, then yellow) and a big count. It also shows who leads and which drift the boat is on.
- **Map:** MapLibre with the OpenFreeMap `liberty` style, as in the app. The route draws itself in over a faint copy of the whole route. Drifts are solid and motoring is dashed. The boat's heading looks a few minutes ahead and behind on a drift (20 s when motoring) and eases toward that direction, so GPS wobble doesn't spin it.
- **Catches:** a banner in the angler's colour, the count pops, and a ripple spreads on the water. Afterwards a soft glow stays where the boat was when the button was pressed. That's drift-level, not a pin, since the press isn't where the fish was hooked.
- **Race chart:** a step line for each angler's count over the session, with the drifts shaded.
- **Full-time card:** who won, the score on each drift, the hot drift, lead changes, and the Session Winner and Hot Spot awards ([game.md](game.md)).

## Pace

Pace is decided by speed. Speed is measured over about a minute either side of each point. Over 6 km/h counts as motoring. Slow runs of 3 minutes or more are drifts, and shorter ones count as motoring. A gap over 5 minutes (logger off) is skipped. The replay plays about 0.16 s per minute while drifting and 0.035 s per minute while motoring, and pauses 1.2 s on each catch. The pace is then scaled so the whole session plays in 25 to 60 seconds.

## The link

Everything after the `#` is the session. Browsers never send that part to the server, so the host only ever sees a request for the page. `app/lib/core/replay_link.dart` writes it:

1. The track is thinned. A point is kept after the boat has moved 10 m or after 30 s, and the first and last points are always kept.
2. Then these values are written, using LEB128 varints, with signed values zigzagged:
   - format `1` (one byte)
   - start, as UTC Unix seconds
   - the phone's UTC offset in minutes
   - the number of anglers, then each name (byte length, then UTF-8)
   - the number of points, then for each point the change in seconds, latitude ×1e5 and longitude ×1e5 from the one before (the first is measured from start, 0, 0)
   - the number of catches, then for each catch the angler's index and the change in seconds from the previous catch (the first is measured from start)
3. Finally it's raw-deflated (`DecompressionStream('deflate-raw')` in the page, Safari 16.4+) and base64url'd without padding.

A made-up five-hour session at one fix a second (18,141 fixes) becomes 1,779 points and a 4 KB link (`app/test/replay_link_test.dart`, `test/support/sample_session.dart`).

## Short links

The long link is about 4,000 characters, which looks like gibberish in a message (Jason, 2026-12-11). With a GitHub token in Settings > Short replay links, Send replay stores the packed session as a **secret gist** on Jason's account and sends `https://jasonshelley.github.io/gps-logger/r/#g.<gist id>` instead (`app/lib/core/replay_share.dart`). The token is a fine-grained one with only Gists set to read and write, and it's kept in the app's settings table (Start fresh keeps it). `r/index.html` forwards to the player with the same `#`. The player fetches `api.github.com/gists/<id>` and reads `replay.txt`, which holds the same text as the long link's `#` part.

A secret gist isn't listed or searchable, but anyone with its id can open it, the same as with the long link. Deleting the gist on GitHub kills that link. GitHub allows 60 unauthenticated gist reads an hour per viewer's IP address, which is plenty for watching a replay. If there's no token, or GitHub refuses, the app sends the long link and says why.

## Hosting

GitHub Pages serves the repo, and links go to `https://jasonshelley.github.io/gps-logger/web/replay/`. Jason turned Pages on on 2026-12-11, from a branch at `/` (root). `.nojekyll` makes Pages serve files as they are. Pages was first set to this PR's branch, and should move to `main` once the work merges. Links stay the same, because the page reads everything from the link. githack was tried first, but it now puts a warning page in front, and tapping through that lost the replay. `--dart-define=REPLAY_PAGE_URL=...` points a build at another copy.
