import 'package:flutter/services.dart';

/// Keeps the screen on (true) or lets it sleep as normal (false), so a download is not
/// interrupted by the screen timing out. Does nothing where the phone cannot do it.
Future<void> setKeepAwake(bool on) async {
  try {
    await const MethodChannel('paisa_vault/display')
        .invokeMethod<void>('keepAwake', on);
  } on PlatformException {
    // Not critical.
  } on MissingPluginException {
    // Tests and unsupported platforms.
  }
}
