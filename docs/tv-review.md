# TV score review

A video game style look back at the fishing, made for the TV after a session. **TV review** in Catch Log opens it, from the trip screen or from the TV button at the top of the home screen (the latest session). Jason asked for it on 2026-12-26: like the replay, but with more data and stats, per session, per day and for the trip, with the map as the centrepiece everywhere.

## What it shows

The map fills the screen on every page, with the scores and stats on top. It's satellite pictures. Jason, 2026-12-29: "Satellite is definitely required. Let's replace the cartoon background." The drawn map only comes in when the pictures can't be loaded.

| Level | Screens |
|---|---|
| Session | the boat drive, the final score, which drift paid, head to head |
| Day (with two sessions or more) | the whole day replayed (when there's no longer trip), the score, who was in front, which drift paid, head to head |
| Trip (over a day) | the whole trip replayed, the score, who was in front, every session (pick one to open it), which drift paid, head to head, medals |
| Season (with more sessions that year) | the score and places fished on the coast, fish each month |

It plays through by itself. Arrows move between screens and levels, OK pauses the drive or starts and stops playing, `m` mutes and `f` fills the screen. On a phone, tap the sides to move and the middle to pause or play.

**The boat drive** runs at one steady 40× (`DRIVE_X`): an hour on the water takes a minute and a half, motoring and drifting alike. Jason, 2026-12-26: "much slower as well with no speed up for the motoring. That builds tension." At 60× Jason found it "a bit fast" on the TV. It comes before the score, so nobody knows the result until full time. The camera closes in on each drift, and goes back out for the motoring (`views`). A view stays at least 4 s on screen (`VIEW_S`), so on a hop between two drifts it slides straight across instead of bouncing out and in. **The slower they go, the closer it is** (Jason, 2026-12-30: "How about making the zoom relative to the speed?"). Between drifts there's a view for each stretch at much the same speed (`cutUp`): close when stopped, walking or creeping (under 6 km/h), 480 m across at least when motoring slowly (under 14 km/h), and 1200 m when faster. Each fits its own stretch, and the last before a drift has the drift in it. A stretch too short for 4 s joins a neighbour, but for a walk, so the ramp is one close view from parking the car to the boat leaving. Set views rather than a zoom that follows every change in speed, because the action stops for each move. On the five Bemm sessions that's 3 to 5 more moves and 3 to 9 s more each. **The action stops while the camera moves** (`zoomTo`): the boat, clock and score stand still for the 1.2 s it takes. Jason, 2026-12-28: "The action needs to stop while zooming." So there are as few moves as possible: drifts one after another in the same place share a view. The whole-trip replay does the same at its faster pace, so there only the longer drifts and runs get a view of their own. It stops 2 s for each fish (one whistle) and 4 s for each photo. A gap of over 5 minutes (logger off) is skipped. A train horn starts and ends it. If the logger stayed on after the boat was put away, the session ends there: over 10 minutes still at the end, with no fish, in a session that went somewhere. A short walk is the one exception: the clock slows so the walk between the car and the boat gets 3 s (`WALK_S`), as at 40× it was over in about one. Asked on 2026-12-30 whether the replay should slow down for it, Jason said "Yes I think so." A walk that takes 3 s anyway keeps the steady pace, so a long one along a bank doesn't drag. In the whole trip it gets 1.5 s.

**Dots and lines:** wherever the review shows a track, drifts are lines and everything else, motoring and docking, is dots. Jason, 2026-12-28: "Dots for motoring, lines for drifts. That way we don't really need a separate drifts view." Dots are 8 px across with their edge and 14 to 28 px apart on the 1920 px screen (`DOT_PX`), about half of what they were at first: Jason found them "too large and spaced too far apart". The gap is a power of two on the map, so they stay where they are when the camera moves in or out, with more or fewer between them. The phone replay has the same look.

**The trace** behind the boat: motoring, as dots, is coloured by speed in the app's own colours (`speedRamp` in `theme.dart`), up to yellow at 35 km/h. A drift, as a line, is the colour of whoever is ahead on it so far (`whose`): grey for no fish, orange for a tie. Jason, 2026-12-30: "The track colours should be grey for no catches, and orange for a tie", and "Yes keep both" to speed for the motoring and the winner for the drifts, as on the replay page. It changes as each fish comes in, so the line doesn't give away the drift's score. The later screens have the final colours. The tie is a line and the fastest motoring yellow dots, so they aren't mistaken for each other.

**Hotspots** glow where fish are caught, and grow with each one. How bright they glow goes by the time fished there (`heatOf`): fish that came quickly burn yellow, and a place cools to a dull red while nothing bites. The time is what the boat has spent slow within 200 m so far. Fish within 200 m of each other share a hotspot. It has no number on it, because fish are never added up across the boat.

**The whole trip** replays every session one after another on one map, with the hotspots building up and each new session's name and the score so far between them. It runs at 120× (`WHOLE_X`), or faster to keep a long trip's boat time to 10 minutes. The stops are shorter: 1 s for a fish and one photo at each photo stop. A session fished from one spot stays still.

**The boat, the car or the two on foot:** the marker is whatever they were in at that moment. Jason, 2026-12-29: "When the track is on land, it should be a car. By detecting transitions we could show a car, walking, or the boat." The app works it out (`docs/app.md`, "Car, on foot or boat") and the page is told (`by` in its data). The page draws them (`BYS`), with a small pop at each change. It and every other mark on the map get smaller as the view gets wider (`sizeAt`). Jason, 2026-12-30: "as the icons don't scale with zoom, they are much too big." The size goes by the square root of the scale, not the scale itself, so the boat can still be found from the couch: 63 px long close up and 34 px at the least on the 1920 px screen. The app and the replay page have the same rule, with a smallest size of 55% (`markSize` in `replay_track.dart`). The dots and lines keep their size.

**The sun and the light** follow the real time and place, in the drive and the whole-trip replay. The sun goes round the edge of the map on the side it really lies, low sun warms the map, and dusk and night darken it, with the moon when it's up. The track, hotspots and scores keep their brightness, and the track's edge turns white in the dark. The boat's shadow points away from the sun and grows as it sinks. The sky is always clear. `rocks_sky.js` works out where the sun and moon are, with no network.

**Fishing from one spot**, off the rocks say, has no boat to drive, so the sun moves instead. The review stands the two anglers on a cartoon 3D shore facing the sunset (or sunrise), and the sun, moon, shadows and light follow the session's real time and place. The strip along the bottom has the score lines over the colour of the sky at each moment, with sunset marked. Same pace, stops and photos as the drive. Jason, 2026-12-26: "Moving sun and lighting (we often fish as the sun goes down)."

- It's used when the logger spent 80% of a session of 20 minutes or more within 60 m of one spot, and that spot is at the water's edge on the map: no more than 25 m out (that's a boat at anchor) or 60 m inland. Otherwise, or if the map can't be loaded or the browser can't draw it, the boat drive plays.
- The shoreline is the map's: the built-in one at Bemm River, OpenFreeMap's anywhere else, so away from Bemm River it needs the internet. The far shore is the built-in coast. The map has no heights, so how the rocks, grass and trees rise is made up, and so are the anglers' exact places and casts.
- The sky is always clear: the logger doesn't record cloud.
- The later screens leave out drifts, and give the score after sunset instead.

**Taking turns.** Jason, 2026-12-30: "The synchronization between the traveling and the photos and the zooming is still a problem", then "a distinct pause, please". So in every replay only one of them happens at a time:

- The boat stops for 0.4 s before a photo or a zoom, and stays still for 0.7 s after each photo stop and each zoom.
- If the next photo or view isn't loaded, the boat waits for it there, 2.5 s at most.
- A photo within 1.5 s of screen time of a zoom shares its stop. If it was taken before the zoom it comes up first, if after, once the camera is there.

**Photos** come up when the boat reaches the time they were taken. They're placed by time, never by the photo's own location, which can be far out. Photos within 90 s of each other are one stop, of four at most, and each stop leaves a camera on the map. They come from the phone's gallery (with photo access), and **Add photos** copies in ones the gallery no longer has, such as those in OneDrive. An added photo's time comes from its file name (`20230224_065417.jpg`), else its EXIF date. Photos from 5 minutes before a session to 30 minutes after it count.

**The rules** are the game's ([game.md](game.md)): no points, no shared totals, awards to each angler. The winner is whoever has the most fish. Only what the logger records is used. Durations are rounded to 5 minutes, because a press is often late. Two anglers play: those with the most fish, in button order. Anyone else is named with their fish at the bottom.

**Drifts** are the slow stretches between motoring, and only on the water. Jason, 2026-12-26: "They are the slow moving sections between motoring, and must be on the water. At the start and end at the waters edge it is not a drift but docking and undocking." Slow is under 5 km/h for three minutes or more: at Bemm the boat drifts at 1 to 2 km/h and motors at 8 or more, with little between. Only what lies between the first and the last run on the water can be a drift, so launching, docking and the drive to the ramp never are. The built-in shapes say what's water. Elsewhere it goes by the place: slow stretches where the session starts and ends are the ramp. A fish caught outside a drift still counts in the score, but for no drift. The phone replay page has the same rule, and works it out without the shoreline ([replay.md](replay.md#drifts)).

**Moving to a better spot** with the motor slow isn't drifting either. Jason, 2026-12-29: "the drift calculation is nearly there but doesn't account for small adjustments in position where we motor slowly." 5 km/h doesn't catch those: at Bemm they peak at 4 to 10 km/h for 10 to 80 s. So each slow stretch is measured against its own middle speed (`withoutMoves`, `_withoutMoves` in `drifts.dart`). A burst over twice that, and over 2.5 km/h, that goes 15 m or more ends the drift, and the next starts after it. The slowing down and speeding up at the ends come off too. A move with a fish in it stays in the drift, and a part under 3 minutes with no fish counts as motoring. The five Bemm sessions went from 47 drifts to 57. The rule is the same in the app, this page and the phone replay, and gives nearly the same drifts from a point a second, one every six seconds, or a thinned replay link.

**Which drift paid** compares the drifts. Each is on the map, over the dots of the motoring, with an arrow for the way the boat went, beside a list with its time, speed over the ground, direction, and each angler's fish and fish an hour. The best one is picked out in gold: two fish or more, and the most fish for its time with half an hour added (`paid`), so one lucky fish on a short drift doesn't win. The anglers' fish are never added together on screen (Matt's veto). A drift that rounds to five minutes gets no rate. All of it comes from the synced track and presses. Nothing is asked of the logger on the water.

**A trip** is the sessions away from home (over 100 km from it) within 100 km of each other and no more than 3 days apart, up to two weeks either side. At home, a trip is a day.

## Getting it on the TV

- **Chromecast:** **Cast to the TV** finds the Chromecasts on the Wi-Fi, opens the review on the one there is (or the one picked), and turns the phone into the remote: arrows, OK, sound and Stop. Jason, 2026-12-29, on the old button: "It just goes to my Google home app." Mirroring the phone through Google Home is still offered when this fails.
- **No Chromecast:** **Show the address** gives an address to type into the web browser of a TV or laptop on the same Wi-Fi. The phone serves the page itself, so its screen has to stay open.

`ReviewServer` (`app/lib/core/review_server.dart`) serves the page and photos to the app's own web view at `127.0.0.1`, and to other devices only while the address is showing or it's casting. The address ends in a four-digit code, and 30 wrong codes stop the sharing. Nothing goes to the internet. It's plain http inside the Wi-Fi, so anyone on it who has the address can watch.

How casting works:

- `TvFinder.kt` finds `_googlecast._tcp` services that have a screen. `CastClient` (`app/lib/core/cast_client.dart`) speaks the Cast protocol to one over TLS on port 8009. There's no Google Cast SDK.
- A Chromecast only runs apps registered with Google. Our own would need a paid registration and a page hosted on https. So it starts [DashCast](https://github.com/madmod/dashcast) (app `84912283`), a public one that opens any address, with `force` so that it goes to the page itself. Without it, the page would sit in a frame on an https page, where plain http isn't allowed. If DashCast ever goes away, this stops working and mirroring is what's left.
- The TV loads `/<code>/?tv` from the phone over the Wi-Fi. That page asks `/<code>/keys` for the buttons pressed on the phone, and each answer waits up to 20 s for one. The first ask also tells the app that the review is running. If it doesn't come within 25 s, the app says so and offers mirroring.
- Written from the protocol and tested against a stand-in Chromecast (`test/cast_test.dart`). It works on Jason's TV (2026-12-29).

## How it's built

- `app/assets/review/index.html` is the whole page. `reviewPage` (`app/lib/data/tv_review.dart`) fills in its four marks: the font, the built-in maps, where the satellite pictures come from (`reviewTiles` in `map_style.dart`, or null) and the data. `reviewData` says what the data is.
- The TV loads the satellite pictures itself from MapTiler, so it needs the internet. After three failures with none loaded, the page changes to the drawn map (`drawnInstead`).
- `app/assets/review/rocks.js` is the one-spot drive: it finds the shoreline and plays the session. `rocks_scene.js` draws it with three.js (`three.module.min.js`, r170, MIT licence, unchanged from npm), and `rocks_sky.js` works out where the sun and moon are, with no network. The page loads them with `import()` only when it needs them, and `ReviewServer.scripts` lists what the phone serves.
- `app/assets/review/ground.json` is the built-in drawn map, also used for shorelines and place names: Sydenham Inlet, the coast from the South Australian border to the mid north coast of NSW, and place names. It works offline. `tools/make_review_ground.py` makes it from Overture Maps (OpenStreetMap data, credited on screen). Anywhere else the drawn map is MapLibre with OpenFreeMap's tiles, which need the internet.
- `app/lib/ui/tv_review_screen.dart` has the setup screen and the full-screen player. `cast_panel.dart` is the casting. `ReviewChannel.kt` opens Google Home and keeps the screen on.

## Keeping it smooth

The phone draws the review and encodes it for the cast at the same time, so the drive leaves it plenty of room. b220 stuttered badly on the phone and the TV because it redrew big parts of the map as the boat went. The rules since:

- Nothing the size of the screen is redrawn while the boat drives. The land, the light, the trace, each fish and the boat are pictures of their own (`will-change: transform`) that only slide, grow or fade.
- When the camera moves, everything it will show is drawn before it starts. Then each picture gets its whole path at once as a Web Animation (`aim`), and the browser slides them without the page's script. b240 drew the new view while the camera was already moving and worked out every frame in script, and Jason found that "the zoom lags badly". Over OpenFreeMap's tiles the map has to be told each frame, so there the script still does it.
- The land and the trace are canvases the size of the screen, two of each at most, never SVG. The b264 review stacked five huge SVG pictures, and Jason saw the TV flash in a zoom. With 24 MB of graphics memory, Chrome did the same: it dropped parts of the map part way. A zoom needs two pictures, because one view lies inside the other. Only a sideways move needs a third, wide one.
- The next view's satellite pictures are fetched ahead (`ahead`). If they're late, the boat waits for them where it is, 2.5 s at most. Pictures never change during a move.
- The trace's last stretch is a small canvas that goes along with the boat. It joins the big picture every few seconds.
- Chrome draws a layer with `will-change: transform` at the screen's full sharpness, ignoring the scale of the page around it. The big layers are laid out at their true size (`fitPane`), or they'd have several times too many pixels.
- Only write to the page when something changed (`css`).
- Screens faster than 60 Hz get every second frame (`due`).

To check a change, record a trace in Chrome with the CPU slowed 6x. During a drive there should be almost no raster tasks. For the TV, start Chrome with `--force-gpu-mem-available-mb=24` and look for bare patches during a zoom.

## Tests

`app/test/tv_review_test.dart` covers the trips, the two anglers, the data, photo times and the server, with made-up sessions. `layout_test.dart` covers the setup screen. The page was checked in Chromium at 1920×1080 and as a phone on its side: real and made-up sessions, no fish, long names, 19 sessions and a place outside the built-in maps. The one-spot drive was checked there too, with made-up shores facing each way, sunset, sunrise and midday, no network, a boat at anchor, reduced motion, and phone and 4:3 screens. OpenFreeMap's tiles were stood in for, because the test machine can't reach them. It hasn't been seen on a real TV, a TV's browser or a Chromecast yet.
