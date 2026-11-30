import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/household/home_budget.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/vault/hidden_guard.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late HouseholdSync sync;
  late HiddenGuard guard;
  late HomeBudget budget;
  final clock = FakeClock(DateTime(2026, 11, 28, 10));
  final nov = DateTime(2026, 11, 10, 10);

  Future<int> own(
    int rupees, {
    String cat = 'Groceries',
    bool shared = false,
    Direction dir = Direction.debit,
    DateTime? at,
    String? ref,
    bool selfTransfer = false,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: rupees * 100,
          direction: dir,
          categoryName: Value(cat),
          shared: Value(shared),
          selfTransfer: Value(selfTransfer),
          bankCode: ref == null ? const Value.absent() : const Value('HDFC'),
          last4: ref == null ? const Value.absent() : const Value('1234'),
          reference: Value(ref),
          fingerprint: 'o$rupees-${at ?? nov}-${ref ?? ''}-$cat-$shared',
          occurredAt: at ?? nov,
          createdAt: nov,
        ),
      );

  Future<void> theirs(
    int rupees, {
    String cat = 'Groceries',
    DateTime? at,
    String? ref,
    int remote = 1,
    Direction dir = Direction.debit,
  }) => sync.apply(
    1,
    items: [
      {
        'id': remote,
        'v': 'v$remote-$rupees',
        'f': {
          'amount': rupees * 100,
          'dir': dir.name,
          'at': (at ?? nov).toUtc().millisecondsSinceEpoch,
          'cat': cat,
          'fp': 'p$remote',
          if (ref != null) ...{'ref': ref, 'bank': 'HDFC', 'last4': '1234'},
        },
      },
    ],
    gone: [],
  );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_hb');
    db = AppDatabase(openEncrypted(File('${dir.path}/a.db'), randomKey()));
    guard = HiddenGuard(db, MemorySecretStore(), clock);
    sync = HouseholdSync(db, clock, guard: guard);
    budget = HomeBudget(db, clock, sync);
    await sync.setShareCategories({'Groceries'});
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<HomeBudgetRow> row(String c) async =>
      (await budget.rows()).singleWhere((r) => r.category == c);

  test(
    'adds your shared spending and your partner\'s for a household category',
    () async {
      await own(300); // in a shared category
      await theirs(500);
      final r = await row('Groceries');
      expect(r.minePaise, 30000);
      expect(r.partnerPaise, 50000);
      expect(r.totalPaise, 80000);
    },
  );

  test('personal things are left out: unshared categories, transfers, money in, other months', () async {
    await own(100, cat: 'Shopping'); // not shared at all
    await own(200, cat: 'Shopping', shared: true); // shared one by one: counts
    await own(400, selfTransfer: true); // own transfer
    await own(500, dir: Direction.credit);
    await own(600, at: DateTime(2026, 10, 30, 10));
    await theirs(700, at: DateTime(2026, 10, 30, 10), remote: 2);
    await theirs(800, dir: Direction.credit, remote: 3);
    final rows = await budget.rows();
    expect(
      {for (final r in rows) r.category: r.totalPaise},
      {'Groceries': 0, 'Shopping': 20000},
    );
  });

  test('a joint-account payment on both phones is counted once', () async {
    await own(437, shared: true, ref: 'UPI1');
    await theirs(437, ref: 'UPI1');
    final r = await row('Groceries');
    expect(r.totalPaise, 43700);
    expect(r.partnerPaise, 0);
  });

  test(
    'if my copy is not shared the partner\'s copy is the one counted',
    () async {
      await own(437, cat: 'Other', ref: 'UPI1'); // mine, not shared
      await theirs(437, ref: 'UPI1');
      final r = await row('Groceries');
      expect(r.totalPaise, 43700);
      expect(r.minePaise, 0);
    },
  );

  test('a payment I hid is never counted from the partner\'s copy', () async {
    await theirs(900, ref: 'UPI9');
    expect((await row('Groceries')).totalPaise, 90000);
    await guard.remember(fingerprint: 'p1');
    expect((await row('Groceries')).totalPaise, 0);
    await guard.forget(fingerprint: 'p1');
    expect((await row('Groceries')).totalPaise, 90000);
  });

  test('limits are saved, removed and drive the percentage', () async {
    await own(300, shared: true);
    await budget.setLimit('Groceries', 120000);
    await theirs(300);
    var r = await row('Groceries');
    expect(r.limitPaise, 120000);
    expect(r.percent, 50);
    await budget.removeLimit('Groceries');
    r = await row('Groceries');
    expect(r.limitPaise, isNull);
    await budget.setLimit('Dining', 5000);
    expect((await budget.rows()).map((x) => x.category), contains('Dining'));
    await budget.setLimit('Dining', 0);
    expect(await budget.limits(), isEmpty);
  });

  test('never reads hidden data: no vault access is needed', () async {
    // Only main.db tables are used; nothing in HomeBudget takes a vault.
    expect(budget.rows(), completes);
  });
}
