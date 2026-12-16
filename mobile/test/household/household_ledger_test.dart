import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/dashboard/month_summary.dart';
import 'package:paisa_vault/features/household/household_ledger.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_repository.dart';
import 'package:paisa_vault/features/vault/hidden_guard.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late HouseholdSync sync;
  late HiddenGuard guard;
  late HouseholdLedger ledger;
  final clock = FakeClock(DateTime(2026, 11, 28, 10));
  final nov = DateTime(2026, 11, 10, 10);

  Future<int> own(
    int rupees, {
    String cat = 'Groceries',
    bool shared = false,
    Direction dir = Direction.debit,
    String? ref,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: rupees * 100,
          direction: dir,
          categoryName: Value(cat),
          shared: Value(shared),
          merchant: Value('own$rupees'),
          bankCode: ref == null ? const Value.absent() : const Value('HDFC'),
          last4: ref == null ? const Value.absent() : const Value('1234'),
          reference: Value(ref),
          fingerprint: 'o$rupees-$cat-$shared-${ref ?? ''}',
          occurredAt: nov,
          createdAt: nov,
        ),
      );

  Future<void> theirs(
    int rupees, {
    String cat = 'Groceries',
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
          'at': nov.toUtc().millisecondsSinceEpoch,
          'cat': cat,
          'merchant': 'their$rupees',
          'fp': 'p$remote',
          if (ref != null) ...{'ref': ref, 'bank': 'HDFC', 'last4': '1234'},
        },
      },
    ],
    gone: [],
  );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_ledger');
    db = AppDatabase(openEncrypted(File('${dir.path}/a.db'), randomKey()));
    guard = HiddenGuard(db, MemorySecretStore(), clock);
    sync = HouseholdSync(db, clock, guard: guard);
    ledger = HouseholdLedger(db, sync);
    await sync.setShareCategories({'Groceries'});
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('has all my transactions and the partner\'s', () async {
    await own(100); // Groceries is a shared category
    await own(200, cat: 'Shopping'); // not shared, still mine
    await own(300, cat: 'Shopping', shared: true); // shared one by one
    await theirs(500);
    final v = await ledger.view();
    expect(v.rows.map((t) => t.amountPaise).toSet(), {
      10000,
      20000,
      30000,
      50000,
    });
    final partner = v.rows.singleWhere(HouseholdLedger.isPartner);
    expect(partner.amountPaise, 50000);
    expect(partner.id, lessThan(0));
  });

  test('money in counts too, and the report adds both phones', () async {
    await own(100);
    await own(900, dir: Direction.credit, cat: 'Income', shared: true);
    await theirs(500);
    final v = await ledger.view();
    final r = await ReportRepository(
      db,
      rows: v.rows,
    ).build(ReportRange(DateTime(2026, 11), DateTime(2026, 11, 30)));
    expect(r.spendPaise, 60000);
    expect(r.earningPaise, 90000);
    final s = summariseMonth(v.rows, DateTime(2026, 11));
    expect(s.spendPaise, 60000);
    expect(s.earningPaise, 90000);
  });

  test('a payment on both phones is counted once', () async {
    await own(437, shared: true, ref: 'UPI1');
    await theirs(437, ref: 'UPI1');
    var v = await ledger.view();
    expect(v.rows, hasLength(1));
    expect(v.rows.single.id, greaterThan(0));
  });

  test('also once when my copy is not shared', () async {
    await own(437, cat: 'Other', ref: 'UPI2');
    await theirs(437, ref: 'UPI2');
    final v = await ledger.view();
    expect(v.rows, hasLength(1));
    expect(v.rows.single.id, greaterThan(0));
  });

  test(
    'a payment I hid never comes back through the partner\'s copy',
    () async {
      await theirs(900, ref: 'UPI9');
      expect((await ledger.view()).rows, hasLength(1));
      await guard.remember(fingerprint: 'p1');
      expect((await ledger.view()).rows, isEmpty);
    },
  );

  test('the repository only reads the given rows inside the range', () async {
    await own(100);
    final v = await ledger.view();
    final inRange = ReportRange(DateTime(2026, 11), DateTime(2026, 11, 30));
    final outOfRange = ReportRange(DateTime(2026, 3), DateTime(2026, 3, 31));
    expect(
      (await ReportRepository(db, rows: v.rows).build(outOfRange)).spendPaise,
      0,
    );
    expect(
      (await ReportRepository(db, rows: v.rows).build(inRange)).spendPaise,
      10000,
    );
    // Without rows it still reads main.db.
    await own(200, cat: 'Shopping');
    expect((await ReportRepository(db).build(inRange)).spendPaise, 30000);
  });

  test('names who paid', () async {
    await db
        .into(db.householdPeers)
        .insert(
          HouseholdPeersCompanion.insert(
            name: 'Asha',
            publicKey: 'AQID',
            pairedAt: nov,
          ),
        );
    await theirs(500);
    final v = await ledger.view();
    final t = v.rows.singleWhere(HouseholdLedger.isPartner);
    expect(v.partnerName[t.id], 'Asha');
  });
}
