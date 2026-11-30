import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../../core/secret_store.dart';

/// This phone's long-term identity for household sharing: an Ed25519 key pair. The private
/// seed lives in the Keystore / Keychain (this device only, never backed up or exported). The
/// public key is what the other phone stores to recognise this one.
class HouseholdIdentity {
  HouseholdIdentity(this._store);
  final SecretStore _store;

  static const seedKey = 'pv_household_seed';
  static final _ed = Ed25519();

  /// Made on first use. Returns the key pair.
  Future<SimpleKeyPair> keyPair() async {
    var stored = await _store.read(seedKey);
    if (stored == null) {
      final r = Random.secure();
      stored = base64Encode(List<int>.generate(32, (_) => r.nextInt(256)));
      await _store.write(seedKey, stored);
    }
    return _ed.newKeyPairFromSeed(base64Decode(stored));
  }

  Future<List<int>> publicKey() async =>
      (await (await keyPair()).extractPublicKey()).bytes;

  Future<List<int>> sign(List<int> data) async =>
      (await _ed.sign(data, keyPair: await keyPair())).bytes;

  /// True when [signature] over [data] was made by the owner of [publicKey].
  static Future<bool> verify(
    List<int> publicKey,
    List<int> data,
    List<int> signature,
  ) => _ed.verify(
    data,
    signature: Signature(
      signature,
      publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
    ),
  );

  /// Forgets the identity. Used by Erase everything: the other phone then no longer recognises
  /// this one, and a new identity is made on the next pairing.
  Future<void> forget() => _store.delete(seedKey);
}
