import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart' show AppDatabase, Transaction;
import '../../core/providers.dart';
import '../household/providers.dart';
import '../transactions/providers.dart';
import 'report.dart';
import 'report_repository.dart';

/// Reads your own transactions, or the household's when the switch is on Household.
Future<ReportRepository> _repository(Ref ref, AppDatabase db) async {
  if (ref.watch(viewScopeProvider) == ViewScope.household) {
    final view = await ref.watch(householdViewProvider.future);
    return ReportRepository(db, rows: view.rows);
  }
  return ReportRepository(db);
}

/// The report for a range, given as (first day, last day). Built again whenever transactions
/// change, so an answer to a self transfer question shows in the totals at once.
final reportProvider = FutureProvider.autoDispose
    .family<Report, (DateTime, DateTime)>((ref, key) async {
      ref.watch(transactionsProvider);
      final db = await ref.watch(appDatabaseProvider.future);
      final repo = await _repository(ref, db);
      return repo.build(ReportRange(key.$1, key.$2));
    });

/// What was tapped on a report: which part, for which range.
class ReportSliceKey {
  const ReportSliceKey(
    this.from,
    this.to,
    this.slice, {
    this.key,
    this.accountId,
  });
  final DateTime from;
  final DateTime to;
  final ReportSlice slice;
  final String? key;
  final int? accountId;

  @override
  bool operator ==(Object other) =>
      other is ReportSliceKey &&
      other.from == from &&
      other.to == to &&
      other.slice == slice &&
      other.key == key &&
      other.accountId == accountId;

  @override
  int get hashCode => Object.hash(from, to, slice, key, accountId);
}

/// The transactions behind a tapped figure. Built again when transactions change, so a
/// corrected category moves the row out of the list at once.
final reportRowsProvider = FutureProvider.autoDispose
    .family<List<Transaction>, ReportSliceKey>((ref, k) async {
      ref.watch(transactionsProvider);
      final db = await ref.watch(appDatabaseProvider.future);
      final repo = await _repository(ref, db);
      return repo.transactions(
        ReportRange(k.from, k.to),
        k.slice,
        key: k.key,
        accountId: k.accountId,
      );
    });
