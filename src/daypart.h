#pragma once
// Which part of the day it is, from the sun: the catch page's background follows it.
// Pure maths (no Arduino), so it's tested on the PC (test/test_daypart).

#include <time.h>

namespace daypart {

enum class Part { Morning, Daytime, Evening, Night };  // the order of kBackgrounds

// Morning from 45 min before sunrise to 2 h after it, evening from 75 min before
// sunset to 45 min after it, daytime between them and night the rest. 'utc' is
// the time now; lat and lon are where the sun is seen from (degrees, east +).
Part at(time_t utc, double lat, double lon);

// Sunrise and sunset (UTC) on the local day containing 'utc', to a minute or so.
// False if the sun doesn't rise or set that day; then 'up' says which.
bool sunTimes(time_t utc, double lat, double lon, time_t& rise, time_t& set, bool& up);

}  // namespace daypart
