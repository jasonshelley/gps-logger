#pragma once
#include <stdint.h>
struct TGVal { bool v=false; double d=0; bool isValid() const {return v;} uint32_t age() const {return 0;}
  double deg() const {return d;} double kmph() const {return d;} double lat() const {return d;} double lng() const {return d;}
  double hdop() const {return d;} uint32_t value() const {return (uint32_t)d;} };
struct TGLoc { bool v=true; double la=-33.87, lo=151.21; bool isValid() const {return v;} double lat() const {return la;} double lng() const {return lo;} uint32_t age() const {return 0;} };
struct TGSats { uint8_t nrSatsTracked() const {return 9;} uint8_t nrSatsVisible() const {return 12;} };
class TinyGPSPlus { public:
  TGLoc location; TGVal course, speed, hdop, altitude; TGSats satellitesStats;
  static const char* cardinal(double) { return "NE"; } };
