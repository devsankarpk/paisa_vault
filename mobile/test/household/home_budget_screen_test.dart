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
import 'package:paisa_vault/features/household/home_budget_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('shows your share and your partner\'s of a household category', (
    t,
  ) async {
    final dir = Directory.systemTemp.createTempSync('pv_hb_ui');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    final clock = FakeClock(DateTime(2026, 11, 28, 10));
    await t.runAsync(() async {
      final peer = (await PeerRepository(
        db,
        clock,
      ).add('Ravi phone', List<int>.generate(32, (i) => i)))!;
      final sync = HouseholdSync(db, clock);
      await sync.setShareCategories({'Groceries'});
      await sync.apply(
        peer.id,
        items: [
          {
            'id': 1,
            'v': 'a',
            'f': {
              'amount': 50000,
              'dir': 'debit',
              'at': DateTime(2026, 11, 20).millisecondsSinceEpoch,
              'fp': 'x1',
              'cat': 'Groceries',
            },
          },
        ],
        gone: [],
      );
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              amountPaise: 30000,
              direction: Direction.debit,
              categoryName: const Value('Groceries'),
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
        child: const MaterialApp(home: HomeBudgetScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.textContaining('You ₹300.00'), findsOneWidget);
    expect(find.textContaining('Partner ₹500.00'), findsOneWidget);
    expect(find.textContaining('₹800.00 this month'), findsOneWidget);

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
  });
}
