import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/transactions/add_cash_screen.dart';
import 'package:paisa_vault/features/voice/providers.dart';
import 'package:paisa_vault/features/voice/speech_service.dart';
import 'package:paisa_vault/features/voice/voice_entry_screen.dart';
import 'package:paisa_vault/features/voice/voice_refiner.dart';
import 'package:paisa_vault/testing/fakes.dart';

import 'voice_refiner_test.dart' show FakeEngine;

/// A recogniser that says what the test tells it to. No microphone involved.
class FakeSpeech implements SpeechService {
  FakeSpeech(this.status);
  final SpeechStatus status;
  StreamController<SpeechEvent>? controller;
  int prepared = 0;
  int cancelled = 0;

  @override
  Future<SpeechStatus> prepare() async {
    prepared++;
    return status;
  }

  @override
  Stream<SpeechEvent> listen() {
    controller = StreamController<SpeechEvent>();
    return controller!.stream;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async => cancelled++;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late MemorySecretStore store;
  ProviderContainer? container;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('pv_voice');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    store = MemorySecretStore();
  });

  Future<void> pump(
    WidgetTester t,
    FakeSpeech speech, {
    bool seen = true,
    VoiceRefiner? refiner,
  }) async {
    if (seen) {
      await t.runAsync(() => store.write('pv_voice_intro_seen', 'true'));
    }
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        secretStoreProvider.overrideWithValue(store),
        clockProvider.overrideWithValue(FakeClock(DateTime(2026, 12, 9, 15))),
        speechServiceProvider.overrideWithValue(speech),
        voiceRefinerProvider.overrideWithValue(refiner ?? VoiceRefiner(null)),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container!,
        child: const MaterialApp(
          home: VoiceEntryScreen(sentenceGap: Duration(milliseconds: 150)),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  // A stream event reaches the screen on a later microtask, so let it run before drawing.
  Future<void> heard(WidgetTester t) async {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    container?.dispose();
    container = null;
    for (var i = 0; i < 3; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('the first time, the explanation comes before the microphone', (
    t,
  ) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await pump(t, s, seen: false);
    await settle(t);
    expect(find.text('Add by voice'), findsOneWidget);
    expect(find.textContaining('on this phone only'), findsOneWidget);
    expect(
      s.prepared,
      0,
      reason: 'no microphone request before the explanation',
    );
    await t.tap(find.text('Continue'));
    await settle(t);
    expect(s.prepared, 1);
    expect(find.textContaining('Listening'), findsOneWidget);
    expect(await store.read('pv_voice_intro_seen'), 'true');
    await finish(t);
  });

  testWidgets(
    'Not now on the explanation leaves without asking for the microphone',
    (t) async {
      final s = FakeSpeech(SpeechStatus.ready);
      await pump(t, s, seen: false);
      await settle(t);
      await t.tap(find.text('Not now'));
      await settle(t);
      expect(s.prepared, 0);
      await finish(t);
    },
  );

  testWidgets(
    'speaking fills the Add form, marked as heard, and Save stores it',
    (t) async {
      // A tall screen, so the whole lazy list is built.
      t.view.physicalSize = const Size(800, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = FakeSpeech(SpeechStatus.ready);
      await pump(t, s);
      await settle(t);
      expect(find.textContaining('Listening'), findsOneWidget);
      s.controller!.add(const SpeechEvent('spent four fifty'));
      await heard(t);
      expect(find.text('"spent four fifty"'), findsOneWidget);
      s.controller!.add(
        const SpeechEvent(
          'spent four fifty on groceries at Reliance yesterday',
          isFinal: true,
        ),
      );
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      expect(
        find.textContaining('Filled in from what you said'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'You said: "spent four fifty on groceries at Reliance yesterday"',
        ),
        findsOneWidget,
      );
      expect(find.text('450'), findsOneWidget);
      expect(find.text('Reliance'), findsOneWidget);
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.textContaining('8 Dec 2026'), findsOneWidget);
      expect(find.textContaining('Heard from your voice'), findsWidgets);

      // Nothing was saved yet.
      var rows = await t.runAsync(() => db.select(db.transactions).get());
      expect(rows, isEmpty);

      // Touching a field removes its "heard" mark.
      await t.enterText(find.byType(TextField).at(0), '460');
      await t.pump();
      await t.tap(find.text('Save'));
      await settle(t);
      rows = await t.runAsync(() => db.select(db.transactions).get());
      expect(rows, hasLength(1));
      expect(rows!.single.amountPaise, 46000);
      expect(rows.single.merchant, 'Reliance');
      expect(rows.single.categoryName, 'Groceries');
      expect(rows.single.occurredAt, DateTime(2026, 12, 8, 12));
      await finish(t);
    },
  );

  testWidgets(
    'a pause mid-sentence does not start processing; it keeps listening',
    (t) async {
      final s = FakeSpeech(SpeechStatus.ready);
      await pump(t, s);
      await settle(t);
      // The recogniser ends its turn at a breath, after only the first half.
      s.controller!.add(const SpeechEvent('spent four fifty', isFinal: true));
      await heard(t);
      expect(find.byType(AddCashScreen), findsNothing);
      expect(find.textContaining('Listening'), findsOneWidget);
      // The user carries on in a new turn, before the gap has passed.
      s.controller!.add(const SpeechEvent('on groceries', isFinal: true));
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      expect(find.textContaining('450'), findsWidgets);
      await finish(t);
    },
  );

  testWidgets('words heard, then the recogniser errors: the form still opens', (
    t,
  ) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await pump(t, s);
    await settle(t);
    s.controller!.add(const SpeechEvent('spent 450 on groceries'));
    await heard(t);
    s.controller!.add(const SpeechEvent('', error: 'no_speech'));
    await settle(t);
    expect(find.byType(AddCashScreen), findsOneWidget);
    expect(find.textContaining('450'), findsWidgets);
    await finish(t);
  });

  testWidgets(
    'words heard but no final result ever comes: it finishes anyway',
    (t) async {
      final s = FakeSpeech(SpeechStatus.ready);
      await pump(t, s);
      await settle(t);
      s.controller!.add(const SpeechEvent('spent 450 on groceries'));
      await heard(t);
      await t.pump(const Duration(seconds: 4));
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      await finish(t);
    },
  );

  testWidgets('the form opened by voice can be left without saving', (t) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await t.runAsync(() => store.write('pv_voice_intro_seen', 'true'));
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        secretStoreProvider.overrideWithValue(store),
        clockProvider.overrideWithValue(FakeClock(DateTime(2026, 12, 9, 15))),
        speechServiceProvider.overrideWithValue(s),
        voiceRefinerProvider.overrideWithValue(VoiceRefiner(null)),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container!,
        child: MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(c).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const VoiceEntryScreen(
                      sentenceGap: Duration(milliseconds: 150),
                    ),
                  ),
                ),
                child: const Text('open voice'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open voice'));
    await t.pumpAndSettle();
    await settle(t);
    s.controller!.add(
      const SpeechEvent('spent 450 on groceries', isFinal: true),
    );
    await settle(t);
    await t.pumpAndSettle();
    expect(find.byType(AddCashScreen), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byType(AddCashScreen), findsNothing);
    expect(find.text('open voice'), findsOneWidget);
    await finish(t);
  });

  testWidgets('a sentence with no amount still opens the form and says so', (
    t,
  ) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await pump(t, s);
    await settle(t);
    s.controller!.add(
      const SpeechEvent('some tea at the corner shop', isFinal: true),
    );
    await settle(t);
    expect(find.byType(AddCashScreen), findsOneWidget);
    expect(find.textContaining('No amount was heard'), findsOneWidget);
    await finish(t);
  });

  testWidgets(
    'the model names a merchant the rules missed, and the form shows it',
    (t) async {
      final s = FakeSpeech(SpeechStatus.ready);
      final engine = FakeEngine('{"merchant": "Raju", "category": "Food"}');
      await pump(t, s, refiner: VoiceRefiner(() async => engine));
      await settle(t);
      s.controller!.add(
        const SpeechEvent('paid Raju 500 for lunch', isFinal: true),
      );
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      expect(find.text('Raju'), findsOneWidget);
      expect(find.text('500'), findsOneWidget);
      expect(engine.disposed, isTrue);
      await finish(t);
    },
  );

  testWidgets(
    'the form opens at once even when the model is slow, and says it is still looking',
    (t) async {
      final s = FakeSpeech(SpeechStatus.ready);
      final engine = FakeEngine('', hang: true);
      await pump(
        t,
        s,
        refiner: VoiceRefiner(
          () async => engine,
          timeout: const Duration(seconds: 2),
        ),
      );
      await settle(t);
      s.controller!.add(const SpeechEvent('paid 500 to Ramesh', isFinal: true));
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      expect(find.textContaining('Looking for the merchant'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(find.textContaining('Looking for the merchant'), findsNothing);
      await finish(t);
    },
  );

  testWidgets(
    'no offline recogniser: a clear message, never a cloud fallback',
    (t) async {
      final s = FakeSpeech(SpeechStatus.noOfflineSupport);
      await pump(t, s);
      await settle(t);
      expect(find.textContaining('without the internet'), findsOneWidget);
      expect(s.controller, isNull, reason: 'listening was never started');
      await t.tap(find.text('Add by hand'));
      await settle(t);
      expect(find.byType(AddCashScreen), findsOneWidget);
      expect(find.textContaining('Filled in from what you said'), findsNothing);
      await finish(t);
    },
  );

  testWidgets('microphone refused', (t) async {
    final s = FakeSpeech(SpeechStatus.micDenied);
    await pump(t, s);
    await settle(t);
    expect(find.textContaining('microphone is turned off'), findsOneWidget);
    await finish(t);
  });

  testWidgets('nothing heard offers another try', (t) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await pump(t, s);
    await settle(t);
    s.controller!.add(const SpeechEvent('', error: 'no_speech'));
    await heard(t);
    expect(find.textContaining('did not hear anything'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Start listening'));
    await t.pump();
    expect(find.textContaining('Listening'), findsOneWidget);
    await finish(t);
  });

  testWidgets('leaving the screen releases the recogniser', (t) async {
    final s = FakeSpeech(SpeechStatus.ready);
    await pump(t, s);
    await settle(t);
    await t.pumpWidget(const SizedBox());
    expect(s.cancelled, greaterThan(0));
    container?.dispose();
    container = null;
    await t.pump(const Duration(seconds: 1));
  });
}
