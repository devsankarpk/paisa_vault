import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import '../../core/sealed_file.dart';
import 'discovery.dart' show peerTag;
import 'household_identity.dart';
import 'household_sync.dart';
import 'peer_repository.dart';

enum HouseholdFileProblem {
  wrongPassphrase,
  notAHouseholdFile,
  tooNew,
  unknownSender,
  older,
  tooLarge,
}

class HouseholdFileException implements Exception {
  const HouseholdFileException(this.problem);
  final HouseholdFileProblem problem;
  @override
  String toString() => 'HouseholdFileException(${problem.name})';
}

/// What an import changed.
class HouseholdFileResult {
  const HouseholdFileResult({
    required this.peerName,
    required this.applied,
    required this.removed,
  });
  final String peerName;
  final int applied;
  final int removed;
}

/// The fallback when two phones cannot sync over Wi-Fi: a file of the shared transactions,
/// locked with a passphrase, sent by WhatsApp, AirDrop or Quick Share and opened on the other
/// phone. It holds exactly what sync would send (nothing hidden, no notes, no message text),
/// always the full current set, so importing replaces the sender's copies.
///
/// It can only be imported from a phone this phone is already paired with: the file names its
/// sender by a short tag of the identity key, and a file from anyone else is refused. The
/// passphrase locks the file in transit; it does not make anyone a household member.
///
/// Layout is the same as backups: "PVHH" | format | iterations | salt | nonce | cipher | mac.
class HouseholdFile {
  HouseholdFile(
    this._sync,
    this._peers,
    this._identity,
    this._db,
    this._clock, {
    this.iterations = SealedFile.defaultIterations,
  });
  final HouseholdSync _sync;
  final PeerRepository _peers;
  final HouseholdIdentity _identity;
  final AppDatabase _db;
  final Clock _clock;
  final int iterations;

  static const minPassphraseLength = 8;
  static const fileExtension = 'pvhousehold';
  static const maxItems = 20000;
  static const _magic = [0x50, 0x56, 0x48, 0x48]; // PVHH

  SealedFile get _sealed => SealedFile(_magic, iterations: iterations);

  /// Everything shared right now, locked with [passphrase].
  Future<Uint8List> create(String passphrase) async {
    if (passphrase.length < minPassphraseLength) {
      throw ArgumentError('passphrase too short');
    }
    final items = await _sync.snapshot();
    final json = jsonEncode({
      'kind': 'paisa-vault-household',
      'tag': await peerTag(await _identity.publicKey()),
      'at': _clock.now().toUtc().millisecondsSinceEpoch,
      'items': [for (final i in items) i.toJson()],
    });
    return _sealed.seal(GZipCodec().encode(utf8.encode(json)), passphrase);
  }

  String _orderKey(int peerId) => 'household_file_at_$peerId';

  /// Opens [file] and makes this phone's copies of the sender's transactions match it.
  Future<HouseholdFileResult> import(Uint8List file, String passphrase) async {
    final List<int> plain;
    try {
      plain = await _sealed.open(file, passphrase);
    } on SealedFileException catch (e) {
      throw HouseholdFileException(switch (e.problem) {
        SealedProblem.wrongPassphrase => HouseholdFileProblem.wrongPassphrase,
        SealedProblem.notThisKind => HouseholdFileProblem.notAHouseholdFile,
        SealedProblem.tooNew => HouseholdFileProblem.tooNew,
      });
    }
    final String tag;
    final int at;
    final List<Map<String, Object?>> items;
    try {
      final j = jsonDecode(
        utf8.decode(GZipCodec().decode(plain)),
      ) as Map<String, Object?>;
      if (j['kind'] != 'paisa-vault-household') throw const FormatException();
      tag = j['tag']! as String;
      at = j['at']! as int;
      final raw = j['items']! as List;
      if (raw.length > maxItems) {
        throw const HouseholdFileException(HouseholdFileProblem.tooLarge);
      }
      items = [for (final i in raw) (i as Map).cast<String, Object?>()];
    } on HouseholdFileException {
      rethrow;
    } catch (_) {
      throw const HouseholdFileException(
        HouseholdFileProblem.notAHouseholdFile,
      );
    }
    HouseholdPeer? sender;
    for (final p in await _peers.active()) {
      if (await peerTag(base64Decode(p.publicKey)) == tag) sender = p;
    }
    if (sender == null) {
      throw const HouseholdFileException(HouseholdFileProblem.unknownSender);
    }
    // An older file must not undo a newer one that was already imported.
    final last = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_orderKey(sender!.id)))).getSingleOrNull();
    if (last != null && (int.tryParse(last.value) ?? 0) >= at) {
      throw const HouseholdFileException(HouseholdFileProblem.older);
    }
    final present = {
      for (final i in items)
        if (i['id'] is int) i['id']! as int,
    };
    final have = await (_db.select(
      _db.householdTransactions,
    )..where((t) => t.peerId.equals(sender!.id))).get();
    final gone = [
      for (final t in have)
        if (!present.contains(t.remoteId)) t.remoteId,
    ];
    final applied = await _sync.apply(sender.id, items: items, gone: gone);
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: _orderKey(sender.id),
            value: at.toString(),
          ),
        );
    await _sync.log(sender.id, sent: 0, received: items.length + gone.length);
    return HouseholdFileResult(
      peerName: sender.name,
      applied: applied - gone.length,
      removed: gone.length,
    );
  }
}
