import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android's own HMAC (used through cryptography_flutter) throws "Empty key" when HKDF has an
/// empty salt. That broke saving card PINs and household sync on the vivo (13 Dec 2026), and
/// tests never see it because they run on the Dart implementation. So HKDF must be the pure
/// Dart one everywhere.
void main() {
  test('every HKDF in the app is the pure Dart one', () {
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      if (RegExp(r'(?<!Dart)Hkdf\(').hasMatch(text)) bad.add(f.path);
    }
    expect(bad, isEmpty);
  });
}
