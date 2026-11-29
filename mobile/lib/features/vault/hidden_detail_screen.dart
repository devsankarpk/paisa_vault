import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/screen_guard.dart';
import '../transactions/format.dart';
import 'providers.dart';
import 'vault_database.dart';

/// One hidden transaction, with everything the vault kept. The original SMS text is not here:
/// it is blanked when a transaction is hidden. Pops with true after Unhide.
class HiddenDetailScreen extends ConsumerWidget {
  const HiddenDetailScreen({super.key, required this.item});
  final HiddenTransaction item;

  Future<void> _unhide(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Show in the normal list?'),
        content: const Text(
          'It will appear in your lists, totals, budgets and search again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Unhide'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final service = await ref.read(hideServiceProvider.future);
    await service.unhide(item.id);
    if (context.mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = item;
    Widget row(String label, String? value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: const TextStyle(color: PvColors.muted)),
          ),
          Expanded(
            child: Text(
              value ?? 'Not recorded',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: value == null ? PvColors.muted : PvColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'Hidden transaction',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          backgroundColor: PvColors.background,
          surfaceTintColor: Colors.transparent,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  row('Amount', signedAmount(h.amountPaise, h.direction)),
                  row(
                    'Type',
                    h.direction == Direction.debit
                        ? 'Money out (debit)'
                        : 'Money in (credit)',
                  ),
                  row('Date', formatDate(h.occurredAt)),
                  row('Merchant', h.merchant),
                  row('Category', h.categoryName),
                  row('Bank', h.bankCode),
                  row('Account', accountKindLabel(h.accountKind)),
                  row('Last 4 digits', h.last4),
                  row('Channel', h.channel),
                  row('Reference', h.reference),
                  if (h.note != null) row('Note', h.note),
                  row('Hidden on', formatDate(h.createdAt)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'The original message text is not kept for hidden transactions.',
              style: TextStyle(color: PvColors.muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => _unhide(context, ref),
              child: const Text('Unhide'),
            ),
          ],
        ),
      ),
    );
  }
}
