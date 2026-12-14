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
import 'package:paisa_vault/features/reports/report_detail_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('tapping Earning, Spend and a category shows its transactions', (
    t,
  ) async {
    final dir = Directory.systemTemp.createTempSync('pv_dash_ui');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    final clock = FakeClock(DateTime(2026, 11, 21, 12));
    var n = 0;
    Future<void> add(
      int rs,
      Direction d,
      DateTime at, {
      String? merchant,
      String? category,
    }) => db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            amountPaise: rs * 100,
            direction: d,
            merchant: Value(merchant),
            categoryName: Value(category),
            fingerprint: 'f${n++}',
            occurredAt: at,
            createdAt: at,
          ),
        );
    await t.runAsync(() async {
      await add(
        1000,
        Direction.credit,
        DateTime(2026, 11, 2),
        category: 'Income',
      );
      await add(
        300,
        Direction.debit,
        DateTime(2026, 11, 3),
        merchant: 'Swiggy',
        category: 'Food',
      );
      await add(
        120,
        Direction.debit,
        DateTime(2026, 11, 4),
        merchant: 'Zomato',
        category: 'Food',
      );
    });
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        clockProvider.overrideWithValue(clock),
      ],
    );
    Future<void> work() async {
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Finder inDetail(String text) => find.descendant(
      of: find.byType(ReportDetailScreen),
      matching: find.text(text),
    );

    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    await work();

    await t.tap(find.text('Earning'));
    await work();
    expect(find.text('1 transaction, total ₹1,000.00'), findsOneWidget);
    await t.pageBack();
    await work();
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.widgetWithText(InkWell, 'Spend')); // not the donut's label
    await work();
    expect(find.text('2 transactions, total ₹420.00'), findsOneWidget);
    expect(inDetail('Swiggy'), findsOneWidget);
    expect(inDetail('Zomato'), findsOneWidget);
    await t.pageBack();
    await work();
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.text('Food'));
    await work();
    expect(find.text('2 transactions, total ₹420.00'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    container.dispose();
    await work();
    await t.runAsync(
      () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
    );
    dir.deleteSync(recursive: true);
  });
}
