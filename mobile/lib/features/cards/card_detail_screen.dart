import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/screen_guard.dart';

import '../transactions/format.dart';
import '../vault/providers.dart';
import '../vault/unlock_dialog.dart';
import 'add_card_screen.dart';
import 'bill_setup_screen.dart';
import 'card_labels.dart';
import 'full_number_section.dart';
import 'providers.dart';

/// One card. The full number is hidden until the owner proves who they are.
class CardDetailScreen extends ConsumerWidget {
  const CardDetailScreen({super.key, required this.cardId});
  final int cardId;

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove this card?'),
        content: const Text(
          'The card, its bill reminders and any saved full number or PIN are removed. '
          'Your transactions stay. You will be asked for your PIN to clear the saved details.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: PvColors.error),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // The saved number and PIN live in the vault, so the owner opens it to delete them. If they
    // cancel, the card stays and nothing is left half removed.
    if (!await unlockVault(context, ref)) return;
    final session = await ref.read(vaultSessionProvider.future);
    try {
      await (await ref.read(cardSecretStoreProvider.future)).delete(cardId);
    } finally {
      await session.lock();
    }
    await (await ref.read(cardRepositoryProvider.future)).remove(cardId);
    await rescheduleBillReminders(ref);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(cardsProvider).asData?.value ?? const [];
    final found = entries.where((e) => e.card.id == cardId);
    if (found.isEmpty) return const Scaffold(body: SizedBox.shrink());
    final e = found.first;
    final c = e.card;
    final bill = ref.watch(billProvider(cardId)).asData?.value;
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: PvColors.muted)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '${e.bankName} ${maskedLast4(c.last4)}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          backgroundColor: PvColors.background,
          surfaceTintColor: Colors.transparent,
          actions: [
            IconButton(
              tooltip: 'Edit card',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AddCardScreen(editing: e),
                ),
              ),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  row('Bank', e.bankName),
                  row('Card', maskedLast4(c.last4)),
                  row('Type', cardTypeLabel(c.type)),
                  row('Network', networkLabel(c.network)),
                  row('Expiry', expiryLabel(c)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FullNumberSection(cardId: cardId),
            if (c.type == CardType.credit) ...[
              const SizedBox(height: 20),
              const Text(
                'Bill reminder',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              if (bill == null)
                const Text(
                  'Not set up. Add the statement and due dates to get reminders.',
                  style: TextStyle(color: PvColors.muted),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    children: [
                      row('Statement', dayLabel(bill.statementDay)),
                      row('Payment due', dayLabel(bill.dueDay)),
                      row(
                        'Credit limit',
                        bill.creditLimitPaise == null
                            ? 'Not entered'
                            : '₹${formatRupees(bill.creditLimitPaise!)}',
                      ),
                      row(
                        'Remind',
                        bill.reminderDays.isEmpty
                            ? 'No reminders'
                            : '${bill.reminderDays.split(',').join(', ')} days before',
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BillSetupScreen(cardId: cardId),
                  ),
                ),
                child: Text(
                  bill == null
                      ? 'Set up bill reminder'
                      : 'Change bill reminder',
                ),
              ),
            ],
            const SizedBox(height: 24),
            TextButton(
              onPressed: () => _remove(context, ref),
              child: const Text(
                'Remove card',
                style: TextStyle(color: PvColors.error),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
