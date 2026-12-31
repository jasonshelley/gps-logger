# Screen fonts

Every screen uses Fredoka Bold (SIL Open Font License), the catch digits' font,
generated with [lv_font_conv](https://github.com/lvgl/lv_font_conv) at 4 bpp
(smooth edges). The 12-24 px fonts also carry LVGL's Bluetooth and right-arrow
symbols from its FontAwesome file.

| File | Size | Glyphs | Used for |
| --- | --- | --- | --- |
| `font_fredoka_72.c` | 72 px | `0-9` | counts on the tiles (one angler), the catch banner |
| `font_fredoka_48.c` | 48 px | `0-9 % space` | the firmware update's percentage |
| `font_fredoka_36.c` | 36 px | `0-9 . - % space` | trip distance, leaderboard points, counts with three or four anglers |
| `font_fredoka_24.c` | 24 px | printable ASCII + 2 symbols | screen titles, notices |
| `font_fredoka_20.c` | 20 px | printable ASCII + 2 symbols | the time, titles, names, award names |
| `font_fredoka_16.c` | 16 px | printable ASCII + 2 symbols | details values, Transfer text |
| `font_fredoka_12.c` | 12 px | printable ASCII + 2 symbols | captions |

To regenerate (font file `fredoka-latin-700-normal.woff` from the
`@fontsource/fredoka` npm package; FontAwesome from lvgl's
`scripts/built_in_font/`):

```
npx lv_font_conv@1.5.2 --bpp 4 --format lvgl --lv-include lvgl.h --no-compress \
  --font fredoka-latin-700-normal.woff --size 20 -r 0x20-0x7E \
  --font FontAwesome5-Solid+Brands+Regular.woff --size 20 -r 0xF293,0xF054 -o font_fredoka_20.c
npx lv_font_conv@1.5.2 --bpp 4 --format lvgl --lv-include lvgl.h --no-compress \
  --font fredoka-latin-700-normal.woff --size 72 -r 0x30-0x39 -o font_fredoka_72.c
```

The catch counts on the two-angler backgrounds are images, not a font:
`tools/make_scenes.py` draws them into `src/scene_assets.c` from Fredoka Bold
(converted to TTF), smooth white with a black outline and shadow:
`python tools/make_scenes.py Fredoka-Bold.ttf`. The catch banner's fish comes
from `tools/make_fish.py` (`src/fish_assets.c`). The backgrounds come from
`tools/convert_backgrounds.py`.
