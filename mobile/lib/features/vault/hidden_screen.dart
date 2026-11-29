import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/screen_guard.dart';
import '../../core/providers.dart';
import '../budgets/providers.dart';
import '../transactions/format.dart';
import '../transactions/providers.dart';
import 'true_budget.dart';
import 'providers.dart';
import 'unlock_dialog.dart';
import 'vault_database.dart';
import 'vault_session.dart';

/// Opens the private vault: asks for the PIN, then shows what was hidden, with Unhide. The
/// vault closes again when the screen is left or the app goes to the background.
Future<void> openHiddenVault(BuildContext context, WidgetRef ref) async {
  if (!await unlockVault(context, ref)) return;
  if (!context.mounted) return;
  await Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const HiddenScreen()));
}

class HiddenScreen extends ConsumerStatefulWidget {
  const HiddenScreen({super.key});
  @override
  ConsumerState<HiddenScreen> createState() => _HiddenScreenState();
}

class _HiddenScreenState extends ConsumerState<HiddenScreen>
    with WidgetsBindingObserver {
  List<HiddenTransaction>? _items;
  bool _true = false;
  VaultSession? _session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session?.lock();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _load() async {
    _session = await ref.read(vaultSessionProvider.future);
    final service = await ref.read(hideServiceProvider.future);
    final items = await service.list();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _unhide(HiddenTransaction h) async {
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
    await service.unhide(h.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return SecureScreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'Private vault',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          backgroundColor: PvColors.background,
          surfaceTintColor: Colors.transparent,
        ),
        body: items == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Hidden')),
                        ButtonSegment(value: true, label: Text('True budget')),
                      ],
                      selected: {_true},
                      onSelectionChanged: (v) =>
                          setState(() => _true = v.first),
                    ),
                  ),
                  Expanded(child: _true ? _TrueBudget(items) : _list(items)),
                ],
              ),
      ),
    );
  }

  Widget _list(List<HiddenTransaction> items) {
    return items.isEmpty
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Nothing hidden.\nOpen a transaction and tap Hide to move it here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: PvColors.muted, height: 1.4),
              ),
            ),
          )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final h in items)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      title: Text(h.merchant ?? 'Unknown'),
                      subtitle: Text(
                        '${formatDate(h.occurredAt)} · ${h.categoryName ?? 'Uncategorised'}',
                      ),
                      trailing: Text(
                        signedAmount(h.amountPaise, h.direction),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onTap: () => _unhide(h),
                    ),
                  ),
                ),
            ],
          );
  }
}

/// The month with hidden spending added back, and budgets measured against the true total.
class _TrueBudget extends ConsumerWidget {
  const _TrueBudget(this.hidden);
  final List<HiddenTransaction> hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider).now();
    final month = DateTime(now.year, now.month);
    final visible = ref.watch(transactionsProvider).asData?.value ?? const [];
    final budgets = ref.watch(budgetStatusesProvider).asData?.value ?? const [];
    final t = trueMonth(visible, hidden, month);
    final b = trueBudgets(budgets, hidden, month);
    Widget fig(String label, int paise) => Column(
      children: [
        Text(label, style: const TextStyle(color: PvColors.muted)),
        const SizedBox(height: 4),
        Text(
          '${paise < 0 ? '-' : ''}₹${formatRupees(paise.abs())}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ],
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              const Text(
                'This month, including hidden',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  fig('Earning', t.all.earningPaise),
                  fig('Spend', t.all.spendPaise),
                  fig('Savings', t.all.savingsPaise),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Hidden spending: ₹${formatRupees(t.hiddenSpendPaise)}',
                style: const TextStyle(color: PvColors.muted),
              ),
              for (final c in t.all.byCategory)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(child: Text(c.name)),
                      Text(
                        '₹${formatRupees(c.paise)}  ${t.all.percentOf(c)}%',
                        style: const TextStyle(color: PvColors.muted),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Budgets with hidden spending',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (b.isEmpty)
          const Text(
            'No budgets set.',
            style: TextStyle(color: PvColors.muted),
          ),
        for (final s in b)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      s.budget.categoryName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '₹${formatRupees(s.spentPaise)} of ₹${formatRupees(s.budget.limitPaise)} · ${s.percent}%',
                      style: const TextStyle(color: PvColors.muted),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (s.percent / 100).clamp(0.0, 1.0),
                  color: s.percent >= 100 ? PvColors.error : PvColors.primary,
                  backgroundColor: PvColors.background,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
