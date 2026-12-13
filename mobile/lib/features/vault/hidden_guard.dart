import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import '../../core/secret_store.dart';

/// What a repeat of a hidden transaction carries into the queue (fields only, no SMS text).
class QueuedHidden {
  const QueuedHidden({
    required this.amountPaise,
    required this.direction,
    required this.channel,
    required this.merchant,
    required this.categoryName,
    required this.bankCode,
    required this.last4,
    required this.accountKind,
    required this.reference,
    required this.fingerprint,
    required this.occurredAt,
    this.smsHash,
  });

  /// Hash of the saved SMS, so unhiding can forget it. Not the text.
  final String? smsHash;
  final int amountPaise;
  final Direction direction;
  final String? channel;
  final String? merchant;
  final String? categoryName;
  final String? bankCode;
  final String? last4;
  final String? accountKind;
  final String? reference;
  final String fingerprint;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => {
    'a': amountPaise,
    'd': direction.name,
    'ch': channel,
    'm': merchant,
    'c': categoryName,
    'b': bankCode,
    'l': last4,
    'k': accountKind,
    'r': reference,
    'f': fingerprint,
    't': occurredAt.millisecondsSinceEpoch,
    's': smsHash,
  };

  factory QueuedHidden.fromJson(Map<String, Object?> j) => QueuedHidden(
    amountPaise: j['a']! as int,
    direction: Direction.values.byName(j['d']! as String),
    channel: j['ch'] as String?,
    merchant: j['m'] as String?,
    categoryName: j['c'] as String?,
    bankCode: j['b'] as String?,
    last4: j['l'] as String?,
    accountKind: j['k'] as String?,
    reference: j['r'] as String?,
    fingerprint: j['f']! as String,
    occurredAt: DateTime.fromMillisecondsSinceEpoch(j['t']! as int),
    smsHash: j['s'] as String?,
  );
}

/// Keeps a repeat of a hidden transaction hidden while the vault is locked.
///
/// main.db holds only keyed hashes (HMAC-SHA256) of the transaction's fingerprint and of its
/// SMS, never the transaction. A message whose hash matches is not shown: its fields are
/// encrypted into a queue and move into vault.db the next time the owner opens the vault.
/// The key sits in the Keystore / Keychain, so it can be used in the background. That is the
/// same protection as main.db's own key (see docs/adr/0003-vault-key.md).
class HiddenGuard {
  HiddenGuard(this._db, this._store, this._clock);
  final AppDatabase _db;
  final SecretStore _store;
  final Clock _clock;

  static const keyName = 'pv_hidden_guard_key';
  static final _gcm = AesGcm.with256bits();

  Future<List<int>> _root() async {
    final saved = await _store.read(keyName);
    if (saved != null) return base64Decode(saved);
    final fresh = (await _gcm.newSecretKey()).extractBytes();
    final bytes = await fresh;
    await _store.write(keyName, base64Encode(bytes));
    return bytes;
  }

  Future<SecretKey> _sub(String purpose) async =>
      // Pure Dart on purpose: with an empty salt the Android native HMAC throws "Empty key"
      // (found 13 Dec 2026 on the vivo, where it broke every household sync). The result is
      // the same standard HKDF, so existing hashes still match.
      DartHkdf(hmac: DartHmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(await _root()),
        nonce: const <int>[],
        info: utf8.encode('paisa-vault hidden $purpose v1'),
      );

  Future<String> _mac(String kind, String value) async {
    final m = await DartHmac.sha256().calculateMac(
      utf8.encode('$kind|$value'),
      secretKey: await _sub('hash'),
    );
    return base64Encode(m.bytes);
  }

  /// Remembers a transaction that was just hidden. [smsHash] is the saved message's content
  /// hash, when there is one.
  Future<void> remember({required String fingerprint, String? smsHash}) async {
    final now = _clock.now();
    Future<void> put(String h) => _db
        .into(_db.hiddenHash)
        .insert(
          HiddenHashCompanion.insert(hash: h, createdAt: now),
          mode: InsertMode.insertOrIgnore,
        );
    await put(await _mac('fp', fingerprint));
    if (smsHash != null) await put(await _mac('sms', smsHash));
  }

  /// Forgets the hashes of a transaction that was unhidden.
  Future<void> forget({required String fingerprint, String? smsHash}) async {
    for (final h in [
      await _mac('fp', fingerprint),
      if (smsHash != null) await _mac('sms', smsHash),
    ]) {
      await (_db.delete(_db.hiddenHash)..where((x) => x.hash.equals(h))).go();
    }
  }

  /// True when this message repeats a hidden one. The fingerprint only counts when the
  /// message has a bank reference number, the same rule used for ordinary duplicates.
  Future<bool> isRepeat({
    required String fingerprint,
    required bool hasReference,
    String? smsHash,
  }) async {
    final hashes = [
      if (hasReference) await _mac('fp', fingerprint),
      if (smsHash != null) await _mac('sms', smsHash),
    ];
    if (hashes.isEmpty) return false;
    final hit =
        await (_db.select(_db.hiddenHash)
              ..where((x) => x.hash.isIn(hashes))
              ..limit(1))
            .get();
    return hit.isNotEmpty;
  }

  Future<void> enqueue(QueuedHidden q) async {
    final box = await _gcm.encrypt(
      utf8.encode(jsonEncode(q.toJson())),
      secretKey: await _sub('queue'),
    );
    await _db
        .into(_db.hiddenQueue)
        .insert(
          HiddenQueueCompanion.insert(
            payload: base64Encode([
              ...box.nonce,
              ...box.cipherText,
              ...box.mac.bytes,
            ]),
            createdAt: _clock.now(),
          ),
        );
  }

  /// Queued items, oldest first, with the row ids to delete once they are stored.
  Future<List<(int, QueuedHidden)>> queued() async {
    final rows = await (_db.select(
      _db.hiddenQueue,
    )..orderBy([(q) => OrderingTerm.asc(q.id)])).get();
    final out = <(int, QueuedHidden)>[];
    for (final r in rows) {
      final raw = base64Decode(r.payload);
      if (raw.length < 28) continue;
      try {
        final clear = await _gcm.decrypt(
          SecretBox(
            raw.sublist(12, raw.length - 16),
            nonce: raw.sublist(0, 12),
            mac: Mac(raw.sublist(raw.length - 16)),
          ),
          secretKey: await _sub('queue'),
        );
        out.add((
          r.id,
          QueuedHidden.fromJson(
            jsonDecode(utf8.decode(clear)) as Map<String, Object?>,
          ),
        ));
      } on SecretBoxAuthenticationError {
        continue;
      }
    }
    return out;
  }

  Future<void> done(int queueId) =>
      (_db.delete(_db.hiddenQueue)..where((q) => q.id.equals(queueId))).go();
}
