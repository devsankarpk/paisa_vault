import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import '../transactions/transactions_screen.dart' show TransactionTile;
import '../household/household_ledger.dart';
import '../household/providers.dart' show householdViewProvider;
import 'providers.dart';

/// The transactions behind one figure or line of a report: Earning, Spend, a category, a
/// merchant or a card. The count and total at the top are the figure that was tapped.
class ReportDetailScreen extends ConsumerWidget {
  const ReportDetailScreen({
    super.key,
    required this.title,
    required this.period,
    required this.query,
  });

  /// "Earning", "Spend", or the category, merchant or card name.
  final String title;

  /// The report period as text, for example "1 Dec 2026 to 31 Dec 2026".
  final String period;
  final ReportSliceKey query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(reportRowsProvider(query));
    final who =
        ref.watch(householdViewProvider).asData?.value.partnerName ?? const {};
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: rows.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Center(child: Text('Could not load these (${e.runtimeType})')),
        data: (list) {
          final total = list.fold<int>(0, (a, t) => a + t.amountPaise);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Text(
                period,
                textAlign: TextAlign.center,
                style: const TextStyle(color: PvColors.muted),
              ),
              const SizedBox(height: 8),
              Semantics(
                container: true,
                child: Text(
                  list.isEmpty
                      ? 'Nothing in this period.'
                      : '${list.length} transaction${list.length == 1 ? '' : 's'}, '
                            'total ₹${formatRupees(total)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (final t in list) ...[
                TransactionTile(
                  t,
                  paidBy: HouseholdLedger.isPartner(t)
                      ? who[t.id] ?? 'Partner'
                      : null,
                ),
                const SizedBox(height: 8),
              ],
            ],
          );
        },
      ),
    );
  }
}
