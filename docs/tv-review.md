# TV score review

A video game style look back at the fishing, made for the TV after a session. **TV review** in Catch Log opens it, from the trip screen or from the TV button at the top of the home screen (the latest session). Jason asked for it on 2026-12-26: like the replay, but with more data and stats, per session, per day and for the trip, with the map as the centrepiece everywhere.

## What it shows

The map fills the screen on every page, with the scores and stats on top.

| Level | Screens |
|---|---|
| Session | the boat drive, the final score, drift by drift, head to head |
| Day (with two sessions or more) | the score, who was in front, drifts with a fish, head to head |
| Trip (over a day) | the score, who was in front, every session (pick one to open it), best drifts, head to head, medals |
| Season (with more sessions that year) | the score and places fished on the coast, fish each month |

It plays through by itself. Arrows move between screens and levels, OK pauses the drive or starts and stops playing, `m` mutes and `f` fills the screen. On a phone, tap the sides to move and the middle to pause or play.

**The boat drive** runs at one steady 60× (`DRIVE_X`): an hour on the water takes a minute, motoring and drifting alike. Jason, 2026-12-26: "much slower as well with no speed up for the motoring. That builds tension." It comes before the score, so nobody knows the result until full time. The camera moves in for drifts of six minutes or more and out for the runs between. It stops 2 s for each fish (one whistle) and 4 s for each photo. A gap of over 5 minutes (logger off) is skipped. A train horn starts and ends it. If the logger stayed on after the boat was put away, the session ends there: over 10 minutes still at the end, with no fish, in a session that went somewhere.

**Photos** come up when the boat reaches the time they were taken. They're placed by time, never by the photo's own location, which can be far out. Photos within 90 s of each other are one stop, of four at most, and each stop leaves a camera on the map. They come from the phone's gallery (with photo access), and **Add photos** copies in ones the gallery no longer has, such as those in OneDrive. An added photo's time comes from its file name (`20230224_065417.jpg`), else its EXIF date. Photos from 5 minutes before a session to 30 minutes after it count.

**The rules** are the game's ([game.md](game.md)): no points, no shared totals, awards to each angler. The winner is whoever has the most fish. Only what the logger records is used. Durations are rounded to 5 minutes, because a press is often late. Two anglers play: those with the most fish, in button order. Anyone else is named with their fish at the bottom.

**Drifts** follow the replay's rule ([replay.md](replay.md#pace)), except that sitting within 60 m with no fish (at the ramp, say) isn't one.

**A trip** is the sessions away from home (over 100 km from it) within 100 km of each other and no more than 3 days apart, up to two weeks either side. At home, a trip is a day.

## Getting it on the TV

- **Chromecast:** **Cast to the TV** opens Google Home, where **Cast my screen** mirrors the phone. Samsung's own Smart View leaves Chromecasts out. The phone is then the remote.
- **No Chromecast:** **Show the address** gives an address to type into the web browser of a TV or laptop on the same Wi-Fi. The phone serves the page itself, so its screen has to stay open.

`ReviewServer` (`app/lib/core/review_server.dart`) serves the page and photos to the app's own web view at `127.0.0.1`, and to other devices only while the address is showing. The address ends in a four-digit code, and 30 wrong codes stop the sharing. Nothing goes to the internet. It's plain http inside the Wi-Fi, so anyone on it who has the address can watch.

## How it's built

- `app/assets/review/index.html` is the whole page. `reviewPage` (`app/lib/data/tv_review.dart`) fills in its three marks: the font, the built-in maps and the data. `reviewData` says what the data is.
- `app/assets/review/ground.json` is the built-in map: Sydenham Inlet, the coast from the South Australian border to the mid north coast of NSW, and place names. It works offline. `tools/make_review_ground.py` makes it from Overture Maps (OpenStreetMap data, credited on screen). Anywhere else the page uses MapLibre and OpenFreeMap's tiles, which need the internet.
- `app/lib/ui/tv_review_screen.dart` has the setup screen and the full-screen player. `ReviewChannel.kt` opens Google Home and keeps the screen on.

## Tests

`app/test/tv_review_test.dart` covers the trips, the two anglers, the data, photo times and the server, with made-up sessions. `layout_test.dart` covers the setup screen. The page was checked in Chromium at 1920×1080 and as a phone on its side: real and made-up sessions, no fish, long names, 19 sessions and a place outside the built-in maps. It hasn't been seen on a real TV, a TV's browser or a Chromecast yet.
