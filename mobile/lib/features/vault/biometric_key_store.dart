import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/secret_store.dart';

/// Where the biometric copy of the vault key lives.
abstract class BiometricKeyStore {
  /// True when reading the key makes the phone itself ask for Face ID or fingerprint, so the
  /// app does not need a separate check first.
  bool get promptsItself;

  Future<bool> get exists;
  Future<void> save(List<int> key);

  /// The key after the owner passed Face ID or fingerprint, or null when they did not, the
  /// biometrics changed, or there is no copy.
  Future<List<int>?> read(String reason);
  Future<void> delete();
}

/// A copy kept in the Keystore or Keychain with only the app's own check in front of it. This
/// is the old, weaker scheme. It is used by tests and nowhere in the real app.
class SecretBiometricKeyStore implements BiometricKeyStore {
  SecretBiometricKeyStore(this._store);
  final SecretStore _store;
  static const keyName = 'pv_vault_bio_key';

  @override
  bool get promptsItself => false;
  @override
  Future<bool> get exists async => await _store.read(keyName) != null;
  @override
  Future<void> save(List<int> key) => _store.write(keyName, base64Encode(key));
  @override
  Future<List<int>?> read(String reason) async {
    final v = await _store.read(keyName);
    return v == null ? null : base64Decode(v);
  }

  @override
  Future<void> delete() => _store.delete(keyName);
}

/// The key is locked by the phone's secure hardware. It can be used only right after a fresh
/// Face ID or fingerprint, and it becomes useless if a new fingerprint or face is added.
/// iPhone: a Keychain item with biometry access control (Secure Enclave). Android: an RSA key in
/// the Keystore that needs a biometric for every use; the vault key is encrypted to it.
class NativeBiometricKeyStore implements BiometricKeyStore {
  static const _channel = MethodChannel('paisa_vault/bio_key');

  @override
  bool get promptsItself => true;

  @override
  Future<bool> get exists async {
    try {
      return await _channel.invokeMethod<bool>('exists') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> save(List<int> key) async {
    try {
      await _channel.invokeMethod<void>('save', base64Encode(key));
    } on MissingPluginException {
      // No hardware store on this platform: no biometric copy at all.
    } on PlatformException {
      // The phone refused (no biometrics enrolled, no passcode): the PIN still works.
    }
  }

  @override
  Future<List<int>?> read(String reason) async {
    try {
      final v = await _channel.invokeMethod<String>('read', reason);
      return v == null ? null : base64Decode(v);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _channel.invokeMethod<void>('delete');
    } on MissingPluginException {
      // nothing stored
    } on PlatformException {
      // nothing more to do
    }
  }
}
