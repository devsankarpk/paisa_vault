import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import 'providers.dart';

String reasonTitle(TransferReason r) => switch (r) {
  TransferReason.ownAccounts => 'Between your own accounts',
  TransferReason.cardBill => 'Credit card bill payment',
  TransferReason.walletTopUp => 'Wallet top up',
};

String _reasonHelp(TransferReason r) => switch (r) {
  TransferReason.ownAccounts =>
    'The same amount left one account and arrived in another, close together.',
  TransferReason.cardBill =>
    'This looks like paying off your own credit card, not buying something.',
  TransferReason.walletTopUp =>
    'This looks like adding money to your own wallet.',
};

/// Saves the owner's answer, refreshes the lists and plans the month-end reminder again.
Future<void> answerTransfer(
  WidgetRef ref,
  SelfTransferReview r,
  bool yes,
) async {
  await (await ref.read(transferRepositoryProvider.future))
      .answer(r.id, yes: yes);
  ref.invalidate(transferItemsProvider);
  await rescheduleTransferReminder(ref);
}

/// Money that looks like it only moved between the owner's own places. "Yes, mine" takes it out
/// of spending totals and budgets; "No, spending" keeps it as spending.
class SelfTransfersScreen extends ConsumerWidget {
  const SelfTransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(transferItemsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Self transfers',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: items.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Center(child: Text('Could not load (${e.runtimeType})')),
        data: (d) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Moving your own money is not spending. Confirm these so they stay out of '
              'your totals and budgets. Nothing changes until you answer.',
              style: TextStyle(color: PvColors.muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            if (d.pending.isEmpty)
              const _Box(
                child: Text(
                  'Nothing to review right now.',
                  style: TextStyle(color: PvColors.muted),
                ),
              ),
            for (final i in d.pending) ...[
              PendingTransferCard(
                item: i,
                onYes: () => answerTransfer(ref, i.review, true),
                onNo: () => answerTransfer(ref, i.review, false),
              ),
              const SizedBox(height: 12),
            ],
            if (d.answered.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Answered',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              for (final i in d.answered) ...[
                _AnsweredRow(
                  item: i,
                  onChange: () => answerTransfer(
                    ref,
                    i.review,
                    i.review.answer != TransferAnswer.yes,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
}

class _LegRow extends StatelessWidget {
  const _LegRow(this.label, this.leg);
  final String label;
  final TransferLeg leg;

  @override
  Widget build(BuildContext context) {
    final t = leg.transaction;
    final what = [
      if (leg.accountLabel.isNotEmpty) leg.accountLabel,
      if (t.merchant != null && t.merchant!.isNotEmpty) t.merchant!,
      formatDate(t.occurredAt.toLocal()),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 44,
            child: Text(label, style: const TextStyle(color: PvColors.muted)),
          ),
          Expanded(child: Text(what, style: const TextStyle(height: 1.3))),
          const SizedBox(width: 8),
          Text(
            signedAmount(t.amountPaise, t.direction),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

List<Widget> _legs(TransferItem i) {
  final a = i.main;
  final b = i.paired;
  if (b == null) {
    return [
      _LegRow(a.transaction.direction == Direction.debit ? 'Out' : 'In', a),
    ];
  }
  final out = a.transaction.direction == Direction.debit ? a : b;
  final into = identical(out, a) ? b : a;
  return [_LegRow('Out', out), _LegRow('In', into)];
}

/// One suggestion with its reason, both legs and the two answer buttons.
class PendingTransferCard extends StatelessWidget {
  const PendingTransferCard({
    super.key,
    required this.item,
    required this.onYes,
    required this.onNo,
  });
  final TransferItem item;
  final VoidCallback onYes;
  final VoidCallback onNo;

  @override
  Widget build(BuildContext context) => _Box(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          reasonTitle(item.review.reason),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          _reasonHelp(item.review.reason),
          style: const TextStyle(color: PvColors.muted, height: 1.3),
        ),
        const SizedBox(height: 8),
        ..._legs(item),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: onYes,
                child: const Text('Yes, mine'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: onNo,
                child: const Text('No, spending'),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _AnsweredRow extends StatelessWidget {
  const _AnsweredRow({required this.item, required this.onChange});
  final TransferItem item;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final yes = item.review.answer == TransferAnswer.yes;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${reasonTitle(item.review.reason)} · ${yes ? 'Mine, not spending' : 'Counted as spending'}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          ..._legs(item),
          TextButton(
            onPressed: onChange,
            child: Text(
              yes ? 'Change to spending' : 'Change to my own transfer',
            ),
          ),
        ],
      ),
    );
  }
}
