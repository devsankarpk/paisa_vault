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
import 'package:paisa_vault/features/reports/encrypted_export.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_detail_screen.dart';
import 'package:paisa_vault/features/reports/reports_screen.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory dir;
  late AppDatabase db;
  late ProviderContainer container;

  Future<void> start(WidgetTester t, {required bool withTransfer}) async {
    dir = Directory.systemTemp.createTempSync('pv_reports_ui');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    final clock = FakeClock(DateTime(2026, 11, 21, 12));
    final tx = TransactionRepository(db, clock);
    final a1 = (await t.runAsync(
      () => tx.accountFor('HDFC', '1111', AccountKind.savings),
    ))!;
    final a2 = (await t.runAsync(
      () => tx.accountFor('SBI', '2222', AccountKind.savings),
    ))!;
    var n = 0;
    Future<void> add(
      int rs,
      Direction d,
      int? account,
      DateTime at, {
      String? merchant,
      String? category,
    }) => db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: Value(account),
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
        a1,
        DateTime(2026, 11, 2),
        category: 'Income',
      );
      await add(
        300,
        Direction.debit,
        a1,
        DateTime(2026, 11, 3),
        merchant: 'Swiggy',
        category: 'Food',
      );
      if (withTransfer) {
        await add(5000, Direction.debit, a1, DateTime(2026, 11, 10, 10));
        await add(5000, Direction.credit, a2, DateTime(2026, 11, 10, 10, 1));
      }
    });
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        secretStoreProvider.overrideWithValue(MemorySecretStore()),
        clockProvider.overrideWithValue(clock),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ReportsScreen()),
      ),
    );
  }

  Future<void> work(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    container.dispose();
    await work(t);
    await t.runAsync(
      () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
    );
    dir.deleteSync(recursive: true);
  }

  testWidgets(
    'with an unanswered transfer the report asks first and shows no totals',
    (t) async {
      await start(t, withTransfer: true);
      await work(t);
      expect(
        find.text(
          'These look like transfers between your own accounts. Confirm?',
        ),
        findsOneWidget,
      );
      expect(find.text('Where it went'), findsNothing);
      expect(find.text('Earning'), findsNothing);
      expect(find.text('Top merchants'), findsNothing);
      expect(
        find.byTooltip('Share'),
        findsNothing,
      ); // nothing to share while asking

      await t.tap(find.text('Yes, mine'));
      await work(t);
      // answered: the gate is gone and totals are shown without the transfer
      expect(find.text('Where it went'), findsOneWidget);
      expect(find.text('Top merchants'), findsOneWidget);
      expect(find.text('₹300.00'), findsWidgets);
      expect(
        find.textContaining('₹5,000.00'),
        findsOneWidget,
      ); // the "not counted" note only
      expect(find.textContaining('are not counted'), findsOneWidget);
      expect(find.textContaining('counted as spending'), findsNothing);
      await finish(t);
    },
  );

  testWidgets('skipping shows totals with the transfer counted, and says so', (
    t,
  ) async {
    await start(t, withTransfer: true);
    await work(t);
    await t.tap(find.text('Show the report anyway'));
    await work(t);
    expect(find.text('Where it went'), findsOneWidget);
    expect(
      find.textContaining('1 possible self transfer counted as spending'),
      findsOneWidget,
    );
    expect(find.text('₹5,300.00'), findsWidgets); // 300 + 5000 counted

    // Review brings the question back
    await t.tap(find.text('Review'));
    await work(t);
    expect(find.text('Yes, mine'), findsOneWidget);
    await finish(t);
  });

  testWidgets('with nothing to confirm the report shows straight away', (
    t,
  ) async {
    await start(t, withTransfer: false);
    await work(t);
    expect(find.textContaining('Confirm?'), findsNothing);
    expect(find.text('Where it went'), findsOneWidget);
    expect(find.text('Swiggy'), findsOneWidget);
    expect(find.text('Nov 2026'), findsOneWidget);
    await finish(t);
  });

  testWidgets(
    'a month with no transfers in it is not asked about another month\'s',
    (t) async {
      await start(t, withTransfer: true);
      await work(t);
      await t.tap(find.text('Oct 2026'));
      await work(t);
      expect(find.textContaining('Confirm?'), findsNothing);
      expect(find.text('Nothing recorded in this period.'), findsOneWidget);
      // back to November: the question is asked again
      await t.tap(find.text('Nov 2026'));
      await work(t);
      expect(find.textContaining('Confirm?'), findsOneWidget);
      await finish(t);
    },
  );

  testWidgets('tapping Earning, Spend and a category lists its transactions', (
    t,
  ) async {
    await start(t, withTransfer: false);
    await work(t);
    // The report page stays under the detail page, so look only inside the detail.
    Finder inDetail(String text) => find.descendant(
      of: find.byType(ReportDetailScreen),
      matching: find.text(text),
    );

    await t.tap(find.text('Earning'));
    await work(t);
    expect(find.text('1 transaction, total ₹1,000.00'), findsOneWidget);
    await t.pageBack();
    await work(t);
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.text('Spend'));
    await work(t);
    expect(find.text('1 transaction, total ₹300.00'), findsOneWidget);
    expect(inDetail('Swiggy'), findsOneWidget);
    await t.pageBack();
    await work(t);
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.text('Food'));
    await work(t);
    expect(find.text('1 transaction, total ₹300.00'), findsOneWidget);
    expect(inDetail('Swiggy'), findsOneWidget);
    await finish(t);
  });

  testWidgets('an opened export shows the report read only', (t) async {
    final report = buildReport([
      Transaction(
        id: 1,
        amountPaise: 43700,
        currency: 'INR',
        direction: Direction.debit,
        merchant: 'Zorbaz Cafe',
        categoryName: 'Food',
        status: TransactionStatus.confirmed,
        userCorrected: false,
        fingerprint: 'f',
        occurredAt: DateTime(2026, 11, 5),
        createdAt: DateTime(2026, 11, 5),
        selfTransfer: false,
        shared: false,
      ),
    ], ReportRange.month(DateTime(2026, 11)));
    await t.pumpWidget(
      MaterialApp(
        home: OpenedExportScreen(
          export: OpenedExport(
            report: report,
            csv: '',
            generatedAt: DateTime(2026, 12, 1),
            unconfirmed: 1,
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Encrypted export'), findsOneWidget);
    expect(find.textContaining('Made on 1 Dec 2026'), findsOneWidget);
    expect(find.text('Zorbaz Cafe'), findsOneWidget);
    expect(
      find.byIcon(Icons.chevron_right),
      findsNothing,
      reason: 'a copy has no transactions to open',
    );
    expect(find.text('₹437.00'), findsWidgets);
    expect(
      find.textContaining('1 possible self transfer counted as spending'),
      findsOneWidget,
    );
    expect(find.text('Review'), findsNothing); // a copy cannot be re-asked
  });
}
