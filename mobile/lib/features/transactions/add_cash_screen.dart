import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../budgets/providers.dart';
import '../categories/providers.dart';
import 'providers.dart';
import 'rule_amount.dart';

/// A transaction typed in by hand: cash, or anything that had no SMS.
class AddCashScreen extends ConsumerStatefulWidget {
  const AddCashScreen({super.key});

  @override
  ConsumerState<AddCashScreen> createState() => _AddCashScreenState();
}

class _AddCashScreenState extends ConsumerState<AddCashScreen> {
  final _amount = TextEditingController();
  final _merchant = TextEditingController();
  final _note = TextEditingController();
  Direction _direction = Direction.debit;
  String? _category;
  late DateTime _date = _today();
  String? _error;
  bool _saving = false;

  DateTime _today() {
    final n = ref.read(clockProvider).now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    _amount.dispose();
    _merchant.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = _today();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(today.year - 5),
      lastDate: today,
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final paise = rupeesToPaise(_amount.text);
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter an amount like 499 or 499.50');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final repo = await ref.read(transactionRepositoryProvider.future);
    // Today keeps the real time, so the day's list stays in the order entered.
    final now = ref.read(clockProvider).now();
    final sameDay =
        _date.year == now.year &&
        _date.month == now.month &&
        _date.day == now.day;
    await repo.addManual(
      amountPaise: paise,
      direction: _direction,
      occurredAt: sameDay
          ? now
          : DateTime(_date.year, _date.month, _date.day, 12),
      merchant: _merchant.text,
      categoryName: _category,
      note: _note.text,
    );
    await runBudgetAlerts(
      ref.read(budgetRepositoryProvider.future),
      ref.read(notifierProvider),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final names = namesOrDefault(ref.watch(categoryNamesProvider));
    final out = _direction == Direction.debit;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add cash transaction'),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SegmentedButton<Direction>(
              segments: const [
                ButtonSegment(value: Direction.debit, label: Text('Money out')),
                ButtonSegment(value: Direction.credit, label: Text('Money in')),
              ],
              selected: {_direction},
              onSelectionChanged: (s) => setState(() => _direction = s.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Amount (₹)',
                errorText: _error,
              ),
            ),
            TextField(
              controller: _merchant,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: out
                    ? 'Paid to (optional)'
                    : 'Received from (optional)',
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in names)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _category = v),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date'),
              subtitle: Text(_formatDay(_date)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickDate,
            ),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDay(DateTime d) {
  const months = [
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
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}
