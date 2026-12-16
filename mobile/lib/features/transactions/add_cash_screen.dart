import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../budgets/providers.dart';
import '../categories/providers.dart';
import '../voice/voice_parser.dart';
import 'providers.dart';
import 'transaction_repository.dart' show bankNames;
import 'rule_amount.dart';

/// A transaction typed in by hand: cash by default, or paid through a bank the user picks.
class AddCashScreen extends ConsumerStatefulWidget {
  const AddCashScreen({super.key, this.voice, this.heard, this.refining});

  /// What a spoken sentence was understood as. The form starts filled in and says so; the user
  /// checks it and taps Save.
  final VoiceDraft? voice;

  /// The words that were heard, shown so a mis-heard amount is easy to spot. Memory only.
  final String? heard;

  /// The downloaded model's answer, still being worked out. The form is already open; when this
  /// completes it fills the merchant and category, but only if the person has not set them.
  final Future<VoiceDraft>? refining;

  @override
  ConsumerState<AddCashScreen> createState() => _AddCashScreenState();
}

class _AddCashScreenState extends ConsumerState<AddCashScreen> {
  final _amount = TextEditingController();
  final _merchant = TextEditingController();
  final _note = TextEditingController();
  final _last4 = TextEditingController();

  /// Null means cash (no bank).
  String? _bank;
  AccountKind _kind = AccountKind.savings;
  String? _last4Error;
  Direction _direction = Direction.debit;
  String? _category;
  late DateTime _date = _today();
  String? _error;
  bool _saving = false;

  /// Fields filled from the user's voice and not yet changed by hand.
  final Set<String> _heard = {};

  /// True while the model is still looking for the merchant or category.
  bool _refining = false;

  @override
  void initState() {
    super.initState();
    final v = widget.voice;
    if (v == null) return;
    final pending = widget.refining;
    if (pending != null) {
      _refining = true;
      unawaited(
        pending
            .then<void>((r) {
              if (!mounted) return;
              setState(() {
                _refining = false;
                if (_merchant.text.trim().isEmpty && r.merchant != null) {
                  _merchant.text = r.merchant!;
                  _heard.add('merchant');
                }
                if (_category == null && r.categoryName != null) {
                  _category = r.categoryName;
                  _heard.add('category');
                }
              });
            })
            .catchError((Object _) {
              if (mounted) setState(() => _refining = false);
            }),
      );
    }
    _direction = v.direction;
    final paise = v.amountPaise;
    if (paise != null) {
      _amount.text = _rupees(paise);
      _heard.add('amount');
    }
    if (v.merchant != null) {
      _merchant.text = v.merchant!;
      _heard.add('merchant');
    }
    if (v.categoryName != null) {
      _category = v.categoryName;
      _heard.add('category');
    }
    if (v.date != null) {
      _date = v.date!;
      _heard.add('date');
    }
    if (v.bankCode != null) {
      _bank = v.bankCode;
      _kind = v.kind ?? AccountKind.savings;
      _heard.add('bank');
      if (v.last4 != null) _last4.text = v.last4!;
    } else if (v.kind == AccountKind.upi) {
      // UPI was said but no bank: keep it, and ask for the bank.
      _kind = AccountKind.upi;
      _heard.add('upi');
    }
  }

  static String _rupees(int paise) {
    final r = paise ~/ 100;
    final p = paise % 100;
    return p == 0 ? '$r' : '$r.${p.toString().padLeft(2, '0')}';
  }

  /// Marks the field as heard until the user touches it.
  String? _hint(String field) =>
      _heard.contains(field) ? 'Heard from your voice. Please check.' : null;

  DateTime _today() {
    final n = ref.read(clockProvider).now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    _amount.dispose();
    _merchant.dispose();
    _note.dispose();
    _last4.dispose();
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
    if (picked != null && mounted) {
      setState(() {
        _date = picked;
        _heard.remove('date');
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final paise = rupeesToPaise(_amount.text);
    if (paise == null || paise <= 0) {
      setState(() => _error = 'Enter an amount like 499 or 499.50');
      return;
    }
    final digits = _last4.text.trim();
    if (_bank != null &&
        digits.isNotEmpty &&
        !RegExp(r'^\d{4}$').hasMatch(digits)) {
      setState(() => _last4Error = 'Enter exactly 4 digits, or leave it empty');
      return;
    }
    setState(() {
      _error = null;
      _last4Error = null;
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
      bankCode: _bank,
      last4: _bank != null && digits.isNotEmpty ? digits : null,
      kind: _kind,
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
        title: const Text('Add transaction'),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (widget.voice != null) _HeardBanner(widget.heard, widget.voice!),
            if (_refining)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Looking for the merchant and category on this phone. You can fill them in yourself.',
                  style: TextStyle(color: PvColors.muted),
                ),
              ),
            SegmentedButton<Direction>(
              segments: const [
                ButtonSegment(value: Direction.debit, label: Text('Money out')),
                ButtonSegment(value: Direction.credit, label: Text('Money in')),
              ],
              selected: {_direction},
              onSelectionChanged: (s) => setState(() {
                _direction = s.first;
                _heard.remove('direction');
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) {
                if (_heard.remove('amount')) setState(() {});
              },
              decoration: InputDecoration(
                labelText: 'Amount (₹)',
                errorText: _error,
                helperText: _hint('amount'),
              ),
            ),
            TextField(
              controller: _merchant,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                if (_heard.remove('merchant')) setState(() {});
              },
              decoration: InputDecoration(
                helperText: _hint('merchant'),
                labelText: out
                    ? 'Paid to (optional)'
                    : 'Received from (optional)',
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: _bank,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: out ? 'Paid from' : 'Received in',
                helperText:
                    _hint('bank') ??
                    (_heard.contains('upi') && _bank == null
                        ? 'You said UPI. Choose the bank it went through.'
                        : null),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Cash (no bank)'),
                ),
                for (final e in bankNames.entries)
                  DropdownMenuItem<String?>(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                _bank = v;
                _heard.remove('bank');
                _heard.remove('upi');
              }),
            ),
            if (_bank != null) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<AccountKind>(
                initialValue: _kind,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Through',
                  helperText: _hint('bank'),
                ),
                items: const [
                  DropdownMenuItem(
                    value: AccountKind.savings,
                    child: Text('Bank account'),
                  ),
                  DropdownMenuItem(
                    value: AccountKind.debitCard,
                    child: Text('Debit card'),
                  ),
                  DropdownMenuItem(
                    value: AccountKind.creditCard,
                    child: Text('Credit card'),
                  ),
                  DropdownMenuItem(value: AccountKind.upi, child: Text('UPI')),
                ],
                onChanged: (v) => setState(() => _kind = v ?? _kind),
              ),
              TextField(
                controller: _last4,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Last 4 digits of the card or account (optional)',
                  counterText: '',
                  errorText: _last4Error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _category,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Category',
                helperText: _hint('category'),
              ),
              items: [
                for (final c in names)
                  DropdownMenuItem(
                    value: c,
                    child: Text(c, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                _category = v;
                _heard.remove('category');
              }),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date'),
              subtitle: Text(
                _heard.contains('date')
                    ? '${_formatDay(_date)} (heard from your voice, please check)'
                    : _formatDay(_date),
              ),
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

/// Shown above a form that was filled from a spoken sentence.
class _HeardBanner extends StatelessWidget {
  const _HeardBanner(this.heard, this.draft);
  final String? heard;
  final VoiceDraft draft;

  @override
  Widget build(BuildContext context) {
    final missing = draft.amountPaise == null;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFE6EDFF),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.mic_none, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Filled in from what you said. Check each field, then Save.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (heard != null && heard!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('You said: "$heard"'),
          ],
          if (missing) ...[
            const SizedBox(height: 6),
            const Text('No amount was heard. Type it below.'),
          ],
        ],
      ),
    );
  }
}
