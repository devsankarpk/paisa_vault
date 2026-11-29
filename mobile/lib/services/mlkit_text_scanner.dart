import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import 'text_scanner.dart';

/// Reads text from a photo on the phone with ML Kit. Nothing leaves the phone. The photo is
/// written to a temporary file only because ML Kit wants a file, and deleted straight after.
class MlKitTextScanner implements TextScanner {
  @override
  Future<List<String>> recognise(Uint8List imageBytes) async {
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/scan-${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final recogniser = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      await file.writeAsBytes(imageBytes, flush: true);
      final result = await recogniser.processImage(
        InputImage.fromFilePath(file.path),
      );
      return [
        for (final block in result.blocks)
          for (final line in block.lines) line.text,
      ];
    } finally {
      await recogniser.close();
      if (await file.exists()) await file.delete();
    }
  }
}
