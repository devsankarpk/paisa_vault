import '../../core/db/app_database.dart';
import 'household_sync.dart';

/// Your own transactions plus the ones your partner shared with you, in one list, each payment
/// once. A partner copy of a payment you already have is skipped, and so is a copy of one you
/// hid ([HouseholdSync.countedReceived], the rule the home budget uses). Hidden transactions are
/// not in main.db, so nothing hidden is ever in it.
///
/// A partner's transaction is given the negative of its row id, so it can never be mistaken for
/// one of mine; [partnerName] says who paid.
class HouseholdLedger {
  HouseholdLedger(this._db, this._sync);
  final AppDatabase _db;
  final HouseholdSync _sync;

  /// True for a transaction that came from the partner.
  static bool isPartner(Transaction t) => t.id < 0;

  Future<HouseholdView> view() async {
    await _sync.rematch();
    final mine = await _db.select(_db.transactions).get();
    final names = {
      for (final p in await _db.select(_db.householdPeers).get()) p.id: p.name,
    };
    final who = <int, String>{};
    final rows = <Transaction>[...mine];
    for (final r in await _sync.countedReceived({for (final t in mine) t.id})) {
      final id = -r.id;
      who[id] = names[r.peerId] ?? 'Partner';
      rows.add(
        Transaction(
          id: id,
          amountPaise: r.amountPaise,
          currency: r.currency,
          direction: r.direction,
          channel: r.channel,
          merchant: r.merchant,
          status: TransactionStatus.confirmed,
          reference: r.reference,
          bankCode: r.bankCode,
          last4: r.last4,
          accountKind: r.accountKind,
          categoryName: r.categoryName,
          userCorrected: false,
          fingerprint: r.fingerprint,
          occurredAt: r.occurredAt,
          shared: true,
          selfTransfer: false,
          createdAt: r.receivedAt,
        ),
      );
    }
    rows.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return HouseholdView(rows, who);
  }
}

class HouseholdView {
  const HouseholdView(this.rows, this.partnerName);
  final List<Transaction> rows;

  /// Who paid, by the negative id of a partner transaction.
  final Map<int, String> partnerName;
}
