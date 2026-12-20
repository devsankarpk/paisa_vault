import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../../core/providers.dart';
import '../../services/notifier.dart';
import '../sms/shortcut_guide_screen.dart';
import '../sms/shortcut_health.dart';
import '../cards/cards_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../categorise/ask_screen.dart';
import '../model/model_intro_screen.dart';
import '../model/model_status.dart';
import '../search/search_screen.dart';
import '../vault/hidden_screen.dart';
import '../household/providers.dart';
import '../household/shared_screen.dart';
import '../voice/voice_entry_screen.dart';
import 'add_cash_screen.dart';
import 'add_message_screen.dart';
import '../reports/reports_screen.dart';
import '../settings/settings_screen.dart';
import 'format.dart';
import 'providers.dart';
import 'signing_expiry.dart';
import 'transaction_detail_screen.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  /// The month being shown (first day). Starts on the current month.
  DateTime? _month;

  @override
  void initState() {
    super.initState();
    // A notification tapped while the app was closed or locked is waiting for this screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openTarget(ref.read(notificationTargetProvider));
    });
  }

  /// Opens the screen a tapped notification asked for, once.
  void _openTarget(String? target) {
    if (target != askNotificationPayload) return;
    ref.read(notificationTargetProvider.notifier).set(null);
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AskScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    ref.listen<String?>(notificationTargetProvider, (_, t) => _openTarget(t));
    final now = ref.watch(clockProvider).now();
    final month = _month ?? DateTime(now.year, now.month);
    final list = ref.watch(transactionsProvider);
    return Scaffold(
      appBar: AppBar(
        // Long-press the title to open the private vault (not shown anywhere else).
        title: GestureDetector(
          onLongPress: () => openHiddenVault(context, ref),
          behavior: HitTestBehavior.opaque,
          // Full toolbar height, so the long-press area is a proper touch target.
          child: const SizedBox(
            height: kToolbarHeight,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Transactions',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: 'Dashboard',
            icon: const Icon(Icons.insights_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DashboardScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Reports',
            icon: const Icon(Icons.bar_chart_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ReportsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Cards',
            icon: const Icon(Icons.credit_card_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CardsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: ref.watch(manualOnlyProvider) ? 'Add transaction' : 'Add',
            icon: const Icon(Icons.add),
            onSelected: (v) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => switch (v) {
                  'cash' => const AddCashScreen(),
                  'voice' => const VoiceEntryScreen(),
                  _ => const AddMessageScreen(),
                },
              ),
            ),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'cash',
                child: Text('Add a transaction by hand'),
              ),
              const PopupMenuItem(value: 'voice', child: Text('Add by voice')),
              // An iPad reads no SMS, so it has no bank SMS entry.
              if (!ref.read(manualOnlyProvider))
                const PopupMenuItem(
                  value: 'sms',
                  child: Text('Add a bank SMS'),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const _SigningBanner(),
          const _ShortcutBanner(),
          const _ModelBanner(),
          const _AskBanner(),
          _monthBar(month, now, list.asData?.value ?? const []),
          Expanded(child: _body(list, month)),
        ],
      ),
    );
  }

  bool _inMonth(Transaction t, DateTime month) =>
      _inMonthAt(t.occurredAt, month);

  bool _inMonthAt(DateTime at, DateTime month) {
    final d = at.toLocal();
    return d.year == month.year && d.month == month.month;
  }

  /// Arrows to move between months. You cannot go past the current month, or past the month
  /// of the newest transaction if one is dated later (a phone with a wrong date).
  Widget _monthBar(DateTime month, DateTime now, List<Transaction> all) {
    var last = DateTime(now.year, now.month);
    for (final t in all) {
      final d = t.occurredAt.toLocal();
      final m = DateTime(d.year, d.month);
      if (m.isAfter(last)) last = m;
    }
    final canNext = month.isBefore(last);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () =>
                setState(() => _month = DateTime(month.year, month.month - 1)),
          ),
          Expanded(
            child: Text(
              '${_monthNames[month.month - 1]} ${month.year}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: canNext
                ? () => setState(
                    () => _month = DateTime(month.year, month.month + 1),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Widget _body(AsyncValue<List<Transaction>> list, DateTime month) {
    // What the partner shared, newest first. Shown in the list with another colour; never
    // counted in this phone's own totals or budgets.
    final shared =
        [
          for (final e
              in ref.watch(sharedEntriesProvider).asData?.value ??
                  const <SharedEntry>[])
            if (_inMonthAt(e.transaction.occurredAt, month)) e,
        ]..sort(
          (a, b) =>
              b.transaction.occurredAt.compareTo(a.transaction.occurredAt),
        );
    return list.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load transactions')),
      data: (all) {
        if (all.isEmpty && shared.isEmpty) return const _Empty();
        final own = [
          for (final t in all)
            if (_inMonth(t, month)) t,
        ];
        // Merge two lists that are each newest first; on a tie your own comes first.
        final rows = <Widget>[];
        var i = 0, j = 0;
        while (i < own.length || j < shared.length) {
          final takeOwn =
              j >= shared.length ||
              (i < own.length &&
                  !own[i].occurredAt.isBefore(
                    shared[j].transaction.occurredAt,
                  ));
          rows.add(
            takeOwn ? TransactionTile(own[i++]) : SharedTile(shared[j++]),
          );
        }
        if (rows.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                'No transactions in ${_monthNames[month.month - 1]} ${month.year}.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: PvColors.muted, height: 1.4),
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: rows.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, k) => rows[k],
        );
      },
    );
  }
}

/// Warns before a free-account build stops working (7 days after it was signed).
class _SigningBanner extends ConsumerWidget {
  const _SigningBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(signingDaysLeftProvider).asData?.value;
    if (days == null || days > signingWarnDays) return const SizedBox.shrink();
    final text = days < 0
        ? 'This build has expired. New bank SMS are not being saved. Reinstall it from the Mac.'
        : days == 0
        ? 'This build expires today. Reinstall it from the Mac.'
        : 'This build expires in $days day${days == 1 ? '' : 's'}. Reinstall it from the Mac.';
    return Container(
      width: double.infinity,
      color: const Color(0xFFFDEBEB),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(
        text,
        style: const TextStyle(
          color: PvColors.error,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Tells the user how many transactions are waiting for a category.
class _AskBanner extends ConsumerWidget {
  const _AskBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(uncategorisedProvider).asData?.value.length ?? 0;
    if (n == 0) return const SizedBox.shrink();
    return InkWell(
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const AskScreen())),
      child: Container(
        width: double.infinity,
        color: const Color(0xFFE8EEFF),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(
          '$n transaction${n == 1 ? '' : 's'} need${n == 1 ? 's' : ''} a category. Tap to answer.',
          style: const TextStyle(
            color: PvColors.primaryText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Offers the on-device model download after the user chose "Not now", and shows its progress.
class _ModelBanner extends ConsumerWidget {
  const _ModelBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(manualOnlyProvider) ||
        !ref.watch(modelManifestProvider).canDownload) {
      return const SizedBox.shrink();
    }
    final status = ref.watch(modelStatusProvider);
    final text = switch (status.phase) {
      ModelPhase.notInstalled => 'Download the on-device model for better shop names and categories. Tap to learn more.',
      ModelPhase.downloading =>
        'Downloading the model: ${(status.fraction * 100).round()}%. Tap to see.',
      ModelPhase.verifying => 'Checking the downloaded model.',
      ModelPhase.failed => 'The model download stopped. Tap to try again.',
      _ => null,
    };
    if (text == null) return const SizedBox.shrink();
    return InkWell(
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const ModelScreen())),
      child: Container(
        width: double.infinity,
        color: const Color(0xFFE8EEFF),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(
          text,
          style: const TextStyle(
            color: PvColors.primaryText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// iPhone only: warns when no bank SMS has reached the app, or none for a week, since a
/// Shortcuts automation that stops running gives no error.
class _ShortcutBanner extends ConsumerWidget {
  const _ShortcutBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(needsShortcutGuideProvider)) return const SizedBox.shrink();
    final loaded = ref.watch(lastBankMessageProvider);
    if (!loaded.hasValue) return const SizedBox.shrink();
    final last = loaded.value;
    final now = ref.watch(clockProvider).now();
    final text = switch (shortcutHealth(last, now)) {
      ShortcutHealth.ok => null,
      ShortcutHealth.neverReceived => 'No bank SMS has reached the app yet. Tap to check your Shortcuts setup.',
      ShortcutHealth.stale =>
        'No bank SMS for ${daysSince(last!, now)} days. If you had bank transactions, tap to check your Shortcuts setup.',
    };
    if (text == null) return const SizedBox.shrink();
    return InkWell(
      onTap: () => openShortcutGuide(context),
      child: Container(
        width: double.infinity,
        color: const Color(0xFFFDF6E3),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(
          text,
          style: const TextStyle(
            color: Color(0xFFA06A10),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Text(
        'No transactions yet.\nNew bank SMS will appear here.',
        textAlign: TextAlign.center,
        style: TextStyle(color: PvColors.muted, fontSize: 16, height: 1.4),
      ),
    ),
  );
}

class TransactionTile extends StatelessWidget {
  const TransactionTile(this.t, {super.key, this.paidBy});
  final Transaction t;

  /// Set for a transaction from your partner (household view): shown in the line under the
  /// merchant, and the tile does not open an editor because it is not yours to change.
  final String? paidBy;

  @override
  Widget build(BuildContext context) {
    final needs = t.status == TransactionStatus.pleaseConfirm;
    final title = t.merchant ?? (needs ? 'Unknown merchant' : 'Transaction');
    final sub = [
      formatDate(t.occurredAt),
      if (t.bankCode != null) t.bankCode!,
      if (t.last4 != null) '••${t.last4}',
      if (paidBy != null) 'Paid by $paidBy',
    ].join(' · ');
    final credit = t.direction == Direction.credit;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: paidBy != null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TransactionDetailScreen(id: t.id),
                ),
              ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sub,
                      style: const TextStyle(
                        color: PvColors.muted,
                        fontSize: 13,
                      ),
                    ),
                    if (needs)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Please check',
                          style: TextStyle(
                            color: Color(0xFFA06A10),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                signedAmount(t.amountPaise, t.direction),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: credit ? const Color(0xFF1E8E5A) : PvColors.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A transaction your partner shared. A purple edge, a tinted card and "Shared by" tell it
/// apart from your own. Tapping opens the shared list. It is not in this phone's totals.
class SharedTile extends StatelessWidget {
  const SharedTile(this.entry, {super.key});
  final SharedEntry entry;

  static const _tint = Color(0xFFF1ECFF);
  static const _edge = Color(0xFF7A5AD6);
  static const _label = Color(0xFF5B3FB5);

  @override
  Widget build(BuildContext context) {
    final t = entry.transaction;
    final credit = t.direction == Direction.credit;
    return Material(
      color: _tint,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SharedScreen())),
        child: Container(
          decoration: const BoxDecoration(
            border: Border(left: BorderSide(color: _edge, width: 5)),
          ),
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.merchant ?? 'Transaction',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${formatDate(t.occurredAt)} · ${t.categoryName ?? 'Uncategorised'}',
                      style: const TextStyle(
                        color: PvColors.muted,
                        fontSize: 13,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Shared by ${entry.who}',
                        style: const TextStyle(
                          color: _label,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                signedAmount(t.amountPaise, t.direction),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: credit ? const Color(0xFF1E8E5A) : PvColors.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
