#pragma once
struct TinyGPSPlus {
  struct {
    int nrSatsTracked() const { return 9; }
  } satellitesStats;
};
