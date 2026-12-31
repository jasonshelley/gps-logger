#include "console.h"

#include <Arduino.h>
#include <SD.h>

#include "anglers.h"
#include "battery.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "demo.h"
#include "gps.h"
#include "home_area.h"
#include "lvgl_port.h"
#include "status_led.h"
#include "storage.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "ui.h"

namespace console {

static char s_line[CONSOLE_LINE_MAX + 1];
static size_t s_len = 0;
static bool s_overflow = false;
static bool s_awaitConfirmRmAll = false;
static bool s_awaitConfirmErase = false;

static void printHome() {
  const home::Area& a = home::get();
  home::Where w = home::where(millis());
  if (!a.set) {
    Serial.printf("Home area not set (now: %s)\n", home::whereName(w));
    return;
  }
  Serial.printf("Home %.7f,%.7f radius %u m (now: %s", a.lat, a.lng, a.radiusM, home::whereName(w));
  const GoodFix& f = gpsrx::lastGoodFix();
  if (f.valid && f.atMs) Serial.printf(", %.0f m away", home::distanceM(f.lat, f.lng, a.lat, a.lng));
  Serial.println(")");
}

static void cmdHome(char* args) {
  char* t[3] = {nullptr, nullptr, nullptr};
  int n = 0;
  for (char* p = strtok(args, " \t"); p && n < 3; p = strtok(nullptr, " \t")) t[n++] = p;
  if (n == 0) return printHome();
  bool ok;
  if (!strcmp(t[0], "clear")) {
    ok = home::clear();
  } else if (!strcmp(t[0], "here")) {
    const GoodFix& f = gpsrx::lastGoodFix();
    if (!f.valid || !f.atMs || millis() - f.atMs > LOCK_TIMEOUT_MS) {
      Serial.println("No GPS fix right now");
      return;
    }
    ok = home::set(f.lat, f.lng, n >= 2 ? (uint16_t)atoi(t[1]) : 0);
  } else if (n >= 2) {
    ok = home::set(atof(t[0]), atof(t[1]), n >= 3 ? (uint16_t)atoi(t[2]) : 0);
  } else {
    Serial.println("Usage: home | home here [radius_m] | home <lat> <lng> [radius_m] | home clear");
    return;
  }
  if (!ok) {
    Serial.println("Couldn't set the home (bad position, or a radius outside 20-5000 m)");
    return;
  }
  tracklog::logHome(millis());
  printHome();
}

static void printHelp() {
  Serial.println(
      "Commands:\n"
      "  help                 this list\n"
      "  status               GPS, clock, card, battery and this trip's numbers\n"
      "  screenshot           send the screen as hex (tools/screenshot.py saves a PNG)\n"
      "  page                 the next logger page, as a press of BOOT does\n"
      "  demo [on|off]        show or switch demo mode: a made-up trip on every page,\n"
      "                       presses play on it and nothing is logged (the app sets it too)\n"
      "  sign catch|undo|notsaved <n>  show angler n's catch, undo or not-saved sign\n"
      "                       with their count now (the screen only: nothing is logged)\n"
      "  ls [dir]             list files in / (or dir, e.g. /data/track/2026) with sizes\n"
      "  cat <file>           print a file\n"
      "  tail <file> [n]      print the last n lines (default 10)\n"
      "  rm <file>            delete a file\n"
      "  rm *                 delete every file in / except readme.txt and anglers.txt (asks first)\n"
      "  erase-logs           bench only: delete all logged data (/data and /legacy) (asks first)\n"
      "  df                   card size and free space\n"
      "  gps on|off           bench only: switch the GPS's power (to measure its current)\n"
      "  gps sea|southpan|save on|off  the GPS module's features (docs/gps-module.md); 'gps'\n"
      "                       alone shows them and what the chip answered\n"
      "  led <colour> [level] bench only: hold the RGB LED on red, yellow, green, blue, white\n"
      "                       or off, level 0-255, to measure its current; 'led auto' pulses again\n"
      "  home                 the home area, and whether the logger is in it\n"
      "  home here [radius_m] set home to the current fix (radius default 500 m)\n"
      "  home <lat> <lng> [radius_m]  set home to a point; 'home clear' forgets it\n"
      "  anglers              list the anglers (button order) and their catches this trip\n"
      "  anglers <name,colour> ...  set 1-4 anglers, e.g. anglers Jase,blue Matt,orange\n"
      "                       (names without spaces here; colours: blue orange green purple teal pink)\n"
      "Files without a leading / are in the root folder.");
}

static bool needCard() {
  if (storage::ensureMounted(millis())) return true;
  Serial.println("SD card not available");
  return false;
}

static void cmdStatus() {
  uint32_t now = millis();
  TinyGPSPlus& gps = gpsrx::parser();
  Serial.printf("GPS power: %s, comms: %s, lock: %s, fix mode: %c, quality: %d\n",
                gpsrx::powered() ? "on" : "OFF", gpsrx::commsOk(now) ? "OK" : "none",
                gpsrx::hasLock(now) ? "yes" : "no",
                (char)gps.location.Mode(), (int)gps.location.Quality());
  Serial.printf("Satellites tracked %u, visible %u, HDOP %.1f\n", gps.satellitesStats.nrSatsTracked(),
                gps.satellitesStats.nrSatsVisible(), gpsrx::hdop());
  if (gps.location.isValid())
    Serial.printf("Position %.6f, %.6f (age %lu ms)\n", gps.location.lat(), gps.location.lng(),
                  (unsigned long)gps.location.age());
  if (clk::isSet()) {
    char iso[24], date[16], t[12], zone[8];
    clk::formatIsoUtc(clk::now(), iso, sizeof(iso));
    clk::formatLocal(clk::now(), date, sizeof(date), t, sizeof(t), zone, sizeof(zone));
    Serial.printf("Clock %s (local %s %s %s)\n", iso, date, t, zone);
  } else {
    Serial.println("Clock not set (no GPS time yet)");
  }
  Serial.printf("Card %s, last write %s, %lu row(s) waiting, %lu dropped. Boot %lu\n",
                storage::mounted() ? "mounted" : "NOT mounted", datalog::lastWriteOk() ? "OK" : "FAILED",
                (unsigned long)datalog::queued(), (unsigned long)datalog::dropped(),
                (unsigned long)datalog::bootId());
  const trip::Meter& tm = trip::meter();
  char since[24] = "(no GPS time yet)";
  if (tm.startUtc) clk::formatIsoUtc(tm.startUtc, since, sizeof(since));
  Serial.printf("Trip since %s, %lu s ago: %lu points,", since, (unsigned long)((now - tm.startMs) / 1000),
                (unsigned long)tm.points);
  for (int i = 0; i < anglers::count(); i++)
    Serial.printf(" %s %lu,", anglers::get(i).name, (unsigned long)tm.catches[i]);
  Serial.printf(" %.0f m, %lu min on the water\n", tm.distanceM, (unsigned long)(tm.waterS / 60));
  const char* src = battery::charging() == charge::State::Charging   ? "charging (from the voltage)"
                    : battery::charging() == charge::State::Full     ? "charged (from the voltage)"
                    : battery::source() == battery::Source::Battery  ? "on battery"
                    : battery::source() == battery::Source::External ? "external supply (USB or charger)"
                                                                     : "no divider? reading implausible";
  Serial.printf("Battery %.3f V (latest %.3f V), %s\n", battery::millivolts() / 1000.0,
                battery::rawMillivolts() / 1000.0, src);
  battery::Level lv = battery::level();
  Serial.printf("Gauge %d%%, %s, run %lu min; bright screen sags the pack %u mV\n", lv.percent,
                lv.known ? (lv.rough ? "time left rough" : "time left learned") : "still learning",
                (unsigned long)(lv.runSeconds / 60), battery::brightSagMv());
  if (lv.known) Serial.printf("  %.1f h left\n", lv.hoursLeft);
  Serial.printf("Uptime %lu s, free heap %lu bytes\n", (unsigned long)(now / 1000),
                (unsigned long)ESP.getFreeHeap());
}

static void cmdGpsFeature(const char* name, const char* value) {
  uint8_t bit = !strcmp(name, "sea")        ? gpscfg::kSea
                : !strcmp(name, "southpan") ? gpscfg::kSouthPan
                : !strcmp(name, "save")     ? gpscfg::kPowerSave
                                            : 0;
  bool on = !strcmp(value, "on");
  if (!bit || (!on && strcmp(value, "off"))) {
    Serial.println("Usage: gps sea|southpan|save on|off");
    return;
  }
  uint8_t f = gpsrx::features();
  f = on ? f | bit : f & ~bit;
  // SouthPAN and power save can't both be on: the one just asked for wins.
  if (on && bit == gpscfg::kSouthPan) f &= ~gpscfg::kPowerSave;
  if (on && bit == gpscfg::kPowerSave) f &= ~gpscfg::kSouthPan;
  gpsrx::setFeatures(f);
  Serial.printf("Sea %s, SouthPAN %s, power save %s. The chip's answer follows in a few seconds.\n",
                (f & gpscfg::kSea) ? "on" : "off", (f & gpscfg::kSouthPan) ? "on" : "off",
                (f & gpscfg::kPowerSave) ? "on" : "off");
}

static void cmdLed(const char* what, const char* level) {
  using statusled::Colour;
  static const struct { const char* name; Colour colour; } kColours[] = {
      {"off", Colour::Off},     {"red", Colour::Red},   {"yellow", Colour::Yellow},
      {"green", Colour::Green}, {"blue", Colour::Blue}, {"white", Colour::White}};
  if (what && !strcmp(what, "auto")) {
    statusled::resume();
    Serial.println("LED back to pulsing the status");
    return;
  }
  for (const auto& k : kColours) {
    if (!what || strcmp(what, k.name)) continue;
    int v = level ? constrain(atoi(level), 0, 255) : LED_LEVEL;
    statusled::hold(k.colour, (uint8_t)v);
    Serial.printf("LED held %s at %d ('led auto' to go back to pulsing)\n", k.name, v);
    return;
  }
  Serial.println("Usage: led red|yellow|green|blue|white|off [level 0-255], or led auto");
}

static void cmdLs(const char* dir) {
  if (!needCard()) return;
  char path[48];
  storage::absPath(dir ? dir : "/", path, sizeof(path));
  Serial.printf("%s:\n", path);
  int n = storage::listFiles(path, false, [](const char* name, size_t size) {
    Serial.printf("  %-24s %10lu\n", name, (unsigned long)size);
  });
  if (n < 0) Serial.println("  (can't open)");
  else Serial.printf("%d file(s)\n", n);
}

static File openForRead(const char* name) {
  char path[64];
  storage::absPath(name, path, sizeof(path));
  File f = SD.open(path, FILE_READ);
  if (!f || f.isDirectory()) {
    if (f) f.close();
    Serial.printf("Can't open %s\n", path);
    return File();
  }
  return f;
}

static void cmdCat(const char* name) {
  if (!needCard()) return;
  File f = openForRead(name);
  if (!f) return;
  uint8_t buf[256];
  size_t n;
  while ((n = f.read(buf, sizeof(buf))) > 0) Serial.write(buf, n);
  f.close();
  Serial.println();
}

static void cmdTail(const char* name, int lines) {
  if (!needCard()) return;
  if (lines <= 0) lines = 10;
  File f = openForRead(name);
  if (!f) return;
  // Walk back from the end counting newlines, a block at a time.
  size_t size = f.size();
  size_t pos = size;
  int found = 0;
  uint8_t buf[256];
  size_t start = 0;
  bool done = false;
  // Ignore a final newline so "last n lines" means n complete lines.
  if (size > 0) {
    f.seek(size - 1);
    if (f.read() == '\n') pos = size - 1;
  }
  while (pos > 0 && !done) {
    size_t chunk = pos < sizeof(buf) ? pos : sizeof(buf);
    pos -= chunk;
    f.seek(pos);
    f.read(buf, chunk);
    for (size_t i = chunk; i-- > 0;) {
      if (buf[i] == '\n' && ++found == lines) {
        start = pos + i + 1;
        done = true;
        break;
      }
    }
  }
  f.seek(start);
  size_t n;
  while ((n = f.read(buf, sizeof(buf))) > 0) Serial.write(buf, n);
  f.close();
}

static void cmdRm(const char* name) {
  if (!needCard()) return;
  if (strcmp(name, "*") == 0) {
    Serial.println("Delete every file in / except readme.txt and anglers.txt? Type 'yes' to confirm:");
    s_awaitConfirmRmAll = true;
    return;
  }
  char path[64];
  storage::absPath(name, path, sizeof(path));
  Serial.printf("Removing %s: %s\n", path, SD.remove(path) ? "done" : "FAILED");
}

static void rmAll() {
  if (!needCard()) return;
  // Collect names first; deleting while iterating the folder isn't safe.
  static char names[64][32];
  int count = 0;
  storage::listFiles("/", false, [&](const char* name, size_t) {
    // anglers.txt is a setting, not a log.
    if (count < 64 && strcasecmp(name, "readme.txt") != 0 && strcasecmp(name, "anglers.txt") != 0)
      snprintf(names[count++], 32, "%s", name);
  });
  for (int i = 0; i < count; i++) {
    char path[40];
    snprintf(path, sizeof(path), "/%.31s", names[i]);
    Serial.printf("Removing %s: %s\n", path, SD.remove(path) ? "done" : "FAILED");
  }
  if (count == 64) Serial.println("Stopped at 64 files; run it again for the rest");
}

// Bench only: the logger itself never deletes data, and the app can't ask it to.
static void eraseLogs() {
  if (!needCard()) return;
  int deleted = 0, failed = 0;
  storage::removeTree("/data", deleted, failed);
  storage::removeTree("/legacy", deleted, failed);
  Serial.printf("Deleted %d file(s)%s", deleted, failed ? "" : "\n");
  if (failed) Serial.printf(", %d couldn't be deleted\n", failed);
}

static void cmdDf() {
  if (!needCard()) return;
  uint64_t total = storage::totalBytes(), used = storage::usedBytes();
  Serial.printf("Card: %llu MB total, %llu MB used, %llu MB free\n", total >> 20, used >> 20,
                (total - used) >> 20);
}

static void listAnglers() {
  const trip::Meter& tm = trip::meter();
  for (int i = 0; i < anglers::count(); i++) {
    const anglers::Angler& a = anglers::get(i);
    Serial.printf("  button %d  id %-4u %-12s %-7s %lu this trip%s\n", i + 1, a.id, a.name,
                  anglers::colourName(a.colour), (unsigned long)tm.catches[i],
                  i < anglers::buttons() ? "" : " (no button)");
  }
}

// "anglers Jase,blue Matt,orange": the same as the app's SET_ANGLER.
static void setAnglers(char* args) {
  anglers::Angler list[MAX_ANGLERS];
  int n = 0;
  for (char* t = strtok(args, " \t"); t; t = strtok(nullptr, " \t")) {
    char* comma = strchr(t, ',');
    if (n == MAX_ANGLERS || !comma) {
      Serial.printf("Usage: anglers <name,colour> ... (1 to %d)\n", MAX_ANGLERS);
      return;
    }
    *comma = 0;
    list[n].id = 0;  // kept by name, or a new id
    snprintf(list[n].name, sizeof(list[n].name), "%.*s", ANGLER_NAME_MAX, t);
    int c = -1;
    for (int k = 0; k < anglers::kColourCount; k++)
      if (strcasecmp(comma + 1, anglers::colourName(k)) == 0) c = k;
    if (c < 0) {
      Serial.printf("Unknown colour '%s'\n", comma + 1);
      return;
    }
    list[n++].colour = (uint8_t)c;
  }
  char why[48];
  anglers::SetResult r = anglers::set(list, n, why, sizeof(why));
  if (r != anglers::SetResult::Applied) {
    Serial.println(why);
    return;
  }
  tracklog::logAnglers(millis());
  ui::anglersChanged();
  listAnglers();
}

static void runLine(char* line) {
  if (s_awaitConfirmErase) {
    s_awaitConfirmErase = false;
    if (strcmp(line, "yes") == 0) eraseLogs();
    else Serial.println("Cancelled");
    return;
  }
  if (s_awaitConfirmRmAll) {
    s_awaitConfirmRmAll = false;
    if (strcmp(line, "yes") == 0) rmAll();
    else Serial.println("Cancelled");
    return;
  }

  // "home" takes up to three arguments.
  if (!strncmp(line, "home", 4) && (line[4] == 0 || line[4] == ' ')) {
    cmdHome(line + 4);
    return;
  }

  // "anglers" takes up to four arguments, more than the tokens below hold.
  if (!strncmp(line, "anglers", 7) && (line[7] == 0 || line[7] == ' ')) {
    char* args = line + 7;
    while (*args == ' ') args++;
    if (*args) setAnglers(args);
    else listAnglers();
    return;
  }

  char* tokens[3] = {nullptr, nullptr, nullptr};
  int n = 0;
  for (char* t = strtok(line, " \t"); t && n < 3; t = strtok(nullptr, " \t")) tokens[n++] = t;
  if (n == 0) return;
  const char* cmd = tokens[0];

  if (!strcmp(cmd, "help") || !strcmp(cmd, "?")) printHelp();
  else if (!strcmp(cmd, "status")) cmdStatus();
  else if (!strcmp(cmd, "ls")) cmdLs(tokens[1]);
  else if (!strcmp(cmd, "df")) cmdDf();
  else if (!strcmp(cmd, "screenshot")) lvglScreenshot(Serial);
  else if (!strcmp(cmd, "page")) ui::nextPage(millis());
  else if (!strcmp(cmd, "demo")) {
    if (n >= 2 && (!strcmp(tokens[1], "on") || !strcmp(tokens[1], "off"))) {
      demo::set(!strcmp(tokens[1], "on"));
      ui::demoChanged();
    }
    Serial.printf("Demo mode %s\n", demo::on() ? "on" : "off");
  }
  else if (!strcmp(cmd, "sign") && n >= 3 && atoi(tokens[2]) >= 1 && atoi(tokens[2]) <= anglers::count()) {
    int a = atoi(tokens[2]) - 1;
    if (!strcmp(tokens[1], "catch")) ui::showCatch(a, true, millis());
    else if (!strcmp(tokens[1], "notsaved")) ui::showCatch(a, false, millis());
    else if (!strcmp(tokens[1], "undo")) ui::showUndo(a, tracklog::UndoResult::Undone, millis());
    else Serial.println("Usage: sign catch|undo|notsaved <n>");
  } else if (!strcmp(cmd, "sign"))
    Serial.println("Usage: sign catch|undo|notsaved <n>");
  else if (!strcmp(cmd, "erase-logs")) {
    if (!needCard()) return;
    Serial.println("Delete ALL logged data (/data and /legacy)? This can't be undone. Type 'yes' to confirm:");
    s_awaitConfirmErase = true;
  }
  else if (!strcmp(cmd, "gps") && n >= 2 && !strcmp(tokens[1], "on")) {
    gpsrx::begin();
    Serial.println("GPS power on");
  } else if (!strcmp(cmd, "gps") && n >= 2 && !strcmp(tokens[1], "off")) {
    gpsrx::powerOff();
    Serial.println("GPS power off (logging pauses until 'gps on' or a restart)");
  } else if (!strcmp(cmd, "gps") && n >= 3) cmdGpsFeature(tokens[1], tokens[2]);
  else if (!strcmp(cmd, "gps")) {
    char what[96];
    gpsrx::describeFeatures(what, sizeof(what));
    Serial.printf("GPS power is %s. %s, software %s, fix quality %u\n", gpsrx::powered() ? "on" : "off", what,
                  gpsrx::config().software()[0] ? gpsrx::config().software() : "unknown", gpsrx::fixQuality());
    Serial.println("Usage: gps on|off, or gps sea|southpan|save on|off");
  }
  else if (!strcmp(cmd, "led")) cmdLed(n >= 2 ? tokens[1] : nullptr, n >= 3 ? tokens[2] : nullptr);
  else if (!strcmp(cmd, "cat") && n >= 2) cmdCat(tokens[1]);
  else if (!strcmp(cmd, "tail") && n >= 2) cmdTail(tokens[1], n >= 3 ? atoi(tokens[2]) : 10);
  else if (!strcmp(cmd, "rm") && n >= 2) cmdRm(tokens[1]);
  else if (!strcmp(cmd, "cat") || !strcmp(cmd, "tail") || !strcmp(cmd, "rm"))
    Serial.printf("Usage: %s <file>%s\n", cmd, !strcmp(cmd, "tail") ? " [n]" : "");
  else Serial.printf("Unknown command '%s'. Type 'help'.\n", cmd);
}

void begin() {
  // Serial.begin() on the USB CDC port returns straight away; never wait for a host.
  Serial.begin(CONSOLE_BAUD);
}

void poll(uint32_t) {
  // Bounded per pass so a stream of input can't stall the loop.
  for (int i = 0; i < 128 && Serial.available() > 0; i++) {
    int c = Serial.read();
    if (c < 0) break;
    if (c == '\r' || c == '\n') {
      if (s_overflow) {
        Serial.printf("Line too long (max %d characters), ignored\n", CONSOLE_LINE_MAX);
      } else if (s_len > 0) {
        s_line[s_len] = 0;
        Serial.printf("> %s\n", s_line);
        runLine(s_line);
      }
      s_len = 0;
      s_overflow = false;
    } else if (s_len < CONSOLE_LINE_MAX) {
      s_line[s_len++] = (char)c;
    } else {
      s_overflow = true;
    }
  }
}

}  // namespace console
