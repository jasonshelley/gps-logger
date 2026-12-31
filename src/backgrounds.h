#pragma once
// The four time-of-day catch backgrounds (tools/convert_backgrounds.py), each
// 166 x 288, drawn below the 26 px top bar. Rows are page rows (the top bar included).
#include <lvgl.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  const lv_img_dsc_t* img;
  struct { int16_t x, y, w, h; } pill[2];  // where each half's name pill was (painted out)
  int16_t jettyTop, jettyBottom;
  uint32_t pillRgb[2];     // the pills' colours, 0xRRGGBB
} Background;

// Morning, daytime, evening, night (the order of daypart::Part).
extern const Background kBackgrounds[4];

#ifdef __cplusplus
}
#endif
