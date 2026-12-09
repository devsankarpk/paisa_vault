import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/features/household/shared_screen.dart';
import 'package:paisa_vault/features/transactions/transactions_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets(
    'shows what the partner shared, with who paid, and nothing hidden as a duplicate',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('pv_shared_ui');
      final db = AppDatabase(
        openEncrypted(File('${dir.path}/m.db'), randomKey()),
      );
      final clock = FakeClock(DateTime(2026, 12, 1, 10));
      await t.runAsync(() async {
        final peer = (await PeerRepository(
          db,
          clock,
        ).add('Ravi phone', List<int>.generate(32, (i) => i)))!;
        await HouseholdSync(db, clock).apply(
          peer.id,
          items: [
            {
              'id': 1,
              'v': 'a',
              'f': {
                'amount': 43700,
                'dir': 'debit',
                'at': DateTime(2026, 11, 20).millisecondsSinceEpoch,
                'fp': 'x1',
                'merchant': 'Zorbaz Cafe',
                'cat': 'Food',
              },
            },
            {
              'id': 2,
              'v': 'b',
              'f': {
                'amount': 9900,
                'dir': 'debit',
                'at': DateTime(2026, 11, 21).millisecondsSinceEpoch,
                'fp': 'x2',
                'merchant': 'Same as mine',
                'bank': 'HDFC',
                'last4': '1234',
                'ref': 'UPI777',
              },
            },
          ],
          gone: [],
        );
        // the second one is a payment this phone already has (same SMS on both phones)
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                amountPaise: 9900,
                direction: Direction.debit,
                bankCode: const Value('HDFC'),
                last4: const Value('1234'),
                reference: const Value('UPI777'),
                fingerprint: 'mine',
                occurredAt: DateTime(2026, 11, 21),
                createdAt: DateTime(2026, 11, 21),
              ),
            );
      });
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          clockProvider.overrideWithValue(clock),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SharedScreen()),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Zorbaz Cafe'), findsOneWidget);
      expect(find.textContaining('Ravi phone · Food'), findsOneWidget);
      expect(find.text('-₹437.00'), findsOneWidget);
      expect(
        find.text('Same as mine'),
        findsNothing,
      ); // shown once: the duplicate is hidden

      await t.pumpWidget(const SizedBox());
      container.dispose();
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.runAsync(
        () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
      );
      dir.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'the partner\'s shared transaction shows in the main list, marked, in date order',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('pv_shared_list');
      final db = AppDatabase(
        openEncrypted(File('${dir.path}/m.db'), randomKey()),
      );
      final clock = FakeClock(DateTime(2026, 11, 25, 10));
      await t.runAsync(() async {
        final peer = (await PeerRepository(
          db,
          clock,
        ).add('Ravi phone', List<int>.generate(32, (i) => i)))!;
        await HouseholdSync(db, clock).apply(
          peer.id,
          items: [
            {
              'id': 1,
              'v': 'a',
              'f': {
                'amount': 43700,
                'dir': 'debit',
                'at': DateTime(2026, 11, 22).millisecondsSinceEpoch,
                'fp': 'x1',
                'merchant': 'Zorbaz Cafe',
                'cat': 'Food',
              },
            },
            {
              'id': 2,
              'v': 'b',
              'f': {
                'amount': 5000,
                'dir': 'debit',
                'at': DateTime(2026, 10, 2).millisecondsSinceEpoch,
                'fp': 'x2',
                'merchant': 'Old October shop',
              },
            },
          ],
          gone: [],
        );
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                amountPaise: 12300,
                direction: Direction.debit,
                merchant: const Value('My Own Shop'),
                fingerprint: 'mine',
                occurredAt: DateTime(2026, 11, 20),
                createdAt: DateTime(2026, 11, 20),
              ),
            );
      });
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          clockProvider.overrideWithValue(clock),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TransactionsScreen()),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('My Own Shop'), findsOneWidget);
      expect(find.text('Zorbaz Cafe'), findsOneWidget);
      expect(find.text('Shared by Ravi phone'), findsOneWidget);
      // newer first: the partner's 22 Nov row sits above the own 20 Nov row
      expect(
        t.getTopLeft(find.text('Zorbaz Cafe')).dy,
        lessThan(t.getTopLeft(find.text('My Own Shop')).dy),
      );
      // another month's shared row is not shown in November
      expect(find.text('Old October shop'), findsNothing);
      // tapping a shared row opens the shared list
      await t.tap(find.text('Zorbaz Cafe'));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Shared transactions'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      container.dispose();
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.runAsync(
        () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
      );
      dir.deleteSync(recursive: true);
    },
  );
}
