import 'dart:async';
import 'dart:typed_data';

import 'package:catch_log/ui/photos_ahead.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('photos load two ahead, and one that never comes is left out', (tester) async {
    final asked = <int>[];
    final slow = Completer<ImageProvider?>();
    final a = PhotosAhead(5, (i) {
      asked.add(i);
      return i == 1 ? slow.future : Future.value(MemoryImage(Uint8List(i + 1)));
    });
    a.prepare(0);
    await tester.pump();
    expect(asked, [0, 1]);
    expect(a.settled(0), isTrue);
    expect(a.image(0), isNotNull);
    expect(a.settled(1), isFalse);
    a.prepare(1);
    expect(asked, [0, 1, 2]);
    await tester.pump(const Duration(seconds: 6));
    expect(a.settled(1), isTrue);
    expect(a.image(1), isNull);
    a.prepare(4); // moved on by hand
    await tester.pump();
    expect(asked, [0, 1, 2, 4]);
    expect(a.settled(0), isFalse, reason: 'let go');
    a.prepare(0); // and back to the start
    await tester.pump();
    expect(asked, [0, 1, 2, 4, 0, 1]);
    await tester.pump(const Duration(seconds: 6));
  });
}
