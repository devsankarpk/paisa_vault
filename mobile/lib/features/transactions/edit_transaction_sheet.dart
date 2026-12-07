import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../budgets/providers.dart';
import '../categories/providers.dart';
import 'format.dart';
import 'providers.dart';
import 'transaction_repository.dart' show bankNames;
import 'rule_amount.dart';

Future<void> showEditTransactionSheet(BuildContext context, Transaction tx) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _EditSheet(tx),
  );
}

class _EditSheet extends ConsumerStatefulWidget {
  const _EditSheet(this.tx);
  final Transaction tx;

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late final _merchant = TextEditingController(text: widget.tx.merchant ?? '');
  late final _amount = TextEditingController(
    text: formatRupees(widget.tx.amountPaise).replaceAll(',', ''),
  );
  late final _note = TextEditingController(text: widget.tx.note ?? '');
  late String? _category = widget.tx.categoryName;
  late Direction _direction = widget.tx.direction;
  late String? _bank = widget.tx.bankCode;
  late AccountKind _kind =
      AccountKind.values.asNameMap()[widget.tx.accountKind] ??
      AccountKind.savings;
  late final _last4 = TextEditingController(text: widget.tx.last4 ?? '');
  String? _last4Error;
  bool _always = false;
  String? _error;

  @override
  void dispose() {
    _merchant.dispose();
    _amount.dispose();
    _note.dispose();
    _last4.dispose();
    super.dispose();
  }

  /// The visible categories, plus this transaction's own one if it has since been hidden.
  List<String> _choices() {
    final names = namesOrDefault(ref.watch(categoryNamesProvider));
    final own = _category;
    return own != null && !names.contains(own) ? [...names, own] : names;
  }

  Future<void> _save() async {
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
    final repo = await ref.read(transactionRepositoryProvider.future);
    final oldKind =
        AccountKind.values.asNameMap()[widget.tx.accountKind] ??
        AccountKind.savings;
    final newLast4 = _bank == null || digits.isEmpty ? null : digits;
    if (_bank != widget.tx.bankCode ||
        newLast4 != widget.tx.last4 ||
        (_bank != null && _kind != oldKind)) {
      await repo.setAccount(
        widget.tx.id,
        bankCode: _bank,
        last4: newLast4,
        kind: _kind,
      );
    }
    await repo.correct(
      widget.tx.id,
      merchant: _merchant.text.trim(),
      categoryName: _category,
      direction: _direction,
      amountPaise: paise,
      note: _note.text.trim(),
    );
    final merchant = _merchant.text.trim();
    if (_always && _category != null && merchant.isNotEmpty) {
      await repo.saveRule(merchant, _category!);
    }
    await runBudgetAlerts(
      ref.read(budgetRepositoryProvider.future),
      ref.read(notifierProvider),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Correct transaction',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: 'Close without saving',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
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
              decoration: const InputDecoration(labelText: 'Merchant'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _category,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in _choices())
                  DropdownMenuItem(
                    value: c,
                    child: Text(c, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _category = v),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: _bank,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Bank'),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Cash (no bank)'),
                ),
                for (final e in {
                  ...bankNames,
                  if (_bank != null && !bankNames.containsKey(_bank))
                    _bank!: _bank!,
                }.entries)
                  DropdownMenuItem<String?>(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _bank = v),
            ),
            if (_bank != null) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<AccountKind>(
                initialValue: _kind,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Through'),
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
            if (_merchant.text.trim().isNotEmpty)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Always use this category for this merchant'),
                value: _always,
                onChanged: (v) => setState(() => _always = v ?? false),
              ),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: _save, child: const Text('Save')),
            ),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
