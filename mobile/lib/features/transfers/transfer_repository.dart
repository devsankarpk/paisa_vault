import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import 'transfer_detector.dart';

/// Keeps the self transfer suggestions. [scan] looks for new ones; nothing is excluded from
/// spending until the owner confirms.
class TransferRepository {
  TransferRepository(this._db, this._clock);
  final AppDatabase _db;
  final Clock _clock;

  /// Settings key for the window between the two legs, in minutes.
  static const windowSetting = 'self_transfer_window_minutes';

  /// Only recent transactions are looked at, so an old pair cannot show up out of nowhere.
  static const lookBack = Duration(days: 62);

  Future<Duration> _window() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(windowSetting))).getSingleOrNull();
    final minutes = int.tryParse(row?.value ?? '');
    return minutes == null || minutes < 1
        ? defaultTransferWindow
        : Duration(minutes: minutes);
  }

  /// Looks at recent transactions that were never reviewed, and saves what looks like the
  /// owner's own money moving as pending. Safe to call again: nothing is saved twice. Returns
  /// how many new suggestions were saved.
  Future<int> scan() async {
    final since = _clock.now().subtract(lookBack);
    final seen = <int>{};
    for (final r in await _db.select(_db.selfTransferReviews).get()) {
      seen.add(r.transactionId);
      if (r.pairedTransactionId != null) seen.add(r.pairedTransactionId!);
    }
    final rows = [
      for (final t in await (_db.select(
        _db.transactions,
      )..where((t) => t.occurredAt.isBiggerOrEqualValue(since))).get())
        if (!seen.contains(t.id)) t,
    ];
    final accounts = {
      for (final a in await _db.select(_db.accounts).get()) a.id: a,
    };
    final found = detectSelfTransfers(rows, accounts, window: await _window());
    final now = _clock.now();
    for (final s in found) {
      await _db
          .into(_db.selfTransferReviews)
          .insert(
            SelfTransferReviewsCompanion.insert(
              transactionId: s.transactionId,
              pairedTransactionId: Value(s.pairedId),
              reason: s.reason,
              createdAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
    return found.length;
  }

  /// Suggestions still waiting for an answer, oldest first.
  Future<List<SelfTransferReview>> pending() =>
      (_db.select(_db.selfTransferReviews)
            ..where((r) => r.answer.equals(TransferAnswer.pending.name))
            ..orderBy([(r) => OrderingTerm.asc(r.id)]))
          .get();

  /// Forgets suggestions that involve a transaction that no longer exists in main.db, for
  /// example because it was moved to the private vault.
  Future<void> forgetTransaction(int transactionId) =>
      (_db.delete(_db.selfTransferReviews)..where(
            (r) =>
                r.transactionId.equals(transactionId) |
                r.pairedTransactionId.equals(transactionId),
          ))
          .go();
}
