/// Which gallery photos were taken during a session. Kept apart from
/// `PhotoService` (ui/trip_extras.dart), which asks the phone, so it can be tested.
library;

import '../core/place_time.dart';
import 'repository.dart';
import 'tv_review.dart';

(double, double)? placeOf(Trip t) {
  final b = t.stats.bounds;
  return b == null ? null : (b.centerLat, b.centerLon);
}

/// From when to when to look: the session itself ([photoInSession]), or with
/// [wholeDay] its whole date ([photoOnDay]).
(int, int) photoSpan(Trip t, {bool wholeDay = false}) {
  final from = t.stats.startMs - photosBefore.inMilliseconds;
  final to = t.stats.endMs + photosAfter.inMilliseconds;
  if (!wholeDay) return (from, to);
  final p = placeOf(t), s = t.stats.start, e = t.stats.end;
  final dawn = fromPlaceClock(p?.$1, p?.$2, s.year, s.month, s.day).millisecondsSinceEpoch;
  final night = fromPlaceClock(p?.$1, p?.$2, e.year, e.month, e.day + 1).millisecondsSinceEpoch;
  return (from < dawn ? from : dawn, to > night ? to : night);
}

/// The WHERE for Android's media store: photos that may be from [t].
/// [galleryTakenMs] then decides, so this can let a few too many through.
///
/// It goes by the date the photo was taken, not the date the file reached this
/// phone: photos carried over from an older phone have a new `date_added`.
/// Android leaves `datetaken` empty when a photo's own date has no time zone,
/// so a camera's dated file name counts too.
String galleryWhere(Trip t, {bool wholeDay = false}) {
  final (from, to) = photoSpan(t, wholeDay: wholeDay);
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
    photoTaken(name ?? '', const [], place: placeOf(t))?.millisecondsSinceEpoch ?? storeMs;
