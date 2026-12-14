import '../../core/db/app_database.dart';
import '../categorise/merchant_key.dart';
import '../dashboard/month_summary.dart' show uncategorisedLabel;

/// A range of whole days, both ends included, in local time.
class ReportRange {
  ReportRange(DateTime from, DateTime to)
    : start = DateTime(from.year, from.month, from.day),
      endExclusive = DateTime(to.year, to.month, to.day + 1);

  /// The calendar month of [any].
  factory ReportRange.month(DateTime any) => ReportRange(
    DateTime(any.year, any.month),
    DateTime(any.year, any.month + 1, 0),
  );

  final DateTime start;
  final DateTime endExclusive;

  /// The last day included.
  DateTime get lastDay =>
      DateTime(endExclusive.year, endExclusive.month, endExclusive.day - 1);

  bool contains(DateTime at) {
    final local = at.toLocal();
    return !local.isBefore(start) && local.isBefore(endExclusive);
  }

  Map<String, Object?> toJson() => {
    'from': start.toIso8601String(),
    'to': lastDay.toIso8601String(),
  };

  factory ReportRange.fromJson(Map<String, Object?> j) => ReportRange(
    DateTime.parse(j['from']! as String),
    DateTime.parse(j['to']! as String),
  );

  bool get isValid =>
      !endExclusive.isBefore(start.add(const Duration(days: 1)));
}

class CategoryLine {
  const CategoryLine(this.name, this.paise, this.count);
  final String name;
  final int paise;
  final int count;
}

class MerchantLine {
  const MerchantLine(this.name, this.paise, this.count);
  final String name;
  final int paise;
  final int count;
}

/// Spending on one account or card. [accountId] is null for money with no account.
class CardLine {
  const CardLine(this.accountId, this.label, this.paise, this.count);
  final int? accountId;
  final String label;
  final int paise;
  final int count;
}

/// Everything a report page needs, worked out from the ledger.
///
/// Spending is money out, earning is money in. Confirmed self transfers and the Transfer
/// category count neither way, the same rule as the main screen and budgets, so the numbers
/// agree. Hidden transactions are not in main.db, so they are in no report.
class Report {
  const Report({
    required this.range,
    required this.spendPaise,
    required this.earningPaise,
    required this.spendCount,
    required this.earningCount,
    required this.byCategory,
    required this.topMerchants,
    required this.byCard,
    required this.excludedTransfers,
    required this.excludedTransferPaise,
  });

  final ReportRange range;
  final int spendPaise;
  final int earningPaise;
  final int spendCount;
  final int earningCount;

  /// Spending by category, largest first.
  final List<CategoryLine> byCategory;

  /// Spending by named merchant, largest first, at most [topMerchantLimit].
  final List<MerchantLine> topMerchants;

  /// Spending by account or card, largest first.
  final List<CardLine> byCard;

  /// Money out that was left out as the owner's own transfers, so the page can say so.
  final int excludedTransfers;
  final int excludedTransferPaise;

  int get savingsPaise => earningPaise - spendPaise;
  bool get isEmpty => spendCount == 0 && earningCount == 0;

  static const topMerchantLimit = 10;

  Map<String, Object?> toJson() => {
    'range': range.toJson(),
    'spendPaise': spendPaise,
    'earningPaise': earningPaise,
    'spendCount': spendCount,
    'earningCount': earningCount,
    'byCategory': [
      for (final c in byCategory) [c.name, c.paise, c.count],
    ],
    'topMerchants': [
      for (final m in topMerchants) [m.name, m.paise, m.count],
    ],
    'byCard': [
      for (final c in byCard) [c.accountId, c.label, c.paise, c.count],
    ],
    'excludedTransfers': excludedTransfers,
    'excludedTransferPaise': excludedTransferPaise,
  };

  factory Report.fromJson(Map<String, Object?> j) {
    List<List<Object?>> rows(String k) => (j[k]! as List).cast<List<Object?>>();
    return Report(
      range: ReportRange.fromJson((j['range']! as Map).cast<String, Object?>()),
      spendPaise: j['spendPaise']! as int,
      earningPaise: j['earningPaise']! as int,
      spendCount: j['spendCount']! as int,
      earningCount: j['earningCount']! as int,
      byCategory: [
        for (final r in rows('byCategory'))
          CategoryLine(r[0]! as String, r[1]! as int, r[2]! as int),
      ],
      topMerchants: [
        for (final r in rows('topMerchants'))
          MerchantLine(r[0]! as String, r[1]! as int, r[2]! as int),
      ],
      byCard: [
        for (final r in rows('byCard'))
          CardLine(r[0] as int?, r[1]! as String, r[2]! as int, r[3]! as int),
      ],
      excludedTransfers: j['excludedTransfers']! as int,
      excludedTransferPaise: j['excludedTransferPaise']! as int,
    );
  }

  /// Percentage of spending for [paise], rounded; 0 when nothing was spent.
  int percentOf(int paise) =>
      spendPaise <= 0 ? 0 : (paise * 100 / spendPaise).round();
}

bool _isTransfer(Transaction t) =>
    t.selfTransfer || t.categoryName == 'Transfer';

/// Builds a report. Pure: it reads only what it is given.
///
/// [accounts] and [banks] name the card lines. With [sharedOnly] only transactions marked as
/// shared count (for the household view in Phase 4).
Report buildReport(
  List<Transaction> rows,
  ReportRange range, {
  Map<int, Account> accounts = const {},
  Map<int, Bank> banks = const {},
  bool sharedOnly = false,
}) {
  var spend = 0;
  var earning = 0;
  var spendCount = 0;
  var earningCount = 0;
  var excluded = 0;
  var excludedPaise = 0;
  final cats = <String, (int, int)>{};
  final merchants = <String, (String, int, int)>{};
  final cards = <int?, (int, int)>{};

  for (final t in rows) {
    if (!range.contains(t.occurredAt)) continue;
    if (sharedOnly && !t.shared) continue;
    if (_isTransfer(t)) {
      if (t.direction == Direction.debit) {
        excluded++;
        excludedPaise += t.amountPaise;
      }
      continue;
    }
    if (t.direction == Direction.credit) {
      earning += t.amountPaise;
      earningCount++;
      continue;
    }
    spend += t.amountPaise;
    spendCount++;
    final cat = t.categoryName ?? uncategorisedLabel;
    final c = cats[cat] ?? (0, 0);
    cats[cat] = (c.$1 + t.amountPaise, c.$2 + 1);
    final card = cards[t.accountId] ?? (0, 0);
    cards[t.accountId] = (card.$1 + t.amountPaise, card.$2 + 1);
    final key = merchantKey(t.merchant);
    if (key.isNotEmpty) {
      final m = merchants[key] ?? (t.merchant!.trim(), 0, 0);
      merchants[key] = (m.$1, m.$2 + t.amountPaise, m.$3 + 1);
    }
  }

  String label(int? id) {
    final a = accounts[id];
    if (a == null) return 'No account';
    final bank = a.bankId == null ? null : banks[a.bankId];
    final kind = switch (a.kind) {
      AccountKind.creditCard => 'Credit card',
      AccountKind.debitCard => 'Debit card',
      AccountKind.savings => 'Account',
      AccountKind.current => 'Current account',
      AccountKind.wallet => 'Wallet',
      AccountKind.upi => 'UPI',
    };
    return '${bank?.name ?? 'Account'} ••${a.last4} · $kind';
  }

  int byAmount(int a, int b, String x, String y) =>
      b != a ? b.compareTo(a) : x.compareTo(y);

  return Report(
    range: range,
    spendPaise: spend,
    earningPaise: earning,
    spendCount: spendCount,
    earningCount: earningCount,
    byCategory: [
      for (final e in cats.entries) CategoryLine(e.key, e.value.$1, e.value.$2),
    ]..sort((a, b) => byAmount(a.paise, b.paise, a.name, b.name)),
    topMerchants:
        ([for (final e in merchants.values) MerchantLine(e.$1, e.$2, e.$3)]
              ..sort((a, b) => byAmount(a.paise, b.paise, a.name, b.name)))
            .take(Report.topMerchantLimit)
            .toList(),
    byCard: [
      for (final e in cards.entries)
        CardLine(e.key, label(e.key), e.value.$1, e.value.$2),
    ]..sort((a, b) => byAmount(a.paise, b.paise, a.label, b.label)),
    excludedTransfers: excluded,
    excludedTransferPaise: excludedPaise,
  );
}

/// Which part of a report was tapped, so its transactions can be listed.
enum ReportSlice { spend, earning, category, merchant, card }

/// The transactions behind one figure or line of a report, newest first.
///
/// The same rules as [buildReport] (same range, own-account transfers left out, hidden rows are
/// not in main.db), so the list always adds up to the figure that was tapped. [key] is the
/// category name for [ReportSlice.category] (the uncategorised label for none) and the merchant
/// name for [ReportSlice.merchant]; [accountId] picks a card line (null: no account).
List<Transaction> reportTransactions(
  List<Transaction> rows,
  ReportRange range,
  ReportSlice slice, {
  String? key,
  int? accountId,
  bool sharedOnly = false,
}) {
  final wantedMerchant = slice == ReportSlice.merchant && key != null
      ? merchantKey(key)
      : null;
  final out = <Transaction>[];
  for (final t in rows) {
    if (!range.contains(t.occurredAt)) continue;
    if (sharedOnly && !t.shared) continue;
    if (_isTransfer(t)) continue;
    final credit = t.direction == Direction.credit;
    final keep = switch (slice) {
      ReportSlice.earning => credit,
      ReportSlice.spend => !credit,
      ReportSlice.category =>
        !credit && (t.categoryName ?? uncategorisedLabel) == key,
      ReportSlice.merchant =>
        !credit &&
            wantedMerchant!.isNotEmpty &&
            merchantKey(t.merchant) == wantedMerchant,
      ReportSlice.card => !credit && t.accountId == accountId,
    };
    if (keep) out.add(t);
  }
  out.sort((a, b) {
    final byDate = b.occurredAt.compareTo(a.occurredAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  });
  return out;
}
