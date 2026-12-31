# Session replay link

The trip screen's **Send replay** button shares a link that plays the session in any phone's browser. It's for anglers who don't have the app (Matt is on an iPhone). Jason asked for it on 2026-12-11, after he and Matt agreed that watching the session afterwards is the part that keeps it fun. The look and the pacing come from the mock that Jason approved that day.

## What the page shows

`web/replay/index.html` is one static file. It shows:

- **Scoreboard:** each angler's name ribbon in their player colour (light purple, then light blue) and a big count. It also shows who leads and which drift the boat is on.
- **Map:** MapLibre on OpenFreeMap's vector tiles, with the page's own cartoon style (`MAP_STYLE`, chosen 2026-12-21): flat green land, bright blue water with a dark shoreline and a pale surf line, sand and woods, and no roads or buildings. The route draws itself in over a faint copy of the whole route. Each drift is a solid line, in the colour of whoever caught the most fish on it (white for none, grey for a tie), and everything else (motoring, the ramp) is dots (Jason, 2026-12-28). The dots, 5 px across, sit 10 to 20 px apart on screen, placed by distance from the last dot in power-of-two steps, so they stay put through a zoom. The camera closes in on each drift (about 100 m round it, 160 m across at least) and backs out while motoring to show the run and the next drift. A view stays up at least 4 s, so a short run slides straight on to the next drift, and moves take 1.2 s with the replay held. The TV review uses the same look and camera. The boat's heading looks a few minutes ahead and behind on a drift (20 s when motoring) and eases toward that direction, so GPS wobble doesn't spin it.
- **Catches:** a banner in the angler's colour, the count pops, and a ripple spreads on the water. Afterwards a hotspot stays where the boat was when the button was pressed: a soft green dot whoever caught it, and where fish overlap they add up, through yellow to red for 5 or more (Jason, 2026-12-30; `HOT` in the page, the same in the TV review and the app). That's drift-level, not a pin, since the press isn't where the fish was hooked.
- **Race chart:** a step line for each angler's count over the session, with the drifts shaded.
- **Full-time card:** who won, the score on each drift, the drift that paid best, lead changes, and the Session Winner and Hot Spot awards ([game.md](game.md)).

## Commentary, video and score card

Jason picked these on 2026-12-21, from a round of ideas for making the replay the thing Matt looks forward to.

- **Commentary.** At each moment, a one-line call shows under the map and the phone's own voice speaks it (`speechSynthesis`, an Australian voice when the phone has one). The replay holds until the line is spoken, for 7 s at most. Lines are picked from the most to the least remarkable: first fish, double hookup (the other angler within 5 minutes), a drought broken (60 minutes or more), a lead change, back level, three in a row, a lead of 3 or more, then a plain call. There are also lines for the start, each drift and full time. They live in `LINES` in the page. A referee's whistle blows once on each fish (Jason, 2026-12-23: one blast, whatever the moment), and a train horn sounds at the start and at full time. Jason chose these over a crowd cheer on 2026-12-21. Both are made on the spot with Web Audio, so the page loads no sound files. **Sound on/off** turns off the voice and the sounds. Jason wants the voice to sound like Matt's dad one day. He was a TV commentator, and Jason says Matt would be stoked. That would need his OK and a few minutes of clean recordings. On 2026-12-28 Jason chose his own voice instead: it's cloned (Chatterbox) from a 2-minute recording made on `web/voice/` and called in the third person, Jase v Matt. The clips are in `web/replay/voice/jase/` (`pack.m4a` and `pack.json`, made by `tools/replay_voice_pack/`). The page plays them through Web Audio, so the voice is also recorded into videos. It uses them only when the anglers are Jase and Matt. A line is split into clips at the score, the drift number and the minutes, and a line with no clip (a score over 10) shows as a caption only. Without the pack the phone's voice speaks. Extra lines from Jason, also 2026-12-28: "It's a barren wasteland out here" after 45 minutes without a fish, "Farming new territory" on a drift 500 m from every earlier one, and "Need a hand?" for whoever is 3 or more behind.
- **Make a video.** This makes a portrait 720×1280 MP4 of the whole replay, with its own layout drawn frame by frame onto a canvas: title, scoreboard, map, captions, race chart and the full-time card, held for 5 s. A second map, off screen, follows the same camera, and every view is visited first so its tiles are loaded. The whistle, horn and Jason's voice are recorded, and the commentary is also captioned. Before recording, the page asks for the day's photos: pick them all, and the ones taken during the trip (by their EXIF time, else the file's time; screenshots skipped) show for 3 s each at the time they were taken, with the replay held. They're read on the phone and never uploaded, which is why the link Matt opens has no photos. It plays through once in real time (about a minute), then **Send video** opens the share sheet (Web Share with files), or **Save** downloads it. The idea is that Jason makes the video and sends Matt the finished file, so Matt sees the best version. Chrome on Android and Safari record H.264. A browser that can only make VP9 or WebM (Chromium without the proprietary codecs, Firefox) gets a note that some iPhones won't play it.
- **Score card.** Send replay attaches a 1080×1080 picture of the final score and the day's route (`app/lib/ui/score_card.dart`, the result in `app/lib/core/score_card.dart`, which matches the page's full-time card). The link goes in the message text. If the picture fails, the link goes on its own.

## Pace

One steady pace, drifting or motoring: 60× real time, so an hour on the water plays in a minute. Jason chose it on 2026-12-26 ("much slower … that builds tension"), in place of the fast-motoring pace from 2026-12-11. The TV review uses the same pace. A gap over 5 minutes (logger off) still skips by. Each fish holds at least 2 s, and longer while its line is spoken. A 3-hour session plays in about 3½ minutes, and a 5-hour one in about 5½. Making a video takes the same time, because it records in real time. 

## Drifts

A drift is a slow stretch (under 5 km/h, 3 minutes or more) between two motoring runs, on the water. Launching, docking and waiting at the ramp aren't drifts (Jason, 2026-12-26). It's the TV review's rule. A short slow motor to shift position inside one (a burst well above that drift's own middle speed) ends it, and the next starts after it (Jason, 2026-12-29). This page doesn't know where the shoreline is, so it takes the place where the session starts and ends slowly as the ramp. On the five Bemm sessions the two find the same 41 drifts.

The Drifts only view (2026-12-28) was taken out the same day: the dots and lines show the drifts on the main map. The full-time card still lists each drift's score and marks the one that **paid best**. That drift has two fish or more, and the most fish for its time with half an hour added, so one lucky fish on a short drift doesn't win. The anglers' fish are never added together.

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

## Camera follows the speed

Since 2026-12-30 the views come from the TV review's own `views()` (copied in unchanged): each drift close up, and between
drifts close when stopped or walking, wider for slow motoring (to 14 km/h), widest when fast. Each view stays at least
4 s on screen; the walk keeps its close view.

## Satellite map

The page and its videos are ready to draw MapTiler's satellite pictures (`satellite-v2`, 512 px tiles), the same
tiles as the TV review and the app, in place of the cartoon map. `MT_KEY` in `web/replay/index.html` is empty in the
code, so the cartoon map shows. The key is never committed: the "Publish site" workflow (`.github/workflows/pages.yml`) fills it in from the `MAPTILER_KEY` secret when the site is published (Pages source must be "GitHub Actions"). It is the app's key, already readable in the public APKs; Jason chose to share it (2026-12-29) since his plan allows one key.
With a key, the map credit "© MapTiler © OpenStreetMap contributors" and the MapTiler logo show on the page and are
drawn into every video, as MapTiler's free plan asks. Raster fades are off, so a zoom never shows tiles fading in.

## Boat, car or on foot

The marker is the boat, a car or two people walking (Jason, 2026-12-29), drawn from the same pictures as the TV
review. The app works out which from the map's water and adds the changes to the link after the catches: a count,
then for each a kind (0 boat, 1 car, 2 on foot) and its seconds since the change before. A link without them is all
boat. The marker pops for 0.45 s when it changes. A slow stretch whose middle isn't in the boat is never a drift.
A trip with no boat in it, only driving and walking (Jason, 2026-12-30), drops the water and ramp wording: the status
reads Driving or On foot, the trip starts "Setting off" and ends "Home again", and the score card has no drift rows.

Drift lines (2026-12-30): the colour of whoever caught most in the drift, grey #A9B2B8 for no fish, orange #FF9800 for
a tie. Icons (boat, car, walkers and catch dots) scale with the zoom by f = clamp(0.55, 0.7·√(px per metre), 1),
the vehicle in a 36 px box, so 36 px close up and about 20 px on a wide view. Dots and lines keep their size.

## Commentary voice: Charlie

Since 2026-12-30 the commentary is ElevenLabs' built-in Australian voice "Charlie" (Jason's pick; it replaced his own
cloned voice, whose pack is gone from the site). Their free plan allows only built-in voices through the API and asks
for a credit, so "elevenlabs.io" shows under the replay and in the video's footer when the pack is used. The clips are
made by the "Voice samples" workflow (`tools/replay_voice_pack/eleven_pack.py`, key in the `ELEVENLABS_KEY` secret,
about 5,200 of the free plan's 10,000 monthly characters), checked with `check_clips.py` and packed with
`make_pack.py keys.json charlie`. Changing the page's lines means making the new clips the same way.

## Commentary lines (2026-12-30)

Jason's spec ("Replay commentary" in his compiled spec): 15 moments, two lines each, words as written, sarcastic at
worst; when a catch fits several, only the rarest is called (drought, both at once, three behind, three in a row, first
fish, level, lead). Values: both at once within 5 min, new spot 200 m from every point of every earlier drift, drought
45 min (from the last fish, or the first drift), thrashing 4 clear. Endings: none, draw, pantsed (one on zero),
thrashing, win. The big moments start with the angler's name ("Matt! ..."; the one behind for "three behind", the one
on zero for a pantsing). A moment's second time gets "And again!" or "Here we go again." in front, its third a bored
line, then mockery; ordinary catches go bored from the fourth and mocking from the sixth, drift calls from drift 5.

One thing at a time (agreed with the TV review, 2026-12-30): travel, a photo or a zoom, never two together. After each zoom (once the new view's map is in, 2.5 s at most) and each photo, a distinct 0.7 s pause (Jason: "Then a distinct pause, please"). A photo within 1.5 s of screen time of a zoom shares its stop: taken before, it comes up first; after, straight after the zoom.

### Drifting side on, and where a drift ends (2026-12-30, same as the TV review)

- Drifting, the boat lies side on: the drift's course plus or minus 90 degrees, whichever is less of a turn when the drift starts, kept for the whole drift. The course comes only from points inside the drift. It sways about 6 to 8 degrees on the replay's own clock, so it stops when the replay does.
- The opening comments wait until they get out of the car, to get in the boat or walk to the spot (Jason, 2026-12-30). With no car at the start, straight away.
- Walking is a solid cream line (#FFF4D6) with a drift's width and edge, not dots (Jason, 2026-12-31). Points within 2 m of the last one drawn are passed over (8 m until 2026-12-31: Jason wanted to see which side of the rocks he was on); the walk's last point is kept. Same as the TV review.
- Sitting still (within 15 m for 2 min or more, outside a drift, no fish or photo), such as parked at home, plays in about a second (Jason, 2026-12-31: "stuck with the car at home").
- Making a video: the page shows the video as it's made in place of its own map, which isn't redrawn while recording (Jason, 2026-12-31: "The picture froze while it was being made").
- Making a video: a drawing error never stops the picture (it used to freeze while the commentary went on); the first error shows under the finished video so it can be reported.
- A drift ends where the next move begins (`cleanEnd`, run on each result of `withoutMoves`, with the TV's `END` numbers). The start keeps its hook. On the sample trip the page gives the same drifts as the app's test fixture.
