import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../model/model_diagnostics.dart';
import '../transactions/providers.dart' show engineFactoryProvider;
import 'speech_service.dart';
import 'voice_refiner.dart';

/// The speech recogniser. Tests override this with a fake.
final speechServiceProvider = Provider<SpeechService>(
  (_) => OnDeviceSpeechService(),
);

/// Adds merchant and category with the downloaded model when there is one.
final voiceRefinerProvider = Provider<VoiceRefiner>(
  (ref) => VoiceRefiner(
    ref.watch(engineFactoryProvider),
    log: ModelDiagnostics().note,
  ),
);
