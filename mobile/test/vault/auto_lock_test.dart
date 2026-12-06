import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/lock_controller.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/vault/providers.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/main.dart';
import 'package:paisa_vault/testing/fakes.dart';
import 'package:paisa_vault/features/model/model_manifest.dart';
import 'package:paisa_vault/features/model/model_status.dart';

/// First-run tests are about other screens: leave the model download offer out of them.
const noModelDownload = ModelManifest(
  id: 'test',
  fileName: 'test.gguf',
  licence: 'x',
  source: 'x',
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('audit log', () {
    late Directory dir;
    late FakeClock clock;
    late VaultSession vault;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('pv_audit');
      final secrets = MemorySecretStore();
      clock = FakeClock(DateTime(2026, 11, 29, 10));
      final pin = PinService(secrets, clock, iterations: 1000);
      await pin.setPin('2468');
      vault = VaultSession(
        file: File('${dir.path}/vault.db'),
        keys: VaultKeyService(secrets, iterations: 1000),
        pin: pin,
        biometrics: FakeBiometrics(),
        clock: clock,
      );
    });
    tearDown(() async {
      await vault.lock();
      dir.deleteSync(recursive: true);
    });

    test(
      'openings are listed newest first and failed tries are not openings',
      () async {
        await vault.openWithPin('0000'); // wrong
        expect(vault.isOpen, isFalse);
        await vault.openWithPin('2468', offerBiometrics: true);
        clock.current = clock.current.add(const Duration(hours: 1));
        await vault.lock();
        await vault.openWithBiometrics();
        final list = await vault.openings();
        expect(list.map((a) => a.method), ['biometric', 'pin']);
        expect(list.first.openedAt.isAfter(list.last.openedAt), isTrue);
      },
    );

    test(
      'only the latest ${VaultSession.auditKeep} openings are kept',
      () async {
        await vault.openWithPin('2468');
        for (var i = 0; i < VaultSession.auditKeep + 20; i++) {
          await vault.openWithPin('2468'); // each call reopens and logs
        }
        final all = await vault.openings(limit: 1000);
        expect(all, hasLength(VaultSession.auditKeep));
        // The newest row is still the last opening.
        expect(all.first.id, greaterThan(VaultSession.auditKeep));
      },
    );
  });

  group('auto-lock closes the vault and clears the key', () {
    late MemorySecretStore store;
    late FakeClock clock;
    late Directory dir;
    late VaultSession vault;
    late ProviderContainer container;

    Future<void> enter(WidgetTester t, String pin) async {
      for (final d in pin.split('')) {
        await t.tap(find.text(d));
        await t.pump();
      }
      await t.pumpAndSettle();
    }

    Future<void> startOpen(WidgetTester t) async {
      dir = Directory.systemTemp.createTempSync('pv_autolock');
      store = MemorySecretStore();
      clock = FakeClock(DateTime(2026, 11, 29, 10));
      final pin = PinService(store, clock, iterations: 1000);
      await t.runAsync(() => pin.setPin('2468'));
      vault = VaultSession(
        file: File('${dir.path}/vault.db'),
        keys: VaultKeyService(store, iterations: 1000),
        pin: pin,
        biometrics: FakeBiometrics(),
        clock: clock,
      );
      container = ProviderContainer(
        overrides: [
          modelManifestProvider.overrideWithValue(noModelDownload),
          secretStoreProvider.overrideWithValue(store),
          biometricsProvider.overrideWithValue(
            FakeBiometrics(available: false),
          ),
          clockProvider.overrideWithValue(clock),
          smsSourceProvider.overrideWithValue(FakeSmsSource()),
          pinServiceProvider.overrideWithValue(pin),
          vaultSessionProvider.overrideWith((ref) async => vault),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const PaisaVaultApp(
            home: Scaffold(body: Center(child: Text('Home'))),
          ),
        ),
      );
      await t.pumpAndSettle();
      await enter(t, '2468'); // unlock the app
      expect(find.text('Home'), findsOneWidget);
      await t.runAsync(() => vault.openWithPin('2468'));
      expect(vault.isOpen, isTrue);
    }

    Future<void> finish(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      container.dispose();
      await t.runAsync(() async {
        await vault.lock();
        dir.deleteSync(recursive: true);
      });
    }

    testWidgets(
      'idle time runs out: the app locks, the vault closes, the key is gone',
      (t) async {
        await startOpen(t);
        await t.tap(find.text('Home')); // activity, starts the idle timer
        await t.pump(const Duration(seconds: 30));
        expect(vault.isOpen, isTrue); // still inside the 1 minute default
        await t.pump(const Duration(minutes: 2));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await t.pump();
        expect(find.text('Home'), findsNothing); // the lock screen is up
        expect(vault.isOpen, isFalse);
        expect(() => vault.db, throwsStateError);
        expect(() => vault.key, throwsStateError);
        await finish(t);
      },
    );

    testWidgets('leaving the app closes the vault at once', (t) async {
      await startOpen(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      expect(vault.isOpen, isFalse);
      expect(() => vault.key, throwsStateError);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await finish(t);
    });
  });
}
