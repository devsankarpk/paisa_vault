import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/budgets/budget_repository.dart';
import 'package:paisa_vault/features/dashboard/month_summary.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// Reconciliation: whatever way the same ledger is added up (a report, a set of months, a CSV,
/// the main screen's summary, a budget), the answer is the same to the paisa. These run against
/// a real database, so the stored time (whole seconds, UTC) is part of what is checked.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  var n = 0;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pv_recon');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    n = 0;
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> add(
    int paise,
    Direction d,
    DateTime at, {
    String? merchant,
    String? category,
    bool own = false,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: paise,
          direction: d,
          merchant: Value(merchant),
          categoryName: Value(category),
          selfTransfer: Value(own),
          fingerprint: 'f${n++}',
          occurredAt: at,
          createdAt: at,
        ),
      );

  Future<Report> report(DateTime from, DateTime to) =>
      ReportRepository(db).build(ReportRange(from, to));

  /// Adds up the stored rows by hand, with none of the report code.
  Future<({int spend, int earning, int out, int count})> byHand(
    DateTime from,
    DateTime to,
  ) async {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    var spend = 0, earning = 0, out = 0, count = 0;
    for (final t in await db.select(db.transactions).get()) {
      final at = t.occurredAt.toLocal();
      if (at.isBefore(start) || !at.isBefore(end)) continue;
      if (t.selfTransfer || t.categoryName == 'Transfer') {
        if (t.direction == Direction.debit) out++;
        continue;
      }
      count++;
      if (t.direction == Direction.debit) {
        spend += t.amountPaise;
      } else {
        earning += t.amountPaise;
      }
    }
    return (spend: spend, earning: earning, out: out, count: count);
  }

  group('month boundaries and time zones', () {
    test('the second before midnight is in the old month, midnight is in the new one', () async {
      // Built from local clock times, so this holds in any time zone the tests run in.
      await add(
        100,
        Direction.debit,
        DateTime(2026, 11, 30, 23, 59, 59).toUtc(),
      );
      await add(200, Direction.debit, DateTime(2026, 12, 1, 0, 0, 0).toUtc());
      await add(400, Direction.debit, DateTime(2026, 11, 1, 0, 0, 0).toUtc());
      await add(
        800,
        Direction.debit,
        DateTime(2026, 10, 31, 23, 59, 59).toUtc(),
      );
      final nov = await report(DateTime(2026, 11), DateTime(2026, 11, 30));
      final dec = await report(DateTime(2026, 12), DateTime(2026, 12, 31));
      expect(nov.spendPaise, 500);
      expect(dec.spendPaise, 200);
      // the main screen agrees on which month each belongs to
      final all = await db.select(db.transactions).get();
      expect(summariseMonth(all, DateTime(2026, 11)).spendPaise, 500);
      expect(summariseMonth(all, DateTime(2026, 12)).spendPaise, 200);
    });

    test('every instant belongs to exactly one month of the year', () async {
      final rnd = Random(7);
      // 600 random instants over 2027 plus every month edge, as stored (UTC, whole seconds)
      final edges = [
        for (var m = 1; m <= 12; m++) ...[
          DateTime(2027, m, 1, 0, 0, 0),
          DateTime(2027, m, 1).subtract(const Duration(seconds: 1)),
        ],
      ];
      final instants = [
        ...edges,
        for (var i = 0; i < 600; i++)
          DateTime(
            2026,
            12,
            20,
          ).add(Duration(minutes: rnd.nextInt(60 * 24 * 380))),
      ];
      for (final at in instants) {
        await add(
          1 + rnd.nextInt(100000),
          rnd.nextBool() ? Direction.debit : Direction.credit,
          at.toUtc(),
          category: ['Food', 'Bills', null, 'Transfer'][rnd.nextInt(4)],
          own: rnd.nextInt(12) == 0,
        );
      }
      var spend = 0, earning = 0, spendCount = 0, earningCount = 0, left = 0;
      for (var m = 1; m <= 12; m++) {
        final r = await report(DateTime(2027, m), DateTime(2027, m + 1, 0));
        spend += r.spendPaise;
        earning += r.earningPaise;
        spendCount += r.spendCount;
        earningCount += r.earningCount;
        left += r.excludedTransfers;
      }
      final year = await report(DateTime(2027), DateTime(2027, 12, 31));
      expect(spend, year.spendPaise);
      expect(earning, year.earningPaise);
      expect(
        (spendCount, earningCount, left),
        (year.spendCount, year.earningCount, year.excludedTransfers),
      );
      final hand = await byHand(DateTime(2027), DateTime(2027, 12, 31));
      expect((year.spendPaise, year.earningPaise), (hand.spend, hand.earning));
      expect(year.spendCount + year.earningCount, hand.count);
    });

    test('a range crossing a year end and a leap day', () async {
      await add(
        100,
        Direction.debit,
        DateTime(2027, 12, 31, 23, 59, 59).toUtc(),
      );
      await add(200, Direction.debit, DateTime(2028, 1, 1, 0, 0, 0).toUtc());
      await add(400, Direction.debit, DateTime(2028, 2, 29, 12).toUtc());
      await add(800, Direction.debit, DateTime(2028, 3, 1, 0, 0, 1).toUtc());
      expect(
        (await report(DateTime(2027, 12, 31), DateTime(2028, 1, 1))).spendPaise,
        300,
      );
      expect(
        (await report(DateTime(2028, 2, 28), DateTime(2028, 2, 29))).spendPaise,
        400,
      );
      expect(
        (await report(DateTime(2028, 2, 29), DateTime(2028, 3, 1))).spendPaise,
        1200,
      );
    });

    test('a single day, and a range that ends before it starts', () async {
      await add(100, Direction.debit, DateTime(2026, 11, 10, 9).toUtc());
      await add(900, Direction.debit, DateTime(2026, 11, 11, 9).toUtc());
      final day = await report(DateTime(2026, 11, 10), DateTime(2026, 11, 10));
      expect((day.spendPaise, day.spendCount), (100, 1));
      final backwards = await report(
        DateTime(2026, 11, 11),
        DateTime(2026, 11, 10),
      );
      expect(backwards.isEmpty, isTrue);
    });
  });

  group('edge amounts and refund-like credits', () {
    test('one paisa, and very large amounts, add up exactly', () async {
      final big =
          9000000000000; // 90 billion rupees in paise, well inside 64 bits
      await add(1, Direction.debit, DateTime(2026, 11, 3, 10).toUtc());
      await add(big, Direction.debit, DateTime(2026, 11, 4, 10).toUtc());
      await add(big, Direction.credit, DateTime(2026, 11, 5, 10).toUtc());
      final r = await report(DateTime(2026, 11), DateTime(2026, 11, 30));
      expect(r.spendPaise, big + 1);
      expect(r.earningPaise, big);
      expect(r.savingsPaise, -1);
    });

    test('a refund is a credit: it counts as earning and does not reduce spending (refund linking is a later feature)', () async {
      await add(
        50000,
        Direction.debit,
        DateTime(2026, 11, 3, 10).toUtc(),
        merchant: 'Amazon',
        category: 'Shopping',
      );
      await add(
        50000,
        Direction.credit,
        DateTime(2026, 11, 8, 10).toUtc(),
        merchant: 'Amazon refund',
        category: 'Shopping',
      );
      final r = await report(DateTime(2026, 11), DateTime(2026, 11, 30));
      final all = await db.select(db.transactions).get();
      final s = summariseMonth(all, DateTime(2026, 11));
      // The report, the main screen and the budget say the same thing about it.
      expect((r.spendPaise, r.earningPaise), (50000, 50000));
      expect((s.spendPaise, s.earningPaise), (50000, 50000));
      expect(
        await BudgetRepository(
          db,
          FakeClock(DateTime(2026, 11, 20)),
        ).spent('Shopping', DateTime(2026, 11, 20)),
        50000,
      );
    });
  });

  test('report, CSV, main screen and budgets agree on a random ledger', () async {
    final rnd = Random(2026);
    final cats = [
      'Food',
      'Groceries',
      'Bills',
      'Travel',
      null,
      'Transfer',
      'Income',
    ];
    for (var i = 0; i < 400; i++) {
      await add(
        1 + rnd.nextInt(900000),
        rnd.nextInt(3) == 0 ? Direction.credit : Direction.debit,
        DateTime(
          2026,
          10,
          20,
        ).add(Duration(minutes: rnd.nextInt(60 * 24 * 50))).toUtc(),
        merchant: rnd.nextInt(6) == 0 ? null : 'Shop ${rnd.nextInt(9)}',
        category: cats[rnd.nextInt(cats.length)],
        own: rnd.nextInt(10) == 0,
      );
    }
    final repo = ReportRepository(db);
    final range = ReportRange.month(DateTime(2026, 11));
    final r = await repo.build(range);

    // 1. by hand from the stored rows
    final hand = await byHand(DateTime(2026, 11), DateTime(2026, 11, 30));
    expect((r.spendPaise, r.earningPaise), (hand.spend, hand.earning));
    expect(r.excludedTransfers, hand.out);

    // 2. the CSV: add up its rows, leaving out the ones marked as own transfers
    final lines = (await repo.csv(range))
        .split('\r\n')
        .where((l) => l.isNotEmpty)
        .skip(1);
    var csvSpend = 0, csvEarning = 0, csvRows = 0;
    for (final line in lines) {
      final c = line.split(',');
      csvRows++;
      if (c[7] == 'Yes') continue;
      final paise = (double.parse(c[5]) * 100).round();
      c[4] == 'Debit' ? csvSpend += paise : csvEarning += paise;
    }
    expect((csvSpend, csvEarning), (r.spendPaise, r.earningPaise));
    expect(
      csvRows,
      hand.count +
          (await db.select(db.transactions).get()).where((t) {
            final at = t.occurredAt.toLocal();
            return !at.isBefore(range.start) &&
                at.isBefore(range.endExclusive) &&
                (t.selfTransfer || t.categoryName == 'Transfer');
          }).length,
    );

    // 3. the main screen
    final s = summariseMonth(
      await db.select(db.transactions).get(),
      DateTime(2026, 11),
    );
    expect((s.spendPaise, s.earningPaise), (r.spendPaise, r.earningPaise));
    for (final c in s.byCategory) {
      expect(r.byCategory.firstWhere((x) => x.name == c.name).paise, c.paise);
    }

    // 4. each budgeted category's spending equals the report's line for it
    final budgets = BudgetRepository(db, FakeClock(DateTime(2026, 11, 20)));
    for (final c in ['Food', 'Groceries', 'Bills', 'Travel']) {
      final line = r.byCategory.where((x) => x.name == c);
      expect(
        await budgets.spent(c, DateTime(2026, 11, 20)),
        line.isEmpty ? 0 : line.single.paise,
        reason: c,
      );
    }

    // 5. the pieces add back up to the whole
    expect(r.byCategory.fold<int>(0, (a, c) => a + c.paise), r.spendPaise);
    expect(r.byCard.fold<int>(0, (a, c) => a + c.paise), r.spendPaise);
  });
}
