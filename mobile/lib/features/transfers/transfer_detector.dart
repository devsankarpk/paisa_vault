import '../../core/db/app_database.dart';
import '../categorise/merchant_key.dart';

/// One suggestion that a transaction is the owner's own money moving.
class TransferSuggestion {
  const TransferSuggestion(this.transactionId, this.pairedId, this.reason);
  final int transactionId;
  final int? pairedId;
  final TransferReason reason;
}

/// How far apart two legs of one transfer may be. NEFT can take hours; UPI and IMPS take seconds.
const defaultTransferWindow = Duration(hours: 2);

final _cardBill = RegExp(
  r'credit\s*card|cc\s*bill|card\s*bill|card\s*payment|card\s*dues|card\s*outstanding',
  caseSensitive: false,
);
final _cardPaymentReceived = RegExp(
  r'payment|thank|autopay|bbps|bill',
  caseSensitive: false,
);
final _notAPayment = RegExp(
  r'refund|reversal|cashback|chargeback|reward',
  caseSensitive: false,
);
final _walletTopUp = RegExp(
  r'wallet|top[\s-]?up|add(ed)?\s*money',
  caseSensitive: false,
);

String _text(Transaction t) => '${t.merchant ?? ''} ${t.note ?? ''}';

/// Finds money that moved between the owner's own accounts. Pure: it only reads the rows it is
/// given, so every rule is easy to test.
///
/// Rules, in this order (a transaction is used by one suggestion at most):
///  1. Two legs: the same amount debited from one own account and credited to another, no
///     further apart than [window]. The closest pairs are matched first.
///  2. Credit card bill: a debit whose text names a credit card bill, or a credit on a credit
///     card account that reads like a payment received (never a refund or reversal).
///  3. Wallet top up: a debit whose text says wallet, top up or add money.
///
/// Single legs whose merchant the owner answered "No, spending" for are not suggested again.
/// Rows already marked as a self transfer, already in the Transfer category, or without an
/// account are left alone. Only the owner can say yes, so these are suggestions.
List<TransferSuggestion> detectSelfTransfers(
  List<Transaction> rows,
  Map<int, Account> accounts, {
  Duration window = defaultTransferWindow,
  Set<String> notTransferMerchants = const {},
}) {
  final open = [
    for (final t in rows)
      if (!t.selfTransfer && t.categoryName != 'Transfer') t,
  ];
  final used = <int>{};
  final out = <TransferSuggestion>[];

  // 1. Pairs.
  final candidates = <(Transaction, Transaction, Duration)>[];
  for (final d in open.where((t) => t.direction == Direction.debit)) {
    for (final c in open.where((t) => t.direction == Direction.credit)) {
      if (d.accountId == null ||
          c.accountId == null ||
          d.accountId == c.accountId) {
        continue;
      }
      if (!accounts.containsKey(d.accountId) ||
          !accounts.containsKey(c.accountId)) {
        continue;
      }
      if (d.amountPaise != c.amountPaise) continue;
      final gap = d.occurredAt.difference(c.occurredAt).abs();
      if (gap > window) continue;
      candidates.add((d, c, gap));
    }
  }
  candidates.sort((a, b) {
    final byGap = a.$3.compareTo(b.$3);
    return byGap != 0 ? byGap : a.$1.id.compareTo(b.$1.id);
  });
  for (final (d, c, _) in candidates) {
    if (used.contains(d.id) || used.contains(c.id)) continue;
    used
      ..add(d.id)
      ..add(c.id);
    out.add(TransferSuggestion(d.id, c.id, TransferReason.ownAccounts));
  }

  // 2 and 3. Single legs.
  for (final t in open) {
    if (used.contains(t.id)) continue;
    // The owner already said this shop or payee is not their own money.
    if (notTransferMerchants.contains(merchantKey(t.merchant))) continue;
    final text = _text(t);
    final account = accounts[t.accountId];
    TransferReason? reason;
    if (t.direction == Direction.debit) {
      if (_cardBill.hasMatch(text)) {
        reason = TransferReason.cardBill;
      } else if (_walletTopUp.hasMatch(text)) {
        reason = TransferReason.walletTopUp;
      }
    } else if (account?.kind == AccountKind.creditCard &&
        !_notAPayment.hasMatch(text) &&
        (text.trim().isEmpty || _cardPaymentReceived.hasMatch(text))) {
      reason = TransferReason.cardBill;
    }
    if (reason != null) {
      used.add(t.id);
      out.add(TransferSuggestion(t.id, null, reason));
    }
  }
  return out;
}
