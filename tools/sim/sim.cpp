#include <lvgl.h>
#include <stdio.h>
#include <stdint.h>
#include "ui.h"
#include "battery.h"
#include "config.h"
#include "st7789.h"
struct SimState { bool home, lock, comms, card; uint32_t c[4]; int n; double dist; uint32_t tripS; charge::State charge; bool edge, rough; };
extern SimState g;
void sim_advance(uint32_t ms);
static uint16_t fb[LCD_WIDTH * LCD_HEIGHT];
static lv_color_t buf[LCD_WIDTH * 40];
static void flush(lv_disp_drv_t* d, const lv_area_t* a, lv_color_t* p) {
  for (int y = a->y1; y <= a->y2; y++)
    for (int x = a->x1; x <= a->x2; x++) fb[y * LCD_WIDTH + x] = (p++)->full;
  lv_disp_flush_ready(d);
}
static void shot(const char* path) {
  for (int i = 0; i < 5; i++) { sim_advance(600); ui::refreshLogger(lv_tick_get(), true); lv_obj_invalidate(lv_scr_act()); lv_timer_handler(); }
  FILE* f = fopen(path, "wb");
  fprintf(f, "P6 %d %d 255\n", LCD_WIDTH, LCD_HEIGHT);
  for (int i = 0; i < LCD_WIDTH * LCD_HEIGHT; i++) {
    uint16_t v = fb[i];
    unsigned char rgb[3] = {(unsigned char)((v >> 11) << 3), (unsigned char)(((v >> 5) & 63) << 2), (unsigned char)((v & 31) << 3)};
    fwrite(rgb, 1, 3, f);
  }
  fclose(f);
}
static void frame(const char* path) {
  sim_advance(50);
  ui::animate(lv_tick_get(), true);
  lv_timer_handler();
  FILE* f = fopen(path, "wb");
  fprintf(f, "P6 %d %d 255\n", LCD_WIDTH, LCD_HEIGHT);
  for (int i = 0; i < LCD_WIDTH * LCD_HEIGHT; i++) {
    uint16_t v = fb[i];
    unsigned char rgb[3] = {(unsigned char)((v >> 11) << 3), (unsigned char)(((v >> 5) & 63) << 2), (unsigned char)((v & 31) << 3)};
    fwrite(rgb, 1, 3, f);
  }
  fclose(f);
}
int main(int argc, char** argv) {
  lv_init();
  static lv_disp_draw_buf_t db;
  lv_disp_draw_buf_init(&db, buf, nullptr, LCD_WIDTH * 40);
  static lv_disp_drv_t drv;
  lv_disp_drv_init(&drv);
  drv.hor_res = LCD_WIDTH; drv.ver_res = LCD_HEIGHT; drv.flush_cb = flush; drv.draw_buf = &db;
  lv_disp_drv_register(&drv);
  ui::begin(Mode::Logging);
  if (argc > 1) {  // "pulse": frames of a catch by the second angler, every 50 ms
    shot("p_start.ppm");
    g.c[1]++;
    ui::showCatch(1, true, lv_tick_get());
    char name[32];
    for (int k = 0; k < 90; k++) { snprintf(name, sizeof(name), "p%03d.ppm", k); frame(name); }
    return 0;
  }
  shot("s1.ppm");                                       // on a trip, locked
  g.home = true; g.lock = false; shot("s2.ppm");        // at home, finding a fix
  g.home = false; g.lock = true; g.comms = false; shot("s3.ppm");  // GPS not answering
  g.comms = true; g.lock = false; shot("s7.ppm");       // on a trip, no fix
  g.card = false; shot("s8.ppm");                        // the card isn't saving
  g.card = g.lock = true;
  g.rough = true; shot("s9.ppm"); g.rough = false;       // a rough position
  g.home = g.edge = true; shot("s10.ppm"); g.home = g.edge = false;  // leaving home
  g.c[0] = 0; g.c[1] = 104; g.dist = 650; g.tripS = 25 * 60; shot("s4.ppm");  // 0 and 104
  ui::showCatch(0, true, lv_tick_get()); shot("s5.ppm");  // the catch sign
  ui::nextPage(lv_tick_get()); shot("s6.ppm");           // next page keeps its border
  // On charge and full: Catches, then Details.
  ui::nextPage(lv_tick_get());  // back to Catches
  sim_advance(20000);
  for (int s = 1; s <= 2; s++) {
    g.charge = (charge::State)s;
    for (int p = 0; p < 2; p++) {
      char name[32];
      snprintf(name, sizeof(name), "c%d%d.ppm", s, p);
      shot(name);
      ui::nextPage(lv_tick_get());
    }
  }
  lv_mem_monitor_t m; lv_mem_monitor(&m);
  printf("lv mem used %u of %u (64-bit)\n", (unsigned)(m.total_size - m.free_size), (unsigned)m.total_size);
}
