import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/settings/erase_service.dart';
import 'package:paisa_vault/features/vault/biometric_key_store.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// Stands in for the Secure Enclave / Keystore: the key can be read only when the (fake) owner
/// passes the prompt, and it disappears when biometrics change.
class FakeHardwareKey implements BiometricKeyStore {
  List<int>? _key;
  bool ownerPasses = true;
  int prompts = 0;

  @override
  bool get promptsItself => true;
  @override
  Future<bool> get exists async => _key != null;
  @override
  Future<void> save(List<int> key) async => _key = List<int>.of(key);
  @override
  Future<List<int>?> read(String reason) async {
    prompts++;
    return ownerPasses ? _key : null;
  }

  @override
  Future<void> delete() async => _key = null;

  /// A new fingerprint was enrolled.
  void biometricsChanged() => _key = null;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late MemorySecretStore store;
  late FakeHardwareKey hardware;
  late FakeBiometrics bio;
  late VaultSession vault;
  late VaultKeyService keys;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_hwbio');
    store = MemorySecretStore();
    hardware = FakeHardwareKey();
    bio = FakeBiometrics();
    final clock = FakeClock(DateTime(2026, 11, 29, 10));
    final pin = PinService(store, clock, iterations: 1000);
    await pin.setPin('2468');
    keys = VaultKeyService(store, iterations: 1000, biometricKey: hardware);
    vault = VaultSession(
      file: File('${dir.path}/vault.db'),
      keys: keys,
      pin: pin,
      biometrics: bio,
      clock: clock,
    );
  });
  tearDown(() async {
    await vault.lock();
    dir.deleteSync(recursive: true);
  });

  test(
    'the biometric copy goes to the hardware store, not the secret store',
    () async {
      await vault.openWithPin('2468', offerBiometrics: true);
      expect(await hardware.exists, isTrue);
      expect(await store.read(VaultKeyService.bioCopyKey), isNull);
      await vault.lock();
      expect(await vault.openWithBiometrics(), isTrue);
      expect(vault.isOpen, isTrue);
      // The phone asked once; the app did not ask a second time.
      expect(hardware.prompts, 1);
      expect(bio.prompts, 0);
    },
  );

  test('a refused prompt opens nothing', () async {
    await vault.openWithPin('2468', offerBiometrics: true);
    await vault.lock();
    hardware.ownerPasses = false;
    expect(await vault.openWithBiometrics(), isFalse);
    expect(vault.isOpen, isFalse);
  });

  test(
    'a new fingerprint kills the copy, the PIN still works and makes a new one',
    () async {
      await vault.openWithPin('2468', offerBiometrics: true);
      await vault.lock();
      hardware.biometricsChanged();
      expect(await keys.hasBiometricCopy, isFalse);
      expect(await vault.openWithBiometrics(), isFalse);
      await vault.openWithPin('2468', offerBiometrics: true);
      expect(await keys.hasBiometricCopy, isTrue);
      await vault.lock();
      expect(await vault.openWithBiometrics(), isTrue);
    },
  );

  test(
    'an old copy in the secret store is deleted at the next PIN opening',
    () async {
      await store.write(VaultKeyService.bioCopyKey, 'AAAA');
      await vault.openWithPin('2468', offerBiometrics: true);
      expect(await store.read(VaultKeyService.bioCopyKey), isNull);
      expect(await hardware.exists, isTrue);
    },
  );

  test('erase everything deletes the hardware copy', () async {
    await vault.openWithPin('2468', offerBiometrics: true);
    await vault.lock();
    await EraseService(
      appSupport: dir,
      keyStore: MemoryKeyStore(),
      secrets: store,
      sms: FakeSmsSource(),
      closeDatabase: () async {},
      biometricKey: hardware,
    ).eraseAll();
    expect(await hardware.exists, isFalse);
  });
}
