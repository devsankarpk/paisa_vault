import '../../core/db/app_database.dart';
import '../budgets/budget_repository.dart';
import '../dashboard/month_summary.dart';
import 'vault_database.dart';

/// Hidden transactions as ordinary ones, only to reuse the month arithmetic. Never stored.
Transaction _asTransaction(HiddenTransaction h) => Transaction(
  id: -h.id,
  amountPaise: h.amountPaise,
  currency: h.currency,
  direction: h.direction,
  status: TransactionStatus.confirmed,
  categoryName: h.categoryName,
  userCorrected: true,
  fingerprint: h.fingerprint,
  occurredAt: h.occurredAt,
  createdAt: h.createdAt,
  selfTransfer: false,
  shared: false,
);

/// The month as the owner sees it with the hidden transactions added back.
class TrueMonth {
  const TrueMonth({required this.all, required this.hiddenSpendPaise});

  /// Visible plus hidden.
  final MonthSummary all;

  /// How much of the spending is hidden.
  final int hiddenSpendPaise;
}

TrueMonth trueMonth(
  List<Transaction> visible,
  List<HiddenTransaction> hidden,
  DateTime month,
) {
  final hiddenOnly = summariseMonth(hidden.map(_asTransaction).toList(), month);
  return TrueMonth(
    all: summariseMonth([...visible, ...hidden.map(_asTransaction)], month),
    hiddenSpendPaise: hiddenOnly.spendPaise,
  );
}

/// Budgets with hidden spending in the same category and month added to what was spent.
List<BudgetStatus> trueBudgets(
  List<BudgetStatus> visible,
  List<HiddenTransaction> hidden,
  DateTime month,
) {
  final by = {
    for (final c in summariseMonth(
      hidden.map(_asTransaction).toList(),
      month,
    ).byCategory)
      c.name: c.paise,
  };
  final out = [
    for (final s in visible)
      BudgetStatus(s.budget, s.spentPaise + (by[s.budget.categoryName] ?? 0)),
  ]..sort((a, b) => b.percent.compareTo(a.percent));
  return out;
}
