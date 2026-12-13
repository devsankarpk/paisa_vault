import 'package:flutter/services.dart';

import 'text_scanner.dart';

/// Reads text from a photo with Apple's Vision framework (iPhone and iPad only). It runs on the
/// phone, uses no Google code and sends nothing anywhere. The bytes go straight to the native
/// side and no file is written.
class VisionTextScanner implements TextScanner {
  static const _channel = MethodChannel('paisa_vault/vision');

  @override
  Future<List<String>> recognise(Uint8List imageBytes) async {
    final lines = await _channel.invokeListMethod<String>(
      'recognise',
      imageBytes,
    );
    return lines ?? const [];
  }
}
