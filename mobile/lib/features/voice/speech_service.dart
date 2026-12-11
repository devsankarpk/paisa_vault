import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Can the phone listen for a spoken transaction? Voice never falls back to a cloud recogniser
/// (ADR 0006): when the phone cannot recognise speech on itself, voice is unavailable.
enum SpeechStatus {
  ready,

  /// The user said no to the microphone or speech permission.
  micDenied,

  /// No on-device English recogniser (Android 12 or older, or the offline English pack is missing).
  noOfflineSupport,

  /// No recogniser at all, or something else went wrong.
  unavailable,
}

/// One update while listening. [words] is what has been heard so far, in memory only.
class SpeechEvent {
  const SpeechEvent(this.words, {this.isFinal = false, this.error});
  final String words;
  final bool isFinal;

  /// A short code (never the words) when listening failed, such as `no_speech`.
  final String? error;
}

/// The app's own interface to speech recognition, so the plugin can be replaced later.
abstract class SpeechService {
  /// Asks for the microphone if needed and checks that on-device recognition works.
  Future<SpeechStatus> prepare();

  /// Starts listening. The stream ends after the final words, an error, or [stop] / [cancel].
  Stream<SpeechEvent> listen();

  Future<void> stop();
  Future<void> cancel();
}

/// Picks the English locale to listen for: Indian English first, then US, then any English.
/// Returns null when the phone offers no English at all. Ids look like `en_IN` or `en-IN`.
String? pickEnglishLocale(Iterable<String> ids) {
  final list = ids.toList();
  String norm(String s) => s.replaceAll('-', '_').toLowerCase();
  for (final want in ['en_in', 'en_us', 'en_gb']) {
    for (final id in list) {
      if (norm(id) == want) return id;
    }
  }
  for (final id in list) {
    if (norm(id).startsWith('en_') || norm(id) == 'en') return id;
  }
  return null;
}

/// Maps the plugin's error text to a short code that is safe to keep in diagnostics.
String speechErrorCode(String raw) {
  final r = raw.toLowerCase();
  if (r.contains('no_match') ||
      r.contains('speech_timeout') ||
      r.contains('no speech')) {
    return 'no_speech';
  }
  if (r.contains('permission')) return 'permission';
  if (r.contains('network') || r.contains('server')) return 'needs_network';
  if (r.contains('busy')) return 'busy';
  return 'error';
}

/// Built on the phone's own recogniser, forced to on-device mode. Android is checked through a
/// small native call because the plugin quietly uses the normal (cloud-capable) recogniser when
/// no on-device one exists. iPhone refuses to recognise at all when on-device is required but
/// not supported.
class OnDeviceSpeechService implements SpeechService {
  OnDeviceSpeechService({
    SpeechToText? speech,
    Future<bool> Function()? androidOnDevice,
    bool? isAndroid,
  }) : _speech = speech ?? SpeechToText(),
       _androidOnDevice = androidOnDevice ?? _nativeAndroidOnDevice,
       _isAndroid = isAndroid ?? Platform.isAndroid;

  final SpeechToText _speech;
  final Future<bool> Function() _androidOnDevice;
  final bool _isAndroid;
  String? _locale;
  StreamController<SpeechEvent>? _controller;

  static Future<bool> _nativeAndroidOnDevice() async {
    try {
      return await const MethodChannel('paisa_vault/speech')
              .invokeMethod<bool>('onDeviceAvailable') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<SpeechStatus> prepare() async {
    try {
      if (_isAndroid && !await _androidOnDevice()) {
        return SpeechStatus.noOfflineSupport;
      }
      final ok = await _speech.initialize(
        options: [SpeechConfigOption('android', 'noBluetooth', true)],
        onError: (e) => _controller?.add(
          SpeechEvent('', error: speechErrorCode(e.errorMsg)),
        ),
      );
      if (!ok) {
        return await _speech.hasPermission
            ? SpeechStatus.unavailable
            : SpeechStatus.micDenied;
      }
      final locales = await _speech.locales();
      _locale = pickEnglishLocale(locales.map((l) => l.localeId));
      if (_locale == null) return SpeechStatus.noOfflineSupport;
      return SpeechStatus.ready;
    } on Object {
      return SpeechStatus.unavailable;
    }
  }

  @override
  Stream<SpeechEvent> listen() {
    final controller = StreamController<SpeechEvent>();
    _controller = controller;
    () async {
      try {
        await _speech.listen(
          onResult: (r) {
            if (controller.isClosed) return;
            controller.add(
              SpeechEvent(r.recognizedWords, isFinal: r.finalResult),
            );
            if (r.finalResult) controller.close();
          },
          listenOptions: SpeechListenOptions(
            listenFor: const Duration(seconds: 30),
            pauseFor: const Duration(seconds: 3),
            localeId: _locale,
            onDevice: true,
            partialResults: true,
            cancelOnError: true,
            listenMode: ListenMode.dictation,
          ),
        );
      } on Object {
        if (!controller.isClosed) {
          controller.add(const SpeechEvent('', error: 'error'));
          await controller.close();
        }
      }
    }();
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    await _speech.stop();
  }

  @override
  Future<void> cancel() async {
    await _speech.cancel();
    final c = _controller;
    if (c != null && !c.isClosed) await c.close();
  }
}
