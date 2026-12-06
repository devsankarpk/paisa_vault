import 'package:flutter/services.dart';

/// Free bytes on the phone's storage, or null when the phone cannot say.
Future<int?> platformFreeSpace() async {
  try {
    return await const MethodChannel('paisa_vault/storage')
        .invokeMethod<int>('freeBytes');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
