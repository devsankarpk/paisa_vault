import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import '../transactions/rule_amount.dart';
import 'home_budget.dart';
import 'providers.dart';

/// The household's combined spending this month, per shared category. Personal budgets, and
/// anything that is not shared or is hidden, are not part of it.
class HomeBudgetScreen extends ConsumerWidget {
  const HomeBudgetScreen({super.key});

  Future<void> _setLimit(
    BuildContext context,
    WidgetRef ref,
    HomeBudgetRow row,
  ) async {
    final text = TextEditingController(
      text: row.limitPaise == null
          ? ''
          : formatRupees(row.limitPaise!)
                .replaceAll(',', '')
                .replaceAll(RegExp(r'\.00$'), ''),
    );
    final result = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('${row.category} home budget'),
        content: TextField(
          controller: text,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Monthly limit for both of you (₹)',
            helperText: 'Kept on this phone. Set the same figure on both.',
          ),
        ),
        actions: [
          if (row.limitPaise != null)
            TextButton(
              onPressed: () => Navigator.pop(context, 0),
              child: const Text('Remove'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final paise = rupeesToPaise(text.text);
              if (paise != null && paise > 0) Navigator.pop(context, paise);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    text.dispose();
    if (result == null) return;
    final budget = await ref.read(homeBudgetProvider.future);
    await budget.setLimit(row.category, result);
    ref.invalidate(homeBudgetRowsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(homeBudgetRowsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Home budget',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: rows.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Center(child: Text('Could not load (${e.runtimeType})')),
        data: (list) => list.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'Nothing here yet.\nChoose the categories you share on the Household screen. '
                    'Spending in them, yours and your partner\'s, adds up here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: PvColors.muted,
                      fontSize: 16,
                      height: 1.4,
                    ),
                  ),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: list.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  if (i == list.length) {
                    return const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Only shared transactions count. Your personal budgets, unshared '
                        'and hidden transactions are not included.',
                        style: TextStyle(color: PvColors.muted, height: 1.4),
                      ),
                    );
                  }
                  final r = list[i];
                  final over = r.percent >= 100;
                  return Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => _setLimit(context, ref, r),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    r.category,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  r.limitPaise == null
                                      ? 'No limit'
                                      : '${r.percent}%',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: over ? PvColors.error : PvColors.ink,
                                  ),
                                ),
                              ],
                            ),
                            if (r.limitPaise != null) ...[
                              const SizedBox(height: 8),
                              LinearProgressIndicator(
                                value: (r.percent / 100).clamp(0.0, 1.0),
                                minHeight: 8,
                                borderRadius: BorderRadius.circular(4),
                                color: over ? PvColors.error : PvColors.primary,
                                backgroundColor: const Color(0xFFE8EEFF),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              r.limitPaise == null
                                  ? '₹${formatRupees(r.totalPaise)} this month'
                                  : '₹${formatRupees(r.totalPaise)} of ₹${formatRupees(r.limitPaise!)} this month',
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'You ₹${formatRupees(r.minePaise)}  ·  Partner ₹${formatRupees(r.partnerPaise)}',
                              style: const TextStyle(color: PvColors.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
