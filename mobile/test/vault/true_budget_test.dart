import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/features/budgets/budget_repository.dart';
import 'package:paisa_vault/features/vault/true_budget.dart';
import 'package:paisa_vault/features/vault/vault_database.dart';

Transaction visible(int rs, String category, {Direction d = Direction.debit}) =>
    Transaction(
      id: rs,
      amountPaise: rs * 100,
      currency: 'INR',
      direction: d,
      status: TransactionStatus.confirmed,
      categoryName: category,
      userCorrected: false,
      fingerprint: 'v$rs',
      occurredAt: DateTime(2026, 11, 10),
      createdAt: DateTime(2026, 11, 10),
      selfTransfer: false,
      shared: false,
    );

HiddenTransaction hidden(int rs, String category, DateTime on) =>
    HiddenTransaction(
      id: rs,
      amountPaise: rs * 100,
      currency: 'INR',
      direction: Direction.debit,
      categoryName: category,
      fingerprint: 'h$rs',
      occurredAt: on,
      createdAt: on,
    );

void main() {
  final nov = DateTime(2026, 11);

  test('true month adds hidden spending, only for that month', () {
    final t = trueMonth(
      [visible(1000, 'Income', d: Direction.credit), visible(300, 'Food')],
      [
        hidden(200, 'Food', DateTime(2026, 11, 12)),
        hidden(999, 'Food', DateTime(2026, 10, 12)),
        hidden(50, 'Transfer', DateTime(2026, 11, 12)),
      ],
      nov,
    );
    expect(t.all.spendPaise, 50000);
    expect(t.hiddenSpendPaise, 20000);
    expect(t.all.earningPaise, 100000);
    expect(t.all.byCategory.single.name, 'Food');
  });

  test('budgets count hidden spending in their category', () {
    final budget = Budget(
      id: 1,
      categoryName: 'Food',
      limitPaise: 100000,
      createdAt: DateTime(2026, 11),
    );
    final out = trueBudgets(
      [BudgetStatus(budget, 30000)],
      [
        hidden(200, 'Food', DateTime(2026, 11, 12)),
        hidden(70, 'Shopping', DateTime(2026, 11, 12)),
      ],
      nov,
    );
    expect(out.single.spentPaise, 50000);
    expect(out.single.percent, 50);
  });
}
