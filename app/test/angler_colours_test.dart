import 'package:catch_log/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app shows each angler in the colour the logger does: whoever is on a catch
/// button gets the button's player colour, whatever colour was picked for them.
void main() {
  const purple = Color(0xFF7440B4), lightBlue = Color(0xFF2FA0D8);

  test('before a sync', () {
    expect(anglerColor('Jase'), purple);
    expect(anglerColor('Matt'), lightBlue);
  });

  test('the buttons decide, in order; others keep their own colour', () {
    AnglerStyle.update([('Matt', 1), ('Sam', 0), ('Lee', 5)], [('Matt', 1), ('Sam', 0), ('Lee', 5), ('Jase', 4)]);
    expect(anglerColor('Matt'), purple);
    expect(anglerColor('Sam'), lightBlue);
    expect(anglerColor('Lee'), Color(AnglerStyle.loggerColour(5)));
    expect(anglerColor('Jase'), Color(AnglerStyle.loggerColour(4)));
  });
}
