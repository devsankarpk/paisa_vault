import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_file.dart';
import 'package:paisa_vault/features/household/household_identity.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

class _Phone {
  _Phone(this.db, this.id, this.peers, this.sync, this.file, this.clock);
  final AppDatabase db;
  final HouseholdIdentity id;
  final PeerRepository peers;
  final HouseholdSync sync;
  final HouseholdFile file;
  final FakeClock clock;
  var _n = 0;

  Future<int> add(
    int rupees, {
    String merchant = 'Shop',
    bool shared = true,
    String? note,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: rupees * 100,
          direction: Direction.debit,
          merchant: Value(merchant),
          categoryName: const Value('Food'),
          shared: Value(shared),
          note: Value(note),
          fingerprint: 'f${_n++}-$rupees-${identityHashCode(this)}',
          occurredAt: DateTime(2026, 11, 20, 10),
          createdAt: DateTime(2026, 11, 20, 10),
        ),
      );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late _Phone a;
  late _Phone b;

  Future<_Phone> phone(String name) async {
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/$name.db'), randomKey()),
    );
    final id = HouseholdIdentity(MemorySecretStore());
    final clock = FakeClock(DateTime(2026, 12, 1, 10));
    final peers = PeerRepository(db, clock);
    final sync = HouseholdSync(db, clock);
    return _Phone(
      db,
      id,
      peers,
      sync,
      HouseholdFile(sync, peers, id, db, clock, iterations: 1000),
      clock,
    );
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_hfile');
    a = await phone('a');
    b = await phone('b');
    await a.peers.add('Ravi phone', await b.id.publicKey());
    await b.peers.add('Asha phone', await a.id.publicKey());
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    dir.deleteSync(recursive: true);
  });

  Future<List<HouseholdTransaction>> received(_Phone p) =>
      p.db.select(p.db.householdTransactions).get();

  test(
    'a file from one phone brings its shared transactions to the other',
    () async {
      await a.add(100, merchant: 'Zorbaz Cafe');
      await a.add(200);
      await a.add(300, shared: false); // not shared: not in the file
      final bytes = await a.file.create('correct horse');
      final r = await b.file.import(bytes, 'correct horse');
      expect(r.peerName, 'Asha phone');
      expect(r.applied, 2);
      expect(
        (await received(b)).map((t) => t.amountPaise),
        unorderedEquals([10000, 20000]),
      );
    },
  );

  test(
    'importing again changes nothing; a later file replaces and removes',
    () async {
      final t1 = await a.add(100);
      await a.add(200);
      await b.file.import(
        await a.file.create('correct horse'),
        'correct horse',
      );
      a.clock.current = a.clock.current.add(const Duration(minutes: 5));
      await a.sync.setShared(t1, false);
      await a.add(400);
      final r = await b.file.import(
        await a.file.create('another one'),
        'another one',
      );
      expect(r.removed, 1);
      expect(
        (await received(b)).map((t) => t.amountPaise),
        unorderedEquals([20000, 40000]),
      );
    },
  );

  test('an older file cannot undo a newer one', () async {
    await a.add(100);
    final older = await a.file.create('correct horse');
    a.clock.current = a.clock.current.add(const Duration(minutes: 5));
    await a.add(200);
    final newer = await a.file.create('correct horse');
    await b.file.import(newer, 'correct horse');
    await expectLater(
      b.file.import(older, 'correct horse'),
      throwsA(
        isA<HouseholdFileException>().having(
          (e) => e.problem,
          'problem',
          HouseholdFileProblem.older,
        ),
      ),
    );
    expect(await received(b), hasLength(2));
  });

  test('wrong passphrase, damaged file and other file types are refused without changes', () async {
    await a.add(100);
    final bytes = await a.file.create('correct horse');
    Future<void> expectProblem(
      Uint8List f,
      String pass,
      HouseholdFileProblem p,
    ) => expectLater(
      b.file.import(f, pass),
      throwsA(
        isA<HouseholdFileException>().having((e) => e.problem, 'problem', p),
      ),
    );
    await expectProblem(
      bytes,
      'wrong passphrase',
      HouseholdFileProblem.wrongPassphrase,
    );
    final damaged = Uint8List.fromList(bytes)..[bytes.length - 3] ^= 1;
    await expectProblem(
      damaged,
      'correct horse',
      HouseholdFileProblem.wrongPassphrase,
    );
    await expectProblem(
      Uint8List.fromList([1, 2, 3]),
      'correct horse',
      HouseholdFileProblem.notAHouseholdFile,
    );
    expect(await received(b), isEmpty);
  });

  test('a file from a phone that is not paired is refused', () async {
    final c = await phone('c');
    await c.add(100);
    final bytes = await c.file.create('correct horse');
    await expectLater(
      b.file.import(bytes, 'correct horse'),
      throwsA(
        isA<HouseholdFileException>().having(
          (e) => e.problem,
          'problem',
          HouseholdFileProblem.unknownSender,
        ),
      ),
    );
    await c.db.close();
    expect(await received(b), isEmpty);
  });

  test('a removed phone\'s file is refused', () async {
    await a.add(100);
    final bytes = await a.file.create('correct horse');
    await b.peers.revoke((await b.peers.active()).single.id);
    await expectLater(
      b.file.import(bytes, 'correct horse'),
      throwsA(isA<HouseholdFileException>()),
    );
  });

  test('the file holds no note, hidden or unshared data, and needs a long enough passphrase', () async {
    await a.add(100, merchant: 'Zorbaz Cafe', note: 'secret note');
    await a.add(999, merchant: 'Private Shop', shared: false);
    final items = await a.sync.snapshot();
    final text = items.map((i) => i.toJson().toString()).join();
    expect(text, contains('Zorbaz'));
    expect(text, isNot(contains('secret note')));
    expect(text, isNot(contains('Private Shop')));
    final bytes = await a.file.create('correct horse');
    // encrypted: the merchant is not readable in the bytes
    expect(String.fromCharCodes(bytes), isNot(contains('Zorbaz')));
    expect(() => a.file.create('short'), throwsArgumentError);
  });

  test('a backup file is not accepted as a household file', () async {
    final backupLike = Uint8List.fromList([
      0x50,
      0x56,
      0x42,
      0x4B,
      ...List.filled(80, 7),
    ]);
    await expectLater(
      b.file.import(backupLike, 'correct horse'),
      throwsA(
        isA<HouseholdFileException>().having(
          (e) => e.problem,
          'problem',
          HouseholdFileProblem.notAHouseholdFile,
        ),
      ),
    );
  });
}
