import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/model/model_downloader.dart';
import 'package:paisa_vault/features/model/model_intro_screen.dart';
import 'package:paisa_vault/features/model/model_status.dart';
import 'package:paisa_vault/features/transactions/add_cash_screen.dart';
import 'package:paisa_vault/features/transactions/edit_transaction_sheet.dart';
import 'package:paisa_vault/features/voice/providers.dart';
import 'package:paisa_vault/features/voice/speech_service.dart';
import 'package:paisa_vault/features/voice/voice_entry_screen.dart';
import 'package:paisa_vault/features/voice/voice_intro_screen.dart';
import 'package:paisa_vault/features/voice/voice_parser.dart';
import 'package:paisa_vault/testing/fakes.dart';

import '../voice/voice_entry_test.dart' show FakeSpeech;

class _FixedStatus extends ModelStatusNotifier {
  _FixedStatus(this.fixed);
  final ModelStatus fixed;

  @override
  ModelStatus build() => fixed;
}

/// Screens that need a step before they are checked: a sheet opened from a button, a form with
/// a bank picked, and the download screen in its busy and failed states.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> check(
    WidgetTester t,
    double scale, {
    required Widget home,
    Future<void> Function()? before,
    List<Override> overrides = const [],
    MemorySecretStore? store,
  }) async {
    final dir = Directory.systemTemp.createTempSync('pv_a11y2');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    await t.runAsync(() async {
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              amountPaise: 43700,
              direction: Direction.debit,
              merchant: const Value('Zorbaz Cafe'),
              categoryName: const Value('Food'),
              bankCode: const Value('HDFC'),
              last4: const Value('1234'),
              fingerprint: 'a11y',
              occurredAt: DateTime(2026, 11, 20, 10),
              createdAt: DateTime(2026, 11, 20, 10),
            ),
          );
    });
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        clockProvider.overrideWithValue(FakeClock(DateTime(2026, 11, 21, 12))),
        secretStoreProvider.overrideWithValue(store ?? MemorySecretStore()),
        ...overrides,
      ],
    );
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 3;
    final handle = t.ensureSemantics();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    await settle();
    if (before != null) {
      await before();
      await settle();
    }
    expect(t.takeException(), isNull);
    if (scale == 1.0) {
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
    }
    handle.dispose();
    await t.pumpWidget(const SizedBox());
    container.dispose();
    for (var i = 0; i < 3; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await t.pump(const Duration(seconds: 1));
    }
    await t.runAsync(
      () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
    );
    dir.deleteSync(recursive: true);
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('Correct transaction sheet at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: Consumer(
                builder: (context, ref, _) => FilledButton(
                  onPressed: () async {
                    final db = await ref.read(appDatabaseProvider.future);
                    final tx = (await db.select(db.transactions).get()).first;
                    if (context.mounted) {
                      // ignore: unawaited_futures
                      showEditTransactionSheet(context, tx);
                    }
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
        before: () async {
          await t.tap(find.text('Open'));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await t.pump(const Duration(milliseconds: 500));
          await t.pump(const Duration(milliseconds: 500));
          expect(find.text('Correct transaction'), findsOneWidget);
          expect(find.text('Bank'), findsOneWidget);
        },
      );
    });

    testWidgets('Add transaction with a bank at text size ${scale}x', (
      t,
    ) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: const AddCashScreen(),
        before: () async {
          await t.tap(find.text('Cash (no bank)'));
          await t.pump(const Duration(milliseconds: 500));
          await t.tap(find.text('HDFC Bank').last);
          await t.pump(const Duration(milliseconds: 500));
          expect(find.text('Through'), findsOneWidget);
        },
      );
    });

    testWidgets('Model download in progress at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: const ModelScreen(),
        overrides: [
          modelStatusProvider.overrideWith(
            () => _FixedStatus(
              const ModelStatus(
                ModelPhase.downloading,
                done: 500000000,
                total: 1359279776,
              ),
            ),
          ),
        ],
      );
    });

    testWidgets('Model download failed at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: const ModelScreen(),
        overrides: [
          modelStatusProvider.overrideWith(
            () => _FixedStatus(
              const ModelStatus(
                ModelPhase.failed,
                failure: DownloadFailure.network,
              ),
            ),
          ),
        ],
      );
    });

    // Voice entry (ADR 0006): the explanation, the listening screen with words on it, the
    // "no offline speech" message, and the Add form after it was filled from speech.
    testWidgets('Add by voice explanation at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: VoiceIntroScreen(onAllow: () {}, onSkip: () {}),
      );
    });

    testWidgets('Add by voice listening at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      final store = MemorySecretStore();
      await store.write('pv_voice_intro_seen', 'true');
      final speech = FakeSpeech(SpeechStatus.ready);
      await check(
        t,
        scale,
        home: const VoiceEntryScreen(),
        store: store,
        overrides: [speechServiceProvider.overrideWithValue(speech)],
        before: () async {
          speech.controller!.add(
            const SpeechEvent('spent four fifty on groceries at Reliance'),
          );
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        },
      );
    });

    testWidgets('Add by voice not available at text size ${scale}x', (t) async {
      addTearDown(t.view.reset);
      final store = MemorySecretStore();
      await store.write('pv_voice_intro_seen', 'true');
      await check(
        t,
        scale,
        home: const VoiceEntryScreen(),
        store: store,
        overrides: [
          speechServiceProvider.overrideWithValue(
            FakeSpeech(SpeechStatus.noOfflineSupport),
          ),
        ],
      );
    });

    testWidgets('Add transaction filled from voice at text size ${scale}x', (
      t,
    ) async {
      addTearDown(t.view.reset);
      await check(
        t,
        scale,
        home: AddCashScreen(
          heard:
              'spent four fifty on groceries at Reliance from HDFC yesterday',
          voice: VoiceDraft(
            amountPaise: 45000,
            direction: Direction.debit,
            merchant: 'Reliance',
            categoryName: 'Groceries',
            date: DateTime(2026, 11, 20),
            bankCode: 'HDFC',
            kind: AccountKind.savings,
          ),
        ),
      );
    });
  }
}
