#include "ui.h"

#include <Arduino.h>
#include <lvgl.h>
#include <time.h>

#include <initializer_list>

#include "anglers.h"
#include "battery.h"
#include "ble_transfer.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "fw_version.h"  // generated at build time by tools/fw_version.py
#include "gps.h"
#include "st7789.h"
#include "status_led.h"
#include "storage.h"
#include "trip_meter.h"
#include "backgrounds.h"
#include "daypart.h"
#include "game.h"
#include "save_state.h"
#include "demo.h"

// src/fonts: Fredoka Bold, the catch digits' font, everywhere (see src/fonts/README.md).
LV_FONT_DECLARE(font_fredoka_72);
LV_FONT_DECLARE(font_fredoka_48);
LV_FONT_DECLARE(font_fredoka_36);
LV_FONT_DECLARE(font_fredoka_24);
LV_FONT_DECLARE(font_fredoka_20);
LV_FONT_DECLARE(font_fredoka_16);
LV_FONT_DECLARE(font_fredoka_12);

namespace ui {

static lv_obj_t* s_loggerScreen;
static lv_obj_t* s_transferScreen;
static lv_obj_t* s_firmwareScreen;  // Transfer mode while a firmware update comes in

// ---- Logger screen: five pages, one press apart (cosy cabin look) ----
// The look is docs/art-direction.md's: the pixel-art lake for the part of the day,
// Fredoka text, white outlined digits, and wood and cream on top (see "The cosy
// cabin style"), under a wooden bar with the time and the battery (or "SD ERROR",
// or "DEMO" in demo mode). Catches (the page most people see): with two anglers,
// each gets half the lake with a name tag, the count and their awards as coins (see "Scenes"); one, three or four anglers get flat retro
// tiles with stepped waves, a pixel fish and square bubbles (see "Retro tiles").
// Trip: a status screen with distance and time on the water, speed and course,
// satellites and HDOP, and the battery. Details: the list of everything else.
// Awards: with two anglers, each one's half of the picture with their name tag
// and a gold medal per kind of award earned this session (game.h); with one,
// three or four, a board per angler ranked by fish. There are no points and no
// boat totals: every number is one angler's own. Trip, Session and Details put
// their values on wooden boards.
// A press of BOOT or the power button moves Catches > Awards > (Trip) > Session > Details >
// Catches; the others go back to Catches by themselves after PAGE_TIMEOUT_MS, and a
// catch always shows on Catches. The border is the health light on every page:
// green a good position, white a rough one, yellow none, red no GPS or a card error.
static lv_obj_t* s_loggerBox;
// Away is the anglers' trip (several days at one base), shown only during one;
// Trip is the session (this file's older name for it).
enum class Page { Catches, Leaderboard, Away, Trip, Details };
static Page s_page = Page::Catches;
static uint32_t s_pageUntil = 0;  // when another page goes back to Catches
static lv_obj_t* s_catchPanel;
static lv_obj_t* s_tripPanel;
static lv_obj_t* s_catchesCard;  // the angler tiles, rebuilt when the anglers change
static lv_obj_t* s_anglerCount[MAX_ANGLERS];  // null past anglers::count()
static lv_obj_t* s_countShadow[MAX_ANGLERS];  // the count again, offset, in the tile's dark shade
static const lv_font_t* s_countFont[MAX_ANGLERS];  // the biggest font the tile's count is drawn in
static int s_tileW = 0;
static int s_shown = 0;  // anglers on the page

// A cartoon battery in the digits' style: white with a black outline and a drop
// shadow, and four rounded cells, each with a highlight along its top.
struct PixelBatt {
  lv_obj_t* box;     // holds the rest, hidden together
  lv_obj_t* seg[4];
  lv_obj_t* shine[4];
};
// The navy bar along the top of every page: the time and the battery.
static const int kHudCount = 6;   // one per page, and the banner
static lv_obj_t* s_clockLabels[kHudCount];  // "14:32", "--:--" or "SD ERROR"
static lv_obj_t* s_hudPcts[kHudCount];      // "78%" or "USB", orange or red when low
static int s_huds = 0;

static lv_obj_t* s_tripTitle;  // "SESSION", or "LAST SESSION" while at the base
static lv_obj_t* s_tripDistance;
static lv_obj_t* s_tripUnit;   // "KM" or "M", beside the distance
static lv_obj_t* s_tripWater;  // "3:42 ON WATER"
static PixelBatt s_tripBatt;
static lv_obj_t* s_battLabel;  // "78%", "USB" or "--"
static lv_obj_t* s_battShadow; // the same, in black, behind it
static lv_obj_t* s_battLeft;   // learned time left: "14H LEFT", "~14H LEFT" or ""
static lv_obj_t* s_speedLabel;
static lv_obj_t* s_courseLabel;  // compass point and degrees: "NE 47"
static lv_obj_t* s_satsLabel;
static lv_obj_t* s_hdopLabel;

// A number drawn with the outlined digit images (as on Catches).
static const int kRowDigits = 4;
struct DigitRow {
  lv_obj_t* row;
  lv_obj_t* d[kRowDigits];
};

// Catch banner: "CATCH!", the angler's name and new count over the whole Catches
// page, for CATCH_BANNER_MS. Also used for undo.
static lv_obj_t* s_banner;
static lv_obj_t* s_bannerTitle;
static lv_obj_t* s_bannerName;
static lv_obj_t* s_bannerBg;      // the lake picture behind the banner's window
static lv_obj_t* s_bannerWin;     // the window, in the angler's colour
static DigitRow s_bannerDigits;    // the angler's count
static lv_obj_t* s_bannerFish;
static lv_obj_t* s_bannerNote;
static lv_obj_t* s_bannerHint;
static uint32_t s_bannerUntil = 0;  // when the banner or a sign goes away; 0 while none is up

// Catch sign (two anglers, docs/art-direction.md): a wooden sign over the
// catcher's half only, so the other half and the match stay in view. It shows
// CATCH!, the new count and "SAVED - HOLD TO UNDO", or each award the catch
// earned in turn as a big coin with its name and what it was for. In red, with "NOT
// SAVED", when the catch couldn't be written: nothing else in the game is red.
// An undo gets a small sign of its own with just an arrow and the new count.
// One, three or four anglers still get the banner above.
static lv_obj_t* s_signOuter;  // holds the sign and its shadow; placed over a half
static lv_obj_t* s_sign;
static lv_obj_t* s_signTitle;
static lv_obj_t* s_signTitleBack;  // the title's dark copy behind it
static DigitRow s_signDigits;
static lv_obj_t* s_signNote;
static lv_obj_t* s_signCoin;       // the award's painted medal
static lv_obj_t* s_signFill;  // the sign's canvas (hidden, with its ends, when it's red)
static lv_obj_t* s_signAwardName;
static lv_obj_t* s_signAwardPts;
static const int kSignDots = 8;
static lv_obj_t* s_signDot[kSignDots];
static lv_obj_t* s_undoOuter;
static DigitRow s_undoDigits;

// Leaderboard page (the fishing game, game.h): a row per angler, ranked by
// fish this session, with their awards. A box like
// the Trip page's per row; rows are rebuilt when the anglers change.
struct BoardRow {
  lv_obj_t* box;
  lv_obj_t* rank;    // "1ST"
  lv_obj_t* pill;    // the name, in a cream tag
  lv_obj_t* dot;     // in the tag, the angler's colour
  lv_obj_t* name;
  lv_obj_t* points;  // the fish as text (3 or 4 anglers)
  DigitRow digits;   // the fish in outlined digits (1 or 2 anglers)
  lv_obj_t* pts;     // "FISH"
  lv_obj_t* fish;    // "2 AWARDS"
  lv_obj_t* award;   // their latest award (3 or 4 anglers)
  lv_obj_t* recent[3];  // their latest three awards, newest first (1 or 2 anglers)
  lv_obj_t* coin[3];    // each award's coin, before its name
};
// With two anglers the page is Awards instead (Jason, 2026-12-10;
// design/explorations/2026-12-10-awards/, C2): no boards, each angler's half of
// the picture with their name tag (in their colour, the fish small beside the
// name) and a gold medal per kind of award they've earned this session, its name
// under it and "x2" on it when earned more than once.
struct AwardsHalf {
  lv_obj_t* tag;
  lv_obj_t* dot;
  lv_obj_t* name;
  lv_obj_t* fish;                      // "11 FISH", in the tag
  lv_obj_t* medal[game::kKindCount];   // the coin's holder (with its shadow)
  lv_obj_t* times[game::kKindCount];   // the "x2" badge's holder
  lv_obj_t* timesText[game::kKindCount];
  lv_obj_t* label[game::kKindCount];   // the name under the medal
  lv_obj_t* labelText[game::kKindCount];
  lv_obj_t* none;                      // "NO AWARDS YET"
  int medalTop;
};
static AwardsHalf s_aw[2];
static bool s_awardsView = false;

static lv_obj_t* s_board;
static lv_obj_t* s_boardTitle;  // "AWARDS", or "FINAL" once the session is over
static lv_obj_t* s_boardRows;   // holds the rows, rebuilt with the anglers
static BoardRow s_row[MAX_ANGLERS];
static int s_boardShown = 0;
static bool s_boardCompact = false;  // 3 or 4 anglers: smaller rows

// Trip page (Page::Away): the nights at this base and each angler's fish since
// the first night.
static lv_obj_t* s_away;
static lv_obj_t* s_awayTitle;
static DigitRow s_awayNights;
static lv_obj_t* s_awayHere;   // "NIGHTS HERE"
static lv_obj_t* s_awaySince;  // "SINCE SUN 7 DEC"
static lv_obj_t* s_awayTag[MAX_ANGLERS];
static lv_obj_t* s_awayName[MAX_ANGLERS];
static lv_obj_t* s_awayDot[MAX_ANGLERS];
static lv_obj_t* s_awayFish[MAX_ANGLERS];

static int8_t s_wasOver = -1;  // the trip was over at the last refresh (-1 before the first)

// The awards the catch on the banner earned; with more than one, the banner
// shows each in turn for kAwardStepMs.
static game::Award s_bannerAwards[8];
static int s_bannerAwardCount = 0;
static uint32_t s_bannerShownMs = 0;
static int s_bannerAwardShown = -1;
static const uint32_t kAwardStepMs = 2500;

// Every page but Catches sits on the lake picture for the part of the day,
// dimmed, with its title in a pill like the anglers' names (makeScenePage).
static const int kScenePages = 4;
static lv_obj_t* s_pageBg[kScenePages];
static int s_scenePages = 0;
static int s_pagesPart = -1;  // the part of the day the pictures show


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
// A catch button's angler shows in the button's player colour
// (ANGLER_BUTTON_COLOURS). An angler with no button yet keeps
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

// ---- Retro tiles ----
// A tile is the angler's colour, flat, with a light bevel on its top and left
// edges and a black one on the bottom and right. Its bottom kFxH rows are a canvas
// that holds a dithered band, two stepped waves (4 px steps) rolling opposite ways
// and a pixel fish swimming through, all repainted together each frame. Square
// bubbles rise up the tile. The motion runs about 10 frames a second (stepped
// motion suits the look) only while the screen is bright and Catches is showing
// (ui::animate); only the canvas strips and the bubbles are redrawn, and the
// per-pixel work is integer (the C6 has no FPU).
static const int kFxH = 46;        // the canvas strip along each tile's bottom
static const int kBubbles = 4;     // per tile
static const uint32_t kFrameMs = 100;
static const int kHudH = 26;       // the navy bar over the top tile
// The fish, facing left: X outline, O body, W eye. Drawn 2 px per pixel in the tiles.
static const char* const kFish[] = {"...XXXXXX...XX", ".XXOOOOOOX.XOX", "XOWOOOOOOOXOOX", "XOOOOOOOOOOOX.",
                                    "XOOOOOOOOOXOOX", ".XXOOOOOOX.XOX", "...XXXXXX...XX"};
static const int kFishW = 14, kFishH = 7;
struct TileFx {
  lv_obj_t* canvas = nullptr;
  lv_color_t* buf = nullptr;
  int w = 0, h = 0;            // the tile's size
  bool fishRight = false;      // the first tile's fish swims right, the others left
  lv_color_t base, dark, darker, light;
  lv_obj_t* bubble[kBubbles] = {};
};
static TileFx s_fx[MAX_ANGLERS];
// Every layout's strips together are two tiles' width (one, two, or four quarter tiles).
static lv_color_t s_fxBuf[2 * (LCD_WIDTH - 6) * kFxH];
static uint32_t s_lastFrame = 0;
static uint32_t s_animMs = 0;      // time the motion has run, so it resumes where it froze

static lv_color_t tint(lv_color_t c, uint8_t whiteMix) { return lv_color_mix(lv_color_white(), c, whiteMix); }
static lv_color_t shade(lv_color_t c, uint8_t blackMix) { return lv_color_mix(lv_color_black(), c, blackMix); }

// A triangle wave of period 'len' px, amplitude +-amp steps, sampled at x + phase.
// Integer only: a stepped wave looks right for the pixel style anyway.
static int stepWave(int x, int len, int phase, int amp) {
  int p = ((x + phase) % len + len) % len;  // 0..len-1
  int tri = p < len / 2 ? p : len - p;      // 0..len/2
  return (tri * 4 * amp + len / 2) / len - amp;
}

// Paints a tile's strip at time 't' (ms) and redraws it.
static void drawFx(TileFx& fx, uint32_t t) {
  const int w = fx.w;
  int ph1 = (int)((t % 3000) * 48 / 3000);         // back wave: 48 px long, one length in 3 s, rightwards
  int ph2 = 32 - (int)((t % 2000) * 32 / 2000);    // front wave: 32 px long, 2 s, leftwards
  for (int x0 = 0; x0 < w; x0 += 4) {
    int top1 = 16 + 2 * stepWave(x0, 48, -ph1, 3);   // back wave's top row in the strip
    int top2 = 30 + 2 * stepWave(x0, 32, -ph2 + 8, 2);
    for (int y = 0; y < kFxH; y++) {
      lv_color_t c = fx.base;
      if (y >= top2) c = fx.darker;
      else if (y >= top1) c = fx.dark;
      for (int x = x0; x < x0 + 4 && x < w; x++) fx.buf[y * w + x] = c;
    }
  }
  // The dither band above the waves: 2 x 2 checks of the dark shade, rows 0-15,
  // only where the back wave hasn't reached.
  for (int y = 0; y < 16; y++) {
    for (int x = 0; x < w; x++) {
      if ((((x >> 1) + (y >> 1)) & 1) == 0 && fx.buf[y * w + x].full == fx.base.full) fx.buf[y * w + x] = fx.dark;
    }
  }
  // The fish: across the tile and back round in 6 s, 2 px per sprite pixel.
  int span = w + 2 * kFishW * 2;
  int pos = (int)((t % 6000) * span / 6000) - kFishW * 2;
  int fxX = fx.fishRight ? pos : w - kFishW * 2 - pos;
  int fxY = kFxH - kFishH * 2 - 4;
  for (int j = 0; j < kFishH; j++) {
    for (int i = 0; i < kFishW; i++) {
      char ch = kFish[j][fx.fishRight ? kFishW - 1 - i : i];  // the sprite faces left; mirror it to swim right
      if (ch == '.') continue;
      lv_color_t c = ch == 'X' ? lv_color_black() : ch == 'W' ? lv_color_white() : fx.light;
      for (int dy = 0; dy < 2; dy++) {
        for (int dx = 0; dx < 2; dx++) {
          int x = fxX + i * 2 + dx, y = fxY + j * 2 + dy;
          if (x >= 0 && x < w && y >= 0 && y < kFxH) fx.buf[y * w + x] = c;
        }
      }
    }
  }
  lv_obj_invalidate(fx.canvas);
}

// Puts a tile's bubbles where they are at time 't' (ms): each rises at its own speed,
// stepping sideways now and then, and starts again at the bottom.
static void placeBubbles(TileFx& fx, uint32_t t) {
  for (int i = 0; i < kBubbles; i++) {
    if (!fx.bubble[i]) continue;
    int speed = 24 + 16 * (i % 2);  // px per second
    int span = fx.h - 16;
    int y = fx.h - 10 - (int)((t / 1000 * speed + (t % 1000) * speed / 1000 + i * 41) % span);
    int x = (fx.w * (2 * i + 1)) / (2 * kBubbles) - 2 + (int)(((t / 250) + i) % 2) * 2;
    lv_obj_set_pos(fx.bubble[i], x & ~1, y & ~1);
  }
}

// A thin solid rectangle: the tiles' bevels and the boxes' edges.
static lv_obj_t* makeRect(lv_obj_t* parent, int x, int y, int w, int h, lv_color_t c) {
  lv_obj_t* r = lv_obj_create(parent);
  lv_obj_remove_style_all(r);
  lv_obj_set_pos(r, x, y);
  lv_obj_set_size(r, w, h);
  lv_obj_set_style_bg_color(r, c, 0);
  lv_obj_set_style_bg_opa(r, LV_OPA_COVER, 0);
  return r;
}

// Styles a new tile and adds its strip, bubbles and bevels (before its labels, so
// the count is drawn over them).
static void decorateTile(int i, lv_obj_t* tile, int w, int h, size_t& poolUsed) {
  lv_color_t c = anglerColour(i);
  lv_obj_set_style_bg_color(tile, c, 0);
  TileFx& fx = s_fx[i];
  fx = TileFx();
  fx.w = w;
  fx.h = h;
  fx.fishRight = i % 2 == 0;
  fx.base = c;
  fx.dark = shade(c, 80);
  fx.darker = shade(c, 130);
  fx.light = tint(c, 150);
  for (int b = 0; b < kBubbles; b++) {
    lv_obj_t* o = makeRect(tile, 0, 0, 4, 4, lv_color_white());
    lv_obj_set_style_bg_opa(o, LV_OPA_70, 0);
    fx.bubble[b] = o;
  }
  size_t px = (size_t)w * kFxH;
  if (poolUsed + px <= sizeof(s_fxBuf) / sizeof(s_fxBuf[0])) {
    fx.buf = s_fxBuf + poolUsed;
    poolUsed += px;
    fx.canvas = lv_canvas_create(tile);
    lv_canvas_set_buffer(fx.canvas, fx.buf, w, kFxH, LV_IMG_CF_TRUE_COLOR);
    lv_obj_set_pos(fx.canvas, 0, h - kFxH);
    drawFx(fx, s_animMs);
  }
  placeBubbles(fx, s_animMs);
  makeRect(tile, 0, 0, w, 2, fx.light);
  makeRect(tile, 0, 0, 2, h, fx.light);
  makeRect(tile, 0, h - 2, w, 2, lv_color_black());
  makeRect(tile, w - 2, 0, 2, h, lv_color_black());
}

// Copies 'in' to 'out' in capitals: they read best on the small screen.
static void upper(const char* in, char* out, size_t len) {
  size_t i = 0;
  for (; in[i] && i + 1 < len; i++) out[i] = (char)toupper((unsigned char)in[i]);
  out[i] = 0;
}

// ---- The cosy cabin style shared by every page (docs/art-direction.md) ----
// The lake picture, white digits with a black outline, and on top of them two
// materials, each with one job: wood (the top bar, boards, planks and signs, with
// cream writing) and cream (name tags, coins and page titles, with brown writing).
// Everything solid has a hard shadow under it. Red is kept for "not saved".
static const lv_color_t kWood = lv_color_hex(0x8A5A34);        // boards' top
static const lv_color_t kWoodDark = lv_color_hex(0x6B4226);    // boards' bottom, the top bar
static const lv_color_t kWoodEdge = lv_color_hex(0x3B2313);
static const lv_color_t kWoodShadow = lv_color_hex(0x2A180C);
static const lv_color_t kCream = lv_color_hex(0xFBECCB);
static const lv_color_t kBrown = lv_color_hex(0x4A2C17);       // on cream
static const lv_color_t kCaption = lv_color_hex(0xF3D9A4);     // small captions on wood
// The top bar, the tags' edges and the award coins (2026-12-10, after the Awards
// page rethink): night navy and gold, no brown.
static const lv_color_t kNavy = lv_color_hex(0x1E262B);       // the top bar: the slate of the cards (2026-12-11)
static const lv_color_t kNavyEdge = lv_color_hex(0x14191D);   // edges, shadows, writing on tags
static const lv_color_t kInk = lv_color_hex(0x16324A);        // the coins' edge and symbol
static const lv_color_t kGold = lv_color_hex(0xFFD24D);       // the coins' face
static const lv_color_t kRibbonInk = lv_color_hex(0x3B2A20);   // names and titles on the ribbons, their outline's umber
static const lv_color_t kTagInk = lv_color_hex(0x2B2A3F);     // name tags' edge, shadow and writing (C, 2026-12-10)
// The cards (Jason's style guide, 2026-12-11: design/explorations/2026-12-11-ribbons/):
// dark slate, a little see-through, with a 2 px gold edge and rounded corners;
// white writing, gold captions. The BOARD_* overrides are for trying others.
#ifndef BOARD_TEXT
#define BOARD_TEXT 0xF8FAFC
#define BOARD_CAPTION 0xD4AF37
#define BOARD_CANVAS 0x1E262B
#define BOARD_CANVAS_DARK 0x14191D
#define BOARD_GOOD 0x2ECC71
#endif
#ifndef BOARD_OPA
#define BOARD_OPA 217   // 85%: a little of the picture shows through
#endif
#ifndef BOARD_FRAME
#define BOARD_FRAME 0xD4AF37  // the cards' edge
#endif
static const int kCardRadius = 11;
static const lv_color_t kBoardText = lv_color_hex(BOARD_TEXT);
static const lv_color_t kBoardCaption = lv_color_hex(BOARD_CAPTION);
static const lv_color_t kCanvas = lv_color_hex(BOARD_CANVAS);
static const lv_color_t kCanvasDark = lv_color_hex(BOARD_CANVAS_DARK);  // dots, wells and the title's emboss
static const lv_color_t kRed = lv_color_hex(0xC62828), kRedEdge = lv_color_hex(0x6B0000),
                        kRedShadow = lv_color_hex(0x4A0000);

// A solid shape with a hard shadow showing 'shadow' px below it: an outer
// rectangle in the shadow's colour, padded at the bottom, holding the shape.
// 'w' or 'h' may be LV_SIZE_CONTENT. Returns the shape; its holder goes in 'outer'.
static lv_obj_t* makeSolid(lv_obj_t* parent, lv_coord_t w, lv_coord_t h, lv_coord_t radius, int shadow,
                           lv_color_t shadowColour, lv_obj_t** outer = nullptr) {
  lv_obj_t* o = lv_obj_create(parent);
  lv_obj_remove_style_all(o);
  lv_obj_set_size(o, w == LV_SIZE_CONTENT ? LV_SIZE_CONTENT : w, h == LV_SIZE_CONTENT ? LV_SIZE_CONTENT : h + shadow);
  lv_obj_set_style_bg_color(o, shadowColour, 0);
  lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
  lv_obj_set_style_radius(o, radius, 0);
  lv_obj_set_style_pad_bottom(o, shadow, 0);
  lv_obj_clear_flag(o, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_t* s = lv_obj_create(o);
  lv_obj_remove_style_all(s);
  lv_obj_set_size(s, w, h);
  lv_obj_set_style_radius(s, radius, 0);
  lv_obj_set_style_bg_opa(s, LV_OPA_COVER, 0);
  lv_obj_clear_flag(s, LV_OBJ_FLAG_SCROLLABLE);
  if (outer) *outer = o;
  return s;
}

// The painted pieces (tools/make_paint.py).
extern "C" {
extern const lv_img_dsc_t* const medal_paint[game::kKindCount];
}

// Turns a makeSolid face 'b' (w x h, holder 'o') into a card: dark slate, a
// little see-through, with a gold edge. The face's own border stays (see-through)
// so the contents keep their places. Returns the card's fill, child 0; children 1
// and 2 are empty and hidden (they were the canvas's brush ends; code that
// resizes or hides children 0-2 still works).
static lv_obj_t* paintCanvas(lv_obj_t* b, lv_obj_t* o, int w, int h) {
  lv_obj_set_style_bg_opa(o, LV_OPA_TRANSP, 0);
  lv_obj_set_style_bg_opa(b, LV_OPA_TRANSP, 0);
  lv_obj_set_style_bg_grad_dir(b, LV_GRAD_DIR_NONE, 0);
  lv_obj_set_style_border_width(b, 2, 0);
  lv_obj_set_style_border_opa(b, LV_OPA_TRANSP, 0);
  lv_obj_set_style_radius(b, 0, 0);
  lv_obj_add_flag(o, LV_OBJ_FLAG_OVERFLOW_VISIBLE);
  lv_obj_add_flag(b, LV_OBJ_FLAG_OVERFLOW_VISIBLE);
  lv_obj_t* fill = lv_obj_create(b);
  lv_obj_remove_style_all(fill);
  lv_obj_clear_flag(fill, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_clear_flag(fill, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_size(fill, w, h);
  lv_obj_set_pos(fill, -2, -2);  // the border's 2 px
  lv_obj_set_style_radius(fill, kCardRadius, 0);
  lv_obj_set_style_bg_color(fill, kCanvas, 0);
  lv_obj_set_style_bg_opa(fill, BOARD_OPA, 0);
  if (BOARD_FRAME) {
    lv_obj_set_style_border_width(fill, 2, 0);
    lv_obj_set_style_border_color(fill, lv_color_hex(BOARD_FRAME), 0);
  }
  for (int i = 0; i < 2; i++) {
    lv_obj_t* e = lv_obj_create(b);
    lv_obj_remove_style_all(e);
    lv_obj_set_size(e, 0, 0);
    lv_obj_add_flag(e, LV_OBJ_FLAG_HIDDEN);
  }
  return fill;
}

// A painted canvas board for a page's values; children align inside it.
static lv_obj_t* makeBoard(lv_obj_t* parent, int x, int y, int w, int h, lv_obj_t** outer = nullptr) {
  lv_obj_t* o;
  lv_obj_t* b = makeSolid(parent, w, h, 0, 0, kWoodShadow, &o);
  lv_obj_set_pos(o, x, y);
  paintCanvas(b, o, w, h);
  if (outer) *outer = o;
  return b;
}

// Jason's ribbon (tools/make_ribbons.py): [0] white, to tint with a player's colour, [1] gold.
extern "C" {
extern const lv_img_dsc_t* const ribbon_big[2];
extern const lv_img_dsc_t* const ribbon_small[2];
extern const int ribbon_big_text_y[2];
extern const int ribbon_small_text_y[2];
}

// Puts ribbon 'c' (0 white, 1 gold) behind tag face 't' of height 'h', with its
// front band's middle on the writing.
static void setRibbon(lv_obj_t* t, int h, int c) {
  lv_obj_t* r = lv_obj_get_child(t, 0);
  bool big = h >= 24;
  const lv_img_dsc_t* src = big ? ribbon_big[c] : ribbon_small[c];
  if (lv_img_get_src(r) == src) return;
  lv_img_set_src(r, src);
  int textY = big ? ribbon_big_text_y[c] : ribbon_small_text_y[c];
  // Capitals sit a little above the middle of the label's box.
  lv_obj_align(r, LV_ALIGN_CENTER, 0, src->header.h / 2 - textY - (big ? 2 : 1));
}

// A name tag or page title: the label (and a dot, 'dot', may be null) on one of
// Jason's ribbons (2026-12-11), centred on the writing and wider than it. The
// holder is 'h' high and as wide as the writing, so pages place it as before; the
// ribbon hangs over its edges. Returns the holder; the label goes in 'label'.
// A title gets the gold ribbon; colourTag picks an angler's.
static lv_obj_t* makeTag(lv_obj_t* parent, const lv_font_t* font, const char* text, lv_obj_t** label,
                         lv_obj_t** dot = nullptr, int h = 24) {
  lv_obj_t* o;
  lv_obj_t* t = makeSolid(parent, LV_SIZE_CONTENT, h, 0, 0, kTagInk, &o);
  lv_obj_set_style_bg_opa(o, LV_OPA_TRANSP, 0);
  lv_obj_set_style_bg_opa(t, LV_OPA_TRANSP, 0);
  lv_obj_set_style_border_width(t, 2, 0);  // see-through, so the tag keeps its size
  lv_obj_set_style_border_opa(t, LV_OPA_TRANSP, 0);
  lv_obj_add_flag(o, LV_OBJ_FLAG_OVERFLOW_VISIBLE);
  lv_obj_add_flag(t, LV_OBJ_FLAG_OVERFLOW_VISIBLE);
  const int padHor = h < 24 ? 6 : 10;
  lv_obj_set_style_pad_hor(t, padHor, 0);
  lv_obj_t* r = lv_img_create(t);  // child 0: the ribbon
  lv_obj_add_flag(r, LV_OBJ_FLAG_FLOATING);  // not part of the row
  lv_obj_t* spare = lv_obj_create(t);  // child 1, kept so the writing starts at child 2
  lv_obj_remove_style_all(spare);
  lv_obj_add_flag(spare, LV_OBJ_FLAG_HIDDEN);
  setRibbon(t, h, 1);
  lv_obj_set_flex_flow(t, LV_FLEX_FLOW_ROW);
  lv_obj_set_flex_align(t, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_CENTER);
  lv_obj_set_style_pad_column(t, 5, 0);
  if (dot) {
    *dot = lv_obj_create(t);
    lv_obj_remove_style_all(*dot);
    lv_obj_set_size(*dot, 8, 8);
    lv_obj_set_style_radius(*dot, LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_bg_opa(*dot, LV_OPA_COVER, 0);
  }
  lv_obj_t* l = lv_label_create(t);
  lv_obj_set_style_text_font(l, font, 0);
  lv_obj_set_style_text_color(l, kRibbonInk, 0);
  lv_label_set_text(l, text);
  if (label) *label = l;
  return o;
}

// An angler's name tag is filled with their colour (docs/art-direction.md); the
// dot is then not needed. 'tag' is makeTag's holder.
// The colour is softened so it sits in the painting: part of it is swapped for a
// warm grey of the same brightness and a little for cream, then it's pulled toward
// ochre (less green and blue). Bright yellow becomes ochre, bright green a leaf green.
static lv_color_t muted(lv_color_t c) {
  int r = c.ch.red << 3, g = c.ch.green << 2, b = c.ch.blue << 3;
  int lum = (r * 299 + g * 587 + b * 114) / 1000;
  int gr = LV_MIN(255, lum + 20), gg = LV_MAX(0, lum - 5), gb = LV_MAX(0, lum - 30);
  r = (r * 109 + gr * 108 + 0xFF * 38) / 255;  // 43% colour, 42% grey, 15% cream
  g = (g * 109 + gg * 108 + 0xF6 * 38) / 255;
  b = (b * 109 + gb * 108 + 0xE6 * 38) / 255;
  return lv_color_make(r * 242 / 255, g * 224 / 255, b * 204 / 255);
}

// An angler's tag: the white ribbon washed with their colour. The writing is in
// umber ink.
static void colourTag(lv_obj_t* tag, lv_obj_t* dot, lv_color_t c) {
  lv_obj_t* face = lv_obj_get_child(tag, 0);
  setRibbon(face, lv_obj_get_height(face), 0);
  lv_obj_t* rib = lv_obj_get_child(face, 0);
  const lv_opa_t wash = LV_OPA_50;
  if (lv_obj_get_style_img_recolor_opa(rib, LV_PART_MAIN) != wash ||
      lv_obj_get_style_img_recolor(rib, LV_PART_MAIN).full != c.full) {
    lv_obj_set_style_img_recolor(rib, c, 0);
    lv_obj_set_style_img_recolor_opa(rib, wash, 0);
  }
  for (uint32_t i = 2; i < lv_obj_get_child_cnt(face); i++) {
    lv_obj_t* l = lv_obj_get_child(face, i);
    if (!lv_obj_check_type(l, &lv_label_class)) continue;
    if (lv_obj_get_style_text_color(l, LV_PART_MAIN).full != kRibbonInk.full) lv_obj_set_style_text_color(l, kRibbonInk, 0);
  }
  if (dot && !lv_obj_has_flag(dot, LV_OBJ_FLAG_HIDDEN)) lv_obj_add_flag(dot, LV_OBJ_FLAG_HIDDEN);
}

// The award coins (tools/make_coins.py), one per game::Kind.
extern "C" {
extern const lv_img_dsc_t* const coin_small[game::kKindCount];   // 15 x 16, the whole coin
extern const lv_img_dsc_t* const coin_symbol[game::kKindCount];  // 26 px, the symbol alone
extern const lv_img_dsc_t undo_arrow;
}

// Text with a dark copy 1 px right and 2 down behind it, so cream writing stands
// out on wood. Returns the front label; the copy goes in 'back'.
static lv_obj_t* makeRaisedLabel(lv_obj_t* parent, const lv_font_t* font, lv_align_t align, int x, int y,
                                 const char* text, lv_obj_t** back) {
  *back = makeLabel(parent, font, align, x + 1, y + 2, text, kWoodShadow);
  return makeLabel(parent, font, align, x, y, text, kCream);
}
static void setRaisedText(lv_obj_t* front, lv_obj_t* back, const char* text) {
  setText(front, text);
  setText(back, text);
}

// The old window, now a board: Awards (1, 3 or 4 anglers), Trip, Session and Details use it.
static lv_obj_t* makeWindow(lv_obj_t* parent, int x, int y, int w, int h) { return makeBoard(parent, x, y, w, h); }

// ---- Scenes (two anglers) ----
// With two anglers the page is two tackle badges on plain dark green, one per
// angler: an ink edge, a gold ring and a red or blue face with the count in the
// big white outlined digits, and the angler's name on a cream plate over the
// bottom of the badge. Along the bottom, the trip strip: a light (green on a trip,
// grey at home), the trip's time and distance or AT HOME, and along its top a thin
// line in the GPS's health colour, which stands in for the border on this page.
// Built to be read at a glance in the sun (Jason, 2026-12-14; docs/art-direction.md).
extern "C" {
extern const lv_img_dsc_t* const digit_big[10];
extern const lv_img_dsc_t* const digit_small[10];
extern const lv_img_dsc_t fish_banner;
}
static const int kMaxDigits = 4;
static bool s_scene = false;  // the page is the two-angler badges, not tiles
static daypart::Part s_part = daypart::Part::Daytime;
static uint32_t s_partCheckedMs = 0;
static double s_sunLat = SUN_DEFAULT_LAT, s_sunLon = SUN_DEFAULT_LON;  // updated from the GPS
static lv_obj_t* s_digitRow[2];
static lv_obj_t* s_digit[2][kMaxDigits];
// Each angler's part of the page, as page rows (the catch and undo signs cover it).
static int s_halfTop[2], s_halfBottom[2];

static const lv_color_t kGround = lv_color_hex(0x162822);
static const lv_color_t kBadgeInk = lv_color_hex(0x101824);
static const lv_color_t kBadgeGold = lv_color_hex(0xE6AA32);
static const lv_color_t kPlate = lv_color_hex(0xFFF4DE);
static const lv_color_t kLampOk = lv_color_hex(0x3CD264), kLampWait = lv_color_hex(0xFFC400), kLampRough = lv_color_hex(0xF8FAFC),
                        kLampBad = lv_color_hex(0xE63C32), kLampOff = lv_color_hex(0x78827E);
static const int kBadge = 116, kStripH = 32;
static const int kBadgeY[2] = {86, 213};  // badge centres, page rows (89 and 216 on the screen)

// Each badge's parts, so a catch can grow and pulse it (pulseBadge).
static lv_obj_t* s_badgePart[2][3];  // ink edge, gold ring, face
static lv_obj_t* s_plate[2];
static int s_pulseAngler = -1;       // the badge pulsing after a catch, or -1
static uint32_t s_pulseStart = 0;
static const uint32_t kPulseMs = 4000, kPulseFrameMs = 50;
static lv_obj_t* s_stripLine;  // the GPS's colour
static lv_obj_t* s_stripLamp;  // green on a trip, grey at home
static lv_obj_t* s_stripTime;  // "2:14", or "AT HOME"
static lv_obj_t* s_stripDist;  // "8.4 KM", hidden at home

// The screen reads the catches and the game through these: the real trip, or the
// made-up one while demo mode is on (demo.h).
static const play::Standing& standingNow() { return demo::on() ? demo::standing() : play::standing(); }
static unsigned long catchesNow(int i) { return demo::on() ? demo::catches(i) : trip::meter().catches[i]; }

// The part of the day now, or daytime until the clock is set.
static daypart::Part partNow() {
  if (!clk::isSet()) return daypart::Part::Daytime;
  return daypart::at(clk::now(), s_sunLat, s_sunLon);
}

static lv_obj_t* makeDisc(lv_obj_t* parent, int cx, int cy, int d, lv_color_t c) {
  lv_obj_t* o = makeRect(parent, cx - d / 2, cy - d / 2, d, d, c);
  lv_obj_set_style_radius(o, LV_RADIUS_CIRCLE, 0);
  return o;
}

static void buildScenes(int cardW, int cardH) {
  s_scene = true;
  s_pulseAngler = -1;
  lv_obj_t* ground = makeRect(s_catchesCard, 0, 0, cardW, cardH, kGround);
  (void)ground;
  const int cx = cardW / 2;
  for (int i = 0; i < 2; i++) {
    int cy = kBadgeY[i];
    s_halfTop[i] = i == 0 ? kHudH : (kBadgeY[0] + kBadgeY[1]) / 2;
    s_halfBottom[i] = i == 0 ? (kBadgeY[0] + kBadgeY[1]) / 2 : cardH - kStripH;
    s_badgePart[i][0] = makeDisc(s_catchesCard, cx, cy, kBadge, kBadgeInk);
    s_badgePart[i][1] = makeDisc(s_catchesCard, cx, cy, kBadge - 8, kBadgeGold);
    s_badgePart[i][2] = makeDisc(s_catchesCard, cx, cy, kBadge - 24, anglerColour(i));

    // The count, centred on the face.
    lv_obj_t* row = lv_obj_create(s_catchesCard);
    lv_obj_remove_style_all(row);
    lv_obj_set_size(row, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
    lv_obj_set_flex_flow(row, LV_FLEX_FLOW_ROW);
    lv_obj_set_flex_align(row, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_END, LV_FLEX_ALIGN_END);
    lv_obj_set_style_pad_column(row, 0, 0);
    lv_obj_add_flag(row, LV_OBJ_FLAG_OVERFLOW_VISIBLE);  // the digits grow past it in a pulse
    int digitH = digit_big[0]->header.h;
    lv_obj_align(row, LV_ALIGN_TOP_MID, 1, cy - digitH / 2 - 4);
    s_digitRow[i] = row;
    for (int d = 0; d < kMaxDigits; d++) {
      s_digit[i][d] = lv_img_create(row);
      lv_img_set_src(s_digit[i][d], digit_big[0]);
      if (d) lv_obj_add_flag(s_digit[i][d], LV_OBJ_FLAG_HIDDEN);
    }

    // The name plate over the bottom of the badge.
    lv_obj_t* plate = lv_obj_create(s_catchesCard);
    lv_obj_remove_style_all(plate);
    lv_obj_set_size(plate, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
    lv_obj_set_style_bg_color(plate, kPlate, 0);
    lv_obj_set_style_bg_opa(plate, LV_OPA_COVER, 0);
    lv_obj_set_style_border_color(plate, kBadgeInk, 0);
    lv_obj_set_style_border_width(plate, 2, 0);
    lv_obj_set_style_radius(plate, 8, 0);
    lv_obj_set_style_pad_hor(plate, 12, 0);
    lv_obj_set_style_pad_ver(plate, 1, 0);
    lv_obj_set_style_min_width(plate, 84, 0);
    lv_obj_clear_flag(plate, LV_OBJ_FLAG_SCROLLABLE);
    char name[ANGLER_NAME_MAX + 1];
    upper(anglers::get(i).name, name, sizeof(name));
    lv_obj_t* l = lv_label_create(plate);
    lv_obj_set_style_text_font(l, &font_fredoka_20, 0);
    lv_obj_set_style_text_color(l, kBadgeInk, 0);
    lv_label_set_text(l, name);
    lv_label_set_long_mode(l, LV_LABEL_LONG_DOT);
    lv_obj_set_style_max_width(l, cardW - 40, 0);
    lv_obj_center(l);
    lv_obj_align(plate, LV_ALIGN_TOP_MID, 0, cy + 37);
    s_plate[i] = plate;
  }

  // The trip strip.
  lv_obj_t* strip = makeRect(s_catchesCard, 0, cardH - kStripH, cardW, kStripH, kBadgeInk);
  s_stripLine = makeRect(strip, 0, 0, cardW, 3, kLampOk);
  s_stripLamp = makeDisc(strip, 14, 3 + (kStripH - 3) / 2, 12, kLampOff);
  s_stripTime = makeLabel(strip, &font_fredoka_20, LV_ALIGN_LEFT_MID, 26, 2, "", kWhite);
  s_stripDist = makeLabel(strip, &font_fredoka_20, LV_ALIGN_RIGHT_MID, -14, 2, "", kWhite);
}

static void formatDistance(double m, char* out, size_t len);

// The trip strip and the GPS line: 'health' is the border's colour on other pages.
// While nothing is being saved it says why, in that colour, instead of the time and distance.
static void refreshStrip(lv_color_t health, savestate::State saving, uint32_t nowMs) {
  if (!s_scene) return;
  setBgColour(s_stripLine, health);
  bool onTrip = demo::on() || !trip::atHome();
  if (const char* why = demo::on() ? nullptr : savestate::stripText(saving)) {
    lv_color_t c = saving == savestate::State::NoFix ? kLampWait : kLampBad;
    setBgColour(s_stripLamp, c);
    setTextColour(s_stripTime, c);
    setText(s_stripTime, why);
    setHidden(s_stripDist, true);
    return;
  }
  bool edge = !demo::on() && trip::zone() == fence::Zone::Edge;
  setBgColour(s_stripLamp, edge ? kWhite : onTrip ? kLampOk : kLampOff);
  setHidden(s_stripDist, !onTrip);
  setTextColour(s_stripTime, onTrip || edge ? kWhite : kLampOff);
  if (!onTrip) {
    setText(s_stripTime, edge ? "LEAVING" : "AT HOME");
    return;
  }
  const trip::Meter& tm = trip::meter();
  uint32_t secs;
  if (demo::on()) secs = demo::waterS();
  else if (clk::isSet() && tm.startUtc) secs = (uint32_t)(clk::now() - tm.startUtc);
  else secs = (nowMs - tm.startMs) / 1000;
  char buf[24];
  snprintf(buf, sizeof(buf), "%lu:%02lu", (unsigned long)(secs / 3600), (unsigned long)(secs / 60 % 60));
  setText(s_stripTime, buf);
  formatDistance(demo::on() ? demo::distanceM() : tm.distanceM, buf, sizeof(buf));
  upper(buf, buf, sizeof(buf));
  setText(s_stripDist, buf);
}

// A count in a badge: big digits, or the smaller ones from three digits up.
static void setSceneCount(int i, const char* text) {
  int n = strlen(text);
  if (n > kMaxDigits) n = kMaxDigits;
  const lv_img_dsc_t* const* set = n >= 3 ? digit_small : digit_big;
  for (int d = 0; d < kMaxDigits; d++) {
    lv_obj_t* img = s_digit[i][d];
    bool show = d < n;
    setHidden(img, !show);
    if (show) {
      const lv_img_dsc_t* src = set[text[d] - '0'];
      if (lv_img_get_src(img) != src) lv_img_set_src(img, src);
    }
  }
  // Smaller digits sit a little lower, so they stay centred on the face.
  int h = set[0]->header.h;
  lv_obj_align(s_digitRow[i], LV_ALIGN_TOP_MID, 1, kBadgeY[i] - h / 2 - 4);
}

// Badge 'i' at diameter 'd' (kBadge at rest): the rings, the digits (zoomed, with
// the gaps between them widened to match) and the name plate, all about its centre.
static void sizeBadge(int i, int d) {
  if (!s_scene) return;
  const int cx = (LCD_WIDTH - 6) / 2, cy = kBadgeY[i];
  const int inset[3] = {0, 8, 24};
  for (int k = 0; k < 3; k++) {
    int dk = d - inset[k] * d / kBadge;
    lv_obj_set_size(s_badgePart[i][k], dk, dk);
    lv_obj_set_pos(s_badgePart[i][k], cx - dk / 2, cy - dk / 2);
  }
  uint16_t zoom = (uint16_t)(256 * d / kBadge);
  int digitW = lv_obj_get_self_width(s_digit[i][0]);
  if (digitW <= 0) digitW = digit_big[0]->header.w;
  for (int k = 0; k < kMaxDigits; k++) lv_img_set_zoom(s_digit[i][k], zoom);
  lv_obj_set_style_pad_column(s_digitRow[i], digitW * (zoom - 256) / 256, 0);
  lv_obj_align(s_plate[i], LV_ALIGN_TOP_MID, 0, cy + 37 * d / kBadge);
}

// The pulse after a catch: the catcher's badge swells in a quarter second, beats
// a few times, then settles back, kPulseMs in all. Drawn while the screen is bright.
static void pulseBadge(uint32_t nowMs) {
  if (s_pulseAngler < 0) return;
  uint32_t t = nowMs - s_pulseStart;
  int i = s_pulseAngler;
  if (t >= kPulseMs) {
    sizeBadge(i, kBadge);
    s_pulseAngler = -1;
    return;
  }
  const int big = 146;  // nearly the page's width
  int d;
  if (t < 250) d = kBadge + (big - kBadge) * (int)t / 250;
  else if (t > kPulseMs - 300) d = kBadge + (big - kBadge) * (int)(kPulseMs - t) / 300;
  else {
    // Beats: a quick swell and a slow ease back, every 700 ms.
    uint32_t ph = (t - 250) % 700;
    int beat = ph < 150 ? (int)ph * 10 / 150 : 10 - (int)(ph - 150) * 10 / 550;
    d = big - 10 + beat;
  }
  sizeBadge(i, d & ~1);
}

static void startPulse(int i, uint32_t nowMs) {
  if (s_pulseAngler >= 0 && s_pulseAngler != i) sizeBadge(s_pulseAngler, kBadge);
  s_pulseAngler = i;
  s_pulseStart = nowMs;
  // In front of the other badge and the strip, under the top bar.
  for (int k = 0; k < 3; k++) lv_obj_move_foreground(s_badgePart[i][k]);
  lv_obj_move_foreground(s_digitRow[i]);
  lv_obj_move_foreground(s_plate[i]);
}
// The catches card: one to MAX_ANGLERS anglers, each a tile filled edge to edge
// with its button's colour and the name and count in black or white on top
// (textOn). One angler fills the page, two get a half each (top and bottom), three
// or four a quarter. The top tiles keep their text below the HUD bar.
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
  s_scene = false;
  s_shown = n;
  if (n == 2) return buildScenes(cardW, cardH);
  int w = grid ? cardW / 2 : cardW;
  int h = n == 1 ? cardH : cardH / 2;
  s_tileW = w;  // the narrowest tile, for setCount
  const lv_font_t* nameFont = grid ? &font_fredoka_12 : &font_fredoka_20;
  const lv_font_t* countFont = grid ? &font_fredoka_36 : &font_fredoka_72;
  int nameH = lv_font_get_line_height(nameFont), countH = lv_font_get_line_height(countFont);
  const int kNameGap = 8, kHudClear = kHudH + 8;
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
    // The text sits in the space above the waves, below the HUD bar on the top row.
    int room = tileH - kFxH + 10;
    int top = (room - block) / 2;
    if (row == 0 && top < kHudClear) top = kHudClear;
    lv_color_t fg = textOn(anglerRgb(i));
    char name[ANGLER_NAME_MAX + 1];
    upper(anglers::get(i).name, name, sizeof(name));
    lv_obj_t* nameLabel = makeLabel(tile, nameFont, LV_ALIGN_TOP_MID, 0, top, name, fg);
    lv_label_set_long_mode(nameLabel, LV_LABEL_LONG_DOT);
    lv_obj_set_width(nameLabel, tileW - 10);
    lv_obj_set_style_text_align(nameLabel, LV_TEXT_ALIGN_CENTER, 0);
    // The count, with a copy in the dark shade 4 px down and right as its shadow.
    int countY = top + nameH + kNameGap;
    s_countShadow[i] = makeLabel(tile, countFont, LV_ALIGN_TOP_MID, 4, countY + 4, "0", s_fx[i].dark);
    s_anglerCount[i] = makeLabel(tile, countFont, LV_ALIGN_TOP_MID, 0, countY, "0", fg);
    s_countFont[i] = countFont;
  }
}

// A count in the biggest of its tile's font, the 32 px digits and the 16 px pixel
// font that fits across the tile ("100" doesn't fit a half in 64 px digits).
static void setCount(int i, const char* text) {
  if (s_scene) return setSceneCount(i, text);
  lv_obj_t* l = s_anglerCount[i];
  const lv_font_t* fonts[] = {s_countFont[i], &font_fredoka_36, &font_fredoka_20};
  const lv_font_t* use = fonts[2];
  for (const lv_font_t* f : fonts) {
    if (lv_txt_get_width(text, strlen(text), f, 0, LV_TEXT_FLAG_NONE) <= s_tileW - 12) {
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

// A battery w x h (the body; the tip adds w / 10) at x, y.
static PixelBatt makePixelBatt(lv_obj_t* parent, int x, int y, int w, int h) {
  PixelBatt b;
  const int tipW = w / 10 + 5, tipH = h / 2 + 2, kShadow = 3, kRadius = 7, kBorder = 3;
  b.box = lv_obj_create(parent);
  lv_obj_remove_style_all(b.box);
  lv_obj_set_pos(b.box, x, y);
  lv_obj_set_size(b.box, w + tipW + kShadow, h + kShadow + 2);
  lv_obj_clear_flag(b.box, LV_OBJ_FLAG_SCROLLABLE);
  // The shadow, offset down and right like the digits'.
  (void)kShadow;  // no drop shadow on the canvas board
  // The tip, then the body over its left edge, both outlined in ink.
  lv_obj_t* tip = makeRect(b.box, w - 3, (h - tipH) / 2 + 1, tipW, tipH, kBoardText);
  lv_obj_set_style_radius(tip, 3, 0);
  lv_obj_t* body = makeRect(b.box, 1, 1, w, h, kCanvas);
  lv_obj_set_style_radius(body, kRadius, 0);
  lv_obj_set_style_border_width(body, kBorder, 0);
  lv_obj_set_style_border_color(body, kBoardText, 0);
  lv_obj_clear_flag(body, LV_OBJ_FLAG_SCROLLABLE);
  // The well the cells sit in.
  const int kWall = 6;  // the white wall, border included; children sit inside the border
  lv_obj_t* well = makeRect(body, kWall - kBorder, kWall - kBorder, w - 2 * kWall, h - 2 * kWall, kCanvasDark);
  lv_obj_set_style_radius(well, 3, 0);
  lv_obj_clear_flag(well, LV_OBJ_FLAG_SCROLLABLE);
  const int kGap = 2, wellW = w - 2 * kWall, wellH = h - 2 * kWall;
  const int cellW = (wellW - 5 * kGap) / 4, cellH = wellH - 2 * kGap;
  for (int i = 0; i < 4; i++) {
    b.seg[i] = makeRect(well, kGap + i * (cellW + kGap), kGap, cellW, cellH, palette(LV_PALETTE_GREEN));
    lv_obj_set_style_radius(b.seg[i], 2, 0);
    lv_obj_clear_flag(b.seg[i], LV_OBJ_FLAG_SCROLLABLE);
    b.shine[i] = makeRect(b.seg[i], 2, 2, cellW - 4, cellH / 4 > 2 ? cellH / 4 : 2, kWhite);
    lv_obj_set_style_radius(b.shine[i], 1, 0);
    lv_obj_set_style_bg_opa(b.shine[i], LV_OPA_50, 0);
  }
  return b;
}

// Shows the battery at 'percent' in 'colour', or hides it.
static void setPixelBatt(PixelBatt& b, bool show, int percent, lv_color_t colour) {
  setHidden(b.box, !show);
  if (!show) return;
  int segs = (percent + 12) / 25;  // 0-4, rounded
  if (percent > 0 && segs == 0) segs = 1;
  for (int i = 0; i < 4; i++) {
    setHidden(b.seg[i], i >= segs);
    setBgColour(b.seg[i], colour);
  }
}

static DigitRow makeDigitRow(lv_obj_t* parent, lv_align_t align, int x, int y) {
  DigitRow r;
  r.row = lv_obj_create(parent);
  lv_obj_remove_style_all(r.row);
  lv_obj_set_size(r.row, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
  lv_obj_set_flex_flow(r.row, LV_FLEX_FLOW_ROW);
  lv_obj_set_style_pad_column(r.row, 0, 0);
  lv_obj_align(r.row, align, x, y);
  for (int d = 0; d < kRowDigits; d++) {
    r.d[d] = lv_img_create(r.row);
    lv_img_set_src(r.d[d], digit_small[0]);
    if (d) lv_obj_add_flag(r.d[d], LV_OBJ_FLAG_HIDDEN);
  }
  return r;
}

// Shows 'value' in the row's digits ('set': digit_big or digit_small).
static void setDigits(DigitRow& r, unsigned long value, const lv_img_dsc_t* const* set) {
  char text[12];
  snprintf(text, sizeof(text), "%lu", value);
  int n = strlen(text);
  if (n > kRowDigits) n = kRowDigits;
  for (int d = 0; d < kRowDigits; d++) {
    bool show = d < n;
    setHidden(r.d[d], !show);
    if (show && lv_img_get_src(r.d[d]) != set[text[d] - '0']) lv_img_set_src(r.d[d], set[text[d] - '0']);
  }
}

// The wooden time-and-battery bar along a page's top: planks with dark seams
// between them and a dark edge along the bottom.
static void makeHud(lv_obj_t* page) {
  const int w = LCD_WIDTH - 6;
  lv_obj_t* hud = makeRect(page, 0, 0, w, kHudH, kNavy);
  makeRect(hud, 0, kHudH - 2, w, 2, kNavyEdge);
  if (s_huds >= kHudCount) return;
  s_clockLabels[s_huds] = makeLabel(hud, &font_fredoka_20, LV_ALIGN_LEFT_MID, 8, 0, "--:--", kCream);
  s_hudPcts[s_huds] = makeLabel(hud, &font_fredoka_20, LV_ALIGN_RIGHT_MID, -8, 0, "");
  s_huds++;
}

// Where a page sits in the cycle, as a row of dots along the bottom: cream dots
// with a brown edge, the page's own a longer wooden bar.
// Where the page sits in the cycle: a row of dots along the bottom, the page's
// own a wooden bar. One row for every page, in front of them, redrawn by
// showPage, since the cycle has a Trip page only during a trip.
static const int kMaxDots = 6;
static lv_obj_t* s_dots;
static lv_obj_t* s_dot[kMaxDots];

static void makePageDots(lv_obj_t* box) {
  s_dots = lv_obj_create(box);
  lv_obj_remove_style_all(s_dots);
  lv_obj_set_size(s_dots, LCD_WIDTH - 6, 10);
  lv_obj_set_pos(s_dots, 0, LCD_HEIGHT - 6 - 16);
  lv_obj_clear_flag(s_dots, LV_OBJ_FLAG_SCROLLABLE);
  for (int i = 0; i < kMaxDots; i++) {
    s_dot[i] = makeRect(s_dots, 0, 2, 6, 6, kCream);
    lv_obj_set_style_radius(s_dot[i], LV_RADIUS_CIRCLE, 0);
    lv_obj_set_style_outline_width(s_dot[i], 1, 0);
  }
}

static void setPageDots(int index, int count) {
  const int kDot = 6, kOwn = 16, kGap = 6;
  int x = (LCD_WIDTH - 6 - ((count - 1) * kDot + kOwn + (count - 1) * kGap)) / 2;
  for (int i = 0; i < kMaxDots; i++) {
    setHidden(s_dot[i], i >= count);
    if (i >= count) continue;
    int w = i == index ? kOwn : kDot;
    lv_obj_set_pos(s_dot[i], x, 2);
    lv_obj_set_width(s_dot[i], w);
    setBgColour(s_dot[i], i == index ? kGold : kCream);
    lv_obj_set_style_outline_color(s_dot[i], kNavyEdge, 0);
    x += w + kGap;
  }
}

// A page on the lake picture: the time bar and the title in a cream tag. The
// title's label goes in 'title'.
static lv_obj_t* makeScenePage(lv_obj_t* box, const char* text, lv_obj_t** title) {
  lv_obj_t* page = makePage(box);
  const Background& bg = kBackgrounds[(int)daypart::Part::Daytime];
  lv_obj_t* img = lv_img_create(page);
  lv_img_set_src(img, bg.img);
  lv_obj_set_pos(img, 0, kHudH);
  makeHud(page);
  lv_obj_t* tag = makeTag(page, &font_fredoka_16, text, title);
  lv_obj_align(tag, LV_ALIGN_TOP_MID, 0, kHudH + 6);
  if (s_scenePages < kScenePages) {
    s_pageBg[s_scenePages] = img;
    s_scenePages++;
  }
  return page;
}

// The pictures follow the part of the day, like Catches.
static void applyPart(daypart::Part part) {
  if (s_pagesPart == (int)part) return;
  s_pagesPart = (int)part;
  const Background& bg = kBackgrounds[(int)part];
  for (int i = 0; i < s_scenePages; i++) lv_img_set_src(s_pageBg[i], bg.img);
  if (s_bannerBg) lv_img_set_src(s_bannerBg, bg.img);
}

// The page's content runs from under the title to above the dots.
static const int kContentTop = kHudH + 36, kContentBottom = LCD_HEIGHT - 6 - 22;

// Where the fish sit in a row: the digits (1 or 2 anglers) or text (3 or 4).
static const int kBoardDigitsY = 22, kBoardPtsY = 26;

// The name under a medal: short, so three fit across.
static const char* medalName(int kind) {
  return kind == game::SessionWinner ? "WINNER" : game::name((game::Kind)kind);
}

// A small slate pill with 'text' in white, so it reads on the picture.
static lv_obj_t* makeCaptionPill(lv_obj_t* parent, const char* text, lv_obj_t** label) {
  lv_obj_t* p = lv_obj_create(parent);
  lv_obj_remove_style_all(p);
  lv_obj_set_size(p, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
  lv_obj_set_style_bg_color(p, kCanvas, 0);
  lv_obj_set_style_bg_opa(p, BOARD_OPA, 0);
  lv_obj_set_style_radius(p, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_pad_hor(p, 5, 0);
  lv_obj_set_style_pad_ver(p, 1, 0);
  lv_obj_clear_flag(p, LV_OBJ_FLAG_SCROLLABLE);
  *label = lv_label_create(p);
  lv_obj_set_style_text_font(*label, &font_fredoka_12, 0);
  lv_obj_set_style_text_color(*label, kBoardText, 0);
  lv_label_set_text(*label, text);
  return p;
}

static const int kMedal = 40;
// Each angler's Awards board, like the other pages' boards; writing stays this far inside it.
static const int kAwardsBoardX = 6, kAwardsBoardW = LCD_WIDTH - 6 - 12, kAwardsBoardPad = 5;

// The Awards page for two anglers: each half's tag and medals, hidden until refreshAwards.
static void buildAwards() {
  const Background& bg = kBackgrounds[(int)daypart::Part::Daytime];
  for (int i = 0; i < 2; i++) {
    AwardsHalf& h = s_aw[i];
    const auto& box = bg.pill[i];
    int halfTop = i == 0 ? kHudH : bg.jettyBottom;
    int tagTop = box.y + box.h / 2 - 13;
    if (tagTop < halfTop + 4) tagTop = halfTop + 4;
    // Each angler's half is one canvas board: their name tag at the top, then
    // their medals and the medals' names (Jason, 2026-12-10). Room for two-line names.
    const int boardTop = tagTop - 4, boardBottom = tagTop + 26 + 8 + kMedal + 6 + 28 + 4;
    makeBoard(s_boardRows, kAwardsBoardX, boardTop, kAwardsBoardW, boardBottom - boardTop);
    h.tag = makeTag(s_boardRows, &font_fredoka_16, "", &h.name, &h.dot);
    lv_obj_t* face = lv_obj_get_child(h.tag, 0);
    lv_obj_set_flex_align(face, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_END, LV_FLEX_ALIGN_CENTER);
    lv_obj_set_style_pad_bottom(face, 3, 0);
    lv_label_set_long_mode(h.name, LV_LABEL_LONG_DOT);
    lv_obj_set_style_max_width(h.name, LCD_WIDTH - 6 - 90, 0);
    h.fish = lv_label_create(face);
    lv_obj_set_style_text_font(h.fish, &font_fredoka_12, 0);
    lv_obj_set_style_text_color(h.fish, kRibbonInk, 0);
    lv_label_set_text(h.fish, "");
    lv_obj_align(h.tag, LV_ALIGN_TOP_MID, 0, tagTop);
    h.medalTop = tagTop + 26 + 8;
    for (int k = 0; k < game::kKindCount; k++) {
      h.medal[k] = lv_img_create(s_boardRows);  // the painted medal, kMedal across plus 3 px all round
      lv_img_set_src(h.medal[k], medal_paint[k]);
      lv_obj_add_flag(h.medal[k], LV_OBJ_FLAG_HIDDEN);
      lv_obj_t* badge = makeSolid(s_boardRows, LV_SIZE_CONTENT, 16, 3, 0, kBoardText, &h.times[k]);
      lv_obj_set_style_bg_color(badge, kBoardText, 0);  // flat ink
      lv_obj_set_style_pad_hor(badge, 4, 0);
      h.timesText[k] = lv_label_create(badge);
      lv_obj_set_style_text_font(h.timesText[k], &font_fredoka_12, 0);
      lv_obj_set_style_text_color(h.timesText[k], kCanvas, 0);
      lv_obj_add_flag(h.times[k], LV_OBJ_FLAG_HIDDEN);
      h.label[k] = makeCaptionPill(s_boardRows, medalName(k), &h.labelText[k]);
      lv_obj_set_style_bg_opa(h.label[k], LV_OPA_TRANSP, 0);  // plain writing on the board
      lv_obj_set_style_bg_img_src(h.label[k], nullptr, 0);
      lv_obj_set_style_text_align(h.labelText[k], LV_TEXT_ALIGN_CENTER, 0);
      lv_obj_add_flag(h.label[k], LV_OBJ_FLAG_HIDDEN);
    }
    lv_obj_t* noneText;
    h.none = makeCaptionPill(s_boardRows, "NO AWARDS YET", &noneText);
    lv_obj_set_style_bg_opa(h.none, LV_OPA_TRANSP, 0);
    lv_obj_set_style_bg_img_src(h.none, nullptr, 0);
    lv_obj_align(h.none, LV_ALIGN_TOP_MID, 0, h.medalTop + 12);
  }
}

// The leaderboard's rows for the anglers now.
static void buildBoard() {
  lv_obj_clean(s_boardRows);
  int n = anglers::count();
  if (n > MAX_ANGLERS) n = MAX_ANGLERS;
  if (n < 1) n = 1;
  s_boardShown = n;
  s_boardCompact = n > 2;
  s_awardsView = n == 2;
  setHidden(lv_obj_get_parent(lv_obj_get_parent(s_boardTitle)), s_awardsView);
  for (int i = 0; i < MAX_ANGLERS; i++) s_row[i] = BoardRow();
  if (s_awardsView) {
    buildAwards();
    return;
  }
  const int kPageW = LCD_WIDTH - 6, kBoxX = 6, kBoxW = kPageW - 2 * kBoxX, kGap = 6;
  const int kRoom = kContentBottom - kContentTop;
  int h = (kRoom - kGap * (n - 1)) / n;
  if (h > 124) h = 124;
  const int lineH = lv_font_get_line_height(&font_fredoka_12);
  for (int i = 0; i < MAX_ANGLERS; i++) s_row[i] = BoardRow();
  for (int i = 0; i < n; i++) {
    BoardRow& r = s_row[i];
    r.box = makeWindow(s_boardRows, kBoxX, kContentTop + i * (h + kGap), kBoxW, h);
    r.rank = makeLabel(r.box, &font_fredoka_16, LV_ALIGN_TOP_LEFT, 6, 4, "1ST", kBoardText);
    // The name in a cream tag, as on Catches; the fish to its right.
    r.pill = makeTag(r.box, &font_fredoka_12, "", &r.name, &r.dot, 18);
    lv_obj_align(r.pill, LV_ALIGN_TOP_MID, 8, 3);  // its ribbon clears the place
    lv_label_set_long_mode(r.name, LV_LABEL_LONG_DOT);
    lv_obj_set_style_max_width(r.name, kBoxW - 110, 0);
    r.fish = makeLabel(r.box, &font_fredoka_12, LV_ALIGN_TOP_RIGHT, -6, 6, "", kBoardCaption);
    if (s_boardCompact) {
      // One line under the pill: the fish on the left, the latest award on the right.
      r.points = makeLabel(r.box, &font_fredoka_16, LV_ALIGN_TOP_LEFT, 6, kBoardPtsY - 3, "0", kBoardText);
      r.pts = makeLabel(r.box, &font_fredoka_12, LV_ALIGN_TOP_LEFT, 6, kBoardPtsY, "FISH", kBoardCaption);
      r.award = makeLabel(r.box, &font_fredoka_12, LV_ALIGN_TOP_RIGHT, -6, kBoardPtsY, "", kBoardText);
      lv_label_set_long_mode(r.award, LV_LABEL_LONG_DOT);
      lv_obj_set_size(r.award, kBoxW - 80, lineH);
      lv_obj_set_style_text_align(r.award, LV_TEXT_ALIGN_RIGHT, 0);
    } else {
      // The fish in outlined digits, then the latest three awards.
      r.digits = makeDigitRow(r.box, LV_ALIGN_TOP_LEFT, 4, kBoardDigitsY);
      r.pts = makeLabel(r.box, &font_fredoka_12, LV_ALIGN_TOP_LEFT, 6, kBoardDigitsY + 28, "FISH", kBoardCaption);
      int y0 = kBoardDigitsY + digit_small[0]->header.h - 2;
      for (int k = 0; k < 3; k++) {
        r.coin[k] = lv_img_create(r.box);
        lv_img_set_src(r.coin[k], coin_small[0]);
        lv_obj_set_pos(r.coin[k], 4, y0 + k * lineH);
        lv_obj_add_flag(r.coin[k], LV_OBJ_FLAG_HIDDEN);
        r.recent[k] = makeLabel(r.box, &font_fredoka_12, LV_ALIGN_TOP_LEFT, 23, y0 + k * lineH, "");
        lv_label_set_long_mode(r.recent[k], LV_LABEL_LONG_DOT);
        lv_obj_set_size(r.recent[k], kBoxW - 31, lineH);
      }
    }
  }
}

static void buildLogger() {
  s_loggerScreen = lv_obj_create(nullptr);
  s_loggerBox = makeBox(s_loggerScreen);
  const int kPageW = LCD_WIDTH - 6, kPageH = LCD_HEIGHT - 6;
  const int kBoxX = 6, kBoxW = kPageW - 2 * kBoxX;
  const int colL = kBoxW / 4 - 2, colR = 3 * kBoxW / 4 - 2;  // two columns' centres in a window

  // ---- Catches ----
  s_catchPanel = makePage(s_loggerBox);
  s_catchesCard = lv_obj_create(s_catchPanel);
  lv_obj_remove_style_all(s_catchesCard);
  lv_obj_set_size(s_catchesCard, kPageW, kPageH);
  lv_obj_clear_flag(s_catchesCard, LV_OBJ_FLAG_SCROLLABLE);
  buildCatches();
  makeHud(s_catchPanel);

  // Catch banner, hidden until a button is pressed: a window in the angler's
  // colour over the lake picture, under the time bar.
  s_banner = lv_obj_create(s_catchPanel);
  lv_obj_remove_style_all(s_banner);
  lv_obj_set_size(s_banner, kPageW, kPageH);
  lv_obj_clear_flag(s_banner, LV_OBJ_FLAG_SCROLLABLE);
  s_bannerBg = lv_img_create(s_banner);
  lv_img_set_src(s_bannerBg, kBackgrounds[(int)daypart::Part::Daytime].img);
  lv_obj_set_pos(s_bannerBg, 0, kHudH);
  makeHud(s_banner);
  s_bannerWin = makeWindow(s_banner, 6, kHudH + 6, kPageW - 12, kPageH - kHudH - 12);
  lv_obj_set_style_bg_opa(s_bannerWin, LV_OPA_COVER, 0);
  lv_obj_set_style_border_width(s_bannerWin, 3, 0);
  lv_obj_set_style_outline_width(s_bannerWin, 2, 0);
  s_bannerTitle = makeLabel(s_bannerWin, &font_fredoka_24, LV_ALIGN_TOP_MID, 0, 6, "CATCH!");
  s_bannerName = makeLabel(s_bannerWin, &font_fredoka_20, LV_ALIGN_TOP_MID, 0, 34, "");
  lv_label_set_long_mode(s_bannerName, LV_LABEL_LONG_DOT);
  lv_obj_set_width(s_bannerName, kPageW - 28);
  lv_obj_set_style_text_align(s_bannerName, LV_TEXT_ALIGN_CENTER, 0);
  // The count in the big outlined digits, as on Catches.
  s_bannerDigits = makeDigitRow(s_bannerWin, LV_ALIGN_TOP_MID, 0, 60);
  // A big cartoon fish (tools/make_fish.py), white and outlined like the digits.
  s_bannerFish = lv_img_create(s_bannerWin);
  lv_img_set_src(s_bannerFish, &fish_banner);
  lv_obj_align(s_bannerFish, LV_ALIGN_TOP_MID, 0, 136);
  s_bannerNote = makeLabel(s_bannerWin, &font_fredoka_20, LV_ALIGN_TOP_MID, 0, 200, "");
  lv_label_set_long_mode(s_bannerNote, LV_LABEL_LONG_WRAP);
  lv_obj_set_width(s_bannerNote, kPageW - 24);
  lv_obj_set_style_text_align(s_bannerNote, LV_TEXT_ALIGN_CENTER, 0);
  s_bannerHint = makeLabel(s_bannerWin, &font_fredoka_12, LV_ALIGN_BOTTOM_MID, 0, -6, "");
  lv_obj_add_flag(s_banner, LV_OBJ_FLAG_HIDDEN);

  // The catch sign, hidden until a button is pressed; showCatchSign sizes and places it.
  {
    const int kSignW = kPageW - 20;
    s_sign = makeSolid(s_catchPanel, kSignW, 110, 0, 0, kWoodShadow, &s_signOuter);
    s_signFill = paintCanvas(s_sign, s_signOuter, kSignW, 110);
    lv_obj_set_style_bg_opa(s_signFill, LV_OPA_COVER, 0);  // solid: it covers the count
    s_signTitle = makeRaisedLabel(s_sign, &font_fredoka_24, LV_ALIGN_TOP_MID, 0, 2, "CATCH!", &s_signTitleBack);
    s_signDigits = makeDigitRow(s_sign, LV_ALIGN_TOP_MID, 0, 32);
    s_signNote = makeLabel(s_sign, &font_fredoka_12, LV_ALIGN_BOTTOM_MID, 0, -5, "", kBoardText);
    lv_obj_set_width(s_signNote, kSignW - 4);
    lv_obj_set_style_text_align(s_signNote, LV_TEXT_ALIGN_CENTER, 0);
    // An award: its painted medal, its name and what it was for.
    s_signCoin = lv_img_create(s_sign);
    lv_img_set_src(s_signCoin, medal_paint[0]);
    lv_obj_set_pos(s_signCoin, 5, 33);
    s_signAwardName = makeLabel(s_sign, &font_fredoka_16, LV_ALIGN_TOP_LEFT, 58, 36, "", kBoardText);
    lv_label_set_long_mode(s_signAwardName, LV_LABEL_LONG_WRAP);
    lv_obj_set_width(s_signAwardName, kSignW - 4 - 58 - 2);
    s_signAwardPts = makeLabel(s_sign, &font_fredoka_12, LV_ALIGN_TOP_LEFT, 58, 56, "", kBoardCaption);
    lv_label_set_long_mode(s_signAwardPts, LV_LABEL_LONG_WRAP);
    lv_obj_set_width(s_signAwardPts, kSignW - 4 - 58 - 2);
    for (int i = 0; i < kSignDots; i++) {
      s_signDot[i] = makeRect(s_sign, 0, 0, 6, 6, kCanvasDark);
      lv_obj_set_style_radius(s_signDot[i], LV_RADIUS_CIRCLE, 0);
      lv_obj_set_style_border_width(s_signDot[i], 1, 0);
      lv_obj_set_style_border_color(s_signDot[i], kBrown, 0);
    }
    lv_obj_add_flag(s_signOuter, LV_OBJ_FLAG_HIDDEN);

    // The undo sign: just the arrow and the new count.
    lv_obj_t* undo = makeSolid(s_catchPanel, 112, 70, 0, 0, kWoodShadow, &s_undoOuter);
    lv_obj_set_style_bg_opa(paintCanvas(undo, s_undoOuter, 112, 70), LV_OPA_COVER, 0);
    lv_obj_t* arrow = lv_img_create(undo);
    lv_img_set_src(arrow, &undo_arrow);
    lv_obj_align(arrow, LV_ALIGN_LEFT_MID, 14, 0);
    s_undoDigits = makeDigitRow(undo, LV_ALIGN_LEFT_MID, 48, 0);
    lv_obj_add_flag(s_undoOuter, LV_OBJ_FLAG_HIDDEN);
  }

  // ---- Scores ----
  s_board = makeScenePage(s_loggerBox, "AWARDS", &s_boardTitle);
  s_boardRows = lv_obj_create(s_board);
  lv_obj_remove_style_all(s_boardRows);
  lv_obj_set_size(s_boardRows, kPageW, kPageH);
  lv_obj_clear_flag(s_boardRows, LV_OBJ_FLAG_SCROLLABLE);
  buildBoard();
  lv_obj_add_flag(s_board, LV_OBJ_FLAG_HIDDEN);

  // ---- Away: the anglers' trip, several days at one base ----
  s_away = makeScenePage(s_loggerBox, "TRIP", &s_awayTitle);
  {
    int y = kContentTop;
    lv_obj_t* nights = makeWindow(s_away, kBoxX, y, kBoxW, 86);
    s_awayNights = makeDigitRow(nights, LV_ALIGN_TOP_MID, 0, 2);
    s_awayHere = makeLabel(nights, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 50, "NIGHTS HERE", kBoardCaption);
    s_awaySince = makeLabel(nights, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 64, "", kBoardText);
    y += 86 + 6;
    lv_obj_t* fish = makeWindow(s_away, kBoxX, y, kBoxW, kContentBottom - y);
    makeLabel(fish, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 4, "FISH THIS TRIP", kBoardCaption);
    for (int i = 0; i < MAX_ANGLERS; i++) {
      int ry = 24 + i * 30;
      s_awayTag[i] = makeTag(fish, &font_fredoka_12, "", &s_awayName[i], &s_awayDot[i], 20);
      lv_obj_align(s_awayTag[i], LV_ALIGN_TOP_LEFT, 6, ry);
      lv_label_set_long_mode(s_awayName[i], LV_LABEL_LONG_DOT);
      lv_obj_set_style_max_width(s_awayName[i], kBoxW - 70, 0);
      s_awayFish[i] = makeLabel(fish, &font_fredoka_24, LV_ALIGN_TOP_RIGHT, -8, ry - 3, "0", kBoardText);
    }
  }
  lv_obj_add_flag(s_away, LV_OBJ_FLAG_HIDDEN);

  // ---- Trip ----
  s_tripPanel = makeScenePage(s_loggerBox, "SESSION", &s_tripTitle);
  {
    int y = kContentTop;
    lv_obj_t* trip = makeWindow(s_tripPanel, kBoxX, y, kBoxW, 66);
    // The distance with its unit beside it, sitting on the same baseline.
    lv_obj_t* dist = lv_obj_create(trip);
    lv_obj_remove_style_all(dist);
    lv_obj_set_size(dist, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
    lv_obj_set_flex_flow(dist, LV_FLEX_FLOW_ROW);
    lv_obj_set_flex_align(dist, LV_FLEX_ALIGN_CENTER, LV_FLEX_ALIGN_END, LV_FLEX_ALIGN_END);
    lv_obj_set_style_pad_column(dist, 4, 0);
    lv_obj_align(dist, LV_ALIGN_TOP_MID, 0, 5);
    s_tripDistance = lv_label_create(dist);
    lv_obj_set_style_text_font(s_tripDistance, &font_fredoka_36, 0);
    lv_obj_set_style_text_color(s_tripDistance, kBoardText, 0);
    lv_label_set_text(s_tripDistance, "0");
    s_tripUnit = lv_label_create(dist);
    lv_obj_set_style_text_font(s_tripUnit, &font_fredoka_20, 0);
    lv_obj_set_style_text_color(s_tripUnit, kBoardCaption, 0);
    lv_obj_set_style_translate_y(s_tripUnit, 2, 0);  // down to the big digits' baseline
    lv_label_set_text(s_tripUnit, "M");
    s_tripWater = makeLabel(trip, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 40, "", kBoardCaption);
    y += 66 + 6;
    lv_obj_t* moving = makeWindow(s_tripPanel, kBoxX, y, kBoxW, 66);
    s_speedLabel = makeLabel(moving, &font_fredoka_20, LV_ALIGN_TOP_MID, colL - kBoxW / 2, 6, "--", kBoardText);
    makeLabel(moving, &font_fredoka_12, LV_ALIGN_TOP_MID, colL - kBoxW / 2, 27, "KM/H", kBoardCaption);
    s_courseLabel = makeLabel(moving, &font_fredoka_12, LV_ALIGN_TOP_MID, colL - kBoxW / 2, 41, "--", kBoardText);
    s_satsLabel = makeLabel(moving, &font_fredoka_20, LV_ALIGN_TOP_MID, colR - kBoxW / 2, 6, "--", kBoardText);
    makeLabel(moving, &font_fredoka_12, LV_ALIGN_TOP_MID, colR - kBoxW / 2, 27, "SATS", kBoardCaption);
    s_hdopLabel = makeLabel(moving, &font_fredoka_12, LV_ALIGN_TOP_MID, colR - kBoxW / 2, 41, "--", kBoardText);
    y += 66 + 6;
    lv_obj_t* batt = makeWindow(s_tripPanel, kBoxX, y, kBoxW, kContentBottom - y);
    makeLabel(batt, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 4, "BATTERY", kBoardCaption);
    s_tripBatt = makePixelBatt(batt, 10, 21, 64, 30);
    // The percentage with a black drop shadow, like the digits.
    s_battShadow = makeLabel(batt, &font_fredoka_24, LV_ALIGN_TOP_RIGHT, -8 + 2, 23 + 2, "--", lv_color_black());
    lv_obj_add_flag(s_battShadow, LV_OBJ_FLAG_HIDDEN);  // no drop shadow on canvas
    s_battLabel = makeLabel(batt, &font_fredoka_24, LV_ALIGN_TOP_RIGHT, -8, 23, "--");
    s_battLeft = makeLabel(batt, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 56, "");
  }
  lv_obj_add_flag(s_tripPanel, LV_OBJ_FLAG_HIDDEN);

  // ---- Details ----
  // Everything else, in one window.
  lv_obj_t* detailsTitle;
  s_details = makeScenePage(s_loggerBox, "DETAILS", &detailsTitle);
  lv_obj_t* win = makeWindow(s_details, kBoxX, kContentTop, kBoxW, kContentBottom - kContentTop);
  static const char* kCaptions[kDetailRows] = {"Date",    "Time",        "Satellites", "HDOP",
                                               "Lat",     "Lon",         "Trip points", "Card",
                                               "Battery", "Battery run", "Trip since",  "Firmware"};
  // Each value gets the row's width left over after its caption, right-aligned, and is cut
  // short with "..." rather than drawn over the caption if it's ever too long.
  const lv_coord_t kMargin = 6, kGap = 6;
  const lv_coord_t rowWidth = kBoxW - 4 - 2 * kMargin;
  const int rowH = (kContentBottom - kContentTop - 8) / kDetailRows;
  for (int i = 0; i < kDetailRows; i++) {
    int y = 3 + i * rowH;
    makeLabel(win, &font_fredoka_12, LV_ALIGN_TOP_LEFT, kMargin, y, kCaptions[i], kBoardCaption);
    lv_coord_t capW = lv_txt_get_width(kCaptions[i], strlen(kCaptions[i]), &font_fredoka_12, 0,
                                       LV_TEXT_FLAG_NONE);
    lv_obj_t* v = makeLabel(win, &font_fredoka_12, LV_ALIGN_TOP_RIGHT, -kMargin, y, "--", kBoardText);
    lv_label_set_long_mode(v, LV_LABEL_LONG_DOT);
    lv_obj_set_width(v, rowWidth - capW - kGap);
    lv_obj_set_style_text_align(v, LV_TEXT_ALIGN_RIGHT, 0);
    s_detailValue[i] = v;
  }
  lv_obj_add_flag(s_details, LV_OBJ_FLAG_HIDDEN);
  makePageDots(s_loggerBox);
  setHidden(s_dots, true);
  applyPart(partNow());
}

static void buildTransfer() {
  s_transferScreen = lv_obj_create(nullptr);
  s_transferBox = makeBox(s_transferScreen);
  lv_obj_set_style_border_color(s_transferBox, palette(LV_PALETTE_BLUE), 0);

  makeLabel(s_transferBox, &font_fredoka_24, LV_ALIGN_TOP_MID, 0, 16, "Transfer");
  s_bleLabel = makeLabel(s_transferBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 52, "");
  makeSeparator(s_transferBox, 80);

  makeLabel(s_transferBox, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 90, "Sending", kGrey);
  s_fileLabel = makeLabel(s_transferBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 106);

  s_progressBar = lv_bar_create(s_transferBox);
  lv_obj_set_size(s_progressBar, 140, 14);
  lv_obj_align(s_progressBar, LV_ALIGN_TOP_MID, 0, 130);
  lv_bar_set_range(s_progressBar, 0, 1000);
  lv_obj_set_style_bg_color(s_progressBar, palette(LV_PALETTE_GREEN), LV_PART_INDICATOR);
  s_progressLabel = makeLabel(s_transferBox, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 150, "");

  makeSeparator(s_transferBox, 175);
  s_leftLabel = makeLabel(s_transferBox, &font_fredoka_20, LV_ALIGN_TOP_MID, 0, 186, "");
  s_lastMsgLabel = makeLabel(s_transferBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 222, "");
  lv_label_set_long_mode(s_lastMsgLabel, LV_LABEL_LONG_WRAP);
  lv_obj_set_width(s_lastMsgLabel, 150);
  lv_obj_set_style_text_align(s_lastMsgLabel, LV_TEXT_ALIGN_CENTER, 0);

  lv_obj_t* hint = makeLabel(s_transferBox, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 272,
                             "Sync from the\nCatch Log app", kGrey);
  lv_obj_set_style_text_align(hint, LV_TEXT_ALIGN_CENTER, 0);
}

static void buildFirmware() {
  s_firmwareScreen = lv_obj_create(nullptr);
  s_fwBox = makeBox(s_firmwareScreen);
  lv_obj_set_style_border_color(s_fwBox, palette(LV_PALETTE_BLUE), 0);

  makeLabel(s_fwBox, &font_fredoka_24, LV_ALIGN_TOP_MID, 0, 16, "Firmware");
  makeLabel(s_fwBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 52, "Updating", kGrey);
  makeSeparator(s_fwBox, 80);

  s_fwBuilds = makeLabel(s_fwBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 96, "");
  s_fwPercent = makeLabel(s_fwBox, &font_fredoka_48, LV_ALIGN_TOP_MID, 0, 128, "");
  s_fwBar = lv_bar_create(s_fwBox);
  lv_obj_set_size(s_fwBar, 140, 14);
  lv_obj_align(s_fwBar, LV_ALIGN_TOP_MID, 0, 192);
  lv_bar_set_range(s_fwBar, 0, 1000);
  lv_obj_set_style_bg_color(s_fwBar, palette(LV_PALETTE_GREEN), LV_PART_INDICATOR);
  s_fwBytes = makeLabel(s_fwBox, &font_fredoka_12, LV_ALIGN_TOP_MID, 0, 212, "");

  s_fwMsg = makeLabel(s_fwBox, &font_fredoka_16, LV_ALIGN_TOP_MID, 0, 248, "");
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
      charge::State ch = battery::charging();
      if (ch == charge::State::Charging) snprintf(buf, sizeof(buf), "%.2f V, CHG", mv / 1000.0);
      else if (ch == charge::State::Full) snprintf(buf, sizeof(buf), "%.2f V, full", mv / 1000.0);
      else snprintf(buf, sizeof(buf), "%.2f V, %d%%", mv / 1000.0, lv.percent);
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

// Shows one of the logger's pages. The others go back to Catches after PAGE_TIMEOUT_MS
// (but the final scores stay up once the trip is over).
static void showPage(Page p, uint32_t nowMs) {
  s_page = p;
  s_pageUntil = nowMs + PAGE_TIMEOUT_MS;
  setHidden(s_catchPanel, p != Page::Catches);
  setHidden(s_board, p != Page::Leaderboard);
  setHidden(s_away, p != Page::Away);
  setHidden(s_tripPanel, p != Page::Trip);
  setHidden(s_details, p != Page::Details);
  // The dots: the Trip page only counts during a trip.
  bool onTrip = !demo::on() && trip::away().on;
  int index = (int)p;
  if (!onTrip && p > Page::Away) index--;
  setHidden(s_dots, p == Page::Catches);
  setPageDots(index, onTrip ? 5 : 4);
  lv_obj_move_foreground(s_dots);
}

static const char* ordinal(int r) {
  static const char* const k[] = {"1ST", "2ND", "3RD", "4TH"};
  return r >= 0 && r < 4 ? k[r] : "";
}

// Awards (two anglers): each angler in their own half, a medal per kind of award.
static void refreshAwards() {
  const play::Standing& st = standingNow();
  char buf[40];
  for (int i = 0; i < 2; i++) {
    AwardsHalf& h = s_aw[i];
    colourTag(h.tag, h.dot, anglerColour(i));
    upper(anglers::get(i).name, buf, sizeof(buf));
    setText(h.name, buf);
    snprintf(buf, sizeof(buf), "%lu FISH", (unsigned long)catchesNow(i));
    setText(h.fish, buf);
    // How many of each kind (the coins list holds every award this session).
    int times[game::kKindCount] = {};
    for (int c = 0; c < st.coinCount[i]; c++)
      if (st.coins[i][c] >= 0 && st.coins[i][c] < game::kKindCount) times[st.coins[i][c]]++;
    // The medals sit in a row across the board, evenly spaced and as roomy as fits;
    // each name is centred under its medal and may be wider than the medal, so the
    // spacing also keeps neighbouring names apart. All of it stays inside the board
    // with a margin (Jason, 2026-12-10). When it doesn't fit, the widest two-word
    // name goes on two lines and it's tried again; if three still don't fit, the
    // middle name drops a line below the other two instead.
    const int kRoom = kAwardsBoardW - 2 * kAwardsBoardPad, kMedalGap = 3, kNameGap = 8, kRoomy = 72;
    int kinds[game::kKindCount], lw[game::kKindCount], n = 0;
    for (int k = 0; k < game::kKindCount; k++)
      if (times[k]) kinds[n++] = k;
    bool split[game::kKindCount] = {};
    bool stagger = false;
    int d = 0;
    for (;;) {
      for (int j = 0; j < n; j++) {
        int k = kinds[j];
        const char* full = medalName(k);
        snprintf(buf, sizeof(buf), "%s", full);
        if (split[k])
          if (char* sp = strchr(buf, ' ')) *sp = '\n';
        setText(h.labelText[k], buf);
        lv_obj_set_style_pad_hor(h.label[k], 0, 0);
        lv_obj_update_layout(h.label[k]);
        lw[j] = lv_obj_get_width(h.label[k]);
      }
      if (n < 2) break;
      int need = kMedal + kMedalGap;
      if (!stagger)
        for (int j = 0; j + 1 < n; j++) need = LV_MAX(need, (lw[j] + lw[j + 1] + 1) / 2 + kNameGap);
      int ext = (LV_MAX(kMedal, lw[0]) + LV_MAX(kMedal, lw[n - 1]) + 1) / 2;
      d = LV_MIN(kRoomy, (kRoom - ext) / (n - 1));
      if (d >= need) break;
      int widest = -1;
      for (int j = 0; j < n; j++)
        if (!split[kinds[j]] && strchr(medalName(kinds[j]), ' ') && (widest < 0 || lw[j] > lw[widest])) widest = j;
      if (widest >= 0) { split[kinds[widest]] = true; continue; }
      if (n == 3 && !stagger) {  // names on one line again, the middle one lower
        stagger = true;
        for (int j = 0; j < n; j++) split[kinds[j]] = false;
        continue;
      }
      d = need;  // as close as they go
      break;
    }
    const int shown = n;
    // Centre the group (medals and names) on the board.
    int left = 0, right = 0;
    if (n) {
      left = -LV_MAX(kMedal, lw[0]) / 2;
      right = (n - 1) * d + LV_MAX(kMedal, lw[n - 1]) / 2;
    }
    const int x0 = kAwardsBoardX + kAwardsBoardW / 2 - (left + right) / 2;
    for (int k = 0; k < game::kKindCount; k++) {
      setHidden(h.medal[k], !times[k]);
      setHidden(h.label[k], !times[k]);
      setHidden(h.times[k], times[k] < 2);
    }
    for (int j = 0; j < n; j++) {
      int k = kinds[j], cx = x0 + j * d;
      lv_obj_set_pos(h.medal[k], cx - kMedal / 2 - 3, h.medalTop - 3);
      const int drop = stagger && j == 1 ? lv_font_get_line_height(&font_fredoka_12) : 0;
      lv_obj_set_pos(h.label[k], cx - lw[j] / 2, h.medalTop + kMedal + 2 + 4 + drop);
      if (times[k] >= 2) {
        snprintf(buf, sizeof(buf), "x%d", times[k]);
        setText(h.timesText[k], buf);
        lv_obj_update_layout(h.times[k]);
        lv_obj_set_pos(h.times[k], cx + kMedal / 2 - lv_obj_get_width(h.times[k]) + 4, h.medalTop + kMedal - 12);
        lv_obj_move_foreground(h.times[k]);
      }
    }
    setHidden(h.none, shown > 0);
  }
}

// The leaderboard: anglers by fish this session, ties sharing a place.
static void refreshBoard() {
  if (anglers::count() != s_boardShown && anglers::count() <= MAX_ANGLERS) buildBoard();
  if (s_awardsView) {
    refreshAwards();
    return;
  }
  const play::Standing& st = standingNow();
  int order[MAX_ANGLERS];
  int n = s_boardShown;
  for (int i = 0; i < n; i++) order[i] = i;
  auto ahead = [&](int a, int b) { return catchesNow(a) > catchesNow(b); };
  for (int i = 1; i < n; i++)
    for (int j = i; j > 0 && ahead(order[j], order[j - 1]); j--) {
      int t = order[j];
      order[j] = order[j - 1];
      order[j - 1] = t;
    }
  char buf[40];
  int place = 0;
  for (int k = 0; k < n; k++) {
    int a = order[k];
    BoardRow& r = s_row[k];
    if (!r.box) continue;
    if (k > 0 && catchesNow(a) != catchesNow(order[k - 1])) place = k;
    setText(r.rank, ordinal(place));
    setBgColour(r.dot, anglerColour(a));
    upper(anglers::get(a).name, buf, sizeof(buf));
    setText(r.name, buf);
    // "FISH" sits just after the count.
    int w;
    if (s_boardCompact) {
      snprintf(buf, sizeof(buf), "%lu", (unsigned long)catchesNow(a));
      setText(r.points, buf);
      w = lv_txt_get_width(buf, strlen(buf), &font_fredoka_16, 0, LV_TEXT_FLAG_NONE);
      lv_obj_align(r.pts, LV_ALIGN_TOP_LEFT, 6 + w + 4, kBoardPtsY);
    } else {
      setDigits(r.digits, (int)catchesNow(a), digit_small);
      w = 0;
      for (int d = 0; d < kRowDigits; d++)
        if (!lv_obj_has_flag(r.digits.d[d], LV_OBJ_FLAG_HIDDEN)) w += digit_small[0]->header.w;
      lv_obj_align(r.pts, LV_ALIGN_TOP_LEFT, 4 + w + 2, kBoardDigitsY + digit_small[0]->header.h - 20);
    }
    setText(r.fish, "");  // the awards are listed below
    if (s_boardCompact) {
      int end = 6 + w + 4 + lv_txt_get_width("FISH", 4, &font_fredoka_12, 0, LV_TEXT_FLAG_NONE);
      lv_obj_set_width(r.award, LCD_WIDTH - 6 - 12 - 4 - end - 8 - 6);  // the rest of the line
      setText(r.award, st.lastKind[a] >= 0 ? game::name((game::Kind)st.lastKind[a]) : "");
    } else {
      for (int j = 0; j < 3; j++) {
        int8_t kind = st.recent[a][j];
        if (kind >= 0) snprintf(buf, sizeof(buf), "%s", game::name((game::Kind)kind));
        else if (j == 0) snprintf(buf, sizeof(buf), "NO AWARDS YET");
        else buf[0] = 0;
        setText(r.recent[j], buf);
        // Each with its coin; the newest brightest, the older ones dimmed.
        setHidden(r.coin[j], kind < 0);
        if (kind >= 0 && lv_img_get_src(r.coin[j]) != coin_small[kind]) lv_img_set_src(r.coin[j], coin_small[kind]);
        lv_obj_set_style_img_opa(r.coin[j], j == 0 ? LV_OPA_COVER : LV_OPA_60, 0);
        lv_obj_set_x(r.recent[j], kind < 0 ? 6 : 23);
        setTextColour(r.recent[j], kind < 0 || j > 0 ? kBoardCaption : kBoardText);
      }
    }
  }
  setText(s_boardTitle, st.over ? "FINAL" : "AWARDS");
}

// The Trip page: nights at this base and everyone's fish since the first, most first.
static void refreshAway() {
  const trip::Away& aw = trip::away();
  setDigits(s_awayNights, aw.nights, digit_small);
  char buf[48];
  if (aw.startUtc) {
    struct tm tm;
    time_t t = aw.startUtc;
    localtime_r(&t, &tm);
    strftime(buf, sizeof(buf), "SINCE %a %e %b", &tm);
    for (char* c = buf; *c; c++) *c = toupper((unsigned char)*c);
  } else {
    buf[0] = 0;
  }
  setText(s_awaySince, buf);
  setText(s_awayHere, aw.nights == 1 ? "NIGHT HERE" : "NIGHTS HERE");
  int n = anglers::count();
  if (n > MAX_ANGLERS) n = MAX_ANGLERS;
  int order[MAX_ANGLERS];
  for (int i = 0; i < n; i++) order[i] = i;
  for (int i = 1; i < n; i++)
    for (int j = i; j > 0 && aw.catches[order[j]] > aw.catches[order[j - 1]]; j--) {
      int t = order[j];
      order[j] = order[j - 1];
      order[j - 1] = t;
    }
  for (int k = 0; k < MAX_ANGLERS; k++) {
    setHidden(s_awayTag[k], k >= n);
    setHidden(s_awayFish[k], k >= n);
    if (k >= n) continue;
    int a = order[k];
    upper(anglers::get(a).name, buf, sizeof(buf));
    setText(s_awayName[k], buf);
    colourTag(s_awayTag[k], s_awayDot[k], anglerColour(a));
    snprintf(buf, sizeof(buf), "%lu", (unsigned long)aw.catches[a]);
    setText(s_awayFish[k], buf);
  }
}

void refreshLogger(uint32_t nowMs, bool) {
  TinyGPSPlus& gps = gpsrx::parser();
  bool comms = gpsrx::commsOk(nowMs);
  bool lock = gpsrx::hasLock(nowMs);
  bool cardOk = storage::mounted() && datalog::lastWriteOk();
  char buf[40];

  // Health: the border. Details names the problem.
  // The same four states and colours as the status light (status_led.h).
  statusled::Gps state = statusled::gpsFor(comms, cardOk, gpsrx::hasPosition(nowMs), lock);
  lv_color_t health = state == statusled::Gps::Fault   ? kLampBad
                      : state == statusled::Gps::NoFix ? kLampWait
                      : state == statusled::Gps::Rough ? kLampRough
                                                       : kLampOk;
  // On the two-angler Catches page the trip strip's line carries it instead.
  bool badges = s_scene && s_page == Page::Catches;
  setBorder(s_loggerBox, badges ? kGround : health);
  refreshStrip(health,
               savestate::of(cardOk, comms, tracklog::lastPointMs(), nowMs), nowMs);

  // The HUD bar: the time, or "SD ERROR" in red while the card isn't working.
  if (demo::on()) {
    snprintf(buf, sizeof(buf), "DEMO");
  } else if (!cardOk) {
    snprintf(buf, sizeof(buf), "SD ERROR");
  } else if (clk::isSet()) {
    time_t t = clk::now();
    struct tm tm;
    localtime_r(&t, &tm);
    strftime(buf, sizeof(buf), "%H:%M", &tm);
  } else {
    snprintf(buf, sizeof(buf), "--:--");
  }
  for (int i = 0; i < s_huds; i++) {
    setText(s_clockLabels[i], buf);
    setTextColour(s_clockLabels[i], cardOk ? kCream : palette(LV_PALETTE_RED));
  }

  // The battery, on the HUD bar and the Trip page: "--" without the divider, "USB"
  // on an external supply, otherwise the segments and the percentage, orange from
  // the knee of the curve and red when the 3.3 V rail is about to sag, and on Trip
  // the time left once learned. On charge (told from the voltage) there's no
  // percentage, because the charger holds the voltage up: the voltage instead,
  // after "CHG" in the HUD, with the segments filling over and over, then "FULL".
  uint16_t mv = battery::millivolts();
  battery::Level level = battery::level();
  lv_color_t battColour = kBoardText;  // ink on the canvas board; green in the HUD
  bool onBattery = battery::source() == battery::Source::Battery;
  charge::State charging = battery::charging();
  switch (battery::source()) {
    case battery::Source::Unknown: snprintf(buf, sizeof(buf), "--"); battColour = kGrey; break;
    case battery::Source::External: snprintf(buf, sizeof(buf), "USB"); battColour = kGrey; break;
    case battery::Source::Battery:
      if (charging != charge::State::None) {
        snprintf(buf, sizeof(buf), "%.2fV", mv / 1000.0);
        break;
      }
      snprintf(buf, sizeof(buf), "%d%%", level.percent);
      if (mv <= BATT_CRITICAL_MV) battColour = palette(LV_PALETTE_RED);
      else if (mv <= BATT_WARN_MV) battColour = palette(LV_PALETTE_ORANGE);
      break;
  }
  setText(s_battLabel, buf);
  // A voltage is wider than a percentage: a size smaller, clear of the battery.
  static bool s_small = false;
  if (s_small != (charging != charge::State::None)) {
    s_small = !s_small;
    lv_obj_set_style_text_font(s_battLabel, s_small ? &font_fredoka_20 : &font_fredoka_24, 0);
    lv_obj_align(s_battLabel, LV_ALIGN_TOP_RIGHT, -8, s_small ? 26 : 23);
  }
  setText(s_battShadow, buf);
  setTextColour(s_battLabel, battColour);
  lv_color_t segColour = battColour.full == kBoardText.full ? palette(LV_PALETTE_GREEN) : battColour;
  int fill = charging == charge::State::Full       ? 100
             : charging == charge::State::Charging ? (int)(nowMs / 1000 % 4 + 1) * 25
                                                   : level.percent;
  setPixelBatt(s_tripBatt, onBattery, fill, segColour);
  if (charging == charge::State::Charging) snprintf(buf, sizeof(buf), "CHG %.2fV", mv / 1000.0);
  else if (charging == charge::State::Full) snprintf(buf, sizeof(buf), "FULL");
  // The HUD has no room beside "SD ERROR".
  for (int i = 0; i < s_huds; i++) {
    setHidden(s_hudPcts[i], !cardOk || battery::source() == battery::Source::Unknown);
    setText(s_hudPcts[i], buf);
    setTextColour(s_hudPcts[i], battColour.full == kBoardText.full ? lv_color_hex(0x4CAF50) : battColour);
  }
  // Time left, on its own line under the percentage.
  buf[0] = 0;
  if (charging == charge::State::Charging) {
    snprintf(buf, sizeof(buf), "CHARGING");
  } else if (charging == charge::State::Full) {
    snprintf(buf, sizeof(buf), "CHARGED");
  } else if (onBattery && level.known) {
    float h = level.hoursLeft;
    const char* tilde = level.rough ? "~" : "";
    if (h >= 999) snprintf(buf, sizeof(buf), "%s999+H LEFT", tilde);
    else if (h >= 10) snprintf(buf, sizeof(buf), "%s%.0fH LEFT", tilde, h);
    else snprintf(buf, sizeof(buf), "%s%.1fH LEFT", tilde, h);
  }
  setText(s_battLeft, buf);
  setTextColour(s_battLeft, battColour);

  // The scene follows the part of the day: check once a minute, from the last fix.
  if (comms && gps.location.isValid()) {
    s_sunLat = gps.location.lat();
    s_sunLon = gps.location.lng();
  }
  if (!s_partCheckedMs || nowMs - s_partCheckedMs >= 60000) {
    s_partCheckedMs = nowMs;
    daypart::Part part = partNow();
    applyPart(part);
  }

  // Trip meter: catches, distance and time on the water since the logger was
  // switched on or last left Transfer mode.
  const trip::Meter& tm = trip::meter();
  for (int i = 0; i < MAX_ANGLERS; i++) {
    if (i >= s_shown) continue;
    snprintf(buf, sizeof(buf), "%lu", (unsigned long)catchesNow(i));
    setCount(i, buf);
  }
  setText(s_tripTitle, !demo::on() && trip::atHome() ? "LAST SESSION" : "SESSION");
  char dist[20];
  formatDistance(demo::on() ? demo::distanceM() : tm.distanceM, dist, sizeof(dist));
  char* unit = strchr(dist, ' ');  // "12.4 km": the number big, the unit with the time on water
  if (unit) *unit++ = 0;
  setText(s_tripDistance, dist);
  unsigned long mins = (demo::on() ? demo::waterS() : tm.waterS) / 60;
  setText(s_tripUnit, unit && unit[0] == 'k' ? "KM" : "M");
  snprintf(buf, sizeof(buf), "%lu:%02lu ON WATER", mins / 60, mins % 60);
  setText(s_tripWater, buf);

  // Speed and course: "--" when invalid, stale or the fix isn't good enough.
  bool good = comms && gpsrx::hdop() <= MAX_HDOP;
  if (good && gps.speed.isValid() && gps.speed.age() < 3000) snprintf(buf, sizeof(buf), "%.1f", gps.speed.kmph());
  else snprintf(buf, sizeof(buf), "--");
  setText(s_speedLabel, buf);
  if (good && gps.course.isValid() && gps.course.age() < 3000) {
    double deg = gps.course.deg();
    snprintf(buf, sizeof(buf), "%s %.0f", TinyGPSPlus::cardinal(deg), deg);  // the font has no degree sign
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
  if (hdopKnown) snprintf(buf, sizeof(buf), "HDOP %.1f", hdop);
  else snprintf(buf, sizeof(buf), "HDOP --");
  setText(s_hdopLabel, buf);
  lv_color_t hdopColour = kBoardText;
  if (hdopKnown && hdop > MAX_HDOP) hdopColour = palette(LV_PALETTE_DEEP_ORANGE);
  else if (hdopKnown && hdop <= 2) hdopColour = lv_color_hex(BOARD_GOOD);  // a green that reads on the board
  setTextColour(s_hdopLabel, hdopColour);

  if (s_bannerUntil && (int32_t)(nowMs - s_bannerUntil) >= 0) {
    lv_obj_add_flag(s_banner, LV_OBJ_FLAG_HIDDEN);
    setHidden(s_signOuter, true);
    setHidden(s_undoOuter, true);
    s_bannerUntil = 0;
  }
  // The trip just ended (back home): the final scores come up, and stay.
  bool over = play::standing().over;  // the real trip, not the demo
  // Only when it ends while the logger is on, not at power-on at home, and only
  // if anyone caught a fish.
  if (over && s_wasOver == 0 && !s_bannerUntil) {
    unsigned long fish = 0;
    for (int i = 0; i < MAX_ANGLERS; i++) fish += catchesNow(i);
    if (fish) showPage(Page::Leaderboard, nowMs);
  }
  s_wasOver = over;

  bool finalUp = s_page == Page::Leaderboard && over;
  if (s_page != Page::Catches && !finalUp && (int32_t)(nowMs - s_pageUntil) >= 0) showPage(Page::Catches, nowMs);
  if (s_page == Page::Details) refreshDetails(nowMs);
  if (s_page == Page::Leaderboard) refreshBoard();
  if (s_page == Page::Away) refreshAway();
}

// Shows the banner for angler 'a' with their count now: a title, a note, a small
// hint and a colour.
static void showBanner(int a, const char* title, const char* note, const char* hint, lv_color_t bg,
                       uint32_t nowMs, lv_color_t fg = kWhite) {
  showPage(Page::Catches, nowMs);  // a catch always shows on Catches
  char buf[ANGLER_NAME_MAX + 1];
  setText(s_bannerTitle, title);
  upper(anglers::get(a).name, buf, sizeof(buf));
  setText(s_bannerName, buf);
  unsigned long count = catchesNow(a);
  // Long counts drop to the smaller digits, as on Catches.
  setDigits(s_bannerDigits, count, count >= 100 ? digit_small : digit_big);
  setText(s_bannerNote, note);
  setText(s_bannerHint, hint);
  setBgColour(s_bannerWin, bg);
  for (lv_obj_t* o : {s_bannerTitle, s_bannerName, s_bannerNote, s_bannerHint}) setTextColour(o, fg);
  lv_obj_clear_flag(s_banner, LV_OBJ_FLAG_HIDDEN);
  lv_obj_move_foreground(s_banner);
  s_bannerUntil = nowMs + CATCH_BANNER_MS;
  if (s_bannerUntil == 0) s_bannerUntil = 1;
  refreshLogger(nowMs, true);  // counts update together with the banner
}

// What an award was for, in a few words, under its name.
static const char* awardLine(game::Kind k) {
  switch (k) {
    case game::Explorer: return "3 SPOTS 500M APART";
    case game::HotSpot: return "3 FISH ON ONE DRIFT";
    case game::SessionWinner: return "MOST FISH";
    default: return "";
  }
}

// Shows award 'i' of the banner's catch: its name in place of "SAVED" and
// what it was for on the hint line.
static void showSignAward(int i);
static void showBannerAward(int i) {
  if (i == s_bannerAwardShown) return;
  s_bannerAwardShown = i;
  if (!lv_obj_has_flag(s_signOuter, LV_OBJ_FLAG_HIDDEN)) return showSignAward(i);
  const game::Award& a = s_bannerAwards[i];
  setText(s_bannerNote, game::name(a.kind));
  char buf[32];
  if (s_bannerAwardCount > 1) snprintf(buf, sizeof(buf), "%s  %d/%d", awardLine(a.kind), i + 1, s_bannerAwardCount);
  else snprintf(buf, sizeof(buf), "%s", awardLine(a.kind));
  setText(s_bannerHint, buf);
}

// The catch sign on canvas, or plain red for "not saved".
static void setSignRed(bool red) {
  for (int i = 0; i < 3; i++) setHidden(lv_obj_get_child(s_sign, i), red);  // the canvas and its ends
  lv_obj_set_style_bg_color(s_sign, kRed, 0);
  lv_obj_set_style_bg_opa(s_sign, red ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
  lv_obj_set_style_border_color(s_sign, kRedEdge, 0);
  lv_obj_set_style_border_opa(s_sign, red ? LV_OPA_COVER : LV_OPA_TRANSP, 0);
  lv_obj_set_style_radius(s_sign, red ? kCardRadius : 0, 0);
  setTextColour(s_signTitle, red ? kWhite : kBoardText);
  setTextColour(s_signTitleBack, red ? kRedEdge : kCanvasDark);
  setTextColour(s_signNote, red ? kWhite : kBoardText);
}

// The sign's two faces: the count and a note, or an award.
static void setSignAward(bool award) {
  setHidden(s_signDigits.row, award);
  setHidden(s_signNote, award);
  setHidden(s_signCoin, !award);
  setHidden(s_signAwardName, !award);
  setHidden(s_signAwardPts, !award);
  for (int i = 0; i < kSignDots; i++) setHidden(s_signDot[i], !award || i >= s_bannerAwardCount || s_bannerAwardCount < 2);
}

// Shows a sign: over angler 'a''s half, on Catches, for CATCH_BANNER_MS.
static void raiseSign(lv_obj_t* outer, uint32_t nowMs) {
  showPage(Page::Catches, nowMs);
  setHidden(s_signOuter, outer != s_signOuter);
  setHidden(s_undoOuter, outer != s_undoOuter);
  lv_obj_move_foreground(outer);
  s_bannerUntil = nowMs + CATCH_BANNER_MS;
  if (s_bannerUntil == 0) s_bannerUntil = 1;
  refreshLogger(nowMs, true);  // counts and coins update together with the sign
}

// The catch sign over angler 'a''s half: "CATCH!" and the count, or red with
// 'title' and 'note' when something wasn't saved.
static void showCatchSign(int a, bool savedOk, const char* title, const char* note, uint32_t nowMs) {
  int h = s_halfBottom[a] - s_halfTop[a] - 10;
  lv_obj_set_height(s_sign, h);
  lv_obj_set_height(s_signOuter, h);
  for (int i = 0; i < 3; i++) lv_obj_set_height(lv_obj_get_child(s_sign, i), h);  // the canvas and its ends
  lv_obj_set_pos(s_signOuter, 10, s_halfTop[a] + 6);
  setSignRed(!savedOk);
  setSignAward(false);
  setRaisedText(s_signTitle, s_signTitleBack, title);
  setText(s_signNote, note);
  if (savedOk) {
    unsigned long count = catchesNow(a);
    setDigits(s_signDigits, count, digit_small);
    lv_obj_align(s_signNote, LV_ALIGN_BOTTOM_MID, 0, -5);
  } else {
    setHidden(s_signDigits.row, true);
    lv_obj_align(s_signNote, LV_ALIGN_TOP_MID, 0, 38);
  }
  raiseSign(s_signOuter, nowMs);
}

// Award 'i' of the sign's catch: its coin, name and what it was for, and which of how many.
static void showSignAward(int i) {
  const game::Award& a = s_bannerAwards[i];
  setSignAward(true);
  if (lv_img_get_src(s_signCoin) != medal_paint[a.kind]) lv_img_set_src(s_signCoin, medal_paint[a.kind]);
  setText(s_signAwardName, game::name(a.kind));
  setText(s_signAwardPts, awardLine(a.kind));
  lv_obj_align_to(s_signAwardPts, s_signAwardName, LV_ALIGN_OUT_BOTTOM_LEFT, 0, 2);
  // The dots along the bottom right, the shown award's filled in.
  int n = s_bannerAwardCount;
  int x = lv_obj_get_width(s_sign) - 4 - 8 - n * 9, y = lv_obj_get_height(s_sign) - 4 - 6 - 6;
  for (int k = 0; k < n && k < kSignDots; k++) {
    lv_obj_set_pos(s_signDot[k], x + k * 9, y);
    setBgColour(s_signDot[k], k == i ? kBoardText : kCanvasDark);
  }
}

// The undo sign over angler 'a''s half: the arrow and the count now.
static void showUndoSign(int a, uint32_t nowMs) {
  setDigits(s_undoDigits, catchesNow(a), digit_small);
  lv_obj_set_pos(s_undoOuter, (LCD_WIDTH - 6 - 112) / 2, s_halfTop[a] + (s_halfBottom[a] - s_halfTop[a] - 73) / 2);
  raiseSign(s_undoOuter, nowMs);
}

void showCatch(int angler, bool savedOk, uint32_t nowMs) {
  s_bannerAwardCount = 0;
  s_bannerAwardShown = -1;
  bool sign = s_scene && angler < 2;
  if (!savedOk) {
    if (sign) return showCatchSign(angler, false, "NOT SAVED", "That catch didn't count.\nCheck the SD card.", nowMs);
    return showBanner(angler, "CATCH!", "NOT SAVED", "", palette(LV_PALETTE_RED), nowMs);
  }
  const int kMax = sizeof(s_bannerAwards) / sizeof(s_bannerAwards[0]);
  int awards = demo::on() ? demo::latestCatchAwards(s_bannerAwards, kMax) : play::latestCatchAwards(s_bannerAwards, kMax);
  if (sign && !awards) {
    // A plain catch: no sign, the catcher's badge grows and pulses with the new count.
    setHidden(s_signOuter, true);
    setHidden(s_undoOuter, true);
    s_bannerUntil = 0;
    showPage(Page::Catches, nowMs);
    refreshLogger(nowMs, true);
    startPulse(angler, nowMs);
    return;
  }
  if (sign) showCatchSign(angler, true, "CATCH!", "SAVED - HOLD TO UNDO", nowMs);
  else showBanner(angler, "CATCH!", "SAVED", "HOLD 2S TO UNDO", anglerColour(angler), nowMs, textOn(anglerRgb(angler)));
  // Any awards the catch earned take over the note, one at a time (ui::animate).
  s_bannerAwardCount = awards;
  s_bannerShownMs = nowMs;
  if (s_bannerAwardCount) showBannerAward(0);
}

void showUndo(int angler, tracklog::UndoResult r, uint32_t nowMs) {
  s_bannerAwardCount = 0;
  if (s_scene && angler < 2) {
    if (r == tracklog::UndoResult::NotSaved)
      return showCatchSign(angler, false, "NOT SAVED", "That undo didn't save.\nCheck the SD card.", nowMs);
    return showUndoSign(angler, nowMs);  // undone, or nothing to undo: the count as it stands
  }
  const lv_color_t grey = lv_color_hex(0x424242);
  switch (r) {
    case tracklog::UndoResult::Undone:
      return showBanner(angler, "UNDO", "UNDONE", "", grey, nowMs);
    case tracklog::UndoResult::NothingToUndo:
      return showBanner(angler, "UNDO", "NOTHING TO UNDO", "", grey, nowMs);
    case tracklog::UndoResult::NotSaved:
      return showBanner(angler, "UNDO", "NOT SAVED", "", palette(LV_PALETTE_RED), nowMs);
  }
}

void anglersChanged() {
  buildCatches();
  buildBoard();
  setHidden(s_banner, true);  // it may name an angler that's gone
  setHidden(s_signOuter, true);
  setHidden(s_undoOuter, true);
  s_bannerUntil = 0;
}

void demoChanged() {
  setHidden(s_banner, true);
  setHidden(s_signOuter, true);
  setHidden(s_undoOuter, true);
  s_bannerUntil = 0;
  s_bannerAwardCount = 0;
  uint32_t now = millis();
  showPage(Page::Catches, now);
  refreshLogger(now, true);
}

void animate(uint32_t nowMs, bool bright) {
  static uint32_t s_lastPulse = 0;
  if (s_pulseAngler >= 0 && (!bright || s_page != Page::Catches || s_bannerUntil)) {
    sizeBadge(s_pulseAngler, kBadge);  // dimmed, another page or a sign: stop where it rests
    s_pulseAngler = -1;
  }
  if (s_pulseAngler >= 0 && nowMs - s_lastPulse >= kPulseFrameMs) {
    s_lastPulse = nowMs;
    pulseBadge(nowMs);
  }
  if (s_bannerUntil && s_bannerAwardCount && (int32_t)(nowMs - s_bannerShownMs) >= 0 &&
      (s_bannerAwardCount > 1 || s_bannerAwardShown < 0))
    showBannerAward((int)(((nowMs - s_bannerShownMs) / kAwardStepMs) % (uint32_t)s_bannerAwardCount));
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
    if (fx.canvas) drawFx(fx, s_animMs);
    if (fx.w) placeBubbles(fx, s_animMs);
  }
}

void nextPage(uint32_t nowMs) {
  // The catch banner stays up a while (CATCH_BANNER_MS); leaving Catches closes it.
  setHidden(s_banner, true);
  setHidden(s_signOuter, true);
  setHidden(s_undoOuter, true);
  s_bannerUntil = 0;
  Page next = s_page == Page::Catches       ? Page::Leaderboard
              : s_page == Page::Leaderboard ? (!demo::on() && trip::away().on ? Page::Away : Page::Trip)
              : s_page == Page::Away        ? Page::Trip
              : s_page == Page::Trip        ? Page::Details
                                            : Page::Catches;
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
  int permille = st.progress.permille();
  if (lv_bar_get_value(s_progressBar) != permille) lv_bar_set_value(s_progressBar, permille, LV_ANIM_OFF);
  if (st.progress.total)
    snprintf(buf, sizeof(buf), "%.1f / %.1f KB", st.progress.sent() / 1024.0, st.progress.total / 1024.0);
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
    s_noticeLine1 = makeLabel(s_notice, &font_fredoka_24, LV_ALIGN_CENTER, 0, -20, "");
    s_noticeLine2 = makeLabel(s_notice, &font_fredoka_16, LV_ALIGN_CENTER, 0, 24, "");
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
