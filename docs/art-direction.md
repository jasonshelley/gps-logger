# Art direction

The agreed look for the fishing game on the logger's screen and for The Big League app. Each section has two layers: what was decided in plain words, and the spec code follows. The game itself (rules, pages, achievements) is in [game.md](game.md).

It's kept up to date by the `art-direction` skill (`.claude/skills/art-direction/SKILL.md`): start a session with `/art-direction`. Mockups behind later decisions are in `design/explorations/`.

The sections below were first filled in on 2026-12-09 from what was already built on this branch (`src/ui.cpp`, `src/fonts/README.md`, `assets/backgrounds/` and the commit history). If the code and this file disagree, the code is right and this file gets fixed.

## Mood

Decided (confirmed by Jason, 2026-12-09).

A friendly retro fishing game on a lake. Pixel-art scenery sets the place and the time of day; on top of it, everything you read is smooth, round and chunky, like stickers: big white outlined numbers, a cartoon fish, rounded pills. The catch count is always the hero of the main page. Points and awards add fun around it but never take its place.

## References

- Jason's four lake pictures in `assets/backgrounds/` (morning, daytime, evening, night): pixel art, pine trees on both banks, cattails in front, hills behind, a sun or moon with streaky reflections, a wooden jetty between the two halves. These set the look for all scenery.
- **Cosy farming and village-life games** (picked 2026-12-09 over arcade, tackle-tin and park-poster styles): warm wood, cream labels with dark brown edges, soft and homely. The direction for what sits on top of the pictures. First version: wood-plank top bar `#6B4226` / `#5A361F`, cream `#FBECCB` tags and panels with a 2 px `#4A2C17` border and a hard 2 px shadow below (`design/explorations/2026-12-09-references/`, A). Since narrowed down into the sections below.

## Don'ts

- Blocky pixel text or digits. Jason found the pixel digits too blocky (2026-12-08), so the type is round.
- Letting points or leaderboards push the catch count off the main page.
- Big or constant animation. Only small regions move, and only while the screen is bright.
- From Jason's reactions on 2026-12-09 (`design/explorations/2026-12-09-dislikes/`):
  - **Toy box**: bright primary colours, rainbow coins, bubbly pill shapes, white outlines. Too childish.
  - **Office app**: greys, thin type, plain boxes, no fun.
  - **Gamer neon**: dark screen, glowing outlines, hollow neon numbers, sharp slanted shapes.
  - **Cute mascot**: big-eyed smiling characters, pink, hearts.
  - **Gloomy**: dark, washed-out, low-contrast colours.
  - Of the six tried, only **slot machine** (shiny gold coins, glows, sparkles, "+25!" bursts) is one he'd consider. Not chosen, but open to trying, for example for celebrations.

## Colour

**2026-12-10: moving away from brown.** Jason found the brown unattractive on the Standings page and picked a no-boards Awards page (C2 in `design/explorations/2026-12-10-awards/`). Built so far: the top bar is night navy `#15233A` with a `#0A1220` edge (no planks); tags have `#0A1220` edges and `#10202E` writing; **each angler's name tag is filled with their colour** (no dot), on every page; award coins are gold `#FFD24D` with an ink `#16324A` edge and symbol (the app keeps its cream coins for now); the page dots are cream with the current one gold. Boards and signs stay plain wood (the `#8A5A34` to `#6B4226` gradient, 2 px `#3B2313` edge, 3 px shadow) with cream writing, but **not flat**: a 1 px cream line (80%) 3 px inside the edge and a small nail in each corner (5 px, light grey to `#8C8478`, 1 px `#3B2313` edge, 5 px in). Picked 2026-12-10 after a honey-plank texture made the writing unreadable (`design/explorations/2026-12-10-wood/`, built and reverted) and four plain styles (`design/explorations/2026-12-10-panels/`: 3's line made thinner, with 4's nails).

Decided 2026-12-09 (cosy cabin), and built on the logger the same day (`src/ui.cpp`). The app still has its old look.

| Use | Colour |
|---|---|
| Wood: top bar, points planks, boards, signs | `#8A5A34` to `#6B4226` with faint grain; top bar planks `#6B4226` / `#5A361F` |
| Wood edges and shadows | Border `#3B2313`, shadow `#2A180C` |
| Cream: name tags, coins, page titles | `#FBECCB` |
| Brown on cream: text, borders, symbols | `#4A2C17` |
| Captions on wood | `#F3D9A4` with a `#3B2313` outline |
| Writing on wood | Cream `#FBECCB` with a `#3B2313` outline |
| Big numbers | White with a black outline and drop shadow |
| "Not saved" only | Red `#C62828`, border `#6B0000` |
| Battery when healthy | Green `#4CAF50` (orange or red when low: see Open questions) |
| Anglers | One of six: blue `#2196F3`, orange `#FF5722`, green `#4CAF50`, purple `#9C27B0`, teal `#009688`, pink `#E91E63` (`src/anglers.cpp`). Shown as the dot on the angler's cream name tag |

## Catches page: badges and a trip strip (2026-12-14, decided)

On the real screen the eucalypt picture looked washed out and nothing could be read without looking closely. Jason asked for "a total rethink": tying colours to the buttons was too hard, and the picture plus ribbons was "too crowded or too much detail that I can't actually see"; a plain scoreboard was "far too plain". He picked round 3's D (tackle badges) "but less like a game", then Da (no stripes behind), then B (status along the bottom), then: "the information I'd like to see is the trip. The GPS ... should be green all of the time when we're outdoors. It's just a check." Last, the edge line for the GPS and a trip light that is green on a trip. Rounds 1 to 9 are in `design/explorations/2026-12-14-glance/` (round9.png, T2 is the pick).

This replaces the picture, ribbons, coins and points on the two-angler Catches page. The other pages are unchanged for now.

- **Ground:** flat dark green `#162822`, no picture, no texture.
- **Top bar:** ink `#101824`, 26 px: the time at the left and the battery at the right, white.
- **Badges, one per angler:** a circle 116 px across, centres 89 px and 216 px from the top of the screen. Ink `#101824` edge 4 px, gold `#E6AA32` ring, face inset 12 px. The faces are the player colours: purple `#7440B4` for the first angler, light blue `#2FA0D8` for the second (`ANGLER_BUTTON_COLOURS`; red `#C4402C` and blue `#286EA0` until 2026-12-24). The count in the outlined white digits, centred on the face.
- **Name plates:** cream `#FFF4DE`, 2 px ink edge, 8 px corners, ink Fredoka name, centred on the bottom of the badge.
- **Trip strip along the bottom:** ink, 32 px tall, with a 3 px line along its top in the GPS colour, the same four as the status light and the other pages' border: green `#3CD264` with a good position, white `#F8FAFC` with a rough one (HDOP over 5), yellow `#FFC400` with none, red `#E63C32` when the GPS isn't answering or the card fails. This line replaces the coloured border on this page. In the strip: a 12 px trip light, green on a trip, white at the edge of home and grey `#78827E` at home; then on a trip the time since it started (`2:14`) on the left and the distance (`8.4 KM`) on the right, white Fredoka 20; at home `AT HOME` in grey, and `LEAVING` in white past the circle before the trip starts. When no point has been saved for 10 s, at home or on a trip, the light and the text say why instead: `NO GPS FIX` in the yellow, `NO GPS` or `NOT SAVING` in the red.
- **Seen from a distance** (Jason, 2026-12-28): the light does that, not the screen, so the border and line keep their size. Colour is the GPS, the number of pulses is the trip (README, "Status light"). Filling the background, a thick frame or the strip with the colour was drawn and not wanted.

## Ribbons and slate cards (2026-12-11, decided)

On the real screen the cream canvas boards were "far too bright and the writing fades into the background". Jason then supplied a new background, two ribbon banners and a style guide (all from Gemini), and picked **A, his ribbons** over the guide's slate pills (`design/explorations/2026-12-11-ribbons/`). This replaces the painted look below for the background, boards, tags and digits; the painted gold medals stay.

- **Background:** `assets/backgrounds/painted/eucalypt.jpg`, an illustrated eucalypt creek at golden hour with a rowboat bottom left. Cut from the bottom of the picture so the boat stays whole; relit for morning, daytime and night by `regrade()` (golden hour is as drawn). The bottom 42 px of the page is kept clear for the boat and reeds; the name tags sit at rows 55 and 175 of the page.
- **Name tags and page titles:** Jason's ribbons (`assets/ribbons/`, cut out and sized by `tools/make_ribbons.py`: 150 px wide behind 16 px writing, 88 px behind 12 px). The gold ribbon for titles; an angler's tag is a white copy of it washed 50% with their player colour (2026-12-24; over the gold, light blue turned green). All writing umber `#3B2A20`.
- **Cards (boards, signs):** slate `#1E262B` at 85% (solid for the catch sign and undo panel, which cover the count), 2 px gold `#D4AF37` edge, 11 px corners. White `#F8FAFC` writing, gold `#D4AF37` captions, green `#2ECC71` for good. Top bar slate `#1E262B`.
- **Big numbers:** white `#F8FAFC`, charcoal `#14191D` outline and shadow (`tools/make_scenes.py`).

## Painted look (2026-12-10, replaced on 2026-12-11 except the medals)

Jason, after seeing one full-screen painting from Gemini: "It appears to have moved towards an oil painting. I'd like to explore that theme across the screens." He picked **A's numbers with C's name badges** (`design/explorations/2026-12-10-oil/`). After a first round of flat panels ("none of those really capture the oil painting style") he picked **B, primed canvas** for the boards and signs, with painted gold medals (`painted2-*` in the same folder).

- **One painting behind both counts**, no split: the name tags carry each angler's colour. Source `assets/backgrounds/painted/sunset.jpg` (the oil-painted sunset estuary, below its navy strip). Morning, daytime and night are the same painting relit in `tools/convert_backgrounds.py` (`regrade()`): daytime swaps the sky for light blue and cools the water, morning is a paler pink, night is dark blue with most colour gone. Flash is unchanged (one 166 x 288 picture per daypart). The app still has the two-scene pictures.
- **Big numbers (A):** cream `#FFF6E6`, 3 px dark umber `#3B2A20` outline (2 px on the small digits), umber shadow at 55% 3 px down and right (`tools/make_scenes.py`). Replaces white with a black outline.
- **Boards and signs (B):** primed canvas instead of wood: a seamless 96 x 48 patch of cream `#EDE0C6` paint in soft horizontal strokes over a faint weave, tiled across the board, with 10 px brush-end strips over the left and right edges so they end raggedly (0-6 px) and stick out past the box. No border, nails or shadow. Writing on canvas is ink `#2B2A3F`, captions brown `#7A5A48`, HDOP-good green `#4E7D34`. The battery is outlined in ink on canvas. The "not saved" sign drops the canvas for plain red. Award captions are small canvas scraps with ink writing. All drawn by `tools/make_paint.py` (`src/paint_assets.c`, about 31 KB).
- **Medals:** flat painted gold coins `#D9A640` (brush strokes, no light or glint) with an uneven umber `#3B2A20` rim and the symbol in umber, 46 x 46 with alpha (`medal_paint`, same tool). On the Awards page each angler's half is one canvas board: name tag at the top, then the medals and their names in plain ink writing; the "x2" badge is flat ink with canvas writing. The small coins on the Catches page are still the earlier gold ones.
- **Everything flat** (Jason: "everything else is flat, but the badges have depth"): name tags and page titles are canvas swatches with brush-stroke ends too, no outline or shadow; an angler's tag is the canvas painted over 80% in their softened colour (`bg_img_recolor`). Only the big numbers keep their outline and shadow.
- **Name tags (C, then flattened the same day):** ink `#2B2A3F` writing; the outline and shadow were dropped for the canvas swatch below. Angler colours on the tags are softened to sit in the painting (`muted()` in `src/ui.cpp`: 43% colour, 42% warm grey of the same brightness, 15% cream, then pulled toward ochre): the green button becomes `#589450`, the yellow `#D8B450`. The bright colours stay on the catch banner and in the app.

## Type

Decided (as built):

- **Fredoka Bold everywhere on the logger**, pre-built at 12, 16, 20, 24, 36, 48 and 72 px (`src/fonts/README.md`). 36 px and up carry digits only.
- **Big numbers are white with a 4 px black outline and a drop shadow**, so they read on any picture or colour. The catch counts on the two-angler pictures are images in this style (`tools/make_scenes.py`).
- Press Start 2P and Montserrat are retired.
- LVGL can't outline text, so on the logger cream writing on wood is plain cream; big titles on the catch sign (CATCH!, NOT SAVED) get a dark copy 1 px right and 2 px down behind them instead.

## Shape and spacing

Decided 2026-12-09 (cosy cabin), and built on the logger the same day.

- A 26 px wooden top bar across every page: time and battery in cream.
- Angler names sit in cream name tags with a dot in their colour (2 px brown border, 8 px corners, 2 px hard shadow).
- **On Scores, Boat, Trip and Details, information sits on wooden boards** over the picture (picked over cream panels, one notice board, and no panels; `design/explorations/2026-12-09-other-pages/`, B): the boards' wood, 2 px `#3B2313` border, 6 px corners, 3 px `#2A180C` shadow, 8 px in from the screen edges with 8 px between boards. Writing on them is cream with a brown outline, captions Fredoka 12; numbers in the outlined white digits. Each page's title sits in a cream tag centred at the top (Fredoka 16). Award lines on Scores are a 15 px coin and the award name, the older ones dimmed.
- A row of dots near the bottom shows where you are in the page cycle: 6 px cream dots with a brown edge, the current one a 16 px wooden bar.

## Icons and imagery

Decided (as built):

- **Scenery is pixel art**: the four time-of-day lake pictures, picked by sun times from the last GPS fix (`src/daypart.*`).
- **Things in front are smooth cartoons in the digits' style**: white, thick black outline, soft drop shadow. So far: the fish on the catch banner (`tools/make_fish.py`) and the battery on the Trip page.
- One, three or four anglers still get the earlier flat retro tiles with stepped waves, a pixel fish and square bubbles, not the lake pictures.

### Style block for image prompts

**Draft, read from the existing pictures. Confirm with Jason before relying on it.** Every Gemini / Nano Banana prompt for scenery starts with this paragraph, word for word:

> Pixel art in a 16-bit game style, chunky visible pixels, no anti-aliasing and no outlines on the scenery. A calm lake framed by dark green pine trees on both banks, cattails and reeds in the foreground, soft rolling hills on the horizon. Water drawn as flat horizontal streaks that reflect the sky. Warm, saturated but limited palette, flat bands of colour, no dithering noise, no text.

## Logger screen

- **Two pages: Catches > Details > Catches** (Jason, 2026-12-29: the other pages "will never get used"; the philosophy is that it must "just work"). Awards, Trip and Session are gone, and so are the page dots. What this file says about those pages is kept as history.
- **Both anglers get the same share of the screen** (Jason, 2026-12-09). Spec: the jetty sits in the middle of the space under the top bar, the two halves of water are the same height, and nothing (award strip, panel) covers either half. Built 2026-12-09: `tools/convert_backgrounds.py` crops each picture so the jetty is in the middle (morning 132/132 px of water, daytime 125/125, evening 130/131, night 130/130).
- **No "latest award" on the Catches page** (Jason, 2026-12-09). Instead **each angler's awards show as badges in their half**, building up through the trip, so a big day shows lots of badges. **Every award is its own coin, stacking up both sides of the count** (picked 2026-12-09 over a row of one coin per kind, pins on the name board, and coloured gems). Spec: cream `#FBECCB` coins, 15 px, 1.5 px `#4A2C17` border and a 1 px hard shadow below, a brown symbol per award (`design/explorations/2026-12-09-badges/`, B, which has the 15 symbols); two columns each side of the count, filling from the bottom up, about 20 per angler.
- **Name tags sit near the top of each half, in the same place in both halves; points are out of the name tag and sit under the catch count** (Jason, 2026-12-09). **The points sit on a little wooden plank** that matches the top bar, with the name tags staying cream (picked 2026-12-09, after also trying all-wood, all-cream and no-box versions to cut down the kinds of thing on screen; Jason preferred the mix as it was). Spec, each half 133 px of water with its top at `t`: name tag near `t + 6`, centred over where the picture's own pill was so it hides the painted-out patch (cream `#FBECCB`, 2 px `#4A2C17` border, 8 px corners, 2 px hard shadow, Fredoka 16 with an 8 px dot in the angler's colour); count in the 72 px outlined digits at `t + 32`; points plank centred at `t + 108` (Fredoka 12, cream text with a 2.5 px `#3B2313` outline, wood `#8A5A34` to `#6B4226` with faint grain, 1.5 px `#3B2313` border, 3 px corners, 2 px `#2A180C` shadow); coins in columns at x 8, 26, 131 and 149, bottom row at `t + 112`, rows 19 px apart going up (`design/explorations/2026-12-09-badge-layout/`, B3).
- **Catch banner: a wooden sign over the catcher's half only** (picked 2026-12-09 over a cream window, the angler-colour window with a gold-ray coin drop, and no window; `design/explorations/2026-12-09-catch-banner/`, C). The Catches page stays on screen and the other angler's half never moves. Spec: the sign covers the catcher's half (10 px in from each side, from 8 px below the top of the half to just above the jetty, about 122 px tall), wood `#8A5A34` to `#6B4226` with faint grain, 2 px `#3B2313` border, 6 px corners, 3 px `#2A180C` shadow. Ordinary catch: CATCH! (Fredoka 24, cream with a 4 px `#3B2313` outline), the new count in 48 px outlined digits, then "SAVED · HOLD TO UNDO" (Fredoka 12, cream, outlined). A catch with awards: CATCH!, then for each award in turn a 44 px cream coin (3 px `#4A2C17` border) with the award's name (Fredoka 16, two lines if needed) and "+25 PTS" (12) beside it, and dots showing which award of how many. When the sign lifts, the new coins are already in his columns. Built 2026-12-09 for two anglers; one, three or four anglers still get the full-page banner. The big coin is an LVGL circle with a 26 px symbol image on it; all the coin images together (`tools/make_coins.py`, `src/coin_assets.c`) take about 43 KB of flash.
- **Undo and "not saved" signs: quick and plain** (picked 2026-12-09 over driftwood grey, a pinned notice, and the same sign crossed out; `design/explorations/2026-12-09-undo-signs/`, D). **Undo**: a small wooden sign (same wood and edges as the catch sign, about 112 x 70 px, centred in the catcher's half) with just an undo arrow (26 px, cream) and the new count in 48 px outlined digits. No words, no fuss about awards: any coins the catch earned quietly disappear from his columns. **Not saved**: the full catch sign in red `#C62828` with a `#6B0000` border and `#4A0000` shadow, "NOT SAVED" (Fredoka 24, white with a 4 px `#6B0000` outline) and "That catch didn't count. / Check the SD card." (Fredoka 12, white). **Red is kept for this alone**: nothing else in the game uses it, so it can't be missed. Built 2026-12-09.
- **Awards replaces Standings** (Jason, 2026-12-10, `design/explorations/2026-12-10-awards/`, C2). Two anglers: no boards and no title, each angler's half of the picture with their name tag (their colour, the name at 16 and "11 FISH" at 12 beside it) where the Catches tag sits, then a 40 px gold medal per kind of award earned this session (3 px ink edge, 2 px `#0A1220` shadow, the 26 px symbol), its name under it in a small white-on-dark pill (`#0A1220` at 70%), and a white "x2" badge on the medal when earned more than once. Medals are centred across the half; with three, long names go on two lines and the slots tighten. Same medals for both anglers: the colour is on the name tag only. "NO AWARDS YET" in the same pill when there are none. One, three or four anglers keep the ranked boards. At session end the WINNER medal appears and the page stays up until a press.

## The Big League app

**Lake banner** (picked 2026-12-09 over leaving it as it is, game parts only, and cabin all through; `design/explorations/2026-12-09-app-home/`, D). The home screen opens with the lake picture for the time of day as a big banner, the app bar and trip meter over it in white, with the counts in the logger's outlined digits. Below it, plain warm cards: background `#FBF7EF`, white cards with a 1 px `#EADFCB` edge, trip names in Fredoka, day labels in `#8A5A34`, angler chips on `#F3E6C8`, each trip's points and award coins beside the angler. The Sync button is a cream `#FBECCB` button with a 2 px `#4A2C17` edge and hard shadow.

**The banner is laid out like the logger's screen** (picked 2026-12-09 over the plain banner, a shorter banner and cabin-edged cards; `design/explorations/2026-12-09-app-banner/`, D3). Spec: banner 330 dp tall, the picture cropped between its blank name pills (or painted out, as on the logger), a dark gradient top and bottom for legible white text. Under the app bar: TRIP METER (Fredoka 14, 1 px letter spacing) with "Since ..." and Reset. Then one column per angler, side by side: cream name tag (as on the logger), count in the outlined Fredoka digits at 56 dp, points on a wooden plank, award coins (16 dp) wrapping underneath. Along the bottom of the banner, a 30 dp wooden strip with distance and time on the water in cream Fredoka with a brown outline. Cards below stay plain and warm, as above. Dark theme not designed yet.

**Trip screen: lake scoreboard** (picked 2026-12-09 over warm-and-plain, a cream cabin sheet, and a badge wall; `design/explorations/2026-12-09-app-trip/`, B). The map stays as it is, with its floating round buttons. The sheet over it is warm `#FBF7EF` with a 24 dp top radius: day label, trip name in Fredoka 24, times, then the replay row (wooden play button, slider, speed). Next, full-width, a 210 dp scoreboard on the lake picture for the time of day the trip started: one column per angler with the cream name tag, the trip's count in the 56 dp outlined digits, points on a wooden plank and the award coins; along its bottom a 28 dp wooden strip naming the winner with the Trip Winner coin. So who won shows without scrolling. Below: the stats tiles (white, 1 px `#EADFCB` edge), "Every award" as a card listing each award with its coin, who, time and `+points`, then the catches, where each catch card shows the coins that catch earned with their names. This replaces the separate Match report card.

Built 2026-12-09 for the light theme (`app/lib/ui/cabin.dart` for the shared pieces, `meter_cards.dart` for the banner, `trip_scoreboard.dart` for the trip screen). The app uses the logger's own lake pictures, with their pills painted out (`tools/convert_backgrounds.py` writes `app/assets/backgrounds/`), the coin symbols from `tools/make_coins.py` (`app/assets/coins/`) and Fredoka (`app/assets/fonts/`). The banner shows the lake above the jetty. Each trip card also shows each angler's points and coins. The dark theme keeps the original teal Material look until it's designed.

## Open questions

- The app's dark theme.
- Red is now reserved for "not saved", but the battery in the top bar still turns red when low, and the time pill turns red with "SD error". Should those keep red (both are real problems) or change?
- Should one, three and four anglers get the lake pictures too, instead of the older flat tiles?
- What do the screens still to come look like: the Season Champion screen and the season tally (see the design doc linked from [game.md](game.md))?
- Does the draft style block above produce pictures that match the existing four?

## Decision log

| Date (Sydney) | Decision | Where |
|---|---|---|
| 2026-12-08 | Retro look; pixel-art lake scene for two anglers, navy time bar | commit `e151ad9` |
| 2026-12-08 | Jason's four time-of-day lake pictures replace the generated scenery | commit `f703e3f` |
| 2026-12-08 | Catch digits become round Fredoka Bold, outlined, after the pixel digits felt too blocky | commit `1713bed` |
| 2026-12-09 | Fredoka on every screen; cartoon fish on the catch banner | commit `b4d19ca` |
| 2026-12-09 | Retro style (picture, time bar, title pill, navy panels, page dots) on every logger page | commit `537d592` |
| 2026-12-09 | Cartoon battery in the digits' style on the Trip page | commit `8327e63` |
| 2026-12-09 | This guide written from what was built; style block awaits Jason's confirmation | this file |
| 2026-12-09 | Mood confirmed as written | Jason, in the first art direction session |
| 2026-12-09 | Cosy cabin (warm wood, cream labels) is the best fit so far, over arcade, tackle tin and park poster | `design/explorations/2026-12-09-references/` |
| 2026-12-09 | Cosy cabin A kept as first drawn, over more wood, lighter and angler-colour variations | `design/explorations/2026-12-09-cosy-cabin/` |
| 2026-12-09 | Both anglers get the same share of the screen | `design/explorations/2026-12-09-equal-halves/` |
| 2026-12-09 | No latest-award strip on Catches; each angler's awards show as badges in their half instead | Jason, after `design/explorations/2026-12-09-equal-halves/` |
| 2026-12-09 | Badges: every award its own coin, up both sides of the count | `design/explorations/2026-12-09-badges/` (B) |
| 2026-12-09 | Name tags near the top, same place in both halves; points move from the name tag to under the count | Jason, after `design/explorations/2026-12-09-badges/` |
| 2026-12-09 | App: lake banner home screen, warm plain cards below | `design/explorations/2026-12-09-app-home/` (D) |
| 2026-12-09 | App banner laid out like the logger (name tags, big counts, planks, coins, wooden strip) | `design/explorations/2026-12-09-app-banner/` (D3) |
| 2026-12-09 | App trip screen: lake scoreboard at the top of the sheet; coins on catch cards | `design/explorations/2026-12-09-app-trip/` (B) |
| 2026-12-09 | Catch banner: wooden sign over the catcher's half only, big coin per award | `design/explorations/2026-12-09-catch-banner/` (C) |
| 2026-12-09 | Undo: small sign with arrow and new count; not saved: red sign, red reserved for it alone | `design/explorations/2026-12-09-undo-signs/` (D) |
| 2026-12-09 | Scores, Boat, Trip, Details: wooden boards, cream title tag, cream-and-wood page dots; navy, gold and pale blue retired | `design/explorations/2026-12-09-other-pages/` (B) |
| 2026-12-09 | Don'ts: toy box, office app, gamer neon, cute mascot, gloomy; slot machine is the only one he'd consider | `design/explorations/2026-12-09-dislikes/` |
| 2026-12-09 | Points on a wooden plank, name tags stay cream (B3), kept over all-wood, all-cream and no-box versions | `design/explorations/2026-12-09-badge-layout/` (B3), `design/explorations/2026-12-09-fewer-pieces/` |
| 2026-12-09 | New catch backgrounds Jason made in Gemini: green gum-tree creek on top, yellow sandy estuary below, a thin dark line between (no jetty); replaces the pine-lake pictures and the evening options A/B/C | `assets/backgrounds/`, `tools/convert_backgrounds.py` |
| 2026-12-10 | Player colour on the name tags (tag filled with the colour), over a colour wash, coloured water or a coloured frame | `design/explorations/2026-12-10-player-colour/` (D) |
| 2026-12-10 | Plank texture tried and rejected (writing unreadable); plain wood kept, with a thin cream line inside the edge and corner nails | `design/explorations/2026-12-10-wood/`, `design/explorations/2026-12-10-panels/` |
| 2026-12-10 | Awards page replaces Standings: medals in each angler's own half, no boards, no ribbons; navy top bar and gold coins replace the brown | `design/explorations/2026-12-10-awards/` (C2) |
| 2026-12-10 | One painting behind both counts instead of the split (name tags carry the colour); Jason's oil-painted sunset estuary, relit for the other times of day | `design/explorations/2026-12-10-single-scene/`, `design/explorations/2026-12-10-oil/` |
| 2026-12-10 | Oil-painting theme: A's numbers (cream, umber outline) with C's name badges (ink edge, softened angler colours) | `design/explorations/2026-12-10-oil/` |
| 2026-12-10 | Flat painterly panels rejected; boards and signs become primed canvas with brush-end edges, medals painted gold (B). Replaces the wooden boards with line and nails | `design/explorations/2026-12-10-oil/` (painted2, B) |
| 2026-12-11 | Cream canvas boards too bright on the real screen; dark options shown, then Jason's own eucalypt background, ribbon name tags (A) and style guide's slate cards with gold edges and white digits replace the painted look (medals kept) | `design/explorations/2026-12-11-dark-boards/`, `design/explorations/2026-12-11-ribbons/` (A) |
| 2026-12-14 | Catches page rethought for reading at a glance: two tackle badges on plain dark green, a trip strip along the bottom (trip time and distance, green trip light), GPS as a thin line on the strip | `design/explorations/2026-12-14-glance/` (round 9, T2) |
| 2026-12-24 | Player colours purple and light blue everywhere (lighter tints in the replay and score card), over pink and blue or keeping red/blue and green/yellow. Red, yellow and green now only mean status, to go with the RGB status light | PR 24 |
| 2026-12-29 | Awards, Trip and Session pages removed from the logger, with the page dots and the end-of-session scores: only Catches and Details are left | Jason, 2026-12-29 |
