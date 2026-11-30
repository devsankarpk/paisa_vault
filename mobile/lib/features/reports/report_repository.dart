import 'package:drift/drift.dart';

import '../../core/db/app_database.dart';
import 'report.dart';

/// Reads the ledger and builds a [Report]. Only main.db is read, so anything in the private
/// vault is in no report.
class ReportRepository {
  ReportRepository(this._db);
  final AppDatabase _db;

  Future<Report> build(ReportRange range, {bool sharedOnly = false}) async {
    // A day of slack either side; buildReport applies the exact local-time range.
    final rows =
        await (_db.select(_db.transactions)..where(
              (t) =>
                  t.occurredAt.isBiggerOrEqualValue(
                    range.start.subtract(const Duration(days: 1)),
                  ) &
                  t.occurredAt.isSmallerThanValue(
                    range.endExclusive.add(const Duration(days: 1)),
                  ),
            ))
            .get();
    return buildReport(
      rows,
      range,
      accounts: {for (final a in await _db.select(_db.accounts).get()) a.id: a},
      banks: {for (final b in await _db.select(_db.banks).get()) b.id: b},
      sharedOnly: sharedOnly,
    );
  }
}
