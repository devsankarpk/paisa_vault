import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/features/voice/speech_service.dart';

void main() {
  group('pickEnglishLocale', () {
    test('Indian English first', () {
      expect(pickEnglishLocale(['hi_IN', 'en_US', 'en_IN']), 'en_IN');
    });
    test('accepts dashes and falls back to US, then any English', () {
      expect(pickEnglishLocale(['fr_FR', 'en-US']), 'en-US');
      expect(pickEnglishLocale(['fr_FR', 'en_AU']), 'en_AU');
    });
    test('none when the phone has no English', () {
      expect(pickEnglishLocale(['hi_IN', 'fr_FR']), isNull);
      expect(pickEnglishLocale(const []), isNull);
    });
  });

  group('speechErrorCode', () {
    test('keeps only a short code, never words', () {
      expect(speechErrorCode('error_no_match'), 'no_speech');
      expect(speechErrorCode('error_speech_timeout'), 'no_speech');
      expect(speechErrorCode('error_permission'), 'permission');
      expect(speechErrorCode('error_network'), 'needs_network');
      expect(speechErrorCode('error_recognizer_busy'), 'busy');
      expect(speechErrorCode('something else'), 'error');
    });
  });

  group('prepare on Android', () {
    test(
      'no on-device recogniser means no voice, never a cloud fallback',
      () async {
        final s = OnDeviceSpeechService(
          isAndroid: true,
          androidOnDevice: () async => false,
        );
        expect(await s.prepare(), SpeechStatus.noOfflineSupport);
      },
    );
  });
}
