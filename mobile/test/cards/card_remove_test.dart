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
import 'package:paisa_vault/features/cards/card_detail_screen.dart';
import 'package:paisa_vault/features/cards/card_repository.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/lock_controller.dart'
    show pinServiceProvider;
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/vault/card_secret_store.dart';
import 'package:paisa_vault/features/vault/providers.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets(
    'removing a card asks for the PIN and deletes its saved secrets',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('pv_cardremove');
      final db = AppDatabase(
        openEncrypted(File('${dir.path}/main.db'), randomKey()),
      );
      final secrets = MemorySecretStore();
      final clock = FakeClock(DateTime(2026, 11, 29, 10));
      final pin = PinService(secrets, clock, iterations: 1000);
      await t.runAsync(() => pin.setPin('2468'));
      final vault = VaultSession(
        file: File('${dir.path}/vault.db'),
        keys: VaultKeyService(secrets, iterations: 1000),
        pin: pin,
        biometrics: FakeBiometrics(),
        clock: clock,
      );
      final store = CardSecretStore(vault, clock);
      final added = await t.runAsync(
        () => CardRepository(db, clock).add(
          bankCode: 'HDFC',
          type: CardType.debit,
          network: CardNetwork.visa,
          last4: '1111',
        ),
      );
      final id = added!.id!;
      await t.runAsync(() async {
        await vault.openWithPin('2468');
        await store.saveNumber(id, '4111111111111111');
        await store.savePin(id, '4821');
        await vault.lock();
      });
      t.view.physicalSize = const Size(800, 1800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          vaultKeyServiceProvider.overrideWithValue(
            VaultKeyService(secrets, iterations: 1000),
          ),
          vaultSessionProvider.overrideWith((ref) async => vault),
          pinServiceProvider.overrideWithValue(pin),
          clockProvider.overrideWithValue(clock),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: CardDetailScreen(cardId: id)),
        ),
      );
      Future<void> work() async {
        for (var i = 0; i < 4; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await work();
      await t.ensureVisible(find.text('Remove card'));
      await t.tap(find.text('Remove card'));
      await work();
      await t.tap(find.text('Remove'));
      await work();
      expect(find.text('Enter your PIN'), findsOneWidget);
      for (final d in '2468'.split('')) {
        await t.tap(find.text(d).last);
      }
      await work();
      await work();

      expect(await t.runAsync(() => db.select(db.cards).get()), isEmpty);
      expect(vault.isOpen, isFalse);
      await t.runAsync(() async {
        await vault.openWithPin('2468');
        expect(await store.readNumber(id), isNull);
        expect(await store.readPin(id), isNull);
        await vault.lock();
      });

      await t.pumpWidget(const SizedBox());
      container.dispose();
      await work();
      await t.runAsync(() => vault.lock().timeout(const Duration(seconds: 5)));
      await t.runAsync(
        () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
      );
      dir.deleteSync(recursive: true);
    },
  );
}
