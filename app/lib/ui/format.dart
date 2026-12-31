import 'package:intl/intl.dart';

import '../core/place_time.dart';

/// Formatting. Dates and times show as the clock where they happened: pass a
/// [placeTime] (a trip's stats.start or stats.at). Anything else, such as when
/// the app last checked for updates, shows on the phone's clock.
abstract final class Fmt {
  static String duration(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m m';
  }

  static String distance(double m) {
    if (m < 1000) return '${m.round()} m';
    final km = m / 1000;
    return km < 100 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
  }

  static String speed(double? kmh) => kmh == null ? '–' : '${kmh.toStringAsFixed(1)} km/h';

  static String time(DateTime t) => DateFormat('h:mm a').format(wallClock(t)).toLowerCase();

  /// "Saturday 25 February", with the year when it isn't this year.
  static String dayLong(DateTime t, {DateTime? now}) {
    final l = wallClock(t);
    return DateFormat(l.year == (now ?? DateTime.now()).year ? 'EEEE d MMMM' : 'EEEE d MMMM y').format(l);
  }

  static String dayShort(DateTime t) => DateFormat('EEE d MMM').format(wallClock(t));

  /// Like [dayShort], with the year when it isn't this year: "Sun 9 Nov 2025".
  static String date(DateTime t, {DateTime? now}) {
    final l = wallClock(t);
    return l.year == (now ?? DateTime.now()).year ? dayShort(l) : DateFormat('EEE d MMM y').format(l);
  }

  static String month(DateTime t) => DateFormat('MMMM y').format(wallClock(t));

  /// "Morning trip", "Evening trip"... from the local start time.
  static String tripName(DateTime start) {
    final h = wallClock(start).hour;
    if (h < 4) return 'Night trip';
    if (h < 11) return 'Morning trip';
    if (h < 14) return 'Midday trip';
    if (h < 17) return 'Afternoon trip';
    if (h < 21) return 'Evening trip';
    return 'Night trip';
  }

  static String ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    if (d.inDays < 7) return '${d.inDays} d ago';
    return dayShort(t);
  }

  static String bytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1048576) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / 1048576).toStringAsFixed(2)} MB';
  }

  /// "1 h 12 m after sunrise" style offsets.
  static String offset(Duration d) {
    final a = d.abs();
    if (a.inMinutes < 1) return 'now';
    return duration(a);
  }
}
