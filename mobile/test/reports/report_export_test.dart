import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_export.dart';

var _id = 0;

Transaction tx(
  int paise,
  Direction d,
  DateTime at, {
  int? account,
  String? merchant,
  String? category,
  String? note,
  bool selfTransfer = false,
}) => Transaction(
  id: ++_id,
  amountPaise: paise,
  currency: 'INR',
  direction: d,
  accountId: account,
  merchant: merchant,
  categoryName: category,
  note: note,
  status: TransactionStatus.confirmed,
  userCorrected: false,
  fingerprint: 'f$_id',
  occurredAt: at,
  createdAt: at,
  selfTransfer: selfTransfer,
  shared: false,
);

void main() {
  setUp(() => _id = 0);
  final nov = ReportRange.month(DateTime(2026, 11, 14));
  final accounts = {
    1: Account(
      id: 1,
      bankId: 1,
      kind: AccountKind.creditCard,
      last4: '1111',
      status: AccountStatus.confirmed,
      currency: 'INR',
      createdAt: DateTime(2026, 11),
    ),
  };
  final banks = {
    1: const Bank(id: 1, code: 'HDFC', name: 'HDFC Bank', senderIds: ''),
  };

  group('csv', () {
    test('header, one row per transaction in range, oldest first, positive amounts', () {
      final csv = transactionsCsv(
        [
          tx(
            123456,
            Direction.debit,
            DateTime(2026, 11, 20, 9, 5),
            account: 1,
            merchant: 'Swiggy',
            category: 'Food',
          ),
          tx(
            500000,
            Direction.credit,
            DateTime(2026, 11, 2, 14, 30),
            merchant: 'Salary',
            category: 'Income',
          ),
          tx(999, Direction.debit, DateTime(2026, 12, 1)), // outside
          tx(999, Direction.debit, DateTime(2026, 10, 31, 23, 59)), // outside
        ],
        nov,
        accounts: accounts,
        banks: banks,
      );
      final lines = csv.substring(1).split('\r\n');
      expect(csv.startsWith('﻿'), isTrue); // Excel reads it as UTF-8
      expect(
        lines[0],
        'Date,Merchant,Category,Account,Direction,Amount,Currency,Own transfer,Note',
      );
      expect(
        lines[1],
        '2026-11-02 14:30,Salary,Income,,Credit,5000.00,INR,No,',
      );
      expect(
        lines[2],
        '2026-11-20 09:05,Swiggy,Food,HDFC Bank 1111,Debit,1234.56,INR,No,',
      );
      expect(lines[3], ''); // the last line ends with CRLF
      expect(lines, hasLength(4));
    });

    test('commas, quotes and new lines are quoted', () {
      final csv = transactionsCsv([
        tx(
          100,
          Direction.debit,
          DateTime(2026, 11, 5),
          merchant: 'A, B "Co"',
          note: 'line one\nline two',
        ),
      ], nov);
      expect(csv, contains('"A, B ""Co"""'));
      expect(csv, contains('"line one\nline two"'));
    });

    test('text that a spreadsheet would run as a formula is made harmless', () {
      final csv = transactionsCsv([
        tx(
          100,
          Direction.debit,
          DateTime(2026, 11, 5),
          merchant: '=HYPERLINK("http://x")',
        ),
        tx(
          100,
          Direction.debit,
          DateTime(2026, 11, 6),
          merchant: '+91 shop',
          note: '@cmd',
        ),
        tx(100, Direction.debit, DateTime(2026, 11, 7), merchant: '-2+3'),
      ], nov);
      for (final line in csv.split('\r\n').skip(1).where((l) => l.isNotEmpty)) {
        for (final cell in line.split(',')) {
          expect(RegExp('^"?[=+\\-@]').hasMatch(cell), isFalse, reason: cell);
        }
      }
      expect(csv, contains("'=HYPERLINK"));
    });

    test('own transfers are marked, not dropped', () {
      final csv = transactionsCsv([
        tx(100, Direction.debit, DateTime(2026, 11, 5), selfTransfer: true),
        tx(200, Direction.debit, DateTime(2026, 11, 6), category: 'Transfer'),
        tx(300, Direction.debit, DateTime(2026, 11, 7)),
      ], nov);
      final rows = csv
          .split('\r\n')
          .where((l) => l.isNotEmpty)
          .skip(1)
          .toList();
      expect(rows.map((r) => r.split(',')[7]), ['Yes', 'Yes', 'No']);
    });

    test('amounts have two decimals and no grouping', () {
      expect(csvAmount(5), '0.05');
      expect(csvAmount(100), '1.00');
      expect(csvAmount(12345678), '123456.78');
    });

    test('an empty range gives just the header', () {
      expect(
        transactionsCsv([], nov).split('\r\n').where((l) => l.isNotEmpty),
        hasLength(1),
      );
    });
  });

  group('pdf', () {
    final report = buildReport(
      [
        tx(100000, Direction.credit, DateTime(2026, 11, 1), category: 'Income'),
        tx(
          30000,
          Direction.debit,
          DateTime(2026, 11, 5),
          account: 1,
          merchant: 'Swiggy',
          category: 'Food',
        ),
        tx(50000, Direction.debit, DateTime(2026, 11, 7), selfTransfer: true),
      ],
      nov,
      accounts: accounts,
      banks: banks,
    );

    test(
      'is a PDF with the totals, categories and the left-out note',
      () async {
        final bytes = await reportPdf(
          report,
          generatedAt: DateTime(2026, 12, 1),
          unconfirmed: 2,
          compress: false,
        );
        expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
        final text = latin1.decode(bytes);
        // The PDF writes each word as its own string: "Rs", "300.00" ...
        for (final word in [
          'Paisa',
          'Swiggy',
          '300.00', // spending
          '1,000.00', // earning
          '700.00', // savings
          'encrypted.',
          'self',
          'HDFC',
        ]) {
          expect(text, contains('($word)'), reason: word);
        }
        expect(
          text,
          isNot(contains('(500.00)')),
        ); // the own transfer is not counted
      },
    );

    test('an empty month still makes a valid PDF', () async {
      final bytes = await reportPdf(
        buildReport([], nov),
        generatedAt: DateTime(2026, 12, 1),
      );
      expect(bytes.length, greaterThan(500));
      expect(latin1.decode(Uint8List.fromList(bytes.sublist(0, 5))), '%PDF-');
    });
  });

  test('file names carry the range', () {
    expect(
      exportFileName(nov, 'pdf'),
      'PaisaVault-report-2026-11-01-to-2026-11-30.pdf',
    );
  });
}
