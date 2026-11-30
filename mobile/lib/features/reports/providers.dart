import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../transactions/providers.dart';
import 'report.dart';
import 'report_repository.dart';

/// The report for a range, given as (first day, last day). Built again whenever transactions
/// change, so an answer to a self transfer question shows in the totals at once.
final reportProvider = FutureProvider.autoDispose
    .family<Report, (DateTime, DateTime)>((ref, key) async {
      ref.watch(transactionsProvider);
      final db = await ref.watch(appDatabaseProvider.future);
      return ReportRepository(db).build(ReportRange(key.$1, key.$2));
    });
