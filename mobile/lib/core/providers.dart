import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'db/app_database.dart';
import 'db/key_store.dart';
import '../services/card_reader.dart';
import '../services/llm_engine.dart';
import '../services/notifier.dart';
import '../services/sms_source.dart';
import '../services/text_scanner.dart';
import 'clock.dart';
import 'secret_store.dart';

// Real implementations are chosen in main.dart; tests override with fakes.
final clockProvider = Provider<Clock>((_) => const SystemClock());
final smsSourceProvider = Provider<SmsSource>(
  (_) => throw UnimplementedError(),
);
final llmEngineProvider = Provider<LlmEngine>(
  (_) => throw UnimplementedError(),
);
final cardReaderProvider = Provider<CardReader>(
  (_) => throw UnimplementedError(),
);
final textScannerProvider = Provider<TextScanner>(
  (_) => throw UnimplementedError(),
);

/// Camera card scan reads the photo with Apple Vision, so it exists on iPhone and iPad only.
/// Android adds a card by NFC or by typing (ADR 0007).
final cardScanAvailableProvider = Provider<bool>((_) => Platform.isIOS);

final notifierProvider = Provider<AlertNotifier>(
  (_) => const SilentAlertNotifier(),
);

final secretStoreProvider = Provider<SecretStore>(
  (_) => throw UnimplementedError(),
);
final keyStoreProvider = Provider<KeyStore>((_) => SecureKeyStore());

/// The encrypted main.db, opened once and closed with the app.
final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final db = await AppDatabase.open(ref.watch(keyStoreProvider));
  ref.onDispose(db.close);
  return db;
});

/// True on an iPad: its screen is at least 600 points on the short side. An iPad has no SMS, so
/// the app runs there with manual entry only (cash and other transactions typed in by hand).
bool isIPadScreen() {
  if (!Platform.isIOS) return false;
  final views = ui.PlatformDispatcher.instance.views;
  if (views.isEmpty) return false;
  final d = views.first.display;
  final points = d.size / d.devicePixelRatio;
  return points.shortestSide >= 600;
}

/// What a tapped notification asked the app to open (for example 'ask'), or null. The list
/// screen reads it, opens the screen and clears it, so a tap made while the app is locked waits
/// until the user unlocks.
class NotificationTarget extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? target) => state = target;
}

final notificationTargetProvider =
    NotifierProvider<NotificationTarget, String?>(NotificationTarget.new);

/// Manual entry only: no SMS reading and no Shortcuts setup (iPad).
final manualOnlyProvider = Provider<bool>((_) => isIPadScreen());

/// iPhone has no SMS permission; instead the user sets up a Shortcuts automation once.
final needsShortcutGuideProvider = Provider<bool>(
  (ref) => Platform.isIOS && !ref.watch(manualOnlyProvider),
);
