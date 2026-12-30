/// Whose turn it is in the app's replay: the boat, the camera or a photo.
library;

import 'dart:math' as math;

/// Where the replay stops for a photo.
class PhotoStop {
  const PhotoStop(this.at, {this.afterZoom = false});
  final int at; // ms, as the track's times
  final bool afterZoom; // it shares its stop with a zoom, which goes first
}

/// What the replay shows, for [ReplayTurns] to direct.
abstract class ReplayShow {
  /// The camera is on its way.
  bool get zooming;

  /// The camera should be somewhere else by now.
  bool get zoomDue;

  /// Sends it there, if that view has loaded.
  void zoom();

  /// Shows photo [i]: true if it's up, false if it can't be read, and null if
  /// it hasn't loaded yet. With no [i], puts the last one away.
  bool? photo(int? i);
}

/// One thing at a time, with the boat still in between (Jason, 2026-12-30: "The
/// synchronization between the traveling and the photos and the zooming is still
/// a problem", then "a distinct pause, please"). The TV review and the replay
/// page keep the same times.
class ReplayTurns {
  ReplayTurns(this.stops);

  final List<PhotoStop> stops;

  static const settle = Duration(milliseconds: 400); // as the boat stops
  static const hold = Duration(milliseconds: 700); // after a photo stop or a zoom
  static const wait = Duration(milliseconds: 2500); // at most, for what's next to load
  static const photoFor = Duration(milliseconds: 3200);
  static const nearMs = 1500; // on screen

  /// Where to stop for photos taken at [photos] (in order), with the camera
  /// moving at [zooms]. Photos close together share a stop, and one close to a
  /// zoom shares the zoom's, so there's no tiny hop between two stops.
  /// [speedAt] is the replay's speed at a time.
  static List<PhotoStop> plan(List<int> photos, List<int> zooms, double Function(int t) speedAt) {
    final out = <PhotoStop>[];
    int? first;
    for (final t in photos) {
      final near = nearMs * speedAt(t);
      if (first != null && t - first <= near) {
        out.add(out.last);
        continue;
      }
      first = t;
      final z = zooms.where((z) => (z - t).abs() <= near).firstOrNull;
      out.add(z == null ? PhotoStop(t) : PhotoStop(z, afterZoom: t >= z));
    }
    // two photos near one zoom, or a zoom between two photos, keep their order
    for (var i = 1; i < out.length; i++) {
      if (out[i].at < out[i - 1].at) out[i] = out[i - 1];
    }
    return out;
  }

  int _next = 0;

  /// Where the boat is.
  int? at;
  bool _photo = false, _zoomed = false, _still = false;
  Duration _until = Duration.zero;
  Duration? _late;

  /// The next photo to show.
  int get next => _next;

  /// Moved to [t] by hand, or started there. Started again where it was
  /// paused, it goes on with what's left there.
  void seek(int? t) {
    if (t == null || t != at) {
      _next = t == null ? 0 : stops.indexWhere((s) => s.at > t);
      if (_next < 0) _next = stops.length;
    }
    at = t;
    _photo = _zoomed = _still = false;
    _until = Duration.zero;
    _late = null;
  }

  /// The same place in a new plan, for another speed say.
  ReplayTurns replan(List<PhotoStop> stops) => ReplayTurns(stops)
    .._next = math.min(_next, stops.length)
    ..at = at
    .._photo = _photo
    .._zoomed = _zoomed
    .._still = _still
    .._until = _until;

  /// Called each frame with the boat at [t]. Whether the boat may go on.
  bool step(Duration now, int t, ReplayShow show) {
    at = t;
    if (_photo) {
      if (now < _until) return false;
      // the next one at this stop follows straight on
      if (_next < stops.length && identical(stops[_next], stops[_next - 1]) && show.photo(_next) == true) {
        _next++;
        _until = now + photoFor;
        return false;
      }
      show.photo(null);
      _photo = false;
      _until = now + hold;
      return false;
    }
    if (show.zooming) {
      _zoomed = true;
      return false;
    }
    if (_zoomed) {
      _zoomed = false;
      _still = true;
      _until = now + hold;
    }
    if (now < _until) return false;
    final zoom = show.zoomDue;
    final photo = _next < stops.length && stops[_next].at <= t && !(zoom && stops[_next].afterZoom);
    if (!photo && !zoom) {
      _still = false;
      _late = null;
      return true;
    }
    if (!_still) {
      _still = true;
      _until = now + settle;
      return false;
    }
    if (photo) {
      final late = _late ??= now + wait;
      final up = show.photo(_next);
      if (up == null && now < late) return false; // it waits for it here
      _late = null;
      _next++;
      _photo = up == true;
      _until = _photo ? now + photoFor : now;
      return false;
    }
    show.zoom(); // the map gives a view 2.5 s to load
    return false;
  }

  /// When the next photo stops the boat, or null.
  int? get stopAt => _next < stops.length ? stops[_next].at : null;
}
