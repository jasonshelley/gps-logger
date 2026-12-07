# Screen fonts

Generated with [lv_font_conv](https://github.com/lvgl/lv_font_conv) from Montserrat
(SIL Open Font License, the same font LVGL's built-in sizes use), 4 bpp, uncompressed:

| File | Weight | Size | Glyphs | Used for |
| --- | --- | --- | --- | --- |
| `font_digits_110.c` | ExtraBold 800 | 110 px | `0-9` | catch counts (one or two anglers), the catch banner |
| `font_digits_72.c` | ExtraBold 800 | 72 px | `0-9` | catch counts (three or four anglers), long counts |
| `font_bold_22.c` | Bold 700 | 22 px | printable ASCII | angler names, the time pill |

To regenerate (font files from the `@fontsource/montserrat` npm package):

```
npx lv_font_conv --bpp 4 --format lvgl --lv-include lvgl.h --no-compress \
  --size 110 --font montserrat-latin-800-normal.woff -r 0x30-0x39 -o font_digits_110.c
```
