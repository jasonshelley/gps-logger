# Screen fonts

Generated with [lv_font_conv](https://github.com/lvgl/lv_font_conv) from Press Start 2P,
a pixel font (SIL Open Font License), 1 bpp so the pixels stay crisp:

| File | Size | Glyphs | Used for |
| --- | --- | --- | --- |
| `font_pixel_64.c` | 64 px | `0-9` | counts on the tiles (one angler, or long counts), the catch banner |
| `font_pixel_32.c` | 32 px | `0-9 . - space` | trip distance, counts with three or four anglers |
| `font_pixel_16.c` | 16 px | printable ASCII | the time, titles, names on tiles |
| `font_pixel_8.c` | 8 px | printable ASCII | captions |

To regenerate (font file from the `@fontsource/press-start-2p` npm package):

```
npx lv_font_conv --bpp 1 --format lvgl --lv-include lvgl.h --no-compress \
  --font press-start-2p-latin-400-normal.woff --size 64 -r 0x30-0x39 -o font_pixel_64.c
```

The catch counts on the two-angler backgrounds are images, not a font:
`tools/make_scenes.py` draws them into `src/scene_assets.c` from Fredoka Bold
(SIL OFL, `@fontsource/fredoka`, converted to TTF), smooth white with a black
outline and shadow: `python tools/make_scenes.py Fredoka-Bold.ttf`. (`--pixel`
makes hard-edged pixel digits from a pixel font instead.) The backgrounds come
from `tools/convert_backgrounds.py`.
