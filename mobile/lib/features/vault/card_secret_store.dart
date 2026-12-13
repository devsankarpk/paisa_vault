import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:drift/drift.dart' show Value;

import '../../core/clock.dart';
import 'vault_database.dart';
import 'vault_session.dart';

/// Why a card number was not accepted.
enum NumberProblem { badLength, notDigits, failsCheck }

/// Digits only, 12 to 19 long, and passing the Luhn check every real card number passes.
NumberProblem? checkCardNumber(String raw) {
  final n = raw.replaceAll(RegExp(r'[\s-]'), '');
  if (!RegExp(r'^\d+$').hasMatch(n)) return NumberProblem.notDigits;
  if (n.length < 12 || n.length > 19) return NumberProblem.badLength;
  var sum = 0;
  for (var i = 0; i < n.length; i++) {
    var d = int.parse(n[n.length - 1 - i]);
    if (i.isOdd) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
  }
  return sum % 10 == 0 ? null : NumberProblem.failsCheck;
}

/// A card's clear number and PIN, for the encrypted backup only. Never log or show these.
class CardSecretPlain {
  const CardSecretPlain(
    this.cardId,
    this.number,
    this.pin, [
    this.mpin,
    this.upiPin,
  ]);
  final int cardId;
  final String? number;
  final String? pin;
  final String? mpin;
  final String? upiPin;
}

/// The optional numeric codes kept next to a card. Each is 4 to 6 digits and sealed on its own.
enum CardCode { cardPin, mpin, upiPin }

/// Full card numbers, encrypted field by field (AES-256-GCM) inside vault.db, on top of the
/// database's own encryption. Works only while the vault is open. No CVV, ever.
class CardSecretStore {
  CardSecretStore(this._session, this._clock);
  final VaultSession _session;
  final Clock _clock;

  static final _gcm = AesGcm.with256bits();

  /// A separate key for card fields, derived from the vault key.
  Future<SecretKey> _fieldKey() =>
      // Pure Dart: Android's own HMAC throws "Empty key" for the empty salt used here.
      DartHkdf(hmac: DartHmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(_session.key),
        nonce: const <int>[],
        info: utf8.encode('paisa-vault card field v1'),
      );

  /// Ties each ciphertext to its card so rows cannot be swapped.
  List<int> _aad(String id, String field) => utf8.encode('$id|$field');

  Future<String> _seal(String id, String field, String value) async {
    final box = await _gcm.encrypt(
      utf8.encode(value),
      secretKey: await _fieldKey(),
      aad: _aad(id, field),
    );
    return base64Encode([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<String?> _open(String id, String field, String? stored) async {
    if (stored == null) return null;
    final raw = base64Decode(stored);
    if (raw.length < 12 + 16) return null;
    try {
      final clear = await _gcm.decrypt(
        SecretBox(
          raw.sublist(12, raw.length - 16),
          nonce: raw.sublist(0, 12),
          mac: Mac(raw.sublist(raw.length - 16)),
        ),
        secretKey: await _fieldKey(),
        aad: _aad(id, field),
      );
      return utf8.decode(clear);
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  /// Saves the number for [cardId]. Returns the problem when it is not a valid number.
  Future<NumberProblem?> saveNumber(int cardId, String raw) async {
    final problem = checkCardNumber(raw);
    if (problem != null) return problem;
    final id = '$cardId';
    final cipher = await _seal(
      id,
      'number',
      raw.replaceAll(RegExp(r'[\s-]'), ''),
    );
    final db = _session.db;
    await db
        .into(db.cardSecrets)
        .insertOnConflictUpdate(
          CardSecretsCompanion(
            id: Value(id),
            numberCipher: Value(cipher),
            createdAt: Value(_clock.now()),
          ),
        );
    return null;
  }

  /// The saved number, or null when none is saved.
  Future<String?> readNumber(int cardId) async {
    final db = _session.db;
    final row = await (db.select(
      db.cardSecrets,
    )..where((t) => t.id.equals('$cardId'))).getSingleOrNull();
    return _open('$cardId', 'number', row?.numberCipher);
  }

  /// A card PIN, mobile banking PIN or UPI PIN is 4 to 6 digits, nothing else.
  static bool validPin(String pin) => RegExp(r'^\d{4,6}$').hasMatch(pin);

  static String _field(CardCode c) => switch (c) {
    CardCode.cardPin => 'pin',
    CardCode.mpin => 'mpin',
    CardCode.upiPin => 'upipin',
  };

  CardSecretsCompanion _companion(CardCode c, Value<String?> v) => switch (c) {
    CardCode.cardPin => CardSecretsCompanion(pinCipher: v),
    CardCode.mpin => CardSecretsCompanion(mpinCipher: v),
    CardCode.upiPin => CardSecretsCompanion(upiPinCipher: v),
  };

  String? _cipherOf(CardSecret row, CardCode c) => switch (c) {
    CardCode.cardPin => row.pinCipher,
    CardCode.mpin => row.mpinCipher,
    CardCode.upiPin => row.upiPinCipher,
  };

  /// Saves one optional code. False when it is not 4 to 6 digits. Keeps everything else saved.
  Future<bool> saveCode(int cardId, CardCode code, String value) async {
    if (!validPin(value)) return false;
    final id = '$cardId';
    final cipher = await _seal(id, _field(code), value);
    final db = _session.db;
    final exists = await (db.select(
      db.cardSecrets,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (exists == null) {
      await db
          .into(db.cardSecrets)
          .insert(
            _companion(
              code,
              Value(cipher),
            ).copyWith(id: Value(id), createdAt: Value(_clock.now())),
          );
    } else {
      await (db.update(
        db.cardSecrets,
      )..where((t) => t.id.equals(id))).write(_companion(code, Value(cipher)));
    }
    return true;
  }

  Future<String?> readCode(int cardId, CardCode code) async {
    final db = _session.db;
    final row = await (db.select(
      db.cardSecrets,
    )..where((t) => t.id.equals('$cardId'))).getSingleOrNull();
    if (row == null) return null;
    return _open('$cardId', _field(code), _cipherOf(row, code));
  }

  Future<void> deleteCode(int cardId, CardCode code) async {
    final db = _session.db;
    await (db.update(db.cardSecrets)..where((t) => t.id.equals('$cardId')))
        .write(_companion(code, const Value(null)));
  }

  /// The optional card PIN.
  Future<bool> savePin(int cardId, String pin) =>
      saveCode(cardId, CardCode.cardPin, pin);
  Future<String?> readPin(int cardId) => readCode(cardId, CardCode.cardPin);
  Future<void> deletePin(int cardId) => deleteCode(cardId, CardCode.cardPin);

  Future<void> delete(int cardId) async {
    final db = _session.db;
    await (db.delete(
      db.cardSecrets,
    )..where((t) => t.id.equals('$cardId'))).go();
  }

  /// Every saved number and PIN, decrypted, for the backup file. Skips any that fail to open.
  Future<List<CardSecretPlain>> all() async {
    final db = _session.db;
    final out = <CardSecretPlain>[];
    for (final row in await db.select(db.cardSecrets).get()) {
      final cardId = int.tryParse(row.id);
      if (cardId == null) continue;
      final number = await _open(row.id, 'number', row.numberCipher);
      final pin = await _open(row.id, 'pin', row.pinCipher);
      final mpin = await _open(row.id, 'mpin', row.mpinCipher);
      final upi = await _open(row.id, 'upipin', row.upiPinCipher);
      if (number != null || pin != null || mpin != null || upi != null) {
        out.add(CardSecretPlain(cardId, number, pin, mpin, upi));
      }
    }
    return out;
  }

  /// Removes every saved number and PIN. Used when a restore replaces all cards.
  Future<void> deleteAll() async {
    final db = _session.db;
    await db.delete(db.cardSecrets).go();
  }
}
