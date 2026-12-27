# Session replay link

The trip screen's **Send replay** button shares a link that plays the session in any phone's browser. It's for anglers who don't have the app (Matt is on an iPhone). Jason asked for it on 2026-12-11, after he and Matt agreed that watching the session afterwards is the part that keeps it fun. The look and the pacing come from the mock that Jason approved that day.

## What the page shows

`web/replay/index.html` is one static file. It shows:

- **Scoreboard:** each angler's name ribbon in their player colour (light purple, then light blue, chosen 2026-12-24) and a big count. It also shows who leads and which drift the boat is on.
- **Map:** MapLibre on OpenFreeMap's vector tiles, with the page's own cartoon style (`MAP_STYLE`, chosen 2026-12-21): flat green land, bright blue water with a dark shoreline and a pale surf line, sand and woods, and no roads or buildings. The route draws itself in over a faint copy of the whole route. Drifts are solid and motoring is dashed. The boat's heading looks a few minutes ahead and behind on a drift (20 s when motoring) and eases toward that direction, so GPS wobble doesn't spin it.
- **Catches:** a banner in the angler's colour, the count pops, and a ripple spreads on the water. Afterwards a soft glow stays where the boat was when the button was pressed. That's drift-level, not a pin, since the press isn't where the fish was hooked.
- **Race chart:** a step line for each angler's count over the session, with the drifts shaded.
- **Full-time card:** who won, the score on each drift, the drift that paid best, lead changes, and the Session Winner and Hot Spot awards ([game.md](game.md)).

## Commentary, video and score card

Jason picked these on 2026-12-21, from a round of ideas for making the replay the thing Matt looks forward to.

- **Commentary.** At each moment, a one-line call shows under the map and the phone's own voice speaks it (`speechSynthesis`, an Australian voice when the phone has one). The replay holds until the line is spoken, for 7 s at most. Lines are picked from the most to the least remarkable: first fish, double hookup (the other angler within 5 minutes), a drought broken (60 minutes or more), a lead change, back level, three in a row, a lead of 3 or more, then a plain call. There are also lines for the start, each drift and full time. They live in `LINES` in the page. A referee's whistle blows once on each fish (Jason, 2026-12-23: one blast, whatever the moment), and a train horn sounds at the start and at full time. Jason chose these over a crowd cheer on 2026-12-21. Both are made on the spot with Web Audio, so the page loads no sound files. **Sound on/off** turns off the voice and the sounds. Jason wants the voice to sound like Matt's dad one day. He was a TV commentator, and Jason says Matt would be stoked. That would need his OK and a few minutes of clean recordings. For now it's the phone's voice.
- **Make a video.** This makes a portrait 720×1280 MP4 of the whole replay, with its own layout drawn frame by frame onto a canvas: title, scoreboard, map, captions, race chart and the full-time card, held for 5 s. A second map, off screen, is drawn once at the video's size. The whistle and horn are recorded. The spoken voice can't be recorded in a browser, so in the video the commentary is captions. It plays through once in real time (about a minute), then **Send video** opens the share sheet (Web Share with files), or **Save** downloads it. The idea is that Jason makes the video and sends Matt the finished file, so Matt sees the best version. Chrome on Android and Safari record H.264. A browser that can only make VP9 or WebM (Chromium without the proprietary codecs, Firefox) gets a note that some iPhones won't play it.
- **Score card.** Send replay attaches a 1080×1080 picture of the final score and the day's route (`app/lib/ui/score_card.dart`, the result in `app/lib/core/score_card.dart`, which matches the page's full-time card). The link goes in the message text. If the picture fails, the link goes on its own.

## Pace

One steady pace, drifting or motoring: 60× real time, so an hour on the water plays in a minute. Jason chose it on 2026-12-26 ("much slower … that builds tension"), in place of the fast-motoring pace from 2026-12-11. The TV review uses the same pace. A gap over 5 minutes (logger off) still skips by. Each fish holds at least 2 s, and longer while its line is spoken. A 3-hour session plays in about 3½ minutes, and a 5-hour one in about 5½. Making a video takes the same time, because it records in real time. 

## Drifts

A drift is a slow stretch (under 5 km/h, 3 minutes or more) between two motoring runs, on the water. Launching, docking and waiting at the ramp aren't drifts (Jason, 2026-12-26). It's the TV review's rule. This page doesn't know where the shoreline is, so it takes the place where the session starts and ends slowly as the ramp. On the five Bemm sessions the two find the same 41 drifts.

**Drifts only**, on the full-time card, takes the motoring out (Jason, 2026-12-28: "A view with only drifts might be good. Take out the motoring sections."). Each drift is on the map with an arrow for the way it went, and a list says how long it was, how fast the boat went over the ground, and each angler's fish and fish an hour. The drift that **paid best** has two fish or more, and the most fish for its time with half an hour added, so one lucky fish on a short drift doesn't win. The anglers' fish are never added together.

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

The long link is about 3,600 characters, which looks like gibberish in a message. So Send replay runs it through the [is.gd](https://is.gd) shortener and sends something like `https://is.gd/i18KBy` (`app/lib/core/replay_share.dart`). That needs no account or setup. Jason chose it on 2026-12-11 and doesn't mind is.gd holding a copy of the session. A secret gist was also built, but it needed a GitHub token, and it was dropped. is.gd takes links up to 5,000 characters, so a longer day is thinned harder (20 m/60 s, doubling up to 160 m/8 min) until it fits. With no signal, a longer session or an is.gd error, the app sends the long link and says why. On 2026-12-11 a 3,641-character sample link went through is.gd and opened the replay with the `#` intact.

## Hosting

GitHub Pages serves the repo, and links go to `https://jasonshelley.github.io/gps-logger/web/replay/`. Jason turned Pages on on 2026-12-11, from a branch at `/` (root). `.nojekyll` makes Pages serve files as they are. Pages was first set to this PR's branch, and should move to `main` once the work merges. Links stay the same, because the page reads everything from the link. githack was tried first, but it now puts a warning page in front, and tapping through that lost the replay. `--dart-define=REPLAY_PAGE_URL=...` points a build at another copy.
