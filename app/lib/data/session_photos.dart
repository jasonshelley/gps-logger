/// Which gallery photos were taken during a session. Kept apart from
/// `PhotoService` (ui/trip_extras.dart), which asks the phone, so it can be tested.
library;

import 'package:intl/intl.dart';

import '../core/geo.dart';
import '../core/place_time.dart';
import 'repository.dart';
import 'tv_review.dart';

(double, double)? placeOf(Trip t) {
  final b = t.stats.bounds;
  return b == null ? null : (b.centerLat, b.centerLon);
}

/// The session's whole date where it happened, and the session itself
/// ([photoInSession]) if that ran past midnight.
(int, int) photoSpan(Trip t) {
  final from = t.stats.startMs - photosBefore.inMilliseconds;
  final to = t.stats.endMs + photosAfter.inMilliseconds;
  final p = placeOf(t), s = t.stats.start, e = t.stats.end;
  final dawn = fromPlaceClock(p?.$1, p?.$2, s.year, s.month, s.day).millisecondsSinceEpoch;
  final night = fromPlaceClock(p?.$1, p?.$2, e.year, e.month, e.day + 1).millisecondsSinceEpoch;
  return (from < dawn ? from : dawn, to > night ? to : night);
}

/// The WHERE for Android's media store: photos that may be from [t].
/// [photoMoment] then decides, so this lets too many through.
///
/// It goes by the date the photo was taken, not the date the file reached this
/// phone: photos carried over from an older phone have a new `date_added`.
/// Android leaves `datetaken` empty when a photo's own date has no time zone,
/// so a camera's dated file name counts too.
String galleryWhere(Trip t) {
  final (from, to) = photoSpan(t);
  String day(DateTime d) => '${d.year}${'${d.month}'.padLeft(2, '0')}${'${d.day}'.padLeft(2, '0')}';
  // the day where it was taken, and in UTC (Pixel phones name photos in UTC)
  final days = {
    for (final ms in [from, to]) ...[
      day(t.stats.at(ms)),
      day(DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)),
    ],
  };
  return 'media_type = 1 AND ('
      '(datetaken >= $from AND datetaken <= $to)'
      ' OR ((datetaken IS NULL OR datetaken = 0) AND date_added >= ${from ~/ 1000} AND date_added <= ${to ~/ 1000 + 1})'
      '${[for (final d in days) " OR _display_name LIKE '%$d%'"].join()})';
}

/// When a gallery photo was taken: from the camera's file name, read as the
/// time where the session was, else [storeMs], the media store's time.
int galleryTakenMs(Trip t, String? name, int storeMs) =>
    photoTaken(name ?? '', place: placeOf(t))?.millisecondsSinceEpoch ?? storeMs;

/// Why no photos came up, in words that say what to do about it. [thatDay] is how
/// many photos stored on the phone are from the sessions' dates, [total] how many
/// there are at all and [oldest] the month of the oldest. A gallery app also shows
/// photos that are only online, so without the numbers it looks like a fault here.
String whyNoPhotos({required int thatDay, required int total, String? oldest, required bool oneDay}) {
  final when = oneDay ? 'that day' : 'those days', session = oneDay ? 'the session' : 'the sessions';
  if (total == 0) return 'No photos are stored on this phone.';
  if (thatDay == 0) {
    return '${total == 1 ? 'The 1 photo' : 'None of the ${NumberFormat.decimalPattern().format(total)} photos'} stored on this phone '
        '${total == 1 ? "isn't" : 'is'} from $when.${oldest == null ? '' : ' The oldest is from $oldest.'} '
        'A photo that is only online, in Google Photos say, has to be downloaded to the phone first.';
  }
  return thatDay == 1
      ? "1 photo stored on this phone is from $when, but it wasn't taken during $session or near the track."
      : '$thatDay photos stored on this phone are from $when, but none was taken during $session or near the track.';
}

/// A photo this close to the track, taken on the session's date, is from it.
const double photoNearM = 300;

/// When in the session [d] to show a photo, or null if it isn't from it. Nobody
/// picks photos by hand (Jason, 2026-12-29: "If they can't be matched by time or
/// location we'll leave them out for now"):
///
/// - taken during the session ([photoInSession]): when it was taken. Its own
///   location isn't looked at, because it can be far out.
/// - taken at another time on the same date but near the track ([where]), at the
///   ramp say, or with a clock that was out: when the boat was there. If the boat
///   was there more than once, the time nearest to when it was taken.
int? photoMoment(int takenMs, TripData d, {(double, double)? where}) {
  if (photoInSession(takenMs, d.trip)) return takenMs;
  final (from, to) = photoSpan(d.trip);
  if (where == null || where == (0.0, 0.0) || takenMs < from || takenMs >= to) return null;
  final far = [for (final p in d.points) haversineM(where.$1, where.$2, p.lat, p.lon)];
  final closest = far.fold(double.infinity, (a, b) => a < b ? a : b);
  if (closest > photoNearM) return null;
  int? best;
  for (final (i, p) in d.points.indexed) {
    final ms = p.time.millisecondsSinceEpoch;
    if (far[i] <= closest + 50 && (best == null || (ms - takenMs).abs() < (best - takenMs).abs())) best = ms;
  }
  return best;
}
