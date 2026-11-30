import 'dart:io';

import 'package:drift/drift.dart' show ComparableExpr, OrderingTerm;

import '../../core/clock.dart';
import '../lock/biometrics.dart';
import '../lock/pin_service.dart';
import 'vault_database.dart';
import 'vault_key_service.dart';

/// Opens vault.db only after the owner proves who they are, and closes it again on lock.
/// While the vault is closed the key is not held anywhere in memory.
class VaultSession {
  VaultSession({
    required this.file,
    required this.keys,
    required this.pin,
    required this.biometrics,
    required this.clock,
  });

  final File file;
  final VaultKeyService keys;
  final PinService pin;
  final Biometrics biometrics;
  final Clock clock;

  VaultDatabase? _db;
  List<int>? _key;
  bool get isOpen => _db != null;

  /// The vault key while the vault is open. Throws StateError when it is locked.
  List<int> get key => _key ?? (throw StateError('The vault is locked'));

  /// The open vault. Throws StateError when it is locked, so no code can reach it by accident.
  VaultDatabase get db => _db ?? (throw StateError('The vault is locked'));

  /// Opens with the PIN. The PIN's attempt limit applies. The first successful call creates
  /// the vault key; [offerBiometrics] says whether to keep a Face ID / fingerprint copy too.
  Future<PinCheck> openWithPin(
    String code, {
    bool offerBiometrics = false,
  }) async {
    final check = await pin.verify(code);
    if (check is! PinOk) return check;
    List<int>? key;
    if (await keys.exists) {
      key = await keys.unwrapWithPin(code);
    } else {
      key = await keys.create(code, biometricCopy: offerBiometrics);
    }
    if (key == null) return const PinWrong(0);
    await keys.dropLegacyCopy();
    if (offerBiometrics && !await keys.hasBiometricCopy) {
      await keys.storeBiometricCopy(key);
    }
    await _open(key, 'pin');
    return const PinOk();
  }

  /// Opens with Face ID / fingerprint. False when there is no biometric copy, the check fails,
  /// or the phone offers none.
  Future<bool> openWithBiometrics() async {
    if (!await keys.hasBiometricCopy) return false;
    if (!await biometrics.isAvailable) return false;
    // With the hardware-bound copy the phone asks for Face ID or fingerprint itself when the
    // key is read, so asking here as well would show two prompts.
    if (!keys.biometricPromptsItself &&
        !await biometrics.authenticate('Open the private vault')) {
      return false;
    }
    final key = await keys.readBiometricCopy('Open the private vault');
    if (key == null) return false;
    await _open(key, 'biometric');
    return true;
  }

  Future<void> _open(List<int> key, String method) async {
    await lock();
    final db = VaultDatabase.open(file, key);
    try {
      await db
          .into(db.vaultAudit)
          .insert(
            VaultAuditCompanion.insert(openedAt: clock.now(), method: method),
          );
      await _pruneAudit(db);
    } catch (_) {
      await db.close();
      rethrow;
    }
    _db = db;
    _key = List<int>.of(key);
    _wipe(key); // the session now holds the only copy it needs
  }

  static void _wipe(List<int> bytes) {
    try {
      bytes.fillRange(0, bytes.length, 0);
    } on UnsupportedError {
      // a read-only list cannot be overwritten; nothing more to do
    }
  }

  /// The most recent openings, newest first.
  Future<List<VaultAuditEntry>> openings({int limit = 50}) {
    final d = db;
    return (d.select(d.vaultAudit)
          ..orderBy([(a) => OrderingTerm.desc(a.id)])
          ..limit(limit))
        .get();
  }

  /// How many openings are kept. Older rows are deleted.
  static const auditKeep = 200;

  Future<void> _pruneAudit(VaultDatabase db) async {
    final newest =
        await (db.select(db.vaultAudit)
              ..orderBy([(a) => OrderingTerm.desc(a.id)])
              ..limit(1, offset: auditKeep - 1))
            .getSingleOrNull();
    if (newest == null) return;
    await (db.delete(
      db.vaultAudit,
    )..where((a) => a.id.isSmallerThanValue(newest.id))).go();
  }

  /// Closes the vault. Safe to call when it is already closed.
  Future<void> lock() async {
    final db = _db;
    _db = null;
    final k = _key;
    _key = null;
    if (k != null) _wipe(k);
    await db?.close();
  }
}
