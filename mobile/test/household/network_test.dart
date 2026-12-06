import 'dart:async';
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
import 'package:paisa_vault/features/household/pairing_service.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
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
    // A phone that drops off Wi-Fi does not always withdraw its announcement, so the address
    // is left behind on purpose: the next connection must cope with a stale one.
  }

  @override
  Future<String?> find(
    String tag, {
    Duration timeout = const Duration(seconds: 8),
  }) async => net.found[tag];
}

class _Phone {
  _Phone(this.db, this.id, this.peers, this.sync, this.node);
  final AppDatabase db;
  final HouseholdIdentity id;
  final PeerRepository peers;
  final HouseholdSync sync;
  final HouseholdNode node;
  late HouseholdPeer other;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('the app talks only to home network addresses', () {
    test('network code lives in three files: two for the home network, one for the model download', () {
      final risky = RegExp(
        r'HttpClient|HttpServer|Socket\b|ServerSocket|RawDatagram|WebSocket|package:http/|package:dio/|InternetAddress\.lookup',
      );
      final found = <String>{};
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        if (risky.hasMatch(f.readAsStringSync())) found.add(f.path);
      }
      expect(found.map((p) => p.split('/').last).toSet(), {
        'household_node.dart',
        'pairing_service.dart',
        // The one-time model download (ADR 0005): HTTPS only and host-pinned, see
        // test/model/model_downloader_test.dart. It is the only file allowed to reach a public host.
        'model_downloader.dart',
      });
    });

    test('the manifest asks for no more network permission than needed', () {
      final text = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      final perms =
          RegExp(
                r'<uses-permission android:name="([^"]+)"(?![^>]*tools:node="remove")',
              )
              .allMatches(text)
              .map((m) => m.group(1)!)
              .where(
                (p) => RegExp(
                  'INTERNET|NETWORK|WIFI|MULTICAST|BLUETOOTH|NEARBY|LOCATION',
                ).hasMatch(p),
              )
              .toSet();
      expect(perms, {
        'android.permission.INTERNET',
        'android.permission.ACCESS_WIFI_STATE',
        'android.permission.CHANGE_WIFI_MULTICAST_STATE',
      });
    });

    test('public, link-local-v6, mapped and name addresses are refused', () {
      for (final h in [
        '8.8.8.8',
        '1.1.1.1',
        '172.32.0.1',
        '172.15.0.1',
        '192.169.0.1',
        '11.0.0.1',
        '100.64.0.1', // carrier-grade NAT, not a home network
        '2001:4860:4860::8888',
        '::ffff:8.8.8.8',
        'fe80::1',
        'localhost',
        'example.com',
        '',
        '127.0.0.1', // loopback only in tests
      ]) {
        expect(isPrivateAddress(h), isFalse, reason: h);
      }
      for (final h in [
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.20',
        '169.254.3.4',
      ]) {
        expect(isPrivateAddress(h), isTrue, reason: h);
      }
    });
  });

  group('when the network or the other phone lets us down', () {
    late Directory dir;
    late _Net net;
    late _Phone a;
    late _Phone b;
    // Lets a test make phone B misbehave at a chosen moment.
    Future<Map<String, Object?>> Function(Map<String, Object?> req)? bTrap;

    Future<_Phone> phone(String name, {bool trap = false}) async {
      final db = AppDatabase(
        openEncrypted(File('${dir.path}/$name.db'), randomKey()),
      );
      final id = HouseholdIdentity(MemorySecretStore());
      final clock = FakeClock(DateTime(2026, 12, 1, 10));
      final peers = PeerRepository(db, clock);
      final sync = HouseholdSync(db, clock);
      final node = HouseholdNode(
        identity: id,
        peers: peers,
        discovery: _Discovery(net),
        allowLoopback: true,
        handler: (peer, req) async {
          final t = trap ? bTrap : null;
          if (t != null) return t(req);
          return sync.handle(peer, req);
        },
      );
      return _Phone(db, id, peers, sync, node);
    }

    Future<int> add(_Phone p, int rupees) => p.db
        .into(p.db.transactions)
        .insert(
          TransactionsCompanion.insert(
            amountPaise: rupees * 100,
            direction: Direction.debit,
            merchant: const Value('Shop'),
            categoryName: const Value('Food'),
            shared: const Value(true),
            fingerprint: 'f$rupees-${identityHashCode(p)}',
            occurredAt: DateTime(2026, 11, 20, 10),
            createdAt: DateTime(2026, 11, 20, 10),
          ),
        );

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('pv_net');
      net = _Net();
      bTrap = null;
      a = await phone('a');
      b = await phone('b', trap: true);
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

    Future<SyncResult> syncAtoB({
      Duration timeout = const Duration(seconds: 2),
    }) async {
      final link = await a.node.connect(a.other, timeout: timeout);
      try {
        return await a.sync.syncOver(link, a.other);
      } finally {
        link.close();
      }
    }

    Matcher linkProblem([String? contains]) => throwsA(
      isA<LinkException>().having(
        (e) => e.reason,
        'reason',
        contains == null ? isNotEmpty : contains_(contains),
      ),
    );

    test(
      'isolated Wi-Fi: the other phone is never announced, so it is not found',
      () async {
        net.found.clear(); // devices on the network cannot see each other
        await expectLater(syncAtoB(), linkProblem('not found'));
      },
    );

    test(
      'isolated Wi-Fi with a typed address that nobody answers at',
      () async {
        final watch = Stopwatch()..start();
        await expectLater(
          a.node.connect(
            a.other,
            address: '10.255.255.1:9',
            timeout: const Duration(milliseconds: 600),
          ),
          throwsA(isA<LinkException>()),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      },
    );

    test('the other phone is off: a stale announcement leads to a clear error, and the next sync works', () async {
      await add(b, 100);
      await b.node.stop(); // switched off or left the Wi-Fi; its old address is still announced
      await expectLater(syncAtoB(), linkProblem());
      // it comes back on (new port) and everything flows with nothing lost or doubled
      await b.node.start('127.0.0.1');
      final r = await syncAtoB();
      expect(r.received, 1);
      expect(await a.db.select(a.db.householdTransactions).get(), hasLength(1));
    });

    test(
      'the other phone answers nothing: the sync gives up in time',
      () async {
        final never = Completer<Map<String, Object?>>();
        bTrap = (_) => never.future;
        final watch = Stopwatch()..start();
        await expectLater(
          syncAtoB(timeout: const Duration(milliseconds: 500)),
          linkProblem('lost contact'),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
        never.complete({});
      },
    );

    test('cut off in the middle: nothing is lost, nothing doubled, and it finishes next time', () async {
      for (var i = 1; i <= 3; i++) {
        await add(b, i * 100);
      }
      // B hands over its batch, then goes away before A can confirm it.
      bTrap = (req) async {
        if (req['type'] == 'sync.confirm') {
          await b.node.stop();
          throw StateError('gone');
        }
        return b.sync.handle(b.other, req);
      };
      await expectLater(syncAtoB(), linkProblem());
      // A already applied the batch; B never marked it as sent.
      expect(await a.db.select(a.db.householdTransactions).get(), hasLength(3));
      expect((await b.sync.pending(b.other.id)).items, hasLength(3));
      // later, B is back and behaves
      bTrap = null;
      await b.node.start('127.0.0.1');
      final r = await syncAtoB();
      expect(r.received, 3);
      expect(await a.db.select(a.db.householdTransactions).get(), hasLength(3));
      expect((await b.sync.pending(b.other.id)).isEmpty, isTrue);
      // and the busy guard was released by the failure
      expect(
        (await a.sync.handle(a.other, {'type': 'sync.pull'}))['type'],
        'sync.batch',
      );
    });

    test('cut off while sending: what A pushed is kept once, and sent again until confirmed', () async {
      await add(a, 100);
      bTrap = (req) async {
        final reply = await b.sync.handle(b.other, req);
        if (req['type'] == 'sync.push') {
          await b.node.stop(); // applied, but the answer never arrives
          throw StateError('gone');
        }
        return reply;
      };
      await expectLater(syncAtoB(), linkProblem());
      expect(await b.db.select(b.db.householdTransactions).get(), hasLength(1));
      expect((await a.sync.pending(a.other.id)).items, hasLength(1));
      bTrap = null;
      await b.node.start('127.0.0.1');
      await syncAtoB();
      expect(await b.db.select(b.db.householdTransactions).get(), hasLength(1));
      expect((await a.sync.pending(a.other.id)).isEmpty, isTrue);
    });

    test('a phone that sends more than a batch allows is cut off before anything is saved', () async {
      bTrap = (req) async => req['type'] == 'sync.pull'
          ? {
              'type': 'sync.batch',
              'batch': 'x',
              'items': [
                for (var i = 0; i < HouseholdSync.batchSize + 1; i++)
                  {
                    'id': i,
                    'v': 'v$i',
                    'f': {
                      'amount': 100,
                      'dir': 'debit',
                      'at': 1790000000000,
                      'fp': 'p$i',
                    },
                  },
              ],
              'gone': <int>[],
              'more': false,
            }
          : b.sync.handle(b.other, req);
      await expectLater(syncAtoB(), linkProblem('too much'));
      expect(await a.db.select(a.db.householdTransactions).get(), isEmpty);
    });

    test('a session opening is limited to a tiny body, before anyone is identified', () async {
      final client = HttpClient();
      final req = await client.post('127.0.0.1', b.node.port!, '/session/open');
      req.headers.contentType = ContentType.json;
      req.write('{"pad":"${'x' * (HouseholdNode.maxOpenBody + 10)}"}');
      final res = await req.close();
      expect(res.statusCode, 400);
      await res.drain<void>();
      client.close(force: true);
    });

    test('a different phone at the announced address is not trusted', () async {
      final c = await phone('c');
      await c.node.start('127.0.0.1');
      // C answers where B used to be
      net.found[await peerTag(await b.id.publicKey())] =
          '127.0.0.1:${c.node.port}';
      await expectLater(syncAtoB(), linkProblem());
      await c.node.stop();
      await c.db.close();
      expect(await a.db.select(a.db.householdTransactions).get(), isEmpty);
    });
  });
}

Matcher contains_(String s) => contains(s);
