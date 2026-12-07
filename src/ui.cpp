#include "ui.h"

#include <Arduino.h>
#include <lvgl.h>
#include <time.h>

#include "anglers.h"
#include "battery.h"
#include "ble_transfer.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "fw_version.h"  // generated at build time by tools/fw_version.py
#include "gps.h"
#include "st7789.h"
#include "storage.h"
#include "trip_meter.h"

LV_FONT_DECLARE(font_digits_110);  // src/fonts: Montserrat ExtraBold digits
LV_FONT_DECLARE(font_digits_72);
LV_FONT_DECLARE(font_bold_22);     // Montserrat Bold, printable ASCII

namespace ui {

static lv_obj_t* s_loggerScreen;
static lv_obj_t* s_transferScreen;
static lv_obj_t* s_firmwareScreen;  // Transfer mode while a firmware update comes in

// ---- Logger screen: three pages, one press apart ----
// Catches (the page most people see): each angler fills their share of the
// screen in their button's colour with a huge count, and a black pill at the
// top shows the time and the battery (or "SD error"). The tiles are styled and
// move gently while the screen is bright (see "The catch tiles' styling").
// Trip: distance and time on the water, speed and course, satellites and HDOP,
// and the battery. Details: the list of everything else. A press of BOOT or the
// power button moves Catches > Trip > Details > Catches; Trip and Details go
// back to Catches by themselves after PAGE_TIMEOUT_MS, and a catch always shows
// on Catches. The border is the health light on every page: green logging,
// orange no fix, red no GPS or a card error.
static lv_obj_t* s_loggerBox;
enum class Page { Catches, Trip, Details };
static Page s_page = Page::Catches;
static uint32_t s_pageUntil = 0;  // when Trip or Details goes back to Catches
static lv_obj_t* s_catchPanel;
static lv_obj_t* s_tripPanel;
static lv_obj_t* s_catchesCard;  // the angler tiles, rebuilt when the anglers change
static lv_obj_t* s_anglerCount[MAX_ANGLERS];  // null past anglers::count()
static const lv_font_t* s_countFont[MAX_ANGLERS];  // the biggest font the tile's count is drawn in
static int s_tileW = 0;
static lv_obj_t* s_pill;          // the time, over the tiles
static lv_obj_t* s_clockLabel;    // "14:32", "--:--" or "SD error"
static lv_obj_t* s_pillBatt;      // battery symbol: level, USB, or hidden without the divider
static lv_obj_t* s_pillPct;       // "78%", orange or red when low
static lv_obj_t* s_tripTitle;  // "Trip", or "Last trip" while at home
static lv_obj_t* s_tripDistance;
static lv_obj_t* s_tripUnit;
static lv_obj_t* s_tripTime;
static lv_obj_t* s_battBar;    // charge level, hidden off battery
static lv_obj_t* s_battLabel;  // "78%", "USB" or "--"
static lv_obj_t* s_battLeft;   // learned time left: "14 h left", "~14 h left" or ""
static lv_obj_t* s_speedLabel;
static lv_obj_t* s_courseLabel;  // compass point and degrees: "NE 47°"
static lv_obj_t* s_satsLabel;
static lv_obj_t* s_hdopLabel;

// Catch banner: the angler's name and new count over the whole Catches page,
// for CATCH_BANNER_MS. Also used for undo.
static lv_obj_t* s_banner;
static lv_obj_t* s_bannerName;
static lv_obj_t* s_bannerCount;
static lv_obj_t* s_bannerNote;
static uint32_t s_bannerUntil = 0;

// Details page.
static const int kDetailRows = 12;
static lv_obj_t* s_details;
static lv_obj_t* s_detailValue[kDetailRows];

// Transfer screen
static lv_obj_t* s_transferBox;
static lv_obj_t* s_bleLabel;
static lv_obj_t* s_fileLabel;
static lv_obj_t* s_progressBar;
static lv_obj_t* s_progressLabel;
static lv_obj_t* s_leftLabel;
static lv_obj_t* s_lastMsgLabel;

// ---- Firmware update screen ----
static lv_obj_t* s_fwBox;
static lv_obj_t* s_fwBuilds;    // "Build 138 > 139"
static lv_obj_t* s_fwPercent;   // "42%"
static lv_obj_t* s_fwBar;
static lv_obj_t* s_fwBytes;     // "512 / 1380 KB"
static lv_obj_t* s_fwMsg;       // "Keep the phone close", "Installed. Restarting", an error
// A failed or cancelled update stays on screen this long, then it's back to Transfer.
static const uint32_t kFwFailShowMs = 15000;

static const lv_color_t kWhite = lv_color_hex(0xFFFFFF);
static const lv_color_t kGrey = lv_color_hex(0x9E9E9E);

static lv_color_t palette(lv_palette_t p) { return lv_palette_main(p); }
// A catch button's angler shows in the button's colour (ANGLER_BUTTON_COLOURS),
// so the screen matches the membrane switch. An angler with no button yet keeps
// the colour the app gave them.
static const uint32_t kButtonColours[] = ANGLER_BUTTON_COLOURS;
static constexpr int kButtonColourCount = sizeof(kButtonColours) / sizeof(kButtonColours[0]);
// Black or white, whichever reads better on 'rgb' (0xRRGGBB): black on yellow
// and green, white on the darker colours. Simple luma, good enough here.
static lv_color_t textOn(uint32_t rgb) {
  uint32_t r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;
  return (r * 299 + g * 587 + b * 114) / 1000 >= 110 ? lv_color_hex(0x000000) : kWhite;
}
static uint32_t anglerRgb(int i) {
  if (i < kButtonColourCount && i < anglers::buttons()) return kButtonColours[i];
  return anglers::colourRgb(anglers::get(i).colour);
}
static lv_color_t anglerColour(int i) { return lv_color_hex(anglerRgb(i)); }

// Setting a style invalidates the object even when the value is unchanged, and
// for the screen-sized boxes that means a full redraw. These only touch the
// style when the colour changes.
static void setBorder(lv_obj_t* obj, lv_color_t c) {
  if (lv_obj_get_style_border_color(obj, LV_PART_MAIN).full != c.full)
    lv_obj_set_style_border_color(obj, c, 0);
}
static void setBgColour(lv_obj_t* obj, lv_color_t c) {
  if (lv_obj_get_style_bg_color(obj, LV_PART_MAIN).full != c.full) lv_obj_set_style_bg_color(obj, c, 0);
}
static void setTextColour(lv_obj_t* obj, lv_color_t c) {
  if (lv_obj_get_style_text_color(obj, LV_PART_MAIN).full != c.full)
    lv_obj_set_style_text_color(obj, c, 0);
}

// lv_label_set_text always invalidates; skip it when nothing changed.
static void setText(lv_obj_t* label, const char* text) {
  if (strcmp(lv_label_get_text(label), text) != 0) lv_label_set_text(label, text);
}

static void setHidden(lv_obj_t* obj, bool hidden) {
  if (lv_obj_has_flag(obj, LV_OBJ_FLAG_HIDDEN) != hidden) {
    if (hidden) lv_obj_add_flag(obj, LV_OBJ_FLAG_HIDDEN);
    else lv_obj_clear_flag(obj, LV_OBJ_FLAG_HIDDEN);
  }
}

static lv_obj_t* makeBox(lv_obj_t* screen) {
  lv_obj_set_style_bg_color(screen, lv_color_hex(0x101010), 0);
  lv_obj_t* box = lv_obj_create(screen);
  lv_obj_set_size(box, LCD_WIDTH, LCD_HEIGHT);
  lv_obj_set_pos(box, 0, 0);
  lv_obj_set_style_radius(box, 25, 0);
  lv_obj_set_style_bg_color(box, lv_color_hex(0x000000), 0);
  lv_obj_set_style_bg_opa(box, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(box, 3, 0);
  lv_obj_set_style_border_color(box, palette(LV_PALETTE_RED), 0);
  lv_obj_set_style_pad_all(box, 0, 0);
  lv_obj_clear_flag(box, LV_OBJ_FLAG_SCROLLABLE);
  return box;
}

static lv_obj_t* makeLabel(lv_obj_t* parent, const lv_font_t* font, lv_align_t align, int x, int y,
                           const char* text = "--", lv_color_t colour = kWhite) {
  lv_obj_t* l = lv_label_create(parent);
  lv_obj_set_style_text_font(l, font, 0);
  lv_obj_set_style_text_color(l, colour, 0);
  lv_label_set_text(l, text);
  lv_obj_align(l, align, x, y);
  return l;
}

static void makeSeparator(lv_obj_t* parent, int y) {
  static lv_point_t pts[] = {{0, 0}, {120, 0}};
  lv_obj_t* line = lv_line_create(parent);
  lv_line_set_points(line, pts, 2);
  lv_obj_set_style_line_color(line, lv_color_hex(0x444444), 0);
  lv_obj_set_style_line_width(line, 2, 0);
  lv_obj_set_style_line_rounded(line, true, 0);
  lv_obj_align(line, LV_ALIGN_TOP_MID, 0, y);
}

// A rounded dark panel that groups related values. Children align inside it.
static lv_obj_t* makeCard(lv_obj_t* parent, int x, int y, int w, int h) {
  lv_obj_t* card = lv_obj_create(parent);
  lv_obj_remove_style_all(card);
  lv_obj_set_size(card, w, h);
  lv_obj_set_pos(card, x, y);
  lv_obj_set_style_radius(card, 12, 0);
  lv_obj_set_style_bg_color(card, lv_color_hex(0x1E1E1E), 0);
  lv_obj_set_style_bg_opa(card, LV_OPA_COVER, 0);
  lv_obj_clear_flag(card, LV_OBJ_FLAG_SCROLLABLE);
  return card;
}

// A transparent row that sizes to its children and keeps them on one
// baseline-ish line, centred where it's aligned: "5.2 km/h" with a small unit.
static lv_obj_t* makeRow(lv_obj_t* parent, int y) {
  lv_obj_t* row = lv_obj_create(parent);
  lv_obj_remove_style_all(row);
  lv_obj_set_size(row, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
  lv_obj_set_flex_flow(row, LV_FLEX_FLOW_ROW);
  lv_obj_set_flex_align(row, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_END, LV_FLEX_ALIGN_END);
  lv_obj_set_style_pad_column(row, 5, 0);
  lv_obj_align(row, LV_ALIGN_TOP_MID, 0, y);
  return row;
}

static lv_obj_t* rowLabel(lv_obj_t* row, const lv_font_t* font, const char* text, lv_color_t colour,
                          int bottomPad = 0) {
  lv_obj_t* l = lv_label_create(row);
  lv_obj_set_style_text_font(l, font, 0);
  lv_obj_set_style_text_color(l, colour, 0);
  lv_obj_set_style_pad_bottom(l, bottomPad, 0);  // lifts a small caption towards the big text's baseline
  lv_label_set_text(l, text);
  return l;
}

// ---- The catch tiles' styling and motion ----
// Each tile is a vertical gradient from a light tint of the angler's colour at the
// top to the colour itself at the bottom. Along its bottom edge two waves in a darker
// shade roll in opposite directions, and a few bubbles rise up the tile. The motion
// only runs while the screen is bright and Catches is showing (ui::animate), and
// only the wave strips and the bubbles are redrawn, so it costs a few ms a frame.
static const int kWaveH = 30;      // the wave strip along each tile's bottom
static const int kBubbles = 5;     // per tile
static const uint32_t kFrameMs = 66;  // about 15 frames a second
struct TileFx {
  lv_obj_t* canvas = nullptr;  // the wave strip, colour plus alpha, over the gradient
  uint8_t* buf = nullptr;      // 3 bytes a pixel: lv_color_t, then alpha
  int w = 0, h = 0;            // the tile's size
  lv_color_t deep;             // the waves' colour
  lv_obj_t* bubble[kBubbles] = {};
};
static TileFx s_fx[MAX_ANGLERS];
static lv_obj_t* s_countShadow[MAX_ANGLERS];  // a light copy of the count, 3 px lower
// Every layout's strips together are two tiles' width (one, two, or four quarter tiles).
static uint8_t s_waveBuf[2 * (LCD_WIDTH - 6) * kWaveH * LV_IMG_PX_SIZE_ALPHA_BYTE];
static uint32_t s_lastFrame = 0;
static uint32_t s_animMs = 0;      // time the motion has run, so it resumes where it froze

static lv_color_t tint(lv_color_t c, uint8_t whiteMix) { return lv_color_mix(lv_color_white(), c, whiteMix); }
static lv_color_t shade(lv_color_t c, uint8_t blackMix) { return lv_color_mix(lv_color_black(), c, blackMix); }

// sin over one turn in 256 steps, scaled to +-256. The C6 has no FPU, so the
// per-pixel work below is all integer.
static int16_t s_sin[256];
static void initSin() {
  if (s_sin[64]) return;
  for (int i = 0; i < 256; i++) s_sin[i] = (int16_t)lroundf(256 * sinf(i * 6.2831853f / 256));
}

// Paints both waves into a tile's strip at time 't' (ms) and redraws it.
static void drawWaves(TileFx& fx, uint32_t t) {
  initSin();
  int ph1 = (int)((t % 4000) * 256 / 4000);         // back wave: one cycle in 4 s, to the right
  int ph2 = 256 - (int)((t % 2700) * 256 / 2700);   // front wave: faster, to the left
  // Each wave's top for each column, in 1/256 px: 90 and 60 px long, 5 and 4 px high.
  int16_t top1[LCD_WIDTH], top2[LCD_WIDTH];
  for (int x = 0; x < fx.w; x++) {
    top1[x] = (7 << 8) + 5 * s_sin[(x * 256 / 90 + ph1) & 255];
    top2[x] = (15 << 8) + 4 * s_sin[(x * 256 / 60 + ph2 + 40) & 255];
  }
  uint8_t* px = fx.buf;
  for (int y = 0; y < kWaveH; y++) {
    for (int x = 0; x < fx.w; x++, px += LV_IMG_PX_SIZE_ALPHA_BYTE) {
      int y1 = top1[x], y2 = top2[x];
      // Coverage of this pixel by each wave (0-256), with a one-pixel soft edge.
      int c1 = ((y + 1) << 8) - y1, c2 = ((y + 1) << 8) - y2;
      c1 = c1 < 0 ? 0 : c1 > 256 ? 256 : c1;
      c2 = c2 < 0 ? 0 : c2 > 256 ? 256 : c2;
      int a = (c2 * 128 + (((256 - c2) * c1) >> 8) * 90) >> 8;
      memcpy(px, &fx.deep, sizeof(lv_color_t));
      px[LV_IMG_PX_SIZE_ALPHA_BYTE - 1] = (uint8_t)a;
    }
  }
  lv_obj_invalidate(fx.canvas);
}

// Puts a tile's bubbles where they are at time 't' (ms): each rises at its own speed,
// wobbling a little, and starts again at the bottom.
static void placeBubbles(TileFx& fx, uint32_t t) {
  for (int i = 0; i < kBubbles; i++) {
    if (!fx.bubble[i]) continue;
    int speed = 18 + 7 * (i % 3);  // px per second
    int span = fx.h + 20;
    int y = fx.h - (int)((t / 1000.0f * speed + i * 37) ) % span;
    int x = (fx.w * (2 * i + 1)) / (2 * kBubbles) + (int)(3 * sinf(t / 170.0f + i)) - 4;
    lv_obj_set_pos(fx.bubble[i], x, y);
  }
}

// Styles a new tile and adds its waves and bubbles (before its labels, so they're behind).
static void decorateTile(int i, lv_obj_t* tile, int w, int h, size_t& poolUsed) {
  lv_color_t c = anglerColour(i);
  lv_obj_set_style_bg_color(tile, tint(c, 110), 0);
  lv_obj_set_style_bg_grad_color(tile, c, 0);
  lv_obj_set_style_bg_grad_dir(tile, LV_GRAD_DIR_VER, 0);
  TileFx& fx = s_fx[i];
  fx = TileFx();
  fx.w = w;
  fx.h = h;
  fx.deep = shade(c, 90);
  for (int b = 0; b < kBubbles; b++) {
    lv_obj_t* o = lv_obj_create(tile);
    lv_obj_remove_style_all(o);
    int d = 6 + 2 * (b % 3);
    lv_obj_set_size(o, d, d);
    lv_obj_set_style_radius(o, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_border_width(o, 2, 0);
    lv_obj_set_style_border_color(o, lv_color_white(), 0);
    lv_obj_set_style_border_opa(o, LV_OPA_50, 0);
    lv_obj_clear_flag(o, LV_OBJ_FLAG_CLICKABLE);
    fx.bubble[b] = o;
  }
  size_t bytes = (size_t)w * kWaveH * LV_IMG_PX_SIZE_ALPHA_BYTE;
  if (poolUsed + bytes <= sizeof(s_waveBuf)) {
    fx.buf = s_waveBuf + poolUsed;
    poolUsed += bytes;
    fx.canvas = lv_canvas_create(tile);
    lv_canvas_set_buffer(fx.canvas, fx.buf, w, kWaveH, LV_IMG_CF_TRUE_COLOR_ALPHA);
    lv_obj_set_pos(fx.canvas, 0, h - kWaveH);
    drawWaves(fx, s_animMs);
  }
  placeBubbles(fx, s_animMs);
}

// The catches card: one to MAX_ANGLERS anglers, each a tile filled edge to edge
// with its button's colour and the name and count in black or white on top
// (textOn). One angler fills the page, two get a half each (top and bottom), three
// or four a quarter. The top tiles keep their text below the time pill.
static void buildCatches() {
  lv_obj_clean(s_catchesCard);
  for (lv_obj_t*& l : s_anglerCount) l = nullptr;
  for (lv_obj_t*& l : s_countShadow) l = nullptr;
  for (TileFx& fx : s_fx) fx = TileFx();
  size_t poolUsed = 0;
  int n = anglers::count();
  bool grid = n > 2;
  lv_obj_update_layout(s_catchesCard);  // so its size reads back
  int cardW = lv_obj_get_width(s_catchesCard), cardH = lv_obj_get_height(s_catchesCard);
  int w = grid ? cardW / 2 : cardW;
  int h = n == 1 ? cardH : cardH / 2;
  s_tileW = w;  // the narrowest tile, for setCount
  const lv_font_t* nameFont = grid ? &lv_font_montserrat_16 : &font_bold_22;
  const lv_font_t* countFont = grid ? &font_digits_72 : &font_digits_110;
  int nameH = lv_font_get_line_height(nameFont), countH = lv_font_get_line_height(countFont);
  const int kNameGap = 4, kPillClear = 40;  // the pill's bottom edge, plus a little
  int block = nameH + kNameGap + countH;
  int rows = grid ? (n + 1) / 2 : n;
  for (int i = 0; i < n; i++) {
    int row = grid ? i / 2 : i;
    int x = grid ? (i % 2) * w : 0;
    int y = row * h;
    // A third angler of three gets the whole bottom row; the last row takes any odd pixel.
    int tileW = !grid || (n == 3 && i == 2) ? cardW : w;
    int tileH = row == rows - 1 ? cardH - y : h;
    lv_obj_t* tile = lv_obj_create(s_catchesCard);
    lv_obj_remove_style_all(tile);
    lv_obj_set_size(tile, tileW, tileH);
    lv_obj_set_pos(tile, x, y);
    lv_obj_set_style_bg_opa(tile, LV_OPA_COVER, 0);
    lv_obj_clear_flag(tile, LV_OBJ_FLAG_SCROLLABLE);
    decorateTile(i, tile, tileW, tileH, poolUsed);
    // The text block sits in the middle of the tile, or just below the pill if that's lower.
    int top = (tileH - block) / 2;
    if (row == 0 && top < kPillClear) top = kPillClear;
    lv_color_t fg = textOn(anglerRgb(i));
    lv_obj_t* name = makeLabel(tile, nameFont, LV_ALIGN_TOP_MID, 0, top, anglers::get(i).name, fg);
    lv_label_set_long_mode(name, LV_LABEL_LONG_DOT);
    lv_obj_set_width(name, tileW - 10);
    lv_obj_set_style_text_align(name, LV_TEXT_ALIGN_CENTER, 0);
    // The count, with a light copy of it just below as a highlight.
    int countY = top + nameH + kNameGap;
    s_countShadow[i] = makeLabel(tile, countFont, LV_ALIGN_TOP_MID, 0, countY + 3, "0", tint(anglerColour(i), 150));
    s_anglerCount[i] = makeLabel(tile, countFont, LV_ALIGN_TOP_MID, 0, countY, "0", fg);
    s_countFont[i] = countFont;
  }
}

// A count in the biggest of its tile's font, the 72 px digits and Montserrat 48
// that fits across the tile ("100" doesn't fit a half in 110 px digits).
static void setCount(int i, const char* text) {
  lv_obj_t* l = s_anglerCount[i];
  const lv_font_t* fonts[] = {s_countFont[i], &font_digits_72, &lv_font_montserrat_48};
  const lv_font_t* use = fonts[2];
  for (const lv_font_t* f : fonts) {
    if (lv_txt_get_width(text, strlen(text), f, 0, LV_TEXT_FLAG_NONE) <= s_tileW - 8) {
      use = f;
      break;
    }
  }
  for (lv_obj_t* o : {l, s_countShadow[i]}) {
    if (lv_obj_get_style_text_font(o, LV_PART_MAIN) != use) lv_obj_set_style_text_font(o, use, 0);
    setText(o, text);
  }
}

// A page: fills the inside of the border, with corners rounded to match it, so the
// angler tiles can run edge to edge.
static lv_obj_t* makePage(lv_obj_t* box) {
  lv_obj_t* p = lv_obj_create(box);
  lv_obj_remove_style_all(p);
  lv_obj_set_size(p, LCD_WIDTH - 6, LCD_HEIGHT - 6);
  lv_obj_set_pos(p, 0, 0);
  lv_obj_set_style_radius(p, 22, 0);
  lv_obj_set_style_clip_corner(p, true, 0);
  lv_obj_set_style_bg_color(p, lv_color_hex(0x000000), 0);
  lv_obj_set_style_bg_opa(p, LV_OPA_COVER, 0);
  lv_obj_clear_flag(p, LV_OBJ_FLAG_SCROLLABLE);
  return p;
}

static void buildLogger() {
  s_loggerScreen = lv_obj_create(nullptr);
  s_loggerBox = makeBox(s_loggerScreen);
  const int kPageW = LCD_WIDTH - 6, kPageH = LCD_HEIGHT - 6;

  // ---- Catches ----
  s_catchPanel = makePage(s_loggerBox);
  s_catchesCard = lv_obj_create(s_catchPanel);
  lv_obj_remove_style_all(s_catchesCard);
  lv_obj_set_size(s_catchesCard, kPageW, kPageH);
  lv_obj_clear_flag(s_catchesCard, LV_OBJ_FLAG_SCROLLABLE);
  buildCatches();

  s_pill = lv_obj_create(s_catchPanel);
  lv_obj_remove_style_all(s_pill);
  lv_obj_set_size(s_pill, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
  lv_obj_set_style_bg_color(s_pill, lv_color_hex(0x000000), 0);
  lv_obj_set_style_bg_opa(s_pill, LV_OPA_COVER, 0);
  lv_obj_set_style_radius(s_pill, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_pad_hor(s_pill, 12, 0);
  lv_obj_set_style_pad_ver(s_pill, 3, 0);
  lv_obj_set_style_pad_column(s_pill, 6, 0);
  lv_obj_set_flex_flow(s_pill, LV_FLEX_FLOW_ROW);
  lv_obj_set_flex_align(s_pill, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
  lv_obj_align(s_pill, LV_ALIGN_TOP_MID, 0, 6);
  s_clockLabel = rowLabel(s_pill, &font_bold_22, "--:--", kWhite);
  s_pillBatt = rowLabel(s_pill, &lv_font_montserrat_16, LV_SYMBOL_BATTERY_FULL, kWhite);
  s_pillPct = rowLabel(s_pill, &lv_font_montserrat_16, "", kWhite);

  // Catch banner, hidden until a button is pressed. It covers the whole page.
  s_banner = lv_obj_create(s_catchPanel);
  lv_obj_remove_style_all(s_banner);
  lv_obj_set_size(s_banner, kPageW, kPageH);
  lv_obj_set_style_bg_opa(s_banner, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_grad_dir(s_banner, LV_GRAD_DIR_VER, 0);
  lv_obj_clear_flag(s_banner, LV_OBJ_FLAG_SCROLLABLE);
  s_bannerName = makeLabel(s_banner, &font_bold_22, LV_ALIGN_TOP_MID, 0, 44, "");
  lv_label_set_long_mode(s_bannerName, LV_LABEL_LONG_DOT);
  lv_obj_set_width(s_bannerName, kPageW - 16);
  lv_obj_set_style_text_align(s_bannerName, LV_TEXT_ALIGN_CENTER, 0);
  s_bannerCount = makeLabel(s_banner, &font_digits_110, LV_ALIGN_TOP_MID, 0, 96, "");
  s_bannerNote = makeLabel(s_banner, &lv_font_montserrat_16, LV_ALIGN_TOP_MID, 0, 214, "");
  lv_label_set_long_mode(s_bannerNote, LV_LABEL_LONG_WRAP);
  lv_obj_set_width(s_bannerNote, kPageW - 16);
  lv_obj_set_style_text_align(s_bannerNote, LV_TEXT_ALIGN_CENTER, 0);
  lv_obj_add_flag(s_banner, LV_OBJ_FLAG_HIDDEN);

  // ---- Trip ----
  // Cards: trip, speed and GPS side by side, battery. Cards are kCardX from each side.
  s_tripPanel = makePage(s_loggerBox);
  const int kCardX = 7, kCardW = kPageW - 2 * kCardX, kHalfW = (kCardW - 8) / 2;
  s_tripTitle = makeLabel(s_tripPanel, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 9, "Trip", kGrey);

  lv_obj_t* trip = makeCard(s_tripPanel, kCardX, 32, kCardW, 94);
  lv_obj_t* distRow = makeRow(trip, 8);
  s_tripDistance = rowLabel(distRow, &lv_font_montserrat_48, "0", kWhite);
  s_tripUnit = rowLabel(distRow, &lv_font_montserrat_20, "m", kWhite, 8);
  lv_obj_t* waterRow = makeRow(trip, 64);
  s_tripTime = rowLabel(waterRow, &lv_font_montserrat_16, "0:00", kWhite);
  rowLabel(waterRow, &lv_font_montserrat_12, "on water", kGrey, 1);

  lv_obj_t* speed = makeCard(s_tripPanel, kCardX, 132, kHalfW, 76);
  makeLabel(speed, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 5, "km/h", kGrey);
  s_speedLabel = makeLabel(speed, &lv_font_montserrat_28, LV_ALIGN_TOP_MID, 0, 18, "--");
  s_courseLabel = makeLabel(speed, &lv_font_montserrat_16, LV_ALIGN_TOP_MID, 0, 52, "--");

  lv_obj_t* gpsCard = makeCard(s_tripPanel, kCardX + kHalfW + 8, 132, kHalfW, 76);
  makeLabel(gpsCard, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 5, "sats", kGrey);
  s_satsLabel = makeLabel(gpsCard, &lv_font_montserrat_28, LV_ALIGN_TOP_MID, 0, 18, "--");
  lv_obj_t* hdopRow = makeRow(gpsCard, 52);
  rowLabel(hdopRow, &lv_font_montserrat_12, "HDOP", kGrey, 1);
  s_hdopLabel = rowLabel(hdopRow, &lv_font_montserrat_16, "--", kWhite);

  // The battery: a bar and the percentage, and under them the time left learned on
  // this pack (battery_gauge.h).
  lv_obj_t* batt = makeCard(s_tripPanel, kCardX, 214, kCardW, 94);
  makeLabel(batt, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 6, "Battery", kGrey);
  lv_obj_t* battRow = makeRow(batt, 26);
  lv_obj_set_flex_align(battRow, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
  lv_obj_set_style_pad_column(battRow, 8, 0);
  s_battBar = lv_bar_create(battRow);
  lv_obj_set_size(s_battBar, 40, 18);
  lv_bar_set_range(s_battBar, 0, 100);
  lv_obj_set_style_radius(s_battBar, 4, LV_PART_MAIN);
  lv_obj_set_style_radius(s_battBar, 3, LV_PART_INDICATOR);
  lv_obj_set_style_bg_color(s_battBar, lv_color_hex(0x3A3A3A), LV_PART_MAIN);
  lv_obj_set_style_bg_color(s_battBar, palette(LV_PALETTE_GREEN), LV_PART_INDICATOR);
  s_battLabel = rowLabel(battRow, &lv_font_montserrat_28, "--", kWhite);
  s_battLeft = makeLabel(batt, &lv_font_montserrat_16, LV_ALIGN_TOP_MID, 0, 66, "");
  lv_obj_add_flag(s_tripPanel, LV_OBJ_FLAG_HIDDEN);

  // ---- Details ----
  s_details = makePage(s_loggerBox);
  makeLabel(s_details, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 10, "Details", kGrey);
  static const char* kCaptions[kDetailRows] = {"Date",    "Time",        "Satellites", "HDOP",
                                               "Lat",     "Lon",         "Trip points", "Card",
                                               "Battery", "Battery run", "Trip since",  "Firmware"};
  // Each value gets the row's width left over after its caption, right-aligned, and is cut
  // short with "..." rather than drawn over the caption if it's ever too long.
  const lv_coord_t kMargin = 12, kGap = 8;
  const lv_coord_t rowWidth = LCD_WIDTH - 6 - 2 * kMargin;
  for (int i = 0; i < kDetailRows; i++) {
    int y = 36 + i * 22;
    makeLabel(s_details, &lv_font_montserrat_12, LV_ALIGN_TOP_LEFT, kMargin, y + 2, kCaptions[i], kGrey);
    lv_coord_t capW = lv_txt_get_width(kCaptions[i], strlen(kCaptions[i]), &lv_font_montserrat_12, 0,
                                       LV_TEXT_FLAG_NONE);
    lv_obj_t* v = makeLabel(s_details, &lv_font_montserrat_14, LV_ALIGN_TOP_RIGHT, -kMargin, y, "--");
    lv_label_set_long_mode(v, LV_LABEL_LONG_DOT);
    lv_obj_set_width(v, rowWidth - capW - kGap);
    lv_obj_set_style_text_align(v, LV_TEXT_ALIGN_RIGHT, 0);
    s_detailValue[i] = v;
  }
  lv_obj_add_flag(s_details, LV_OBJ_FLAG_HIDDEN);
}

static void buildTransfer() {
  s_transferScreen = lv_obj_create(nullptr);
  s_transferBox = makeBox(s_transferScreen);
  lv_obj_set_style_border_color(s_transferBox, palette(LV_PALETTE_BLUE), 0);

  makeLabel(s_transferBox, &lv_font_montserrat_24, LV_ALIGN_TOP_MID, 0, 16, "Transfer");
  s_bleLabel = makeLabel(s_transferBox, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 52, "");
  makeSeparator(s_transferBox, 80);

  makeLabel(s_transferBox, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 90, "Sending", kGrey);
  s_fileLabel = makeLabel(s_transferBox, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 106);

  s_progressBar = lv_bar_create(s_transferBox);
  lv_obj_set_size(s_progressBar, 140, 14);
  lv_obj_align(s_progressBar, LV_ALIGN_TOP_MID, 0, 130);
  lv_bar_set_range(s_progressBar, 0, 1000);
  lv_obj_set_style_bg_color(s_progressBar, palette(LV_PALETTE_GREEN), LV_PART_INDICATOR);
  s_progressLabel = makeLabel(s_transferBox, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 150, "");

  makeSeparator(s_transferBox, 175);
  s_leftLabel = makeLabel(s_transferBox, &lv_font_montserrat_20, LV_ALIGN_TOP_MID, 0, 186, "");
  s_lastMsgLabel = makeLabel(s_transferBox, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 222, "");
  lv_label_set_long_mode(s_lastMsgLabel, LV_LABEL_LONG_WRAP);
  lv_obj_set_width(s_lastMsgLabel, 150);
  lv_obj_set_style_text_align(s_lastMsgLabel, LV_TEXT_ALIGN_CENTER, 0);

  lv_obj_t* hint = makeLabel(s_transferBox, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 272,
                             "Sync from the\nCatch Log app", kGrey);
  lv_obj_set_style_text_align(hint, LV_TEXT_ALIGN_CENTER, 0);
}

static void buildFirmware() {
  s_firmwareScreen = lv_obj_create(nullptr);
  s_fwBox = makeBox(s_firmwareScreen);
  lv_obj_set_style_border_color(s_fwBox, palette(LV_PALETTE_BLUE), 0);

  makeLabel(s_fwBox, &lv_font_montserrat_24, LV_ALIGN_TOP_MID, 0, 16, "Firmware");
  makeLabel(s_fwBox, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 52, "Updating", kGrey);
  makeSeparator(s_fwBox, 80);

  s_fwBuilds = makeLabel(s_fwBox, &lv_font_montserrat_16, LV_ALIGN_TOP_MID, 0, 96, "");
  s_fwPercent = makeLabel(s_fwBox, &lv_font_montserrat_48, LV_ALIGN_TOP_MID, 0, 128, "");
  s_fwBar = lv_bar_create(s_fwBox);
  lv_obj_set_size(s_fwBar, 140, 14);
  lv_obj_align(s_fwBar, LV_ALIGN_TOP_MID, 0, 192);
  lv_bar_set_range(s_fwBar, 0, 1000);
  lv_obj_set_style_bg_color(s_fwBar, palette(LV_PALETTE_GREEN), LV_PART_INDICATOR);
  s_fwBytes = makeLabel(s_fwBox, &lv_font_montserrat_12, LV_ALIGN_TOP_MID, 0, 212, "");

  s_fwMsg = makeLabel(s_fwBox, &lv_font_montserrat_14, LV_ALIGN_TOP_MID, 0, 248, "");
  lv_label_set_long_mode(s_fwMsg, LV_LABEL_LONG_WRAP);
  lv_obj_set_width(s_fwMsg, 150);
  lv_obj_set_style_text_align(s_fwMsg, LV_TEXT_ALIGN_CENTER, 0);
}

void begin(Mode initial) {
  buildLogger();
  buildTransfer();
  buildFirmware();
  showMode(initial);
}

void showMode(Mode m) {
  lv_obj_t* screen = m == Mode::Transfer ? s_transferScreen : s_loggerScreen;
  if (lv_scr_act() != screen) lv_scr_load(screen);
}

// ---- Logger screen updates ----

static void formatDistance(double m, char* out, size_t len) {
  if (m < 1000) snprintf(out, len, "%.0f m", m);
  else if (m < 100000) snprintf(out, len, "%.1f km", m / 1000.0);
  else snprintf(out, len, "%.0f km", m / 1000.0);
}

static void refreshDetails(uint32_t nowMs) {
  TinyGPSPlus& gps = gpsrx::parser();
  bool comms = gpsrx::commsOk(nowMs);
  char buf[32];

  if (clk::isSet()) {
    time_t t = clk::now();
    struct tm tm;
    localtime_r(&t, &tm);
    strftime(buf, sizeof(buf), "%a %d %b", &tm);
    setText(s_detailValue[0], buf);
    strftime(buf, sizeof(buf), "%H:%M:%S %Z", &tm);
    setText(s_detailValue[1], buf);
  } else {
    setText(s_detailValue[0], "no GPS time");
    setText(s_detailValue[1], "--");
  }

  if (comms) snprintf(buf, sizeof(buf), "%d of %d", gps.satellitesStats.nrSatsTracked(),
                      gps.satellitesStats.nrSatsVisible());
  else snprintf(buf, sizeof(buf), "--");
  setText(s_detailValue[2], buf);

  if (comms && gps.hdop.isValid()) snprintf(buf, sizeof(buf), "%.1f", gpsrx::hdop());
  else snprintf(buf, sizeof(buf), "--");
  setText(s_detailValue[3], buf);

  if (comms && gps.location.isValid()) {
    snprintf(buf, sizeof(buf), "%.5f", gps.location.lat());
    setText(s_detailValue[4], buf);
    snprintf(buf, sizeof(buf), "%.5f", gps.location.lng());
    setText(s_detailValue[5], buf);
  } else {
    setText(s_detailValue[4], "--");
    setText(s_detailValue[5], "--");
  }

  const trip::Meter& tm = trip::meter();
  snprintf(buf, sizeof(buf), "%lu", (unsigned long)tm.points);
  setText(s_detailValue[6], buf);

  if (!storage::mounted()) snprintf(buf, sizeof(buf), "not mounted");
  else if (!datalog::lastWriteOk()) snprintf(buf, sizeof(buf), "write failed");
  else if (datalog::queued()) snprintf(buf, sizeof(buf), "OK, %lu waiting", (unsigned long)datalog::queued());
  else snprintf(buf, sizeof(buf), "OK");
  setText(s_detailValue[7], buf);

  uint16_t mv = battery::millivolts();
  switch (battery::source()) {
    case battery::Source::Unknown: snprintf(buf, sizeof(buf), "--"); break;
    case battery::Source::External: snprintf(buf, sizeof(buf), "USB, %.2f V", mv / 1000.0); break;
    case battery::Source::Battery: {
      battery::Level lv = battery::level();
      snprintf(buf, sizeof(buf), "%.2f V, %d%%", mv / 1000.0, lv.percent);
      break;
    }
  }
  setText(s_detailValue[8], buf);

  // Time run on this pack, since it was charged or fitted (battery_gauge.h).
  unsigned long runMins = battery::level().runSeconds / 60;
  if (battery::source() == battery::Source::Unknown) snprintf(buf, sizeof(buf), "--");
  else snprintf(buf, sizeof(buf), "%lu:%02lu", runMins / 60, runMins % 60);
  setText(s_detailValue[9], buf);

  if (tm.startUtc) {
    time_t t = tm.startUtc;
    struct tm lt;
    localtime_r(&t, &lt);
    strftime(buf, sizeof(buf), "%H:%M %d %b", &lt);
  } else {
    snprintf(buf, sizeof(buf), "no GPS time");
  }
  setText(s_detailValue[10], buf);
  // The build number, as in the app and the release name; the git commit for a build made by hand.
  if (FW_BUILD) snprintf(buf, sizeof(buf), "Build %lu", (unsigned long)FW_BUILD);
  else snprintf(buf, sizeof(buf), "%s (by hand)", FW_VERSION);
  setText(s_detailValue[11], buf);
}

// Shows one of the logger's pages. Trip and Details go back to Catches after PAGE_TIMEOUT_MS.
static void showPage(Page p, uint32_t nowMs) {
  s_page = p;
  s_pageUntil = nowMs + PAGE_TIMEOUT_MS;
  setHidden(s_catchPanel, p != Page::Catches);
  setHidden(s_tripPanel, p != Page::Trip);
  setHidden(s_details, p != Page::Details);
}

void refreshLogger(uint32_t nowMs, bool) {
  TinyGPSPlus& gps = gpsrx::parser();
  bool comms = gpsrx::commsOk(nowMs);
  bool lock = gpsrx::hasLock(nowMs);
  bool cardOk = storage::mounted() && datalog::lastWriteOk();
  char buf[40];

  // Health: the border. Details names the problem.
  lv_palette_t health = !cardOk || !comms ? LV_PALETTE_RED : !lock ? LV_PALETTE_ORANGE : LV_PALETTE_GREEN;
  setBorder(s_loggerBox, palette(health));

  // The pill: the time, or "SD error" on red while the card isn't working.
  if (!cardOk) {
    snprintf(buf, sizeof(buf), "SD error");
  } else if (clk::isSet()) {
    time_t t = clk::now();
    struct tm tm;
    localtime_r(&t, &tm);
    strftime(buf, sizeof(buf), "%H:%M", &tm);
  } else {
    snprintf(buf, sizeof(buf), "--:--");
  }
  setText(s_clockLabel, buf);
  setBgColour(s_pill, cardOk ? lv_color_hex(0x000000) : palette(LV_PALETTE_RED));

  // Battery card (Trip): "--" without the divider, "USB" on an external supply,
  // otherwise a bar and the percentage, orange from the knee of the curve and
  // red when the 3.3 V rail is about to sag, and the time left once learned. The
  // same orange or red battery symbol joins the time on the pill.
  uint16_t mv = battery::millivolts();
  battery::Level level = battery::level();
  lv_color_t battColour = kWhite;
  bool onBattery = battery::source() == battery::Source::Battery;
  bool battLow = false;
  switch (battery::source()) {
    case battery::Source::Unknown: snprintf(buf, sizeof(buf), "--"); battColour = kGrey; break;
    case battery::Source::External: snprintf(buf, sizeof(buf), "USB"); battColour = kGrey; break;
    case battery::Source::Battery:
      snprintf(buf, sizeof(buf), "%d%%", level.percent);
      battLow = mv <= BATT_WARN_MV;
      if (mv <= BATT_CRITICAL_MV) battColour = palette(LV_PALETTE_RED);
      else if (battLow) battColour = palette(LV_PALETTE_ORANGE);
      break;
  }
  setText(s_battLabel, buf);
  setTextColour(s_battLabel, battColour);
  setHidden(s_battBar, !onBattery);
  if (onBattery) {
    if (lv_bar_get_value(s_battBar) != level.percent) lv_bar_set_value(s_battBar, level.percent, LV_ANIM_OFF);
    lv_color_t barColour = battColour.full == kWhite.full ? palette(LV_PALETTE_GREEN) : battColour;
    if (lv_obj_get_style_bg_color(s_battBar, LV_PART_INDICATOR).full != barColour.full)
      lv_obj_set_style_bg_color(s_battBar, barColour, LV_PART_INDICATOR);
  }
  // The pill's battery: a symbol for the level and the percentage, or the USB symbol.
  // Hidden without the divider, and while the pill says "SD error" (there's no room).
  bool pillBatt = cardOk && battery::source() != battery::Source::Unknown;
  setHidden(s_pillBatt, !pillBatt);
  setHidden(s_pillPct, !pillBatt || !onBattery);
  if (onBattery) {
    int p = level.percent;
    setText(s_pillBatt, p >= 80 ? LV_SYMBOL_BATTERY_FULL : p >= 55 ? LV_SYMBOL_BATTERY_3 : p >= 30 ? LV_SYMBOL_BATTERY_2
                        : p >= 10 ? LV_SYMBOL_BATTERY_1 : LV_SYMBOL_BATTERY_EMPTY);
    snprintf(buf, sizeof(buf), "%d%%", p);
    setText(s_pillPct, buf);
    lv_color_t pillColour = battLow ? battColour : kWhite;
    setTextColour(s_pillBatt, pillColour);
    setTextColour(s_pillPct, pillColour);
  } else {
    setText(s_pillBatt, LV_SYMBOL_USB);
    setTextColour(s_pillBatt, kGrey);
  }
  // Time left, on its own line under the percentage.
  buf[0] = 0;
  if (onBattery && level.known) {
    float h = level.hoursLeft;
    const char* tilde = level.rough ? "~" : "";
    if (h >= 999) snprintf(buf, sizeof(buf), "%s999+ h left", tilde);
    else if (h >= 10) snprintf(buf, sizeof(buf), "%s%.0f h left", tilde, h);
    else snprintf(buf, sizeof(buf), "%s%.1f h left", tilde, h);
  }
  setText(s_battLeft, buf);
  setTextColour(s_battLeft, battColour);

  // Trip meter: catches, distance and time on the water since the logger was
  // switched on or last left Transfer mode.
  const trip::Meter& tm = trip::meter();
  for (int i = 0; i < MAX_ANGLERS; i++) {
    if (!s_anglerCount[i]) continue;
    snprintf(buf, sizeof(buf), "%lu", (unsigned long)tm.catches[i]);
    setCount(i, buf);
  }
  setText(s_tripTitle, trip::atHome() ? "Last trip" : "Trip");
  char dist[20];
  formatDistance(tm.distanceM, dist, sizeof(dist));
  char* unit = strchr(dist, ' ');  // "12.4 km": the number big, the unit small
  if (unit) *unit++ = 0;
  setText(s_tripDistance, dist);
  setText(s_tripUnit, unit ? unit : "");
  unsigned long mins = tm.waterS / 60;
  snprintf(buf, sizeof(buf), "%lu:%02lu", mins / 60, mins % 60);
  setText(s_tripTime, buf);

  // Speed and course: "--" when invalid, stale or the fix isn't good enough.
  bool good = comms && gpsrx::hdop() <= MAX_HDOP;
  if (good && gps.speed.isValid() && gps.speed.age() < 3000) snprintf(buf, sizeof(buf), "%.1f", gps.speed.kmph());
  else snprintf(buf, sizeof(buf), "--");
  setText(s_speedLabel, buf);
  if (good && gps.course.isValid() && gps.course.age() < 3000) {
    double deg = gps.course.deg();
    snprintf(buf, sizeof(buf), "%s %.0f\xC2\xB0", TinyGPSPlus::cardinal(deg), deg);  // UTF-8 degree sign
    setText(s_courseLabel, buf);
  } else {
    setText(s_courseLabel, "--");
  }

  // Satellites and HDOP, with or without a fix, while the GPS is talking. Without a
  // fix the module reports HDOP 99.99, which shows as "--". HDOP is green at 2 or
  // better, white up to MAX_HDOP, and orange above it, where speed and course are
  // hidden and moves aren't counted.
  if (comms) snprintf(buf, sizeof(buf), "%d", gps.satellitesStats.nrSatsTracked());
  else snprintf(buf, sizeof(buf), "--");
  setText(s_satsLabel, buf);
  double hdop = gpsrx::hdop();
  bool hdopKnown = comms && gps.hdop.isValid() && hdop < 99;
  if (hdopKnown) snprintf(buf, sizeof(buf), "%.1f", hdop);
  else snprintf(buf, sizeof(buf), "--");
  setText(s_hdopLabel, buf);
  lv_color_t hdopColour = kWhite;
  if (hdopKnown && hdop > MAX_HDOP) hdopColour = palette(LV_PALETTE_ORANGE);
  else if (hdopKnown && hdop <= 2) hdopColour = palette(LV_PALETTE_GREEN);
  setTextColour(s_hdopLabel, hdopColour);

  if (s_bannerUntil && (int32_t)(nowMs - s_bannerUntil) >= 0) {
    lv_obj_add_flag(s_banner, LV_OBJ_FLAG_HIDDEN);
    s_bannerUntil = 0;
  }
  if (s_page != Page::Catches && (int32_t)(nowMs - s_pageUntil) >= 0) showPage(Page::Catches, nowMs);
  if (s_page == Page::Details) refreshDetails(nowMs);
}

// Shows the banner for angler 'a' with their count now, a note and a colour.
static void showBanner(int a, const char* note, lv_color_t bg, uint32_t nowMs, lv_color_t fg = kWhite) {
  showPage(Page::Catches, nowMs);  // a catch always shows on Catches
  char buf[16];
  setText(s_bannerName, anglers::get(a).name);
  snprintf(buf, sizeof(buf), "%lu", (unsigned long)trip::meter().catches[a]);
  setText(s_bannerCount, buf);
  setText(s_bannerNote, note);
  setBgColour(s_banner, tint(bg, 110));
  if (lv_obj_get_style_bg_grad_color(s_banner, LV_PART_MAIN).full != bg.full)
    lv_obj_set_style_bg_grad_color(s_banner, bg, 0);
  setTextColour(s_bannerName, fg);
  setTextColour(s_bannerCount, fg);
  setTextColour(s_bannerNote, fg);
  lv_obj_clear_flag(s_banner, LV_OBJ_FLAG_HIDDEN);
  lv_obj_move_foreground(s_banner);
  s_bannerUntil = nowMs + CATCH_BANNER_MS;
  if (s_bannerUntil == 0) s_bannerUntil = 1;
  refreshLogger(nowMs, true);  // counts update together with the banner
}

void showCatch(int angler, bool savedOk, uint32_t nowMs) {
  if (savedOk) showBanner(angler, "Saved. Hold 2 s to undo", anglerColour(angler), nowMs, textOn(anglerRgb(angler)));
  else showBanner(angler, "NOT SAVED", palette(LV_PALETTE_RED), nowMs);
}

void showUndo(int angler, tracklog::UndoResult r, uint32_t nowMs) {
  const lv_color_t grey = lv_color_hex(0x424242);
  switch (r) {
    case tracklog::UndoResult::Undone:
      return showBanner(angler, "undone", grey, nowMs);
    case tracklog::UndoResult::NothingToUndo:
      return showBanner(angler, "nothing to undo", grey, nowMs);
    case tracklog::UndoResult::NotSaved:
      return showBanner(angler, "undo NOT SAVED", palette(LV_PALETTE_RED), nowMs);
  }
}

void anglersChanged() {
  buildCatches();
  setHidden(s_banner, true);  // it may name an angler that's gone
  s_bannerUntil = 0;
}

void animate(uint32_t nowMs, bool bright) {
  bool run = bright && s_page == Page::Catches && !s_bannerUntil;
  if (!run) {
    s_lastFrame = 0;
    return;
  }
  if (s_lastFrame && nowMs - s_lastFrame < kFrameMs) return;
  // Time only moves on while running, so the waves freeze where they were and
  // carry on from there (a long gap counts as one frame).
  uint32_t step = s_lastFrame ? nowMs - s_lastFrame : kFrameMs;
  s_animMs += step > 4 * kFrameMs ? kFrameMs : step;
  s_lastFrame = nowMs;
  for (TileFx& fx : s_fx) {
    if (fx.canvas) drawWaves(fx, s_animMs);
    if (fx.w) placeBubbles(fx, s_animMs);
  }
}

void nextPage(uint32_t nowMs) {
  // The catch banner stays up a while (CATCH_BANNER_MS); leaving Catches closes it.
  setHidden(s_banner, true);
  s_bannerUntil = 0;
  Page next = s_page == Page::Catches ? Page::Trip : s_page == Page::Trip ? Page::Details : Page::Catches;
  showPage(next, nowMs);
  refreshLogger(nowMs, true);
}

// ---- Transfer screen ----

// The firmware screen while an update comes in, until the restart, and for a
// while after one fails. True if it's showing.
static bool refreshFirmware(uint32_t nowMs) {
  const bletx::FwStatus& fw = bletx::fwStatus();
  bool show = fw.phase == bletx::FwStatus::Receiving || fw.phase == bletx::FwStatus::Installed ||
              (fw.phase == bletx::FwStatus::Failed && nowMs - fw.endedMs < kFwFailShowMs);
  if (!show) return false;
  if (lv_scr_act() != s_firmwareScreen) lv_scr_load(s_firmwareScreen);

  char buf[48];
  if (FW_BUILD) snprintf(buf, sizeof(buf), "Build %lu " LV_SYMBOL_RIGHT " %lu", (unsigned long)FW_BUILD,
                         (unsigned long)fw.toBuild);
  else snprintf(buf, sizeof(buf), "Build %lu", (unsigned long)fw.toBuild);
  setText(s_fwBuilds, buf);

  int permille = fw.size ? (int)((uint64_t)fw.received * 1000 / fw.size) : 0;
  if (lv_bar_get_value(s_fwBar) != permille) lv_bar_set_value(s_fwBar, permille, LV_ANIM_OFF);
  snprintf(buf, sizeof(buf), "%d%%", permille / 10);
  setText(s_fwPercent, buf);
  snprintf(buf, sizeof(buf), "%.0f / %.0f KB", fw.received / 1024.0, fw.size / 1024.0);
  setText(s_fwBytes, buf);

  lv_color_t c;
  switch (fw.phase) {
    case bletx::FwStatus::Installed:
      c = palette(LV_PALETTE_GREEN);
      setText(s_fwMsg, fw.msg);
      break;
    case bletx::FwStatus::Failed:
      c = palette(LV_PALETTE_RED);
      setText(s_fwMsg, fw.msg);
      break;
    default:
      c = palette(LV_PALETTE_BLUE);
      setText(s_fwMsg, "Keep the phone close");
      break;
  }
  setBorder(s_fwBox, c);
  if (lv_obj_get_style_bg_color(s_fwBar, LV_PART_INDICATOR).full != c.full)
    lv_obj_set_style_bg_color(s_fwBar, c, LV_PART_INDICATOR);
  return true;
}

void refreshTransfer(uint32_t nowMs) {
  if (refreshFirmware(nowMs)) return;
  if (lv_scr_act() == s_firmwareScreen) lv_scr_load(s_transferScreen);
  const bletx::Status& st = bletx::status();
  char buf[48];

  setBorder(s_transferBox,
            palette(st.connected ? LV_PALETTE_GREEN : st.advertising ? LV_PALETTE_ORANGE : LV_PALETTE_RED));
  if (st.connected) snprintf(buf, sizeof(buf), LV_SYMBOL_BLUETOOTH " Connected");
  else if (st.advertising) snprintf(buf, sizeof(buf), LV_SYMBOL_BLUETOOTH " Waiting for phone");
  else snprintf(buf, sizeof(buf), LV_SYMBOL_BLUETOOTH " Off");
  setText(s_bleLabel, buf);

  setText(s_fileLabel, st.segment[0] ? st.segment : "--");
  int permille = st.size ? (int)((uint64_t)st.sent * 1000 / st.size) : 0;
  if (lv_bar_get_value(s_progressBar) != permille) lv_bar_set_value(s_progressBar, permille, LV_ANIM_OFF);
  if (st.size) snprintf(buf, sizeof(buf), "%.1f / %.1f KB", st.sent / 1024.0, st.size / 1024.0);
  else buf[0] = 0;
  setText(s_progressLabel, buf);

  // How much the connected phone doesn't have yet.
  if (st.bytesLeft < 0) snprintf(buf, sizeof(buf), "--");
  else if (st.bytesLeft == 0) snprintf(buf, sizeof(buf), "Up to date");
  else if (st.bytesLeft < 1024 * 1024) snprintf(buf, sizeof(buf), "%.0f KB to go", st.bytesLeft / 1024.0);
  else snprintf(buf, sizeof(buf), "%.1f MB to go", st.bytesLeft / 1048576.0);
  setText(s_leftLabel, buf);
  setText(s_lastMsgLabel, st.lastMsg);
}

// ---- Notice (power) ----

static lv_obj_t* s_notice = nullptr;
static lv_obj_t* s_noticeLine1 = nullptr;
static lv_obj_t* s_noticeLine2 = nullptr;

void showNotice(const char* line1, const char* line2) {
  if (!s_notice) {
    s_notice = lv_obj_create(lv_layer_top());
    lv_obj_set_size(s_notice, LCD_WIDTH, LCD_HEIGHT);
    lv_obj_set_pos(s_notice, 0, 0);
    lv_obj_set_style_radius(s_notice, 25, 0);
    lv_obj_set_style_bg_color(s_notice, lv_color_hex(0x000000), 0);
    lv_obj_set_style_bg_opa(s_notice, LV_OPA_COVER, 0);
    lv_obj_set_style_border_width(s_notice, 3, 0);
    lv_obj_set_style_border_color(s_notice, palette(LV_PALETTE_ORANGE), 0);
    lv_obj_set_style_pad_all(s_notice, 0, 0);
    lv_obj_clear_flag(s_notice, LV_OBJ_FLAG_SCROLLABLE);
    s_noticeLine1 = makeLabel(s_notice, &lv_font_montserrat_24, LV_ALIGN_CENTER, 0, -20, "");
    s_noticeLine2 = makeLabel(s_notice, &lv_font_montserrat_16, LV_ALIGN_CENTER, 0, 24, "");
    lv_obj_t* lines[] = {s_noticeLine1, s_noticeLine2};
    for (lv_obj_t* l : lines) {
      lv_obj_set_width(l, LCD_WIDTH - 20);
      lv_obj_set_style_text_align(l, LV_TEXT_ALIGN_CENTER, 0);
      lv_label_set_long_mode(l, LV_LABEL_LONG_WRAP);
    }
  }
  setText(s_noticeLine1, line1);
  setText(s_noticeLine2, line2 ? line2 : "");
  setHidden(s_notice, false);
}

void hideNotice() {
  if (s_notice) setHidden(s_notice, true);
}

}  // namespace ui
