import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late FakeClock clock;
  late PeerRepository repo;
  final key = List<int>.generate(32, (i) => i);
  final other = List<int>.generate(32, (i) => 100 + i);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pv_peers');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    clock = FakeClock(DateTime(2026, 12, 1, 10));
    repo = PeerRepository(db, clock);
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('a paired phone is found by its key, and others are not', () async {
    final p = (await repo.add('Asha', key))!;
    expect(p.name, 'Asha');
    expect((await repo.activeByKey(key))!.id, p.id);
    expect(await repo.activeByKey(other), isNull);
    expect(await repo.active(), hasLength(1));
  });

  test('the same phone cannot be paired twice', () async {
    await repo.add('Asha', key);
    expect(await repo.add('Asha again', key), isNull);
    expect(await repo.active(), hasLength(1));
  });

  test(
    'a removed phone is not recognised, and pairing it again brings it back',
    () async {
      final p = (await repo.add('Asha', key))!;
      await repo.markSynced(p.id);
      await repo.revoke(p.id);
      expect(await repo.activeByKey(key), isNull);
      expect(await repo.active(), isEmpty);
      // the record stays, as removed
      expect(
        (await db.select(db.householdPeers).get()).single.revokedAt,
        isNotNull,
      );

      clock.current = DateTime(2026, 12, 5);
      final back = (await repo.add('Asha (new phone)', key))!;
      expect(back.id, p.id);
      expect(back.name, 'Asha (new phone)');
      expect(back.revokedAt, isNull);
      expect(back.lastSyncAt, isNull);
      expect(back.pairedAt, DateTime(2026, 12, 5));
      expect(await repo.activeByKey(key), isNotNull);
    },
  );

  test('syncing is recorded', () async {
    final p = (await repo.add('Asha', key))!;
    await repo.markSynced(p.id);
    expect((await repo.active()).single.lastSyncAt, DateTime(2026, 12, 1, 10));
  });
}
