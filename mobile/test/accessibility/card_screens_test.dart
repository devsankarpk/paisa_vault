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
import 'package:paisa_vault/features/cards/bill_setup_screen.dart';
import 'package:paisa_vault/features/cards/card_detail_screen.dart';
import 'package:paisa_vault/features/cards/card_repository.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/lock_controller.dart'
    show pinServiceProvider;
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/vault/providers.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// The card screens (list entry is covered in guidelines_test): the details screen in its
/// locked state, and the credit card bill reminder setup.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  for (final name in ['Card details (locked)', 'Bill reminder setup']) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('$name at text size ${scale}x', (t) async {
        final dir = Directory.systemTemp.createTempSync('pv_a11y_card');
        final db = AppDatabase(
          openEncrypted(File('${dir.path}/main.db'), randomKey()),
        );
        final secrets = MemorySecretStore();
        final clock = FakeClock(DateTime(2026, 11, 29, 10));
        final pin = PinService(secrets, clock, iterations: 1000);
        final vault = VaultSession(
          file: File('${dir.path}/vault.db'),
          keys: VaultKeyService(secrets, iterations: 1000),
          pin: pin,
          biometrics: FakeBiometrics(),
          clock: clock,
        );
        final added = await t.runAsync(
          () => CardRepository(db, clock).add(
            bankCode: 'HDFC',
            type: CardType.credit,
            network: CardNetwork.visa,
            last4: '1111',
          ),
        );
        final id = added!.id!;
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
              home: name.startsWith('Card')
                  ? CardDetailScreen(cardId: id)
                  : BillSetupScreen(cardId: id),
            ),
          ),
        );
        for (var i = 0; i < 5; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await t.pump(const Duration(milliseconds: 100));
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
        await t.runAsync(() => vault.lock());
        await t.runAsync(
          () =>
              db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
        );
        dir.deleteSync(recursive: true);
      });
    }
  }
}
