import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import '../transfers/providers.dart';
import '../transfers/self_transfers_screen.dart';
import 'providers.dart';
import 'report.dart';
import 'report_gate.dart';

const _palette = [
  Color(0xFFFBBF24),
  Color(0xFF6B8DFD),
  Color(0xFF2E3A59),
  Color(0xFF5BD0F4),
  Color(0xFFA99BF0),
  Color(0xFFF08A8A),
  Color(0xFF7CCB9B),
];

const _short = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _money(int paise) =>
    '${paise < 0 ? '-' : ''}₹${formatRupees(paise.abs())}';

String rangeText(ReportRange r) =>
    '${formatDate(r.start)} to ${formatDate(r.lastDay)}';

/// Spending reports for a month or any date range. Before totals are shown, the owner is asked
/// about possible transfers between their own accounts in that range, so they are not counted as
/// spending. The question comes every time a report is made.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  DateTime? _from;
  DateTime? _to;
  bool _custom = false;

  /// True once the owner chose "Show the report anyway" for the report on screen.
  bool _skipped = false;

  void _pick(DateTime from, DateTime to, {bool custom = false}) => setState(() {
    _from = from;
    _to = to;
    _custom = custom;
    _skipped = false; // a new report asks again
  });

  Future<void> _pickCustom(DateTime now) async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _from == null || _to == null
          ? null
          : DateTimeRange(start: _from!, end: _to!),
    );
    if (picked != null && mounted) {
      _pick(picked.start, picked.end, custom: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider).now();
    final thisMonth = DateTime(now.year, now.month);
    final months = [
      for (var i = 0; i < 12; i++)
        DateTime(thisMonth.year, thisMonth.month - i),
    ];
    final range = _from == null
        ? ReportRange.month(thisMonth)
        : ReportRange(_from!, _to!);
    final isMonth =
        !_custom &&
        range.start == DateTime(range.start.year, range.start.month) &&
        range.lastDay == DateTime(range.start.year, range.start.month + 1, 0);

    final pendingAsync = ref.watch(transferItemsProvider);
    final report = ref.watch(reportProvider((range.start, range.lastDay)));

    Widget body;
    final pending = pendingAsync.asData == null
        ? null
        : unconfirmedInRange(pendingAsync.asData!.value.pending, range);
    if (pending == null || !report.hasValue) {
      body = report.hasError
          ? Center(
              child: Text(
                'Could not build the report (${report.error.runtimeType})',
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else if (pending.isNotEmpty && !_skipped) {
      body = _Gate(
        items: pending,
        onShow: () => setState(() => _skipped = true),
      );
    } else {
      body = _ReportBody(
        report: report.requireValue,
        unconfirmed: pending.length,
        onReview: () => setState(() => _skipped = false),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Reports',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (final m in months)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('${_short[m.month - 1]} ${m.year}'),
                      selected:
                          isMonth &&
                          range.start.year == m.year &&
                          range.start.month == m.month,
                      onSelected: (_) =>
                          _pick(m, DateTime(m.year, m.month + 1, 0)),
                    ),
                  ),
                ChoiceChip(
                  label: Text(_custom ? rangeText(range) : 'Custom range'),
                  selected: _custom,
                  onSelected: (_) => _pickCustom(now),
                ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// The question before totals: these look like your own money moving. Totals appear once each
/// one is answered, or when the owner chooses to see the report anyway.
class _Gate extends ConsumerWidget {
  const _Gate({required this.items, required this.onShow});
  final List<TransferItem> items;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(
        'These look like transfers between your own accounts. Confirm?',
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 6),
      const Text(
        'Moving your own money is not spending. Answer each one and the report is shown '
        'without them counted.',
        style: TextStyle(color: PvColors.muted, height: 1.4),
      ),
      const SizedBox(height: 12),
      for (final i in items) ...[
        PendingTransferCard(
          item: i,
          onYes: () => answerTransfer(ref, i.review, true),
          onNo: () => answerTransfer(ref, i.review, false),
        ),
        const SizedBox(height: 12),
      ],
      TextButton(
        onPressed: onShow,
        child: const Text('Show the report anyway'),
      ),
      const Text(
        'The ones you skip are counted as spending.',
        textAlign: TextAlign.center,
        style: TextStyle(color: PvColors.muted, fontSize: 12),
      ),
    ],
  );
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(title!, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
        ],
        child,
      ],
    ),
  );
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({
    required this.report,
    required this.unconfirmed,
    required this.onReview,
  });
  final Report report;
  final int unconfirmed;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final r = report;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Text(
          rangeText(r.range),
          textAlign: TextAlign.center,
          style: const TextStyle(color: PvColors.muted),
        ),
        const SizedBox(height: 8),
        if (unconfirmed > 0)
          _Box(
            title: null,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$unconfirmed possible self transfer${unconfirmed == 1 ? '' : 's'} '
                    'counted as spending.',
                    style: const TextStyle(height: 1.3),
                  ),
                ),
                TextButton(onPressed: onReview, child: const Text('Review')),
              ],
            ),
          ),
        if (r.isEmpty)
          const _Box(
            title: null,
            child: Text(
              'Nothing recorded in this period.',
              style: TextStyle(color: PvColors.muted),
            ),
          )
        else ...[
          _Box(
            title: null,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _Figure('Earning', r.earningPaise, PvColors.primary),
                _Figure('Spend', r.spendPaise, const Color(0xFFB7791F)),
                _Figure(
                  'Savings',
                  r.savingsPaise,
                  r.savingsPaise < 0 ? PvColors.error : PvColors.ink,
                ),
              ],
            ),
          ),
          if (r.byCategory.isNotEmpty)
            _Box(
              title: 'Where it went',
              child: Column(
                children: [
                  Center(
                    child: SizedBox(
                      width: 180,
                      height: 180,
                      child: CustomPaint(
                        painter: _Donut(r),
                        child: Center(
                          child: Text(
                            _money(r.spendPaise),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < r.byCategory.length; i++)
                    _Line(
                      color: _palette[i % _palette.length],
                      name: r.byCategory[i].name,
                      detail:
                          '${_money(r.byCategory[i].paise)}  ${r.percentOf(r.byCategory[i].paise)}%',
                    ),
                ],
              ),
            ),
          if (r.topMerchants.isNotEmpty)
            _Box(
              title: 'Top merchants',
              child: Column(
                children: [
                  for (final m in r.topMerchants)
                    _Line(
                      name: m.name,
                      detail:
                          '${_money(m.paise)}  ·  ${m.count} payment${m.count == 1 ? '' : 's'}',
                    ),
                ],
              ),
            ),
          if (r.byCard.isNotEmpty)
            _Box(
              title: 'By card and account',
              child: Column(
                children: [
                  for (final c in r.byCard)
                    _Line(name: c.label, detail: _money(c.paise)),
                ],
              ),
            ),
          if (r.excludedTransfers > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${r.excludedTransfers} payment${r.excludedTransfers == 1 ? '' : 's'} '
                '(${_money(r.excludedTransferPaise)}) between your own accounts, card bills '
                'and wallet top ups are not counted.',
                style: const TextStyle(color: PvColors.muted, height: 1.4),
              ),
            ),
        ],
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.name, required this.detail, this.color});
  final String name;
  final String detail;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        if (color != null) ...[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(child: Text(name)),
        const SizedBox(width: 8),
        Text(detail, style: const TextStyle(color: PvColors.muted)),
      ],
    ),
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.paise, this.color);
  final String label;
  final int paise;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(label, style: const TextStyle(color: PvColors.muted)),
      const SizedBox(height: 4),
      Text(
        _money(paise),
        style: TextStyle(
          color: color,
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}

class _Donut extends CustomPainter {
  _Donut(this.r);
  final Report r;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(14, 14, size.width - 28, size.height - 28);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24;
    var start = -math.pi / 2;
    for (var i = 0; i < r.byCategory.length; i++) {
      final sweep = 2 * math.pi * r.byCategory[i].paise / r.spendPaise;
      paint.color = _palette[i % _palette.length];
      canvas.drawArc(rect, start, math.max(sweep - 0.02, 0.01), false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_Donut old) => old.r != r;
}
