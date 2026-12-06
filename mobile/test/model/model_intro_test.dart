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
import 'package:paisa_vault/features/lock/lock_controller.dart';
import 'package:paisa_vault/features/model/model_downloader.dart';
import 'package:paisa_vault/features/model/model_intro_screen.dart';
import 'package:paisa_vault/features/model/model_locator.dart';
import 'package:paisa_vault/features/model/model_manifest.dart';
import 'package:paisa_vault/features/model/model_status.dart';
import 'package:paisa_vault/features/settings/settings_screen.dart';
import 'package:paisa_vault/features/sms/sms_runner.dart';
import 'package:paisa_vault/features/transactions/providers.dart';
import 'package:paisa_vault/features/transactions/transactions_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

// A manifest with a download address, so the first-run offer is on. Invented values.
const _manifest = ModelManifest(
  id: 'test',
  fileName: 'test.gguf',
  licence: 'x',
  source: 'x',
  sha256: 'abc',
  sizeBytes: 1000 * 1024 * 1024,
  downloadUrl: 'https://github.com/example/repo/releases/download/t/model.gguf',
);

class _Locator implements ModelLocator {
  String? path;
  @override
  Future<String?> find(ModelManifest manifest) async => path;
}

/// Stands in for the real download: reports progress, then waits for the test to finish or fail it.
class _FakeDownloader extends ModelDownloader {
  // Created on first use, inside the test's own clock zone.
  late final gate = Completer<void>();
  DownloadFailure? failWith;
  int starts = 0;

  @override
  Future<int> partialBytes(ModelManifest m) async => 0;

  @override
  Future<File> download(
    ModelManifest m, {
    void Function(int done, int total)? onProgress,
  }) async {
    starts++;
    onProgress?.call(m.sizeBytes! ~/ 2, m.sizeBytes!);
    await gate.future;
    if (failWith != null) throw DownloadException(failWith!);
    onProgress?.call(m.sizeBytes!, m.sizeBytes!);
    return File('unused');
  }

  @override
  Future<void> deleteInstalled(ModelManifest m) async {}
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late FakeClock clock;
  late _Locator locator;
  late _FakeDownloader downloader;
  late MemorySecretStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pv_intro');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    clock = FakeClock(DateTime(2026, 12, 5, 12));
    locator = _Locator();
    downloader = _FakeDownloader();
    store = MemorySecretStore();
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  ProviderContainer container({bool manualOnly = false}) => ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWith((ref) async => db),
      secretStoreProvider.overrideWithValue(store),
      clockProvider.overrideWithValue(clock),
      smsSourceProvider.overrideWithValue(FakeSmsSource(granted: true)),
      needsShortcutGuideProvider.overrideWithValue(false),
      manualOnlyProvider.overrideWithValue(manualOnly),
      modelManifestProvider.overrideWithValue(_manifest),
      modelLocatorProvider.overrideWithValue(locator),
      modelDownloaderProvider.overrideWithValue(downloader),
    ],
  );

  Future<ProviderContainer> pumpRunner(
    WidgetTester t, {
    bool manualOnly = false,
  }) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = container(manualOnly: manualOnly);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: SmsRunner(child: Text('HOME'))),
      ),
    );
    await t.pumpAndSettle();
    return c;
  }

  group('first-run offer', () {
    testWidgets('explains the model before offering the download', (t) async {
      final c = await pumpRunner(t);
      expect(find.byType(ModelIntroScreen), findsOneWidget);
      expect(find.text('Why a small AI model?'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      expect(find.textContaining('Download now'), findsNothing);
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(find.text('It stays on your phone'), findsOneWidget);
      expect(find.textContaining('never sent anywhere'), findsOneWidget);
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(find.text('What to expect'), findsOneWidget);
      expect(find.textContaining('1.4 GB'), findsWidgets);
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(find.text('You can also do this later'), findsOneWidget);
      expect(find.textContaining('Download now'), findsOneWidget);
      expect(
        downloader.starts,
        0,
        reason: 'nothing downloads before the user asks',
      );
      c.dispose();
    });

    testWidgets('Not now goes to the app and is remembered', (t) async {
      final c = await pumpRunner(t);
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(store.map['pv_model_intro_seen'], 'true');
      expect(downloader.starts, 0);
      c.dispose();
    });

    testWidgets('a phone that already has the model skips it', (t) async {
      locator.path = '/models/test.gguf';
      final c = await pumpRunner(t);
      expect(find.text('HOME'), findsOneWidget);
      c.dispose();
    });

    testWidgets('an iPad (manual entry only) never sees it', (t) async {
      final c = await pumpRunner(t, manualOnly: true);
      expect(find.text('HOME'), findsOneWidget);
      c.dispose();
    });

    testWidgets('a manifest with no download address offers nothing', (
      t,
    ) async {
      t.view.physicalSize = const Size(800, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          secretStoreProvider.overrideWithValue(store),
          clockProvider.overrideWithValue(clock),
          smsSourceProvider.overrideWithValue(FakeSmsSource(granted: true)),
          needsShortcutGuideProvider.overrideWithValue(false),
          modelManifestProvider.overrideWithValue(
            const ModelManifest(
              id: 'a',
              fileName: 'a.gguf',
              licence: 'x',
              source: 'x',
            ),
          ),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: SmsRunner(child: Text('HOME'))),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      c.dispose();
    });
  });

  group('download', () {
    Future<void> toDownload(WidgetTester t) async {
      for (var i = 0; i < 3; i++) {
        await t.tap(find.text('Next'));
        await t.pumpAndSettle();
      }
      await t.tap(find.textContaining('Download now'));
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('shows progress, then Continue once installed', (t) async {
      final c = await pumpRunner(t);
      await toDownload(t);
      expect(find.text('Downloading the model'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.textContaining('500 of 1000 MB'), findsOneWidget);
      downloader.gate.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Model installed'), findsOneWidget);
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      expect(store.map['pv_model_intro_seen'], 'true');
      c.dispose();
    });

    testWidgets('the app does not lock on idle while it downloads', (t) async {
      final c = await pumpRunner(t);
      final lock = c.read(lockControllerProvider.notifier);
      expect(lock.idleLockHeld, false);
      await toDownload(t);
      expect(lock.idleLockHeld, true);
      downloader.gate.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(lock.idleLockHeld, false);
      c.dispose();
    });

    testWidgets('a failed or cancelled download also ends the pause', (
      t,
    ) async {
      downloader.failWith = DownloadFailure.network;
      final c = await pumpRunner(t);
      final lock = c.read(lockControllerProvider.notifier);
      await toDownload(t);
      expect(lock.idleLockHeld, true);
      downloader.gate.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(lock.idleLockHeld, false);
      c.dispose();
    });

    testWidgets('a failure says why and offers Try again', (t) async {
      downloader.failWith = DownloadFailure.noSpace;
      final c = await pumpRunner(t);
      await toDownload(t);
      downloader.gate.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Download stopped'), findsOneWidget);
      expect(find.textContaining('Not enough free space'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);
      c.dispose();
    });
  });

  group('after Not now', () {
    Future<ProviderContainer> pumpScreen(
      WidgetTester t,
      Widget home, {
      bool manualOnly = false,
    }) async {
      final c = container(manualOnly: manualOnly);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(home: home),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      return c;
    }

    Future<void> finish(WidgetTester t, ProviderContainer c) async {
      await t.pumpWidget(const SizedBox());
      c.dispose();
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('the list offers the download', (t) async {
      final c = await pumpScreen(t, const TransactionsScreen());
      expect(
        find.textContaining('Download the on-device model'),
        findsOneWidget,
      );
      await finish(t, c);
    });

    testWidgets('no banner once installed, and none on an iPad', (t) async {
      locator.path = '/models/test.gguf';
      var c = await pumpScreen(t, const TransactionsScreen());
      expect(find.textContaining('on-device model'), findsNothing);
      await finish(t, c);
      locator.path = null;
      c = await pumpScreen(t, const TransactionsScreen(), manualOnly: true);
      expect(find.textContaining('on-device model'), findsNothing);
      await finish(t, c);
    });

    testWidgets('Settings shows the status and the model screen downloads', (
      t,
    ) async {
      final c = await pumpScreen(t, const SettingsScreen());
      expect(find.text('On-device model'), findsOneWidget);
      expect(find.textContaining('Not installed'), findsOneWidget);
      await t.tap(find.text('Manage the model'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Download (about 1.4 GB)'));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Downloading the model'), findsOneWidget);
      downloader.gate.complete();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Installed'), findsOneWidget);
      expect(find.text('Delete the model'), findsOneWidget);
      await finish(t, c);
    });
  });
}
