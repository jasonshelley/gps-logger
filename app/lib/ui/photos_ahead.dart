import 'dart:async';

import 'package:flutter/widgets.dart';

/// The replay's photos, loaded and decoded before the boat gets to them. Until
/// b262 a photo was only fetched once the boat had stopped for it, so the
/// replay stood still over an empty map (Jason, 2026-12-29: it "lagged").
class PhotosAhead {
  PhotosAhead(this.count, this.read, {this.ahead = 2, this.limit = const Duration(seconds: 5)});

  final int count;
  final Future<ImageProvider?> Function(int i) read;

  /// How many to have ready.
  final int ahead;

  /// One that takes longer than this is left out.
  final Duration limit;

  final _images = <int, ImageProvider?>{};
  final _asked = <int>{};

  /// Loads the ones from [next] on, and lets go of any before the last shown.
  void prepare(int next) {
    _asked.removeWhere((i) => i < next - 1 && _images.containsKey(i) || i >= next + ahead && _images.containsKey(i));
    _images.removeWhere((i, _) => !_asked.contains(i));
    for (var i = next; i < next + ahead && i < count; i++) {
      if (_asked.add(i)) unawaited(_load(i));
    }
  }

  Future<void> _load(int i) async {
    ImageProvider? image;
    try {
      image = await read(i).timeout(limit);
    } catch (_) {
      // gone from the gallery, or too slow
    }
    if (_asked.contains(i)) _images[i] = image;
  }

  /// Whether photo [i] has loaded, or turned out not to.
  bool settled(int i) => _images.containsKey(i);
  ImageProvider? image(int i) => _images[i];
}
