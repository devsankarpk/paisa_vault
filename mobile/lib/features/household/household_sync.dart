import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import '../vault/hidden_guard.dart';
import 'household_node.dart';

/// One transaction as it travels to the other phone. No message text, no note, no account
/// number: only what a shared list needs.
class SharedItem {
  const SharedItem(this.id, this.version, this.fields);
  final int id;
  final String version;
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {'id': id, 'v': version, 'f': fields};
}

/// A transaction that was sent before and is no longer shared (or no longer exists).
class SharedGone {
  const SharedGone(this.id);
  final int id;
}

class SyncBatch {
  const SyncBatch(this.items, this.gone, this.more);
  final List<SharedItem> items;
  final List<SharedGone> gone;

  /// True when more changes are waiting after this batch.
  final bool more;
  bool get isEmpty => items.isEmpty && gone.isEmpty;
}

/// Which of this phone's transactions go to the household, and keeping the other phone's copies.
///
/// A transaction is shared when its share switch is on, or its category is one the owner chose to
/// share. Hidden transactions are not in main.db, so they cannot be shared. Confirmed self
/// transfers and anything still waiting to be checked are never sent.
class HouseholdSync {
  HouseholdSync(this._db, this._clock, {HiddenGuard? guard, this.onApplied})
    // ignore: prefer_initializing_formals
    : _guard = guard;

  /// Called after received changes were saved (a sync or a file import). Used to check the
  /// household budget. Must not throw.
  final Future<void> Function()? onApplied;
  final AppDatabase _db;
  final Clock _clock;
  final HiddenGuard? _guard;

  /// [HouseholdTransaction.duplicateOfId] value for a received transaction that is the same
  /// payment as one the owner hid. It is not shown, so a hidden payment cannot be seen through
  /// the partner's copy of it.
  static const hiddenMatch = 0;

  /// How far apart in time two copies of the same payment may be.
  static const duplicateWindow = Duration(hours: 36);

  /// Largest batch sent or accepted in one message.
  static const batchSize = 400;
  static const shareCategoriesKey = 'household_share_categories';
  static final _sha = Sha256();

  // ------------------------------------------------------------- share rules

  Future<Set<String>> shareCategories() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(shareCategoriesKey))).getSingleOrNull();
    if (row == null) return {};
    try {
      return (jsonDecode(row.value) as List).cast<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> setShareCategories(Set<String> names) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: shareCategoriesKey,
          value: jsonEncode(names.toList()..sort()),
        ),
      );

  Future<void> setShared(int transactionId, bool shared) =>
      (_db.update(_db.transactions)..where((t) => t.id.equals(transactionId)))
          .write(TransactionsCompanion(shared: Value(shared)));

  // ----------------------------------------------------------------- sending

  Future<String> _version(Map<String, Object?> fields) async {
    final keys = fields.keys.toList()..sort();
    final canonical = jsonEncode({for (final k in keys) k: fields[k]});
    final h = await _sha.hash(utf8.encode(canonical));
    return h.bytes
        .sublist(0, 12)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  /// The transactions that are shared right now, by local id.
  Future<List<Transaction>> sharedNow() async {
    final cats = await shareCategories();
    final rows =
        await (_db.select(_db.transactions)..where(
              (t) =>
                  t.selfTransfer.equals(false) &
                  t.status.equals(TransactionStatus.confirmed.name),
            ))
            .get();
    return [
      for (final t in rows)
        if (t.categoryName != 'Transfer' &&
            (t.shared ||
                (t.categoryName != null && cats.contains(t.categoryName))))
          t,
    ];
  }

  Map<String, Object?> _fields(Transaction t) => {
    'amount': t.amountPaise,
    'cur': t.currency,
    'dir': t.direction.name,
    'at': t.occurredAt.toUtc().millisecondsSinceEpoch,
    if (t.merchant != null) 'merchant': t.merchant,
    if (t.categoryName != null) 'cat': t.categoryName,
    if (t.channel != null) 'chan': t.channel,
    if (t.bankCode != null) 'bank': t.bankCode,
    if (t.last4 != null) 'last4': t.last4,
    if (t.accountKind != null) 'kind': t.accountKind,
    if (t.reference != null) 'ref': t.reference,
    'fp': t.fingerprint,
  };

  /// Everything that is shared right now, whether or not it was sent before. For the file
  /// fallback, which has no confirmation to record, so nothing is marked as sent.
  Future<List<SharedItem>> snapshot() async {
    final items = <SharedItem>[];
    for (final t in await sharedNow()) {
      final f = _fields(t);
      items.add(SharedItem(t.id, await _version(f), f));
    }
    return items;
  }

  /// Changes since the last confirmed sync with [peerId]: new or edited shared transactions, and
  /// ones that stopped being shared. At most [batchSize] of them.
  Future<SyncBatch> pending(int peerId) async {
    final sent = {
      for (final s in await (_db.select(
        _db.householdSent,
      )..where((x) => x.peerId.equals(peerId))).get())
        s.transactionId: s.hash,
    };
    final items = <SharedItem>[];
    final nowShared = <int>{};
    var more = false;
    for (final t in await sharedNow()) {
      nowShared.add(t.id);
      final f = _fields(t);
      final v = await _version(f);
      if (sent[t.id] == v) continue;
      if (items.length >= batchSize) {
        more = true;
        continue;
      }
      items.add(SharedItem(t.id, v, f));
    }
    final gone = <SharedGone>[];
    for (final id in sent.keys) {
      if (nowShared.contains(id)) continue;
      if (items.length + gone.length >= batchSize) {
        more = true;
        break;
      }
      gone.add(SharedGone(id));
    }
    return SyncBatch(items, gone, more);
  }

  /// Records that [peerId] confirmed it has [batch]. Called only after the confirmation.
  Future<void> markSent(int peerId, SyncBatch batch) async {
    final now = _clock.now();
    await _db.transaction(() async {
      for (final i in batch.items) {
        await _db
            .into(_db.householdSent)
            .insertOnConflictUpdate(
              HouseholdSentCompanion.insert(
                peerId: peerId,
                transactionId: i.id,
                hash: i.version,
                sentAt: now,
              ),
            );
      }
      for (final g in batch.gone) {
        await (_db.delete(_db.householdSent)..where(
              (s) => s.peerId.equals(peerId) & s.transactionId.equals(g.id),
            ))
            .go();
      }
    });
  }

  // --------------------------------------------------------------- receiving

  static bool _text(Object? v, {int max = 200}) =>
      v == null || (v is String && v.length <= max);

  /// Keeps the other phone's changes. Items that are malformed are skipped, never half applied.
  /// Returns how many items and removals were applied.
  Future<int> apply(
    int peerId, {
    required List<Map<String, Object?>> items,
    required List<int> gone,
  }) async {
    var applied = 0;
    final now = _clock.now();
    await _db.transaction(() async {
      for (final raw in items) {
        final id = raw['id'];
        final v = raw['v'];
        final f = raw['f'];
        if (id is! int || v is! String || v.length > 64 || f is! Map) continue;
        final amount = f['amount'];
        final at = f['at'];
        final dir = f['dir'];
        final fp = f['fp'];
        if (amount is! int || amount <= 0 || at is! int || fp is! String) {
          continue;
        }
        if (dir != 'debit' && dir != 'credit') continue;
        if (![
              f['merchant'],
              f['cat'],
              f['chan'],
              f['bank'],
              f['last4'],
              f['kind'],
              f['ref'],
              f['cur'],
            ].every(_text) ||
            fp.length > 128) {
          continue;
        }
        final existing =
            await (_db.select(_db.householdTransactions)..where(
                  (t) => t.peerId.equals(peerId) & t.remoteId.equals(id),
                ))
                .getSingleOrNull();
        if (existing != null && existing.version == v) {
          applied++;
          continue;
        }
        final companion = HouseholdTransactionsCompanion(
          peerId: Value(peerId),
          remoteId: Value(id),
          amountPaise: Value(amount),
          currency: Value((f['cur'] as String?) ?? 'INR'),
          direction: Value(dir == 'debit' ? Direction.debit : Direction.credit),
          merchant: Value(f['merchant'] as String?),
          categoryName: Value(f['cat'] as String?),
          channel: Value(f['chan'] as String?),
          bankCode: Value(f['bank'] as String?),
          last4: Value(f['last4'] as String?),
          accountKind: Value(f['kind'] as String?),
          reference: Value(f['ref'] as String?),
          fingerprint: Value(fp),
          occurredAt: Value(
            DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
          ),
          version: Value(v),
          receivedAt: Value(now),
        );
        if (existing == null) {
          await _db.into(_db.householdTransactions).insert(companion);
        } else {
          await (_db.update(
            _db.householdTransactions,
          )..where((t) => t.id.equals(existing.id))).write(companion);
        }
        applied++;
      }
      for (final id in gone) {
        applied += await (_db.delete(
          _db.householdTransactions,
        )..where((t) => t.peerId.equals(peerId) & t.remoteId.equals(id))).go();
      }
    });
    await rematch();
    if (applied > 0) {
      try {
        await onApplied?.call();
      } catch (_) {
        // An alert that cannot be shown (for example notifications turned off) must never
        // fail a sync: the changes are already saved.
      }
    }
    return applied;
  }

  /// Finds received transactions that are the same payment as one of this phone's own (a joint
  /// account whose SMS reached both phones): same bank, last 4 digits, amount, direction and
  /// bank reference, and within [duplicateWindow] of each other. A match is marked, so the
  /// payment is shown once, as this phone's own. A received payment that is the same as one
  /// the owner hid is marked [hiddenMatch] and not shown. Without a bank reference nothing
  /// matches, so two real payments of the same amount are never merged.
  ///
  /// Safe to run any time; it also undoes a match when the own copy is gone. Returns how many
  /// received transactions changed.
  Future<int> rematch() async {
    var changed = 0;
    final received = await _db.select(_db.householdTransactions).get();
    for (final r in received) {
      int? match;
      final ref = r.reference;
      if (ref != null && r.bankCode != null && r.last4 != null) {
        final own =
            await (_db.select(_db.transactions)..where(
                  (t) =>
                      t.bankCode.equals(r.bankCode!) &
                      t.last4.equals(r.last4!) &
                      t.amountPaise.equals(r.amountPaise) &
                      t.direction.equals(r.direction.name) &
                      t.reference.equals(ref),
                ))
                .get();
        for (final t in own) {
          if (t.occurredAt.difference(r.occurredAt).abs() <= duplicateWindow &&
              (match == null || t.id < match)) {
            match = t.id;
          }
        }
        if (match == null && _guard != null) {
          final hidden = await _guard.isRepeat(
            fingerprint: r.fingerprint,
            hasReference: true,
          );
          if (hidden) match = hiddenMatch;
        }
      }
      if (match != r.duplicateOfId) {
        await (_db.update(_db.householdTransactions)
              ..where((t) => t.id.equals(r.id)))
            .write(HouseholdTransactionsCompanion(duplicateOfId: Value(match)));
        changed++;
      }
    }
    return changed;
  }

  /// Everything received from the paired phones, newest first.
  /// The partner's received transactions that count towards the household, each payment once.
  /// A copy of a payment already counted as mine ([ownSharedIds]), or one I hid, is left out.
  /// If my own copy is not shared, the partner's copy is the only one the household sees.
  Future<List<HouseholdTransaction>> countedReceived(
    Set<int> ownSharedIds,
  ) async => [
    for (final r in await _db.select(_db.householdTransactions).get())
      if (!(r.duplicateOfId != null &&
          (r.duplicateOfId == hiddenMatch ||
              ownSharedIds.contains(r.duplicateOfId))))
        r,
  ];

  Stream<List<HouseholdTransaction>> watchReceived() => (_db.select(
    _db.householdTransactions,
  )..orderBy([(t) => OrderingTerm.desc(t.occurredAt)])).watch();

  // ----------------------------------------------------------- the two sides

  final _offered = <int, SyncBatch>{}; // batch this phone offered, by peer
  final _syncing = <int>{}; // peers this phone is syncing with right now
  final _offerIds = <int, String>{};

  String _newId() => List.generate(
    8,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  /// The answering side: handles `sync.pull`, `sync.confirm` and `sync.push` from a paired phone.
  Future<Map<String, Object?>> handle(
    HouseholdPeer peer,
    Map<String, Object?> request,
  ) async {
    // Two syncs between the same phones at once could deliver an older version after a newer
    // one. While this phone runs its own sync with the peer, the peer's requests are refused
    // and the peer tries again later.
    if (_syncing.contains(peer.id)) {
      return {'type': 'error', 'reason': 'busy'};
    }
    switch (request['type']) {
      case 'sync.pull':
        final batch = await pending(peer.id);
        final id = _newId();
        _offered[peer.id] = batch;
        _offerIds[peer.id] = id;
        return {
          'type': 'sync.batch',
          'batch': id,
          'items': [for (final i in batch.items) i.toJson()],
          'gone': [for (final g in batch.gone) g.id],
          'more': batch.more,
        };
      case 'sync.confirm':
        final batch = _offered[peer.id];
        if (batch != null && _offerIds[peer.id] == request['batch']) {
          await markSent(peer.id, batch);
          _offered.remove(peer.id);
          _offerIds.remove(peer.id);
          return {'type': 'sync.ok'};
        }
        return {'type': 'error', 'reason': 'unknown batch'};
      case 'sync.push':
        final items = request['items'];
        final gone = request['gone'];
        if (items is! List || gone is! List) {
          return {'type': 'error', 'reason': 'bad batch'};
        }
        if (items.length + gone.length > batchSize) {
          return {'type': 'error', 'reason': 'batch too large'};
        }
        final applied = await apply(
          peer.id,
          items: [
            for (final i in items)
              if (i is Map) i.cast<String, Object?>(),
          ],
          gone: [
            for (final g in gone)
              if (g is int) g,
          ],
        );
        return {'type': 'sync.ack', 'applied': applied};
      default:
        return {'type': 'error', 'reason': 'unknown request'};
    }
  }

  /// The starting side: sends this phone's changes, then collects the other phone's. Safe to
  /// repeat or to cut off half way: a change is marked sent only after the other phone
  /// confirmed it, and applying the same change twice does nothing.
  Future<SyncResult> syncOver(PeerLink link, HouseholdPeer peer) async {
    if (!_syncing.add(peer.id)) {
      throw const LinkException('a sync with this phone is already running');
    }
    try {
      return await _syncOver(link, peer);
    } finally {
      _syncing.remove(peer.id);
    }
  }

  Future<SyncResult> _syncOver(PeerLink link, HouseholdPeer peer) async {
    var sent = 0;
    var received = 0;
    // 1. push
    for (var round = 0; round < 1000; round++) {
      final batch = await pending(peer.id);
      if (batch.isEmpty) break;
      final reply = await link.request({
        'type': 'sync.push',
        'items': [for (final i in batch.items) i.toJson()],
        'gone': [for (final g in batch.gone) g.id],
      });
      if (reply['type'] != 'sync.ack') {
        throw LinkException(
          'the other phone refused the changes (${reply['reason'] ?? 'unknown'})',
        );
      }
      await markSent(peer.id, batch);
      sent += batch.items.length + batch.gone.length;
    }
    // 2. pull
    for (var round = 0; round < 1000; round++) {
      final reply = await link.request({'type': 'sync.pull'});
      if (reply['type'] != 'sync.batch') {
        throw LinkException(
          'the other phone did not send its changes (${reply['reason'] ?? 'unknown'})',
        );
      }
      final items = reply['items'];
      final gone = reply['gone'];
      if (items is! List || gone is! List) {
        throw const LinkException('bad batch');
      }
      if (items.length + gone.length > batchSize) {
        throw const LinkException('the other phone sent too much at once');
      }
      await apply(
        peer.id,
        items: [
          for (final i in items)
            if (i is Map) i.cast<String, Object?>(),
        ],
        gone: [
          for (final g in gone)
            if (g is int) g,
        ],
      );
      received += items.length + gone.length;
      if (items.isEmpty && gone.isEmpty) break;
      final ok = await link.request({
        'type': 'sync.confirm',
        'batch': reply['batch'],
      });
      if (ok['type'] != 'sync.ok') {
        throw const LinkException('batch not confirmed');
      }
      if (reply['more'] != true) break;
    }
    return SyncResult(sent, received);
  }

  /// Writes one line to the sync log.
  Future<void> log(
    int peerId, {
    required int sent,
    required int received,
    String? problem,
  }) => _db
      .into(_db.syncLog)
      .insert(
        SyncLogCompanion.insert(
          peerId: peerId,
          at: _clock.now(),
          sent: sent,
          received: received,
          ok: problem == null,
          problem: Value(problem),
        ),
      );
}

class SyncResult {
  const SyncResult(this.sent, this.received);
  final int sent;
  final int received;
}
