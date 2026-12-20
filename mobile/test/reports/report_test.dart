import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/features/dashboard/month_summary.dart';
import 'package:paisa_vault/features/reports/report.dart';

var _id = 0;

Transaction tx(
  int paise,
  Direction d,
  DateTime at, {
  int? account,
  String? merchant,
  String? category,
  bool selfTransfer = false,
  bool shared = false,
}) => Transaction(
  id: ++_id,
  amountPaise: paise,
  currency: 'INR',
  direction: d,
  accountId: account,
  merchant: merchant,
  categoryName: category,
  status: TransactionStatus.confirmed,
  userCorrected: false,
  fingerprint: 'f$_id',
  occurredAt: at,
  createdAt: at,
  selfTransfer: selfTransfer,
  shared: shared,
);

Account acct(int id, AccountKind kind, {int? bank}) => Account(
  id: id,
  bankId: bank,
  kind: kind,
  last4: '000$id',
  status: AccountStatus.confirmed,
  currency: 'INR',
  createdAt: DateTime(2026, 11),
);

void main() {
  setUp(() => _id = 0);
  final nov = ReportRange.month(DateTime(2026, 11, 14));

  group('range', () {
    test('a month runs from the first day to the last, both included', () {
      expect(nov.start, DateTime(2026, 11));
      expect(nov.lastDay, DateTime(2026, 11, 30));
      expect(nov.contains(DateTime(2026, 11, 1, 0, 0)), isTrue);
      expect(nov.contains(DateTime(2026, 11, 30, 23, 59, 59)), isTrue);
      expect(nov.contains(DateTime(2026, 12, 1)), isFalse);
      expect(nov.contains(DateTime(2026, 10, 31, 23, 59, 59)), isFalse);
    });
    test('a custom range includes its last day and the leap day', () {
      final r = ReportRange(DateTime(2028, 2, 27), DateTime(2028, 3, 1));
      expect(r.contains(DateTime(2028, 2, 29, 12)), isTrue);
      expect(r.contains(DateTime(2028, 3, 1, 23, 59)), isTrue);
      expect(r.contains(DateTime(2028, 3, 2)), isFalse);
    });
    test('a reversed range is invalid', () {
      expect(
        ReportRange(DateTime(2026, 11, 10), DateTime(2026, 11, 9)).isValid,
        isFalse,
      );
      expect(
        ReportRange(DateTime(2026, 11, 10), DateTime(2026, 11, 10)).isValid,
        isTrue,
      );
    });
  });

  group('totals', () {
    test('spending, earning and savings, with self transfers left out', () {
      final r = buildReport([
        tx(100000, Direction.credit, DateTime(2026, 11, 1), category: 'Income'),
        tx(30000, Direction.debit, DateTime(2026, 11, 5), category: 'Food'),
        tx(20000, Direction.debit, DateTime(2026, 11, 6), category: 'Food'),
        tx(50000, Direction.debit, DateTime(2026, 11, 7), selfTransfer: true),
        tx(50000, Direction.credit, DateTime(2026, 11, 7), selfTransfer: true),
        tx(9900, Direction.debit, DateTime(2026, 11, 8), category: 'Transfer'),
        tx(7700, Direction.debit, DateTime(2026, 10, 31), category: 'Food'),
        tx(7700, Direction.debit, DateTime(2026, 12, 1), category: 'Food'),
      ], nov);
      expect(r.spendPaise, 50000);
      expect(r.earningPaise, 100000);
      expect(r.savingsPaise, 50000);
      expect((r.spendCount, r.earningCount), (2, 1));
      // the page can say what was left out
      expect((r.excludedTransfers, r.excludedTransferPaise), (2, 59900));
    });

    test('an empty month is empty', () {
      final r = buildReport([], nov);
      expect(r.isEmpty, isTrue);
      expect(r.percentOf(0), 0);
    });
  });

  group('breakdowns', () {
    final accounts = {
      1: acct(1, AccountKind.creditCard, bank: 1),
      2: acct(2, AccountKind.savings, bank: 2),
    };
    final banks = {
      1: const Bank(id: 1, code: 'HDFC', name: 'HDFC Bank', senderIds: ''),
      2: const Bank(
        id: 2,
        code: 'SBI',
        name: 'State Bank of India',
        senderIds: '',
      ),
    };
    final rows = [
      tx(
        40000,
        Direction.debit,
        DateTime(2026, 11, 2),
        account: 1,
        merchant: 'Swiggy',
        category: 'Food',
      ),
      tx(
        10000,
        Direction.debit,
        DateTime(2026, 11, 3),
        account: 1,
        merchant: 'SWIGGY ',
        category: 'Food',
      ),
      tx(
        25000,
        Direction.debit,
        DateTime(2026, 11, 4),
        account: 2,
        merchant: 'Zepto',
        category: 'Groceries',
      ),
      tx(5000, Direction.debit, DateTime(2026, 11, 5), merchant: null),
      tx(
        99900,
        Direction.credit,
        DateTime(2026, 11, 6),
        account: 2,
        merchant: 'Salary',
        category: 'Income',
      ),
    ];

    test('categories, largest first, uncategorised named', () {
      final r = buildReport(rows, nov, accounts: accounts, banks: banks);
      expect(
        [for (final c in r.byCategory) (c.name, c.paise, c.count)],
        [
          ('Food', 50000, 2),
          ('Groceries', 25000, 1),
          ('Uncategorised', 5000, 1),
        ],
      );
      expect(r.percentOf(r.byCategory.first.paise), 63); // 50000 of 80000
    });

    test('top merchants join spellings, skip unnamed, never list credits', () {
      final r = buildReport(rows, nov, accounts: accounts, banks: banks);
      expect(
        [for (final m in r.topMerchants) (m.name, m.paise, m.count)],
        [('Swiggy', 50000, 2), ('Zepto', 25000, 1)],
      );
    });

    test('only the first ten merchants are listed', () {
      final many = [
        for (var i = 0; i < 15; i++)
          tx(
            1000 + i,
            Direction.debit,
            DateTime(2026, 11, 2),
            merchant: 'Shop ${String.fromCharCode(65 + i)}',
          ),
      ];
      expect(buildReport(many, nov).topMerchants, hasLength(10));
    });

    test(
      'card-wise spending names the card and keeps money with no account',
      () {
        final r = buildReport(rows, nov, accounts: accounts, banks: banks);
        expect(
          [for (final c in r.byCard) (c.label, c.paise)],
          [
            ('HDFC Bank ••0001 · Credit card', 50000),
            ('State Bank of India ••0002 · Account', 25000),
            ('No account', 5000),
          ],
        );
      },
    );

    test('shared only keeps shared transactions', () {
      final r = buildReport(
        [
          tx(100, Direction.debit, DateTime(2026, 11, 2), shared: true),
          tx(900, Direction.debit, DateTime(2026, 11, 2)),
        ],
        nov,
        sharedOnly: true,
      );
      expect(r.spendPaise, 100);
    });
  });

  test('reconciliation: random months add up to the ledger to the paisa', () {
    final rnd = Random(26);
    final cats = ['Food', 'Groceries', 'Bills', null, 'Transfer', 'Income'];
    for (var round = 0; round < 40; round++) {
      final rows = [
        for (var i = 0; i < 120; i++)
          tx(
            1 + rnd.nextInt(500000),
            rnd.nextBool() ? Direction.debit : Direction.credit,
            DateTime(2026, 10, 25).add(Duration(hours: rnd.nextInt(24 * 45))),
            account: rnd.nextInt(4) == 0 ? null : 1 + rnd.nextInt(3),
            merchant: rnd.nextInt(5) == 0 ? null : 'Shop ${rnd.nextInt(8)}',
            category: cats[rnd.nextInt(cats.length)],
            selfTransfer: rnd.nextInt(10) == 0,
          ),
      ];
      final r = buildReport(rows, nov);
      // by hand, from the raw rows
      var spend = 0, earning = 0;
      for (final t in rows) {
        if (t.selfTransfer || t.categoryName == 'Transfer') continue;
        final at = t.occurredAt;
        if (at.isBefore(DateTime(2026, 11)) ||
            !at.isBefore(DateTime(2026, 12))) {
          continue;
        }
        t.direction == Direction.debit
            ? spend += t.amountPaise
            : earning += t.amountPaise;
      }
      expect(r.spendPaise, spend);
      expect(r.earningPaise, earning);
      expect(r.byCategory.fold<int>(0, (a, c) => a + c.paise), spend);
      expect(r.byCategory.fold<int>(0, (a, c) => a + c.count), r.spendCount);
      expect(r.byCard.fold<int>(0, (a, c) => a + c.paise), spend);
      // and it agrees with the main screen's summary
      final s = summariseMonth(rows, DateTime(2026, 11));
      expect(r.spendPaise, s.spendPaise);
      expect(r.earningPaise, s.earningPaise);
    }
  });

  group('the transactions behind a figure', () {
    final rows = [
      tx(100000, Direction.credit, DateTime(2026, 11, 2), category: 'Income'),
      tx(
        20000,
        Direction.debit,
        DateTime(2026, 11, 3),
        merchant: 'Swiggy',
        category: 'Food',
        account: 1,
      ),
      tx(
        15000,
        Direction.debit,
        DateTime(2026, 11, 9),
        merchant: 'SWIGGY',
        category: 'Food',
        account: 2,
      ),
      tx(9000, Direction.debit, DateTime(2026, 11, 5), merchant: 'Raju Stores'),
      tx(
        500000,
        Direction.debit,
        DateTime(2026, 11, 10),
        category: 'Transfer',
        account: 1,
      ),
      tx(70000, Direction.debit, DateTime(2026, 11, 11), selfTransfer: true),
      tx(5000, Direction.debit, DateTime(2026, 10, 30), category: 'Food'),
      tx(3000, Direction.credit, DateTime(2026, 12, 1), category: 'Income'),
    ];
    int sum(List<Transaction> l) => l.fold(0, (a, t) => a + t.amountPaise);
    final r = buildReport(rows, nov);

    test('spend and earning lists add up to the report totals', () {
      final spend = reportTransactions(rows, nov, ReportSlice.spend);
      final earning = reportTransactions(rows, nov, ReportSlice.earning);
      expect(sum(spend), r.spendPaise);
      expect(spend.length, r.spendCount);
      expect(sum(earning), r.earningPaise);
      expect(earning.length, r.earningCount);
    });

    test('transfers and other months are left out, newest first', () {
      final spend = reportTransactions(rows, nov, ReportSlice.spend);
      expect(spend.map((t) => t.amountPaise), [15000, 9000, 20000]);
      expect(spend.every((t) => !t.selfTransfer), isTrue);
    });

    test('every category line matches its list, uncategorised included', () {
      expect(r.byCategory.map((c) => c.name), containsAll(['Food']));
      for (final c in r.byCategory) {
        final l = reportTransactions(
          rows,
          nov,
          ReportSlice.category,
          key: c.name,
        );
        expect(sum(l), c.paise, reason: c.name);
        expect(l.length, c.count, reason: c.name);
      }
      final none = reportTransactions(
        rows,
        nov,
        ReportSlice.category,
        key: uncategorisedLabel,
      );
      expect(none.single.merchant, 'Raju Stores');
    });

    test('a merchant line matches however the name is written', () {
      for (final m in r.topMerchants) {
        final l = reportTransactions(
          rows,
          nov,
          ReportSlice.merchant,
          key: m.name,
        );
        expect(sum(l), m.paise, reason: m.name);
        expect(l.length, m.count, reason: m.name);
      }
    });

    test('a card line matches its list, including no account', () {
      for (final c in r.byCard) {
        final l = reportTransactions(
          rows,
          nov,
          ReportSlice.card,
          accountId: c.accountId,
        );
        expect(sum(l), c.paise, reason: c.label);
      }
    });

    test('the shared filter follows the report', () {
      final shared = [
        tx(100, Direction.debit, DateTime(2026, 11, 3), shared: true),
        tx(200, Direction.debit, DateTime(2026, 11, 4)),
      ];
      final l = reportTransactions(
        shared,
        nov,
        ReportSlice.spend,
        sharedOnly: true,
      );
      expect(l.single.amountPaise, 100);
      expect(buildReport(shared, nov, sharedOnly: true).spendPaise, 100);
    });
  });
}
