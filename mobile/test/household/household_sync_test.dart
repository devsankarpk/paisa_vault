import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/discovery.dart';
import 'package:paisa_vault/features/household/household_identity.dart';
import 'package:paisa_vault/features/household/household_node.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/features/household/providers.dart'
    show buildHouseholdNode;
import 'package:paisa_vault/testing/fakes.dart';

class _Net {
  final found = <String, String>{};
}

class _Discovery implements PeerDiscovery {
  _Discovery(this.net);
  final _Net net;
  String? tag;
  @override
  Future<void> advertise({required int port, required String tag}) async {
    this.tag = tag;
    net.found[tag] = '127.0.0.1:$port';
  }

  @override
  Future<void> stopAdvertising() async {
    if (tag != null) net.found.remove(tag);
  }

  @override
  Future<String?> find(
    String tag, {
    Duration timeout = const Duration(seconds: 8),
  }) async => net.found[tag];
}

/// One phone: its own database, identity, sync logic and server.
class Phone {
  Phone(this.db, this.id, this.peers, this.sync, this.node);
  final AppDatabase db;
  final HouseholdIdentity id;
  final PeerRepository peers;
  final HouseholdSync sync;
  final HouseholdNode node;
  late HouseholdPeer other; // this phone's record of the other phone
  var _n = 0;

  Future<int> add(
    int rupees, {
    String merchant = 'Shop',
    String? category = 'Food',
    bool shared = false,
    Direction dir = Direction.debit,
    bool own = false,
    TransactionStatus status = TransactionStatus.confirmed,
    String? note,
    String? fingerprint,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: rupees * 100,
          direction: dir,
          merchant: Value(merchant),
          categoryName: Value(category),
          shared: Value(shared),
          selfTransfer: Value(own),
          status: Value(status),
          note: Value(note),
          fingerprint:
              fingerprint ?? 'f${_n++}-$rupees-${identityHashCode(this)}',
          occurredAt: DateTime(2026, 11, 20, 10),
          createdAt: DateTime(2026, 11, 20, 10),
        ),
      );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late Phone a;
  late Phone b;
  late _Net net;

  Future<Phone> phone(String name) async {
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/$name.db'), randomKey()),
    );
    final id = HouseholdIdentity(MemorySecretStore());
    final clock = FakeClock(DateTime(2026, 12, 1, 10));
    final peers = PeerRepository(db, clock);
    final sync = HouseholdSync(db, clock);
    // Built the way the app builds it, so a wrong handler in the app shows up here.
    final node = buildHouseholdNode(
      identity: id,
      peers: peers,
      sync: sync,
      discovery: _Discovery(net),
      allowLoopback: true,
    );
    return Phone(db, id, peers, sync, node);
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_sync');
    net = _Net();
    a = await phone('a');
    b = await phone('b');
    a.other = (await a.peers.add('Ravi phone', await b.id.publicKey()))!;
    b.other = (await b.peers.add('Asha phone', await a.id.publicKey()))!;
    await a.node.start('127.0.0.1');
    await b.node.start('127.0.0.1');
  });
  tearDown(() async {
    await a.node.stop();
    await b.node.stop();
    await a.db.close();
    await b.db.close();
    dir.deleteSync(recursive: true);
  });

  Future<SyncResult> syncAtoB() async {
    final link = await a.node.connect(a.other);
    try {
      return await a.sync.syncOver(link, a.other);
    } finally {
      link.close();
    }
  }

  Future<List<HouseholdTransaction>> received(Phone p) =>
      p.db.select(p.db.householdTransactions).get();

  group('what is shared', () {
    test(
      'the switch, or a shared category; never transfers or unchecked ones',
      () async {
        final on = await a.add(100, shared: true);
        await a.add(200); // not shared
        final byCat = await a.add(300, category: 'Groceries');
        await a.sync.setShareCategories({'Groceries'});
        await a.add(400, shared: true, own: true); // confirmed self transfer
        await a.add(500, shared: true, category: 'Transfer');
        await a.add(600, shared: true, status: TransactionStatus.pleaseConfirm);
        final ids = (await a.sync.sharedNow()).map((t) => t.id).toSet();
        expect(ids, {on, byCat});
      },
    );

    test(
      'what is sent has no note, no message and no account number',
      () async {
        await a.add(
          100,
          shared: true,
          merchant: 'Zorbaz Cafe',
          note: 'secret note',
        );
        final batch = await a.sync.pending(a.other.id);
        final text = batch.items.map((i) => i.toJson().toString()).join();
        expect(text, contains('Zorbaz'));
        expect(text, isNot(contains('secret note')));
        expect(batch.items.single.fields.keys, isNot(contains('note')));
        expect(batch.items.single.fields.keys, isNot(contains('raw')));
      },
    );
  });

  group('changes only', () {
    test(
      'new, edited and unshared transactions, and nothing when nothing changed',
      () async {
        final t1 = await a.add(100, shared: true);
        final t2 = await a.add(200, shared: true);
        var batch = await a.sync.pending(a.other.id);
        expect(batch.items.map((i) => i.id), unorderedEquals([t1, t2]));
        await a.sync.markSent(a.other.id, batch);
        expect((await a.sync.pending(a.other.id)).isEmpty, isTrue);

        // an edit sends only that one
        await (a.db.update(a.db.transactions)..where((t) => t.id.equals(t1)))
            .write(const TransactionsCompanion(categoryName: Value('Bills')));
        batch = await a.sync.pending(a.other.id);
        expect(batch.items.map((i) => i.id), [t1]);
        await a.sync.markSent(a.other.id, batch);

        // turning sharing off says it is gone
        await a.sync.setShared(t2, false);
        batch = await a.sync.pending(a.other.id);
        expect(batch.items, isEmpty);
        expect(batch.gone.map((g) => g.id).toList(), [t2]);
        await a.sync.markSent(a.other.id, batch);
        expect((await a.sync.pending(a.other.id)).isEmpty, isTrue);

        // a deleted transaction (for example moved to the vault) is gone too
        await (a.db.delete(
          a.db.transactions,
        )..where((t) => t.id.equals(t1))).go();
        expect((await a.sync.pending(a.other.id)).gone.map((g) => g.id), [t1]);
      },
    );

    test('each paired phone has its own record of what it was told', () async {
      await a.add(100, shared: true);
      final batch = await a.sync.pending(1);
      await a.sync.markSent(1, batch);
      expect((await a.sync.pending(1)).isEmpty, isTrue);
      expect(
        (await a.sync.pending(2)).items,
        hasLength(1),
      ); // another phone still needs it
    });
  });

  group('two phones', () {
    test('both ways, then only changes', () async {
      await a.add(100, shared: true, merchant: 'Swiggy');
      await a.add(250, shared: true, merchant: 'Zepto');
      await a.add(999); // private
      await b.add(400, shared: true, merchant: 'Bills Co', category: 'Bills');

      final first = await syncAtoB();
      expect((first.sent, first.received), (2, 1));
      expect(
        (await received(b)).map((t) => t.merchant),
        unorderedEquals(['Swiggy', 'Zepto']),
      );
      expect((await received(a)).single.merchant, 'Bills Co');
      expect((await received(a)).single.peerId, a.other.id);
      expect((await received(b)).first.peerId, b.other.id);
      expect(
        (await received(b)).map((t) => t.amountPaise),
        unorderedEquals([10000, 25000]),
      );
      // the private one never arrived
      expect((await received(b)).any((t) => t.amountPaise == 99900), isFalse);

      final second = await syncAtoB();
      expect((second.sent, second.received), (0, 0));
      expect(await received(b), hasLength(2));
    });

    test('an edit replaces the copy instead of adding another, and unsharing removes it', () async {
      final t = await a.add(
        100,
        shared: true,
        merchant: 'Swiggy',
        category: 'Food',
      );
      await syncAtoB();
      await (a.db.update(
        a.db.transactions,
      )..where((x) => x.id.equals(t))).write(
        const TransactionsCompanion(categoryName: Value('Eating out')),
      );
      final r = await syncAtoB();
      expect(r.sent, 1);
      final rows = await received(b);
      expect(rows, hasLength(1));
      expect(rows.single.categoryName, 'Eating out');

      await a.sync.setShared(t, false);
      await syncAtoB();
      expect(await received(b), isEmpty);
    });

    test(
      'a shared category sends everything in it, including later ones',
      () async {
        await a.sync.setShareCategories({'Groceries'});
        await a.add(100, category: 'Groceries');
        await syncAtoB();
        expect(await received(b), hasLength(1));
        await a.add(200, category: 'Groceries');
        await a.add(300, category: 'Food'); // not in the list
        final r = await syncAtoB();
        expect(r.sent, 1);
        expect(await received(b), hasLength(2));
      },
    );

    test('many transactions go over in several batches', () async {
      await a.db.batch((batch) {
        for (var i = 0; i < 950; i++) {
          batch.insert(
            a.db.transactions,
            TransactionsCompanion.insert(
              amountPaise: 100 + i,
              direction: Direction.debit,
              shared: const Value(true),
              fingerprint: 'bulk$i',
              occurredAt: DateTime(2026, 11, 20),
              createdAt: DateTime(2026, 11, 20),
            ),
          );
        }
      });
      final r = await syncAtoB();
      expect(r.sent, 950);
      expect(await received(b), hasLength(950));
      expect((await syncAtoB()).sent, 0);
    });

    test('the log records each sync, with counts only', () async {
      await a.add(100, shared: true);
      final r = await syncAtoB();
      await a.sync.log(a.other.id, sent: r.sent, received: r.received);
      final row = (await a.db.select(a.db.syncLog).get()).single;
      expect((row.sent, row.received, row.ok, row.problem), (1, 0, true, null));
    });
  });

  group('joint account', () {
    test('the same bank SMS on both phones shows once on each', () async {
      // Both phones got the same SMS, so both made the same transaction.
      for (final p in [a, b]) {
        await p.db
            .into(p.db.transactions)
            .insert(
              TransactionsCompanion.insert(
                amountPaise: 43700,
                direction: Direction.debit,
                merchant: const Value('Zorbaz Cafe'),
                categoryName: const Value('Food'),
                bankCode: const Value('HDFC'),
                last4: const Value('1234'),
                reference: const Value('UPI123456'),
                shared: const Value(true),
                fingerprint: 'joint-fp',
                occurredAt: DateTime(2026, 11, 20, 10),
                createdAt: DateTime(2026, 11, 20, 10),
              ),
            );
      }
      await b.add(900, shared: true, merchant: 'Only B'); // not on A's phone
      await syncAtoB();
      for (final p in [a, b]) {
        final rows = await received(p);
        final shown = rows.where((r) => r.duplicateOfId == null).toList();
        // the joint payment is hidden as a duplicate; only a genuinely new one is listed
        expect(
          rows.where((r) => r.duplicateOfId != null),
          hasLength(1),
          reason: 'duplicate',
        );
        expect(shown.map((r) => r.merchant), p == a ? ['Only B'] : isEmpty);
      }
    });
  });

  group('conflicts', () {
    Future<int> joint(Phone p, {String cat = 'Food'}) => p.db
        .into(p.db.transactions)
        .insert(
          TransactionsCompanion.insert(
            amountPaise: 43700,
            direction: Direction.debit,
            merchant: const Value('Zorbaz Cafe'),
            categoryName: Value(cat),
            bankCode: const Value('HDFC'),
            last4: const Value('1234'),
            reference: const Value('UPI123456'),
            shared: const Value(true),
            fingerprint: 'joint-fp',
            occurredAt: DateTime(2026, 11, 20, 10),
            createdAt: DateTime(2026, 11, 20, 10),
          ),
        );

    test('each phone owns its own copy: the partner never changes it', () async {
      final mine = await joint(a, cat: 'Food');
      await joint(
        b,
        cat: 'Travel',
      ); // the partner filed the same payment differently
      await syncAtoB();
      final own = await (a.db.select(
        a.db.transactions,
      )..where((t) => t.id.equals(mine))).getSingle();
      expect(own.categoryName, 'Food');
      // the partner's copy is listed as a duplicate, so the shown one is my own
      final theirs = (await received(a)).single;
      expect(theirs.duplicateOfId, mine);
      expect(theirs.categoryName, 'Travel');
    });

    test(
      'edits on both phones to the same payment each stay as made',
      () async {
        final mine = await joint(a);
        final theirs = await joint(b);
        await syncAtoB();
        await (a.db.update(a.db.transactions)..where((t) => t.id.equals(mine)))
            .write(const TransactionsCompanion(categoryName: Value('Bills')));
        await (b.db.update(b.db.transactions)
              ..where((t) => t.id.equals(theirs)))
            .write(const TransactionsCompanion(categoryName: Value('Travel')));
        await syncAtoB();
        final onA = await (a.db.select(
          a.db.transactions,
        )..where((t) => t.id.equals(mine))).getSingle();
        final onB = await (b.db.select(
          b.db.transactions,
        )..where((t) => t.id.equals(theirs))).getSingle();
        expect(onA.categoryName, 'Bills');
        expect(onB.categoryName, 'Travel');
        // each phone's copy of the other's edit is the newest from its owner
        expect((await received(a)).single.categoryName, 'Travel');
        expect((await received(b)).single.categoryName, 'Bills');
      },
    );

    test('the owner decides: an edit, an unshare or a delete replaces or removes the copy', () async {
      final t = await b.add(100, shared: true, category: 'Food');
      await syncAtoB();
      expect((await received(a)).single.categoryName, 'Food');
      await (b.db.update(b.db.transactions)..where((x) => x.id.equals(t)))
          .write(const TransactionsCompanion(categoryName: Value('Bills')));
      await syncAtoB();
      expect((await received(a)).single.categoryName, 'Bills');
      await b.sync.setShared(t, false);
      await syncAtoB();
      expect(await received(a), isEmpty);
      // sharing it again brings it back
      await b.sync.setShared(t, true);
      await syncAtoB();
      expect(await received(a), hasLength(1));
    });

    test('a wrong clock changes nothing, because time is never compared', () async {
      // The payment's own date comes from the SMS, not from when it was synced.
      final t = await b.add(100, shared: true);
      await syncAtoB();
      final before = (await received(a)).single;
      await (b.db.update(b.db.transactions)..where((x) => x.id.equals(t)))
          .write(const TransactionsCompanion(categoryName: Value('Bills')));
      await syncAtoB();
      final after = (await received(a)).single;
      expect(after.categoryName, 'Bills');
      expect(after.occurredAt, before.occurredAt);
    });

    test('two syncs at once: the second is refused, not interleaved', () async {
      await a.add(100, shared: true);
      final linkA = await a.node.connect(a.other);
      try {
        // A is in the middle of syncing, so B's request to A is turned away
        final running = a.sync.syncOver(linkA, a.other);
        final reply = await a.sync.handle(a.other, {'type': 'sync.pull'});
        expect(reply['reason'], 'busy');
        await running;
        // and a second sync from the same phone while one runs is refused
        final link2 = await a.node.connect(a.other);
        try {
          final first = a.sync.syncOver(link2, a.other);
          await expectLater(
            a.sync.syncOver(link2, a.other),
            throwsA(isA<LinkException>()),
          );
          await first;
        } finally {
          link2.close();
        }
        // once finished it works again
        expect(
          (await a.sync.handle(a.other, {'type': 'sync.pull'}))['type'],
          'sync.batch',
        );
      } finally {
        linkA.close();
      }
    });
  });

  group('cut off half way', () {
    test('changes the other phone got but never confirmed are sent again without duplicates', () async {
      await a.add(100, shared: true);
      await a.add(200, shared: true);
      // B applies the push, but the answer is lost: A never marks anything as sent
      final batch = await a.sync.pending(a.other.id);
      final reply = await b.sync.handle(b.other, {
        'type': 'sync.push',
        'items': [for (final i in batch.items) i.toJson()],
        'gone': <int>[],
      });
      expect(reply['type'], 'sync.ack');
      expect(await received(b), hasLength(2));
      // the next sync sends them again; B ends up with exactly two
      final r = await syncAtoB();
      expect(r.sent, 2);
      expect(await received(b), hasLength(2));
    });

    test('a batch offered but never confirmed is offered again', () async {
      await b.add(100, shared: true);
      final first = await b.sync.handle(b.other, {'type': 'sync.pull'});
      expect((first['items']! as List), hasLength(1));
      // A never confirms; the next pull gets it again
      final again = await b.sync.handle(b.other, {'type': 'sync.pull'});
      expect((again['items']! as List), hasLength(1));
      // a wrong batch id is not accepted
      expect(
        (await b.sync.handle(b.other, {
          'type': 'sync.confirm',
          'batch': 'nope',
        }))['type'],
        'error',
      );
      // the right one is
      expect(
        (await b.sync.handle(b.other, {
          'type': 'sync.confirm',
          'batch': again['batch'],
        }))['type'],
        'sync.ok',
      );
      expect(
        ((await b.sync.handle(b.other, {'type': 'sync.pull'}))['items']!
            as List),
        isEmpty,
      );
    });
  });

  group('bad input from the other phone', () {
    test('malformed items are skipped and good ones kept', () async {
      Map<String, Object?> item(int id, Map<String, Object?> f) => {
        'id': id,
        'v': 'v$id',
        'f': f,
      };
      Map<String, Object?> good(int n) => {
        'amount': 100 * n,
        'dir': 'debit',
        'at': 1790000000000,
        'fp': 'fp$n',
        'merchant': 'Good $n',
      };
      final reply = await a.sync.handle(a.other, {
        'type': 'sync.push',
        'gone': <int>[],
        'items': [
          item(1, good(1)),
          item(2, {...good(2), 'amount': -5}),
          item(3, {...good(3), 'amount': 0}),
          item(4, {...good(4), 'dir': 'sideways'}),
          item(5, {...good(5), 'merchant': 'x' * 500}),
          item(6, {...good(6), 'at': 'yesterday'}),
          item(7, {...good(7), 'amount': 1.5}),
          {'id': 'eight', 'v': 'v', 'f': good(8)},
          {'id': 9, 'v': 'v9'},
          'not even a map',
          item(10, good(10)),
        ],
      });
      expect(reply['type'], 'sync.ack');
      final rows = await received(a);
      expect(
        rows.map((r) => r.merchant),
        unorderedEquals(['Good 1', 'Good 10']),
      );
    });

    test('an oversized or wrongly shaped batch is refused', () async {
      expect(
        (await a.sync.handle(a.other, {
          'type': 'sync.push',
          'items': 'x',
          'gone': [],
        }))['type'],
        'error',
      );
      final tooMany = List.generate(
        HouseholdSync.batchSize + 1,
        (i) => <String, Object?>{},
      );
      expect(
        (await a.sync.handle(a.other, {
          'type': 'sync.push',
          'items': tooMany,
          'gone': <int>[],
        }))['type'],
        'error',
      );
      expect(
        (await a.sync.handle(a.other, {'type': 'whatever'}))['type'],
        'error',
      );
    });

    test('removals only touch that phone\'s copies', () async {
      await b.sync.apply(
        1,
        items: [
          {
            'id': 5,
            'v': 'v',
            'f': {
              'amount': 100,
              'dir': 'debit',
              'at': 1790000000000,
              'fp': 'x',
            },
          },
        ],
        gone: [],
      );
      // a removal for a different phone's id 5 does nothing here
      await b.sync.apply(2, items: [], gone: [5]);
      expect(await received(b), hasLength(1));
      await b.sync.apply(1, items: [], gone: [5]);
      expect(await received(b), isEmpty);
    });
  });

  test('an alert that cannot be shown does not fail the sync', () async {
    dir = Directory.systemTemp.createTempSync('pv_alert');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/x.db'), randomKey()),
    );
    addTearDown(db.close);
    final sync = HouseholdSync(
      db,
      FakeClock(DateTime(2026, 12, 1, 10)),
      onApplied: () async => throw Exception('notifications are off'),
    );
    final applied = await sync.apply(
      1,
      items: [
        {
          'id': 1,
          'v': 'v1',
          'f': {
            'amount': 10000,
            'dir': 'debit',
            'at': DateTime(2026, 11, 20).toUtc().millisecondsSinceEpoch,
            'cat': 'Food',
            'fp': 'p1',
          },
        },
      ],
      gone: [],
    );
    expect(applied, 1);
  });
}
