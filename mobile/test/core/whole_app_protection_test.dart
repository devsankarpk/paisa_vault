import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Screenshots and screen recordings are blocked in the whole app (ADR 0008). That lives in
/// native code that `flutter test` cannot run, so these checks fail if the protection is
/// removed from the sources by mistake.
void main() {
  test('Android sets FLAG_SECURE for the whole app in onCreate', () {
    final kt = File(
      'android/app/src/main/kotlin/com/paisavault/paisa_vault/MainActivity.kt',
    ).readAsStringSync();
    final onCreate = RegExp(
      r'override fun onCreate[\s\S]*?super\.onCreate',
    ).firstMatch(kt);
    expect(onCreate, isNotNull, reason: 'onCreate must set the flag first');
    expect(onCreate!.group(0), contains('FLAG_SECURE'));
    expect(onCreate.group(0), contains('isDebuggable'));
  });

  test('Android never clears the flag in a release build', () {
    final kt = File(
      'android/app/src/main/kotlin/com/paisavault/paisa_vault/MainActivity.kt',
    ).readAsStringSync();
    expect(
      RegExp(r'else if \(isDebuggable\(\)\) window\.clearFlags').hasMatch(kt),
      isTrue,
    );
    expect(
      RegExp(r'else window\.clearFlags\([^)]*FLAG_SECURE').hasMatch(kt),
      isFalse,
    );
  });

  test('iPhone hosts the window in a secure text field in release builds', () {
    final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(swift, contains('isSecureTextEntry = true'));
    expect(swift, contains('installShield()'));
    expect(
      RegExp(r'#if !DEBUG\s+installShield\(\)').hasMatch(swift),
      isTrue,
      reason: 'the shield is installed in release builds only',
    );
    expect(
      RegExp(r'#else\s+private static var protected = true').hasMatch(swift),
      isTrue,
      reason: 'the blur cover is on for the whole app in release builds',
    );
  });
}
