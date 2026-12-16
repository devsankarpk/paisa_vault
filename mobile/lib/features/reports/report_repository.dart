import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';
import 'report.dart';
import 'report_export.dart';

/// Reads the ledger and builds a [Report] or a CSV. Only main.db is read, so anything in the
/// private vault is in no report and no export.
class ReportRepository {
  /// With [rows] the report is built from that list instead of main.db (the household view).
  ReportRepository(this._db, {List<Transaction>? rows}) : _given = rows;
  final AppDatabase _db;
  final List<Transaction>? _given;

  Future<List<Transaction>> _rows(ReportRange range) async {
    final given = _given;
    if (given != null) {
      final from = range.start.subtract(const Duration(days: 1));
      final to = range.endExclusive.add(const Duration(days: 1));
      return [
        for (final t in given)
          if (!t.occurredAt.isBefore(from) && t.occurredAt.isBefore(to)) t,
      ];
    }
    return _all(range);
  }

  Future<List<Transaction>> _all(ReportRange range) {
    // A day of slack either side; the builders apply the exact local-time range.
    return (_db.select(_db.transactions)..where(
          (t) =>
              t.occurredAt.isBiggerOrEqualValue(
                range.start.subtract(const Duration(days: 1)),
              ) &
              t.occurredAt.isSmallerThanValue(
                range.endExclusive.add(const Duration(days: 1)),
              ),
        ))
        .get();
  }

  Future<Map<int, Account>> _accounts() async => {
    for (final a in await _db.select(_db.accounts).get()) a.id: a,
  };

  Future<Map<int, Bank>> _banks() async => {
    for (final b in await _db.select(_db.banks).get()) b.id: b,
  };

  Future<Report> build(ReportRange range, {bool sharedOnly = false}) async {
    return buildReport(
      await _rows(range),
      range,
      accounts: await _accounts(),
      banks: await _banks(),
      sharedOnly: sharedOnly,
    );
  }

  /// The transactions behind one figure or line of the report for [range].
  Future<List<Transaction>> transactions(
    ReportRange range,
    ReportSlice slice, {
    String? key,
    int? accountId,
  }) async => reportTransactions(
    await _rows(range),
    range,
    slice,
    key: key,
    accountId: accountId,
  );

  /// Every transaction in [range] as CSV text.
  Future<String> csv(ReportRange range) async => transactionsCsv(
    await _rows(range),
    range,
    accounts: await _accounts(),
    banks: await _banks(),
  );
}
