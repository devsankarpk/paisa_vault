import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/db/app_database.dart';
import '../transactions/format.dart';
import 'report.dart';

/// Files for the owner's own records. They are plain, not encrypted (the encrypted export is
/// separate), and they come only from main.db, so nothing from the private vault is in them.

// ---------------------------------------------------------------- CSV

/// A cell that a spreadsheet would run as a formula is made harmless by a leading apostrophe.
String _safe(String s) => RegExp(r'^[=+\-@\t\r]').hasMatch(s) ? "'$s" : s;

String _cell(String? raw) {
  final s = _safe(raw ?? '');
  return s.contains(RegExp(r'[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _stamp(DateTime at) {
  final d = at.toLocal();
  return '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
}

/// Rupees with two decimals and no grouping, so a spreadsheet reads it as a number.
String csvAmount(int paise) =>
    '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';

/// One row per transaction in [range], oldest first. Amounts are always positive; the Direction
/// column says whether the money went out or came in. "Own transfer" is Yes for confirmed self
/// transfers, which a report leaves out of spending. Opens correctly in Excel (UTF-8 mark,
/// CRLF line ends).
String transactionsCsv(
  List<Transaction> rows,
  ReportRange range, {
  Map<int, Account> accounts = const {},
  Map<int, Bank> banks = const {},
}) {
  String account(int? id) {
    final a = accounts[id];
    if (a == null) return '';
    final bank = a.bankId == null ? null : banks[a.bankId];
    return '${bank?.name ?? 'Account'} ${a.last4}';
  }

  final inRange =
      [
        for (final t in rows)
          if (range.contains(t.occurredAt)) t,
      ]..sort((a, b) {
        final c = a.occurredAt.compareTo(b.occurredAt);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
  final out = StringBuffer('﻿');
  void line(List<String?> cells) =>
      out.write('${cells.map(_cell).join(',')}\r\n');
  line([
    'Date',
    'Merchant',
    'Category',
    'Account',
    'Direction',
    'Amount',
    'Currency',
    'Own transfer',
    'Note',
  ]);
  for (final t in inRange) {
    line([
      _stamp(t.occurredAt),
      t.merchant,
      t.categoryName,
      account(t.accountId),
      t.direction == Direction.debit ? 'Debit' : 'Credit',
      csvAmount(t.amountPaise),
      t.currency,
      t.selfTransfer || t.categoryName == 'Transfer' ? 'Yes' : 'No',
      t.note,
    ]);
  }
  return out.toString();
}

Uint8List csvBytes(String csv) => Uint8List.fromList(utf8.encode(csv));

// ---------------------------------------------------------------- PDF

// The built-in PDF fonts have no rupee sign, so the PDF writes "Rs".
String _rs(int paise) =>
    '${paise < 0 ? '-' : ''}Rs ${formatRupees(paise.abs())}';

/// A readable summary of [report]: totals, categories, merchants and cards. [unconfirmed] is
/// the number of possible self transfers counted as spending because they were not answered.
Future<Uint8List> reportPdf(
  Report report, {
  required DateTime generatedAt,
  int unconfirmed = 0,
  bool compress = true,
}) async {
  final doc = pw.Document(
    compress: compress,
    title: 'Paisa Vault report',
    creator: 'Paisa Vault',
  );

  pw.Widget heading(String t) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
    child: pw.Text(
      t,
      style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
    ),
  );

  pw.Widget table(List<List<String>> rows, {List<String>? head}) =>
      pw.TableHelper.fromTextArray(
        headers: head,
        data: rows,
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
        cellStyle: const pw.TextStyle(fontSize: 10),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        cellAlignments: {
          for (var i = 1; i < (head?.length ?? 2); i++)
            i: pw.Alignment.centerRight,
        },
        border: pw.TableBorder(
          horizontalInside: const pw.BorderSide(
            color: PdfColors.grey300,
            width: 0.5,
          ),
        ),
      );

  final r = report;
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${c.pageNumber} of ${c.pagesCount}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
      ),
      build: (c) => [
        pw.Text(
          'Paisa Vault report',
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          '${formatDate(r.range.start)} to ${formatDate(r.range.lastDay)}',
          style: const pw.TextStyle(fontSize: 11),
        ),
        pw.Text(
          'Made on ${formatDate(generatedAt)}. For your own records; this file is not encrypted.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
        heading('Totals'),
        table([
          ['Earning', _rs(r.earningPaise), '${r.earningCount} credits'],
          ['Spending', _rs(r.spendPaise), '${r.spendCount} payments'],
          ['Savings', _rs(r.savingsPaise), ''],
        ]),
        if (r.byCategory.isNotEmpty) ...[
          heading('Spending by category'),
          table(
            [
              for (final x in r.byCategory)
                [x.name, _rs(x.paise), '${r.percentOf(x.paise)}%'],
            ],
            head: ['Category', 'Amount', 'Share'],
          ),
        ],
        if (r.topMerchants.isNotEmpty) ...[
          heading('Top merchants'),
          table(
            [
              for (final m in r.topMerchants)
                [m.name, _rs(m.paise), '${m.count}'],
            ],
            head: ['Merchant', 'Amount', 'Payments'],
          ),
        ],
        if (r.byCard.isNotEmpty) ...[
          heading('By card and account'),
          table(
            [
              for (final x in r.byCard)
                [x.label.replaceAll('••', ''), _rs(x.paise), '${x.count}'],
            ],
            head: ['Card or account', 'Amount', 'Payments'],
          ),
        ],
        pw.SizedBox(height: 12),
        if (r.excludedTransfers > 0)
          pw.Text(
            '${r.excludedTransfers} payment${r.excludedTransfers == 1 ? '' : 's'} '
            '(${_rs(r.excludedTransferPaise)}) between your own accounts, card bills and '
            'wallet top ups are not counted.',
            style: const pw.TextStyle(fontSize: 9),
          ),
        if (unconfirmed > 0)
          pw.Text(
            '$unconfirmed possible self transfer${unconfirmed == 1 ? '' : 's'} '
            'had not been confirmed and ${unconfirmed == 1 ? 'is' : 'are'} counted as spending.',
            style: const pw.TextStyle(fontSize: 9),
          ),
      ],
    ),
  );
  return doc.save();
}

/// A file name for an export, such as PaisaVault-report-2026-11-01-to-2026-11-30.pdf.
String exportFileName(ReportRange range, String extension) {
  String d(DateTime x) => '${x.year}-${_two(x.month)}-${_two(x.day)}';
  return 'PaisaVault-report-${d(range.start)}-to-${d(range.lastDay)}.$extension';
}
