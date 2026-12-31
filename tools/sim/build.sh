#!/bin/sh
# Desktop simulator of the logger screen (src/ui.cpp with stubbed modules).
# Renders a few states of the Catches page to s1.ppm ... s10.ppm, and both pages on charge and full to c10.ppm ... c21.ppm, in the work dir.
#   tools/sim/build.sh [workdir] [pulse]   (pulse: frames of a catch, p000.ppm ...)
set -e
G=$(cd "$(dirname "$0")/../.." && pwd)
W=${1:-/tmp/logger-sim}; [ $# -gt 0 ] && shift
mkdir -p "$W/obj" "$W/inc"
cd "$W"
[ -d lvgl ] || git clone -q --depth 1 -b v8.3.11 https://github.com/lvgl/lvgl.git
cp "$G"/tools/sim/inc/* inc/
# The firmware's lv_conf, with a desktop tick and room for 64-bit pointers.
sed -e 's|#define LV_TICK_CUSTOM_INCLUDE "esp_timer.h"|#define LV_TICK_CUSTOM_INCLUDE "simtick.h"|' \
    -e 's|#define LV_TICK_CUSTOM_SYS_TIME_EXPR .*|#define LV_TICK_CUSTOM_SYS_TIME_EXPR (sim_ms())|' \
    -e 's|#define LV_MEM_SIZE (72U \* 1024U)|#define LV_MEM_SIZE (400U * 1024U)|' "$G/include/lv_conf.h" > inc/lv_conf.h
F="-DLV_CONF_INCLUDE_SIMPLE -Iinc -Ilvgl -I$G/src -I$G/include"
if [ ! -f liblvgl.a ]; then
  find lvgl/src -name '*.c' | while read c; do gcc -c -O1 $F "$c" -o "obj/$(echo "$c" | tr / _).o"; done
  ar rcs liblvgl.a obj/*.o
fi
for c in "$G"/src/*.c "$G"/src/fonts/*.c; do gcc -c -O1 $F "$c" -o "a_$(basename "$c").o"; done
g++ -O0 -std=gnu++17 $F "$G/tools/sim/sim.cpp" "$G/tools/sim/stubs.cpp" "$G/src/ui.cpp" a_*.o liblvgl.a -o sim
./sim "$@"
