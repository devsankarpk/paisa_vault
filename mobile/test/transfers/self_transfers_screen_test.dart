import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/transfers/self_transfers_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('the screen shows both legs and Yes takes them out of spending', (
    t,
  ) async {
    final dir = Directory.systemTemp.createTempSync('pv_selftx_ui');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    final clock = FakeClock(DateTime(2026, 11, 21, 12));
    final tx = TransactionRepository(db, clock);
    final a1 = (await t.runAsync(
      () => tx.accountFor('HDFC', '1111', AccountKind.savings),
    ))!;
    final a2 = (await t.runAsync(
      () => tx.accountFor('SBI', '2222', AccountKind.savings),
    ))!;
    final at = DateTime(2026, 11, 20, 10);
    Future<void> add(Direction d, int account, DateTime when) => db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: Value(account),
            amountPaise: 500000,
            direction: d,
            fingerprint: 'f${d.name}',
            occurredAt: when,
            createdAt: when,
          ),
        );
    await t.runAsync(() async {
      await add(Direction.debit, a1, at);
      await add(Direction.credit, a2, at.add(const Duration(minutes: 1)));
    });
    t.view.physicalSize = const Size(800, 1800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => db),
        clockProvider.overrideWithValue(clock),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SelfTransfersScreen()),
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
    expect(find.text('Between your own accounts'), findsOneWidget);
    expect(find.textContaining('HDFC Bank ••1111'), findsOneWidget);
    expect(find.textContaining('State Bank of India ••2222'), findsOneWidget);
    expect(find.text('-₹5,000.00'), findsOneWidget);
    expect(find.text('+₹5,000.00'), findsOneWidget);
    // nothing is excluded until the owner answers
    expect(
      (await t.runAsync(() => db.select(db.transactions).get()))!
          .every((x) => !x.selfTransfer),
      isTrue,
    );

    await t.tap(find.text('Yes, mine'));
    await work();
    expect(find.text('Nothing to review right now.'), findsOneWidget);
    expect(find.textContaining('Mine, not spending'), findsOneWidget);
    expect(
      (await t.runAsync(() => db.select(db.transactions).get()))!
          .every((x) => x.selfTransfer),
      isTrue,
    );

    await t.tap(find.text('Change to spending'));
    await work();
    expect(find.text('Yes, mine'), findsNothing); // answered "no", not pending
    expect(find.textContaining('Counted as spending'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    container.dispose();
    await work();
    await t.runAsync(
      () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
    );
    dir.deleteSync(recursive: true);
  });
}
