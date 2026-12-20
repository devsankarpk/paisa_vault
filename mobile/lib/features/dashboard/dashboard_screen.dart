import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../budgets/budgets_screen.dart';
import '../household/providers.dart'
    show ViewScope, householdViewProvider, viewScopeProvider;
import '../household/scope_switch.dart';
import '../reports/providers.dart' show ReportSliceKey;
import '../reports/report.dart' show ReportRange, ReportSlice;
import '../reports/report_detail_screen.dart';
import '../reports/reports_screen.dart' show rangeText;
import '../transactions/format.dart';
import '../transactions/providers.dart';
import 'month_summary.dart';

const _names = [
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
const _palette = [
  Color(0xFFFBBF24),
  Color(0xFF6B8DFD),
  Color(0xFF2E3A59),
  Color(0xFF5BD0F4),
  Color(0xFFA99BF0),
  Color(0xFFF08A8A),
  Color(0xFF7CCB9B),
];

/// Earning, spend and savings for a month, with spending split by category.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  DateTime? _month;

  /// Shows the transactions behind a figure or category of [month].
  void _open(DateTime month, String title, ReportSlice slice, {String? key}) {
    final range = ReportRange.month(month);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportDetailScreen(
          title: title,
          period: rangeText(range),
          query: ReportSliceKey(range.start, range.lastDay, slice, key: key),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider).now();
    final thisMonth = DateTime(now.year, now.month);
    final month = _month ?? thisMonth;
    final household = ref.watch(viewScopeProvider) == ViewScope.household;
    final all = household
        ? ref.watch(householdViewProvider).asData?.value.rows ?? const []
        : ref.watch(transactionsProvider).asData?.value ?? const [];
    final s = summariseMonth(all, month);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Dashboard',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const ScopeSwitch(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Earlier month',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(
                  () => _month = DateTime(month.year, month.month - 1),
                ),
              ),
              Text(
                '${_names[month.month - 1]} ${month.year}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: 'Later month',
                icon: const Icon(Icons.chevron_right),
                onPressed: month.isBefore(thisMonth)
                    ? () => setState(
                        () => _month = DateTime(month.year, month.month + 1),
                      )
                    : null,
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: s.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      'Nothing recorded this month.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: PvColors.muted),
                    ),
                  )
                : Column(
                    children: [
                      SizedBox(
                        width: 200,
                        height: 200,
                        child: CustomPaint(
                          painter: _Donut(s),
                          child: Center(
                            child: Text(
                              'Spend',
                              style: const TextStyle(color: PvColors.muted),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _Figure(
                            'Earning',
                            s.earningPaise,
                            PvColors.primary,
                            onTap: () =>
                                _open(month, 'Earning', ReportSlice.earning),
                          ),
                          _Figure(
                            'Spend',
                            s.spendPaise,
                            const Color(0xFFB7791F),
                            onTap: () =>
                                _open(month, 'Spend', ReportSlice.spend),
                          ),
                          _Figure(
                            'Savings',
                            s.savingsPaise,
                            s.savingsPaise < 0 ? PvColors.error : PvColors.ink,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      for (var i = 0; i < s.byCategory.length; i++)
                        _CategoryRow(
                          color: _palette[i % _palette.length],
                          name: s.byCategory[i].name,
                          detail:
                              '₹${formatRupees(s.byCategory[i].paise)}  ${s.percentOf(s.byCategory[i])}%',
                          onTap: () => _open(
                            month,
                            s.byCategory[i].name,
                            ReportSlice.category,
                            key: s.byCategory[i].name,
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const BudgetsScreen()),
            ),
            child: const Text('Budgets'),
          ),
        ],
      ),
    );
  }
}

/// One category: a coloured dot, its name, the amount and share, and a chevron. Tap shows the
/// transactions behind it.
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.color,
    required this.name,
    required this.detail,
    required this.onTap,
  });
  final Color color;
  final String name;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$name, $detail. Show the transactions',
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(name)),
            Text(detail, style: const TextStyle(color: PvColors.muted)),
            const Icon(Icons.chevron_right, size: 20, color: PvColors.muted),
          ],
        ),
      ),
    ),
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.paise, this.color, {this.onTap});
  final String label;
  final int paise;
  final Color color;

  /// Shows the transactions behind this figure. Null: not tappable (Savings is a sum).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final amount = '${paise < 0 ? '-' : ''}₹${formatRupees(paise.abs())}';
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Column(
        children: [
          Text(label, style: const TextStyle(color: PvColors.muted)),
          const SizedBox(height: 4),
          Text(
            amount,
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (onTap != null)
            const Text(
              'See all',
              style: TextStyle(color: PvColors.muted, fontSize: 12),
            ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: '$label, $amount. Show the transactions',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: content,
        ),
      ),
    );
  }
}

class _Donut extends CustomPainter {
  _Donut(this.s);
  final MonthSummary s;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(14, 14, size.width - 28, size.height - 28);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 28;
    var start = -math.pi / 2;
    for (var i = 0; i < s.byCategory.length; i++) {
      final sweep = 2 * math.pi * s.byCategory[i].paise / s.spendPaise;
      paint.color = _palette[i % _palette.length];
      canvas.drawArc(rect, start, math.max(sweep - 0.02, 0.01), false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_Donut old) => old.s != s;
}
