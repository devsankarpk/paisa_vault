import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../backup/backup_screen.dart';
import '../categories/categories_screen.dart';
import '../categorise/rules_screen.dart';
import '../diagnostics/diagnostics_screen.dart';
import '../household/household_screen.dart';
import '../model/model_intro_screen.dart';
import '../model/model_status.dart';
import '../model/recheck_screen.dart';
import '../transfers/providers.dart';
import '../transfers/self_transfers_screen.dart';
import '../lock/lock_controller.dart';
import '../sms/raw_message_repository.dart';
import '../sms/shortcut_guide_screen.dart';
import '../sms/shortcut_health.dart';
import 'erase_action.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _erase(BuildContext context, WidgetRef ref) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Erase everything?'),
        content: const Text(
          'This deletes all transactions, saved messages, accounts and your PIN from this '
          'phone. It cannot be undone, and there is no copy anywhere else.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Erase everything',
              style: TextStyle(color: PvColors.error),
            ),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await eraseEverything(ref);
    // Back to the first-time screen: choose a new PIN.
    if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    await ref.read(lockControllerProvider.notifier).load();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: const Text(
        'Settings',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      backgroundColor: PvColors.background,
      surfaceTintColor: Colors.transparent,
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Card(
          title: 'Your data stays on this phone',
          body:
              'Bank messages are read and understood on this phone. Nothing is uploaded, '
              'and there is no account or server.\n\n'
              'Kept: transactions, accounts and categories, in an encrypted database.\n'
              'The original message text is kept for $_days days so transactions can be '
              're-checked, then deleted. Transactions stay.\n'
              'Never kept: card CVV.'
              '${ref.watch(modelManifestProvider).canDownload && !ref.watch(manualOnlyProvider) ? '\n\nThe only internet use is the one-time model download, and only if you choose it.' : ''}',
        ),
        if (ref.watch(modelManifestProvider).canDownload &&
            !ref.watch(manualOnlyProvider)) ...[
          const SizedBox(height: 16),
          _Card(
            title: 'On-device model',
            body: switch (ref.watch(modelStatusProvider).phase) {
              ModelPhase.ready => 'Installed. Shop names and categories are filled in on this phone.',
              ModelPhase.downloading || ModelPhase.verifying => 'Downloading.',
              _ => 'Not installed. The app works without it, with less accurate shop names and categories.',
            },
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ModelScreen()),
            ),
            child: const Text('Manage the model'),
          ),
        ],
        if (ref.watch(needsShortcutGuideProvider)) ...[
          const SizedBox(height: 16),
          _Card(
            title: 'Shortcuts automation',
            body: _lastText(
              ref.watch(lastBankMessageProvider).asData?.value,
              ref.watch(clockProvider).now(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => openShortcutGuide(context),
            child: const Text('Setup steps and test'),
          ),
        ],
        const SizedBox(height: 16),
        const _Card(
          title: 'Categories',
          body: 'Add your own categories, rename them or hide the ones you do not use.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const CategoriesScreen()),
          ),
          child: const Text('Manage categories'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const RulesScreen())),
          child: const Text('Merchant rules'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const RecheckScreen()),
          ),
          child: const Text('Re-check with the model'),
        ),
        const SizedBox(height: 16),
        _Card(
          title: 'Self transfers',
          body: _transferText(
            ref.watch(transferItemsProvider).asData?.value.pending.length,
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            // The month-end reminder needs notification permission; the phone asks only once.
            await rescheduleTransferReminder(ref, askPermission: true);
            if (!context.mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SelfTransfersScreen(),
              ),
            );
            ref.invalidate(transferItemsProvider);
          },
          child: const Text('Review self transfers'),
        ),
        const SizedBox(height: 16),
        const _Card(
          title: 'Household',
          body: 'Pair your partner\'s phone to share chosen transactions over your home Wi-Fi. No internet or server is used.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const HouseholdScreen()),
          ),
          child: const Text('Household sharing'),
        ),
        const SizedBox(height: 16),
        const _Card(
          title: 'Backup',
          body: 'Save an encrypted copy of your transactions, or restore one. Do this before you erase or change phone.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const BackupScreen())),
          child: const Text('Backup and restore'),
        ),
        const SizedBox(height: 16),
        const _Card(
          title: 'Diagnostics',
          body: 'How well messages are being read: counts and timings only, never amounts or message text.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen()),
          ),
          child: const Text('Open diagnostics'),
        ),
        const SizedBox(height: 16),
        const _Card(
          title: 'Erase everything',
          body: 'Deletes all data and your PIN from this phone and starts the app fresh.',
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => _erase(context, ref),
          style: OutlinedButton.styleFrom(foregroundColor: PvColors.error),
          child: const Text('Erase everything'),
        ),
      ],
    ),
  );
}

String _transferText(int? waiting) => waiting == null
    ? 'Moves between your own accounts, card bill payments and wallet top ups are not spending.'
    : waiting == 0
    ? 'No possible transfers to review. Moves between your own accounts are not spending.'
    : '$waiting possible self transfer${waiting == 1 ? '' : 's'} to review. They count as spending until you confirm.';

String _lastText(DateTime? last, DateTime now) {
  if (last == null) return 'No bank message has reached the app yet.';
  final d = daysSince(last, now);
  return 'Last bank message received ${d == 0
      ? 'today'
      : d == 1
      ? 'yesterday'
      : '$d days ago'}.';
}

final _days = RawMessageRepository.retention.inDays;

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(body, style: const TextStyle(color: PvColors.ink, height: 1.4)),
      ],
    ),
  );
}
