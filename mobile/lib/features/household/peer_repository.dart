import 'dart:convert';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';

/// The phones this phone is paired with.
class PeerRepository {
  PeerRepository(this._db, this._clock);
  final AppDatabase _db;
  final Clock _clock;

  static String keyText(List<int> publicKey) => base64Encode(publicKey);

  /// Saves a newly paired phone. Pairing the same phone again after it was removed brings it
  /// back. Returns null when this phone is already paired and active.
  Future<HouseholdPeer?> add(String name, List<int> publicKey) async {
    final key = keyText(publicKey);
    final existing = await (_db.select(
      _db.householdPeers,
    )..where((p) => p.publicKey.equals(key))).getSingleOrNull();
    final now = _clock.now();
    if (existing == null) {
      return _db
          .into(_db.householdPeers)
          .insertReturning(
            HouseholdPeersCompanion.insert(
              name: name,
              publicKey: key,
              pairedAt: now,
            ),
          );
    }
    if (existing.revokedAt == null) return null;
    await (_db.update(
      _db.householdPeers,
    )..where((p) => p.id.equals(existing.id))).write(
      HouseholdPeersCompanion(
        name: Value(name),
        pairedAt: Value(now),
        lastSyncAt: const Value(null),
        revokedAt: const Value(null),
      ),
    );
    return (_db.select(
      _db.householdPeers,
    )..where((p) => p.id.equals(existing.id))).getSingle();
  }

  /// Phones that are paired and not removed.
  Future<List<HouseholdPeer>> active() =>
      (_db.select(_db.householdPeers)
            ..where((p) => p.revokedAt.isNull())
            ..orderBy([(p) => OrderingTerm.asc(p.id)]))
          .get();

  /// The paired phone with this identity key, or null when it is unknown or was removed. A
  /// removed phone is never talked to again.
  Future<HouseholdPeer?> activeByKey(List<int> publicKey) =>
      (_db.select(_db.householdPeers)..where(
            (p) =>
                p.publicKey.equals(keyText(publicKey)) & p.revokedAt.isNull(),
          ))
          .getSingleOrNull();

  /// Removes a phone (it was lost, sold or replaced). Its key stays on record as removed, so it
  /// cannot connect again until it is paired afresh.
  Future<void> revoke(int id) =>
      (_db.update(_db.householdPeers)..where((p) => p.id.equals(id))).write(
        HouseholdPeersCompanion(revokedAt: Value(_clock.now())),
      );

  Future<void> markSynced(int id) =>
      (_db.update(_db.householdPeers)..where((p) => p.id.equals(id))).write(
        HouseholdPeersCompanion(lastSyncAt: Value(_clock.now())),
      );
}
