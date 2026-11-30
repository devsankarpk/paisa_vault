import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/transfers/transfer_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late FakeClock clock;
  late TransferRepository repo;
  late int a1;
  late int a2;
  var n = 0;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_transfers');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    clock = FakeClock(DateTime(2026, 11, 21, 12));
    repo = TransferRepository(db, clock);
    final tx = TransactionRepository(db, clock);
    a1 = (await tx.accountFor('HDFC', '1111', AccountKind.savings))!;
    a2 = (await tx.accountFor('SBI', '2222', AccountKind.savings))!;
    n = 0;
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<int> add(
    int rs,
    Direction d,
    DateTime at,
    int account, {
    String? merchant,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: Value(account),
          amountPaise: rs * 100,
          direction: d,
          merchant: Value(merchant),
          fingerprint: 'f${n++}',
          occurredAt: at,
          createdAt: at,
        ),
      );

  final at = DateTime(2026, 11, 20, 10);

  test('scan saves a pending suggestion once, however often it runs', () async {
    final d = await add(5000, Direction.debit, at, a1);
    final c = await add(
      5000,
      Direction.credit,
      at.add(const Duration(minutes: 1)),
      a2,
    );
    expect(await repo.scan(), 1);
    expect(await repo.scan(), 0);
    final p = (await repo.pending()).single;
    expect((p.transactionId, p.pairedTransactionId), (d, c));
    expect(p.reason, TransferReason.ownAccounts);
    expect(p.answer, TransferAnswer.pending);
    // Nothing is excluded from spending until the owner confirms.
    final rows = await db.select(db.transactions).get();
    expect(rows.every((t) => !t.selfTransfer), isTrue);
  });

  test(
    'a transaction that already has a review is not suggested again',
    () async {
      await add(100, Direction.debit, at, a1, merchant: 'PAYTM WALLET');
      expect(await repo.scan(), 1);
      await (db.update(db.selfTransferReviews)).write(
        const SelfTransferReviewsCompanion(answer: Value(TransferAnswer.no)),
      );
      expect(await repo.scan(), 0);
      expect(await repo.pending(), isEmpty);
    },
  );

  test('old transactions are not looked at', () async {
    final old = at.subtract(const Duration(days: 90));
    await add(5000, Direction.debit, old, a1);
    await add(5000, Direction.credit, old, a2);
    expect(await repo.scan(), 0);
  });

  test('the window comes from settings', () async {
    await add(5000, Direction.debit, at, a1);
    await add(5000, Direction.credit, at.add(const Duration(hours: 4)), a2);
    expect(await repo.scan(), 0);
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: TransferRepository.windowSetting,
            value: '360',
          ),
        );
    expect(await repo.scan(), 1);
  });

  test(
    'forgetting a transaction removes the suggestions that name it',
    () async {
      final d = await add(5000, Direction.debit, at, a1);
      await add(5000, Direction.credit, at, a2);
      await repo.scan();
      await repo.forgetTransaction(d);
      expect(await repo.pending(), isEmpty);
    },
  );
}
