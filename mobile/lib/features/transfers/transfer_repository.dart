import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import '../categorise/merchant_key.dart';
import 'transfer_detector.dart';

/// Keeps the self transfer suggestions. [scan] looks for new ones; nothing is excluded from
/// spending until the owner confirms.
class TransferRepository {
  TransferRepository(this._db, this._clock);
  final AppDatabase _db;
  final Clock _clock;

  /// Settings key for the window between the two legs, in minutes.
  static const windowSetting = 'self_transfer_window_minutes';

  /// Settings key for shops and payees the owner answered "No, spending" for (JSON list).
  static const notTransferSetting = 'self_transfer_no_merchants';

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

  Future<Set<String>> _notTransfer() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(notTransferSetting))).getSingleOrNull();
    if (row == null) return {};
    try {
      return (jsonDecode(row.value) as List).cast<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveNotTransfer(Set<String> keys) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: notTransferSetting,
          value: jsonEncode(keys.toList()..sort()),
        ),
      );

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
    final found = detectSelfTransfers(
      rows,
      accounts,
      window: await _window(),
      notTransferMerchants: await _notTransfer(),
    );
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

  /// Answers already given, newest first.
  Future<List<SelfTransferReview>> answered({int limit = 50}) =>
      (_db.select(_db.selfTransferReviews)
            ..where((r) => r.answer.equals(TransferAnswer.pending.name).not())
            ..orderBy([(r) => OrderingTerm.desc(r.answeredAt)])
            ..limit(limit))
          .get();

  /// The owner's answer. "Yes" marks the transaction (and its pair) as a self transfer, so it
  /// leaves spending totals and budgets. "No" puts it back. The answer can be changed later.
  ///
  /// For a single leg with a merchant the answer is remembered: "Yes" files that merchant under
  /// Transfer from now on; "No" stops it being suggested again.
  Future<void> answer(int reviewId, {required bool yes}) async {
    await _db.transaction(() async {
      final r = await (_db.select(
        _db.selfTransferReviews,
      )..where((x) => x.id.equals(reviewId))).getSingleOrNull();
      if (r == null) return;
      final ids = [r.transactionId, ?r.pairedTransactionId];
      await (_db.update(
        _db.selfTransferReviews,
      )..where((x) => x.id.equals(reviewId))).write(
        SelfTransferReviewsCompanion(
          answer: Value(yes ? TransferAnswer.yes : TransferAnswer.no),
          answeredAt: Value(_clock.now()),
        ),
      );
      await (_db.update(_db.transactions)..where((t) => t.id.isIn(ids))).write(
        TransactionsCompanion(selfTransfer: Value(yes)),
      );
      if (r.pairedTransactionId != null) return;
      final t = await (_db.select(
        _db.transactions,
      )..where((x) => x.id.equals(r.transactionId))).getSingleOrNull();
      final key = merchantKey(t?.merchant);
      if (key.isEmpty) return;
      final no = await _notTransfer();
      if (yes) {
        if (no.remove(key)) await _saveNotTransfer(no);
        await _db
            .into(_db.merchantRules)
            .insert(
              MerchantRulesCompanion.insert(
                merchantKey: key,
                categoryName: 'Transfer',
                createdAt: _clock.now(),
              ),
              onConflict: DoUpdate(
                (_) => const MerchantRulesCompanion(
                  categoryName: Value('Transfer'),
                ),
                target: [_db.merchantRules.merchantKey],
              ),
            );
      } else {
        await _saveNotTransfer(no..add(key));
        await (_db.delete(_db.merchantRules)..where(
              (m) =>
                  m.merchantKey.equals(key) & m.categoryName.equals('Transfer'),
            ))
            .go();
      }
    });
  }
}
