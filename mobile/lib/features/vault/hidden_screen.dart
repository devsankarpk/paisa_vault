import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/screen_guard.dart';
import '../../core/providers.dart';
import '../budgets/providers.dart';
import '../transactions/format.dart';
import '../transactions/providers.dart';
import 'true_budget.dart';
import 'hidden_detail_screen.dart';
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
  int _tab = 0; // 0 hidden, 1 true budget, 2 activity
  List<VaultAuditEntry> _audit = const [];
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
    final audit = await _session!.openings();
    if (mounted) {
      setState(() {
        _items = items;
        _audit = audit;
      });
    }
  }

  Future<void> _open(HiddenTransaction h) async {
    final unhid = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => HiddenDetailScreen(item: h)),
    );
    if (unhid == true) await _load();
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
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 0, label: Text('Hidden')),
                        ButtonSegment(value: 1, label: Text('True budget')),
                        ButtonSegment(value: 2, label: Text('Activity')),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (v) => setState(() => _tab = v.first),
                    ),
                  ),
                  Expanded(
                    child: switch (_tab) {
                      1 => _TrueBudget(items),
                      2 => _activity(),
                      _ => _list(items),
                    },
                  ),
                ],
              ),
      ),
    );
  }

  /// Every time the vault was opened, newest first.
  Widget _activity() {
    String two(int n) => n.toString().padLeft(2, '0');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Each time the private vault was opened. If you see an opening you do not recognise, change your PIN.',
          style: TextStyle(color: PvColors.muted, height: 1.4),
        ),
        const SizedBox(height: 12),
        for (final a in _audit)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${formatDate(a.openedAt)}  ${two(a.openedAt.hour)}:${two(a.openedAt.minute)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  a.method == 'biometric' ? 'Face ID / fingerprint' : 'PIN',
                  style: const TextStyle(color: PvColors.muted),
                ),
              ],
            ),
          ),
      ],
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
                      onTap: () => _open(h),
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
