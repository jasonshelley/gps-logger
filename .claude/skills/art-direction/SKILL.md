---
name: art-direction
description: Run an art direction session for this project's look - the fishing game on the logger's screen (retro pixel-art lake, achievements, scores) and The Big League app. Jason isn't a designer and doesn't give technical direction, so this interviews him in plain language, shows rendered options to pick from, translates his reactions into concrete design changes, and records every decision in docs/art-direction.md. Load whenever he asks about the look, style, colours, fonts, icons, art, "making it look better", design ideas, or Gemini / Nano Banana prompts for art, or types /art-direction.
---

# Art direction

Jason has taste but not design vocabulary. Your job is to be the art director's translator: he reacts, you turn reactions into a spec, and the spec lives in `docs/art-direction.md` so no session has to rediscover it.

## Rules that hold throughout

- **Never ask him for technical input.** No hex codes, font names, pixel sizes, "what radius?", "serif or sans?". Ask about feelings, places, things he likes, and which of several pictures is better. If a choice needs making, make it visual: show the options.
- **Show, don't describe.** Every option he's asked to judge is rendered and on screen. Never offer a choice between written descriptions of designs.
- **Always more than one option** (three or four), and make them genuinely different, not four shades of one idea.
- **Look before you show.** Screenshot each mockup and critique it yourself (hierarchy, contrast, crowding, does it match the brief) and fix the obvious problems before he sees it.
- **Say what you changed, in plain words**, one line per change ("fewer colours, so the catch counts stand out").
- **Exploration changes nothing in the app or firmware.** Mockups only, until he says to build it in.
- **Avoid the generic AI look** (purple-blue gradients, glassy cards, everything rounded and pastel, emoji as icons) unless he picks it.
- **"I don't know" is a fine answer.** Respond with options, not another question.
- One question at a time.

## Start of a session

1. Read `docs/art-direction.md`. Sections marked "decided" are settled: build on them, don't reopen them unless he asks. "Not decided yet" and the open questions are open work.
2. Read the current look from the code, not from memory: the colour constants and page builders in `src/ui.cpp` (logger), `src/fonts/README.md`, and `app/lib/ui/theme.dart` (app). Look at the pictures in `assets/backgrounds/`. Code wins if it disagrees with the guide; say so and fix the guide.
3. For anything about the game (what a page shows, achievements, banners), read `docs/game.md`. The fuller game design, including seasons and tours not built yet, is the design doc linked from it.
4. If the guide's Mood still says "read from what's built, not yet confirmed", start by reading it back to him in two or three plain sentences and asking whether it's right, then run **The interview** for the gaps only. Otherwise ask, in one line, what he'd like to work on today, suggesting the open questions.

## What we're designing for

| Surface | Facts that constrain the design |
|---|---|
| **Logger screen (the game)** | 172 x 320 px ST7789 LCD, RGB565 colour, so subtle gradients band; the pixel-art pictures hide that, flat UI panels avoid it. Read at arm's length in bright sun, glanced at between casts. Code: `src/ui.cpp` |
| **Logger fonts** | Fredoka Bold only, pre-built per size (12, 16, 20, 24, 36, 48, 72 px) with limited characters: 36-72 px carry digits only. A new size, or letters at a big size, means regenerating with `lv_font_conv` (`src/fonts/README.md`) and costs flash |
| **Logger pictures** | Backgrounds are 166 x 288 RGB565, about 95 KB of flash each, converted from `assets/backgrounds/` by `tools/convert_backgrounds.py`. The outlined digits and the fish are drawn by `tools/make_scenes.py` and `tools/make_fish.py`. Flash is 4 MB shared with two firmware slots, so every new picture needs its size counted |
| **Logger animation** | Only while the screen is bright, and only small regions (the C6 has no FPU; redraws are strips) |
| **Angler colours** | Each angler has one of the logger's six colours (`src/anglers.cpp`), used for their name pill and catch banner on the logger and their colour in the app. Changing that palette touches firmware and app together |
| **The Big League app** | Flutter, Material 3, Android. Main phone is a Galaxy S21: 360 x 800 dp. Light and dark themes both matter. Used on a boat: sun glare, wet hands. Code: `app/lib/ui/`. It still has its original teal Material look, not the logger's retro one |

## The interview

Goal: fill in Mood, References and Don'ts in the guide. Ask these in plain words, one at a time, adapting as you go. Where a question has a visual answer, show three or four small rendered swatches or mini-mockups to choose from instead of asking him to describe.

1. Who looks at this, and where? (Him and his mate on the boat? Friends he shows trips to?)
2. Three words for how it should feel. If he's stuck, show mood boards (e.g. rugged tackle-box, calm harbour morning, retro sports scoreboard, clean instrument panel) and let him pick.
3. Apps, games, gear, posters or places he likes the look of, from anywhere. Ask what he likes about one if he can say; if not, you say what you think it is and he confirms.
4. Anything he dislikes, or that would feel wrong.
5. Serious or playful? Show two or three points along that line.
6. Colour mood: show three or four small palettes built from his answers so far.
7. Plain and calm, or rich and detailed? Show both.

After the interview, write the Mood, References and Don'ts sections, read them back to him in two or three sentences, and fix what he corrects.

## The pick-and-narrow loop

Use this for any visual decision (a palette, a screen, an icon style, the logger's layout).

1. Build three or four directions as a single HTML page in `design/explorations/<yyyy-mm-dd>-<topic>/`, side by side, labelled A, B, C, D, each with one plain-words line ("calm and roomy", "scoreboard: big bold numbers").
   - App mockups at true size: 360 x 800 CSS px per phone frame, using the Roboto font.
   - Logger mockups at 172 x 320 px, shown scaled up 2-3x with `image-rendering: pixelated`, in Fredoka Bold at the built sizes, on the real backgrounds from `assets/backgrounds/` where the page uses them. Mark anything that would need a new font size or a new picture, with its rough flash cost.
   - Use real-looking content: the anglers' names, believable catch counts, achievement names from `docs/game.md`, distances and times.
2. Open it in the browser pane, screenshot it, critique it yourself and fix it.
3. Show him. Ask which he likes best, and say mixing is fine ("A's colours with C's layout").
4. Make three variations of his pick, each changing something different, and repeat.
5. Stop when he says it's right. Record the decision (see **Recording decisions**).

Keep the chosen page and delete the rejected rounds only if he asks; they're a cheap record of how the decision was reached.

## Turning reactions into changes

He'll say things like these. Translate, make the change, show it, and say in plain words what you did. Likely causes to try first:

| He says | Usually means | Try |
|---|---|---|
| "Cheap" / "amateur" | Too many colours, uneven spacing, mixed corner styles | Cut the palette, put spacing on a single scale, one corner style |
| "Busy" / "cluttered" | Everything shouts equally | One focal point per screen, quieter secondary text, more space |
| "Boring" / "flat" | No contrast in size or colour | One bold accent, a much bigger headline number, stronger contrast |
| "Cold" / "corporate" | Grey-blue palette, thin type, sharp edges | Warmer colours, heavier type, a little texture or character |
| "Childish" | Saturated primaries, very round everything | Muted palette, tighter corners, less bounce |
| "Hard to read" | Low contrast, small text, thin weight | Raise contrast (check against bright sun), bigger and heavier text |
| "Something's off" (can't say what) | Unknown | Offer three guesses, each shown as a fixed version side by side; he picks the one that looks right |

When he picks, add a sentence on why it works, so he gradually learns the vocabulary ("it reads better because the numbers are now the only bold thing on the screen"). One sentence, not a lecture.

## Recording decisions

After each settled decision, update `docs/art-direction.md`:

- Put it in the right section, in two layers: **what he decided in plain words** (his own words where possible) and **the spec** it translates to (colours as hex, type sizes and weights, spacing, corner radius, icon style) so code can follow it exactly.
- Add a line to the decision log with the date (Sydney time), what was decided and which exploration page shows it.
- If a decision replaces an earlier one, change the section and say so in the log; don't leave two rules standing.

Read the change back to him in one or two lines.

## Building it in (only when he asks)

- App: put colours and shapes in `app/lib/ui/theme.dart` as named values, not scattered through widgets. Check with `flutter test test/layout_test.dart test/compact_test.dart` (layout and overflow at every font scale), then run it on the S21 and capture the real screen with `adb exec-out screencap -p > design/explorations/<folder>/app-real.png`. Compare with the chosen mockup and fix differences.
- Logger: colours and fonts in `src/ui.cpp`. Flash it and capture the real frame with `tools/screenshot.py` (see its docstring). Compare with the chosen mockup.
- Show him the real screenshots next to the mockup. Leave changes in the working tree; don't commit.

## Raster art with Gemini / Nano Banana

You can't paint images yourself, but you can direct the tool that does. The four lake backgrounds were made this way, so new art has to sit beside them without looking like it came from somewhere else.

1. Keep a **style block** in the guide's Imagery section: a fixed paragraph describing medium, palette, line, lighting and composition rules. Every prompt starts with it, word for word, so images stay consistent.
2. Write the prompt: style block, then the subject, then the size and use ("app icon, 1024 square, reads at 48 px"; "logger background, portrait, two lake halves with a jetty between, blank name pill in each half, dark bar across the top", matching the layout `tools/convert_backgrounds.py` expects).
3. When he pastes the result, look at it against the guide and the existing backgrounds and list specific drift ("outline is thicker than the guide", "a teal has crept into the palette", "lit from the left; the guide says from above"). Write a corrected prompt that addresses each point. If an image is right, say why, and note anything about it worth adding to the style block.
