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
import 'package:paisa_vault/features/dashboard/dashboard_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<(AppDatabase, Directory)> makeDb(
    WidgetTester t, {
    required bool paired,
  }) async {
    final dir = Directory.systemTemp.createTempSync('pv_dash_hh');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    final at = DateTime(2026, 11, 3);
    await t.runAsync(() async {
      Future<void> mine(
        int paise,
        String m,
        String c,
        bool shared,
        String fp,
      ) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              amountPaise: paise,
              direction: Direction.debit,
              merchant: Value(m),
              categoryName: Value(c),
              shared: Value(shared),
              fingerprint: fp,
              occurredAt: at,
              createdAt: at,
            ),
          );
      await mine(30000, 'Swiggy', 'Food', true, 'mine');
      await mine(10000, 'Chemist', 'Health', false, 'mine2');
      if (!paired) return;
      await db
          .into(db.householdPeers)
          .insert(
            HouseholdPeersCompanion.insert(
              name: 'Asha',
              publicKey: 'AQID',
              pairedAt: at,
            ),
          );
      await db
          .into(db.householdTransactions)
          .insert(
            HouseholdTransactionsCompanion.insert(
              peerId: 1,
              remoteId: 1,
              amountPaise: 50000,
              direction: Direction.debit,
              merchant: const Value('BigBasket'),
              categoryName: const Value('Food'),
              fingerprint: 'theirs',
              occurredAt: at,
              version: 'v1',
              receivedAt: at,
            ),
          );
    });
    return (db, dir);
  }

  Future<ProviderContainer> open(WidgetTester t, AppDatabase db) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        clockProvider.overrideWithValue(FakeClock(DateTime(2026, 11, 21, 12))),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    return container;
  }

  Switch tester(WidgetTester t) => t.widget<Switch>(find.byType(Switch));

  Future<void> work(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(
    WidgetTester t,
    ProviderContainer c,
    AppDatabase db,
    Directory dir,
  ) async {
    await t.pumpWidget(const SizedBox());
    c.dispose();
    await work(t);
    await t.runAsync(
      () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
    );
    dir.deleteSync(recursive: true);
  }

  testWidgets('the toggle is off, and says how to pair when nobody is paired', (
    t,
  ) async {
    final (db, dir) = await makeDb(t, paired: false);
    final c = await open(t, db);
    await work(t);
    expect(find.text('Include household'), findsOneWidget);
    expect(tester(t).value, isFalse);
    expect(find.textContaining('No partner paired yet'), findsOneWidget);
    await close(t, c, db, dir);
  });

  testWidgets('Include household adds what the partner shared', (t) async {
    final (db, dir) = await makeDb(t, paired: true);
    await t.runAsync(
      () => db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(
              key: 'household_share_categories',
              value: '["Food"]',
            ),
          ),
    );
    final c = await open(t, db);
    await work(t);
    expect(find.text('Include household'), findsOneWidget);
    expect(tester(t).value, isFalse);

    await t.tap(find.byType(Switch));
    await work(t);
    // All my spending (300 + 100) plus Asha's 500.
    await t.tap(find.widgetWithText(InkWell, 'Spend'));
    await work(t);
    expect(find.text('3 transactions, total ₹900.00'), findsOneWidget);
    expect(find.textContaining('Paid by Asha'), findsOneWidget);
    await t.pageBack();
    await work(t);
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.byType(Switch));
    await work(t);
    await t.tap(find.widgetWithText(InkWell, 'Spend'));
    await work(t);
    expect(find.text('2 transactions, total ₹400.00'), findsOneWidget);
    expect(find.textContaining('Paid by'), findsNothing);
    await close(t, c, db, dir);
  });
}
