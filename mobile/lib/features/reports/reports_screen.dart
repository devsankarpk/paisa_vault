import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/passphrase_dialog.dart';
import '../transactions/format.dart';
import '../transfers/providers.dart';
import '../transfers/self_transfers_screen.dart';
import 'providers.dart';
import 'report.dart';
import '../household/providers.dart' show ViewScope, viewScopeProvider;
import '../household/scope_switch.dart';
import 'encrypted_export.dart';
import 'report_export.dart';
import 'report_gate.dart';
import 'report_detail_screen.dart';
import 'report_repository.dart';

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

  /// Shares the report as PDF or the transactions as CSV. The file is plain (not encrypted), so
  /// the owner is told first, and it is deleted from the phone's temporary folder afterwards.
  Future<void> _export(ReportRange range, String kind, int unconfirmed) async {
    if (kind == 'enc') return _exportEncrypted(range, unconfirmed);
    final sure = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Share the ${kind == 'pdf' ? 'PDF' : 'CSV'}?'),
        content: const Text(
          'This file is not encrypted. Anyone you send it to can read it. Hidden '
          'transactions are never in it. Keep it somewhere private.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Share'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    File? file;
    try {
      final db = await ref.read(appDatabaseProvider.future);
      final repo = ReportRepository(db);
      final bytes = kind == 'pdf'
          ? await reportPdf(
              await repo.build(range),
              generatedAt: ref.read(clockProvider).now(),
              unconfirmed: unconfirmed,
            )
          : csvBytes(await repo.csv(range));
      file = File(
        '${(await getTemporaryDirectory()).path}/${exportFileName(range, kind)}',
      );
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not make the file (${e.runtimeType}).'),
          ),
        );
      }
    } finally {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// A report and its transactions locked with a passphrase the owner chooses. It is not stored
  /// anywhere; lose it and the file cannot be opened.
  Future<void> _exportEncrypted(ReportRange range, int unconfirmed) async {
    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const PassphraseDialog(
        confirm: true,
        minLength: EncryptedExport.minPassphraseLength,
      ),
    );
    if (pass == null || !mounted) return;
    File? file;
    try {
      final db = await ref.read(appDatabaseProvider.future);
      final repo = ReportRepository(db);
      final bytes = await EncryptedExport().create(
        report: await repo.build(range),
        csv: await repo.csv(range),
        generatedAt: ref.read(clockProvider).now(),
        passphrase: pass,
        unconfirmed: unconfirmed,
      );
      file = File(
        '${(await getTemporaryDirectory()).path}/${exportFileName(range, EncryptedExport.fileExtension)}',
      );
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not make the file (${e.runtimeType}).'),
          ),
        );
      }
    } finally {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Opens an encrypted export from a file and shows it, read only. Nothing is imported.
  Future<void> _openExport() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final path = picked.first.path;
    if (path == null) return;
    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const PassphraseDialog(
        confirm: false,
        minLength: EncryptedExport.minPassphraseLength,
      ),
    );
    if (pass == null || !mounted) return;
    String? problem;
    OpenedExport? opened;
    try {
      opened = await EncryptedExport().open(
        await File(path).readAsBytes(),
        pass,
      );
    } on ExportException catch (e) {
      problem = switch (e.problem) {
        ExportProblem.wrongPassphrase =>
          'Wrong passphrase, or the file is damaged.',
        ExportProblem.notAnExport => 'That is not a Paisa Vault export file.',
        ExportProblem.tooNew => 'This export is from a newer version of the app. Update the app first.',
      };
    } catch (e) {
      problem = 'Could not open the file (${e.runtimeType}).';
    }
    if (!mounted) return;
    if (opened == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem!)));
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OpenedExportScreen(export: opened!),
      ),
    );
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
    var showingReport = false;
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
      showingReport = true;
      body = ReportBody(
        report: report.requireValue,
        unconfirmed: pending.length,
        onReview: () => setState(() => _skipped = false),
        onOpen: (title, slice, {key, accountId}) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ReportDetailScreen(
              title: title,
              period: rangeText(range),
              query: ReportSliceKey(
                range.start,
                range.lastDay,
                slice,
                key: key,
                accountId: accountId,
              ),
            ),
          ),
        ),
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
        actions: [
          IconButton(
            tooltip: 'Open an encrypted export',
            icon: const Icon(Icons.lock_open_outlined),
            onPressed: _openExport,
          ),
          // Only a finished report can be shared, never the question screen.
          // Files hold your own transactions only, so there is nothing to share in Household.
          if (showingReport && ref.watch(viewScopeProvider) == ViewScope.mine)
            PopupMenuButton<String>(
              tooltip: 'Share',
              icon: const Icon(Icons.ios_share),
              onSelected: (k) => _export(range, k, pending?.length ?? 0),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'pdf', child: Text('Share report as PDF')),
                PopupMenuItem(
                  value: 'enc',
                  child: Text('Share encrypted export'),
                ),
                PopupMenuItem(
                  value: 'csv',
                  child: Text('Share transactions as CSV'),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          const ScopeSwitch(),
          SizedBox(
            height: 64, // 48 for a full-size touch target plus the padding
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

/// Asks to show the transactions behind a figure or line of the report.
typedef OpenSlice = void Function(
  String title,
  ReportSlice slice, {
  String? key,
  int? accountId,
});

class ReportBody extends StatelessWidget {
  const ReportBody({
    super.key,
    required this.report,
    required this.unconfirmed,
    this.onReview,
    this.onOpen,
  });
  final Report report;
  final int unconfirmed;

  /// Null where there are no transactions to show (an opened export is only a copy).
  final OpenSlice? onOpen;

  /// Null where the report cannot be re-asked (an opened export).
  final VoidCallback? onReview;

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
                if (onReview != null)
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
                _Figure(
                  'Earning',
                  r.earningPaise,
                  PvColors.primary,
                  onTap: onOpen == null
                      ? null
                      : () => onOpen!('Earning', ReportSlice.earning),
                ),
                _Figure(
                  'Spend',
                  r.spendPaise,
                  const Color(0xFFB7791F),
                  onTap: onOpen == null
                      ? null
                      : () => onOpen!('Spend', ReportSlice.spend),
                ),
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
                      onTap: onOpen == null
                          ? null
                          : () => onOpen!(
                              r.byCategory[i].name,
                              ReportSlice.category,
                              key: r.byCategory[i].name,
                            ),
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
                      onTap: onOpen == null
                          ? null
                          : () => onOpen!(
                              m.name,
                              ReportSlice.merchant,
                              key: m.name,
                            ),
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
                    _Line(
                      name: c.label,
                      detail: _money(c.paise),
                      onTap: onOpen == null
                          ? null
                          : () => onOpen!(
                              c.label,
                              ReportSlice.card,
                              accountId: c.accountId,
                            ),
                    ),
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
  const _Line({
    required this.name,
    required this.detail,
    this.color,
    this.onTap,
  });
  final String name;
  final String detail;
  final Color? color;

  /// Shows the transactions behind this line. Null: not tappable.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Row(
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
        if (onTap != null)
          const Icon(Icons.chevron_right, size: 20, color: PvColors.muted),
      ],
    );
    if (onTap == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: row,
      );
    }
    return Semantics(
      button: true,
      label: '$name, $detail. Show the transactions',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(alignment: Alignment.centerLeft, child: row),
        ),
      ),
    );
  }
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
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Column(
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
      label: '$label, ${_money(paise)}. Show the transactions',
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

/// An opened encrypted export: the report as it was when it was made, read only. Nothing in it
/// is added to this phone.
class OpenedExportScreen extends StatelessWidget {
  const OpenedExportScreen({super.key, required this.export});
  final OpenedExport export;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text(
        'Encrypted export',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      backgroundColor: PvColors.background,
      surfaceTintColor: Colors.transparent,
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            'Made on ${formatDate(export.generatedAt)}. This is a copy; nothing was added to this phone.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: PvColors.muted),
          ),
        ),
        Expanded(
          child: ReportBody(
            report: export.report,
            unconfirmed: export.unconfirmed,
          ),
        ),
      ],
    ),
  );
}
