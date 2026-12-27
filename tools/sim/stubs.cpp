#include "anglers.h"
#include "battery.h"
#include "ble_transfer.h"
#include "clock.h"
#include "config.h"
#include "datalog.h"
#include "gps.h"
#include "storage.h"
#include "track_logger.h"
#include "trip_meter.h"
#include "daypart.h"
#include "game.h"
#include "demo.h"
#include <string.h>
#include <stdlib.h>

struct SimState { bool home=false, lock=true, comms=true, card=true; uint32_t c[4]={5,12,0,0}; int n=2; double dist=8400; uint32_t tripS=2*3600+14*60; charge::State charge=charge::State::None; bool edge=false, rough=false; };
SimState g;
static uint32_t s_ms = 100000;
extern "C" uint32_t sim_ms(void) { return s_ms; }
uint32_t millis() { return s_ms; }
void sim_advance(uint32_t ms) { s_ms += ms; }

namespace anglers {
static Angler a[4];
int count() { return g.n; }
const Angler& get(int i) { static bool init=false; if(!init){ init=true; const char* n[4]={"Jase","Matt","Sam","Lou"}; for(int k=0;k<4;k++){strcpy(a[k].name,n[k]); a[k].colour=k;} } return a[i]; }
int buttons() { return 2; }
uint32_t colourRgb(uint8_t c) { static const uint32_t k[]={0x2196F3,0xFF5722,0x4CAF50,0x9C27B0,0x009688,0xE91E63}; return k[c%6]; }
}
namespace battery {
Level level() { Level l{78,true,false,14.0f,3600}; return l; }
uint16_t millivolts() { return g.charge == charge::State::None ? 3900 : g.charge == charge::State::Full ? 4200 : 4080; }
charge::State charging() { return g.charge; }
Source source() { return Source::Battery; }
}
namespace bletx {
const Status& status() { static Status s{}; return s; }
const FwStatus& fwStatus() { static FwStatus s{}; return s; }
}
namespace clk { bool isSet() { return true; } time_t now() { return 1765680000 + 10*3600; } }
namespace datalog { bool lastWriteOk() { return g.card; } uint32_t queued() { return 0; } }
namespace daypart { Part at(time_t, double, double) { return Part::Daytime; } }
namespace demo {
bool on() { return false; } unsigned long catches(int i) { return g.c[i]; } float distanceM() { return g.dist; }
uint32_t waterS() { return g.tripS; }
int latestCatchAwards(game::Award*, int) { return 0; }
const play::Standing& standing() { static play::Standing s; return s; }
}
namespace game { const char* name(Kind) { return "AWARD"; } }
namespace gpsrx {
static TinyGPSPlus p;
bool commsOk(uint32_t) { return g.comms; } bool hasLock(uint32_t) { return g.lock && !g.rough; } bool hasPosition(uint32_t) { return g.lock; } double hdop() { return 1.1; }
TinyGPSPlus& parser() { return p; }
}
namespace play {
int latestCatchAwards(game::Award*, int) { return 0; }
const Standing& standing() { static Standing s; return s; }
}
namespace storage { bool mounted() { return true; } }
namespace tracklog { uint32_t lastPointMs() { return g.lock ? s_ms : 0; } }
namespace trip {
static Meter m; static Away aw;
bool atHome() { return g.home; }
fence::Zone zone() { return g.edge ? fence::Zone::Edge : g.home ? fence::Zone::Home : fence::Zone::Away; }
const Away& away() { return aw; }
const Meter& meter() { for(int i=0;i<4;i++) m.catches[i]=g.c[i]; m.distanceM=g.dist; m.startUtc=clk::now()-g.tripS; return m; }
}
