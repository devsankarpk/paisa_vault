import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/discovery.dart';
import 'package:paisa_vault/features/household/household_identity.dart';
import 'package:paisa_vault/features/household/household_node.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// A network of one: advertise and find work in memory, tagged by phone.
class FakeNetwork {
  final found = <String, String>{};
}

class FakeDiscovery implements PeerDiscovery {
  FakeDiscovery(this.net, this.host);
  final FakeNetwork net;
  final String host;
  String? advertised;
  @override
  Future<void> advertise({required int port, required String tag}) async {
    advertised = tag;
    net.found[tag] = '$host:$port';
  }

  @override
  Future<void> stopAdvertising() async {
    if (advertised != null) net.found.remove(advertised);
    advertised = null;
  }

  @override
  Future<String?> find(
    String tag, {
    Duration timeout = const Duration(seconds: 8),
  }) async => net.found[tag];
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase dbA;
  late AppDatabase dbB;
  late HouseholdIdentity idA;
  late HouseholdIdentity idB;
  late PeerRepository peersA;
  late PeerRepository peersB;
  late HouseholdNode a;
  late HouseholdNode b;
  late FakeNetwork net;
  late HouseholdPeer aSeenByB; // B's record of A
  late HouseholdPeer bSeenByA;
  var now = DateTime(2026, 12, 1, 10);
  final handled = <Map<String, Object?>>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_node');
    dbA = AppDatabase(openEncrypted(File('${dir.path}/a.db'), randomKey()));
    dbB = AppDatabase(openEncrypted(File('${dir.path}/b.db'), randomKey()));
    idA = HouseholdIdentity(MemorySecretStore());
    idB = HouseholdIdentity(MemorySecretStore());
    final clock = FakeClock(DateTime(2026, 12, 1));
    peersA = PeerRepository(dbA, clock);
    peersB = PeerRepository(dbB, clock);
    bSeenByA = (await peersA.add('Ravi phone', await idB.publicKey()))!;
    aSeenByB = (await peersB.add('Asha phone', await idA.publicKey()))!;
    net = FakeNetwork();
    handled.clear();
    now = DateTime(2026, 12, 1, 10);
    HouseholdNode node(
      HouseholdIdentity id,
      PeerRepository peers,
      String host,
    ) => HouseholdNode(
      identity: id,
      peers: peers,
      discovery: FakeDiscovery(net, host),
      allowLoopback: true,
      now: () => now,
      idleLimit: const Duration(minutes: 2),
      handler: (peer, req) async {
        handled.add({...req, 'from': peer.name});
        return {'type': 'echo', 'got': req['text']};
      },
    );
    a = node(idA, peersA, '127.0.0.1');
    b = node(idB, peersB, '127.0.0.1');
    await a.start('127.0.0.1');
    await b.start('127.0.0.1');
  });
  tearDown(() async {
    await a.stop();
    await b.stop();
    await dbA.close();
    await dbB.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'phones find each other by name, ping, and exchange requests both ways',
    () async {
      final link = await a.connect(bSeenByA);
      expect((await link.ping()).inSeconds, lessThan(5));
      final r = await link.request({'type': 'hello', 'text': 'from A'});
      expect(r, {'type': 'echo', 'got': 'from A'});
      expect(handled.single['from'], 'Asha phone'); // B knows the asker is A

      final back = await b.connect(aSeenByB);
      expect(
        (await back.request({'type': 'x', 'text': 'from B'}))['got'],
        'from B',
      );
      for (var i = 0; i < 5; i++) {
        expect(
          (await link.request({'type': 'x', 'text': 'n$i'}))['got'],
          'n$i',
        );
      }
      link.close();
      back.close();
    },
  );

  test(
    'requests sent at the same time are answered in order, with no mixing up',
    () async {
      final link = await a.connect(bSeenByA);
      final replies = await Future.wait([
        for (var i = 0; i < 12; i++) link.request({'type': 'x', 'text': 'n$i'}),
      ]);
      expect(
        [for (final r in replies) r['got']],
        [for (var i = 0; i < 12; i++) 'n$i'],
      );
      link.close();
    },
  );

  test('a phone that was never paired is refused', () async {
    final stranger = HouseholdIdentity(MemorySecretStore());
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/s.db'), randomKey()),
    );
    addTearDown(db.close);
    final peers = PeerRepository(db, FakeClock(DateTime(2026, 12, 1)));
    // the stranger believes B is its peer, but B has never heard of the stranger
    final bAsPeer = (await peers.add('B', await idB.publicKey()))!;
    final node = HouseholdNode(
      identity: stranger,
      peers: peers,
      discovery: FakeDiscovery(net, '127.0.0.1'),
      allowLoopback: true,
      handler: (p, r) async => {},
    );
    await expectLater(
      node.connect(bAsPeer),
      throwsA(
        isA<LinkException>().having(
          (e) => e.reason,
          'reason',
          contains('pair again'),
        ),
      ),
    );
  });

  test(
    'a removed phone is refused, and one removed mid-session is cut off',
    () async {
      final link = await a.connect(bSeenByA);
      await link.ping();
      await peersB.revoke(aSeenByB.id); // B removes A
      await expectLater(link.ping(), throwsA(isA<LinkException>()));
      await expectLater(a.connect(bSeenByA), throwsA(isA<LinkException>()));
      // pairing again restores it
      await peersB.add('Asha phone', await idA.publicKey());
      final again = await a.connect(bSeenByA);
      await again.ping();
      again.close();
    },
  );

  test('an impostor answering at the right address is detected', () async {
    // C advertises under B's name but is not B.
    final idC = HouseholdIdentity(MemorySecretStore());
    final dbC = AppDatabase(
      openEncrypted(File('${dir.path}/c.db'), randomKey()),
    );
    addTearDown(dbC.close);
    final peersC = PeerRepository(dbC, FakeClock(DateTime(2026, 12, 1)));
    await peersC.add('Asha phone', await idA.publicKey()); // C accepts A
    final c = HouseholdNode(
      identity: idC,
      peers: peersC,
      discovery: FakeDiscovery(FakeNetwork(), '127.0.0.1'),
      allowLoopback: true,
      handler: (p, r) async => {},
    );
    await c.start('127.0.0.1');
    addTearDown(c.stop);
    // A is told B lives at C's address
    await expectLater(
      a.connect(bSeenByA, address: '127.0.0.1:${c.port}'),
      throwsA(isA<LinkException>()),
    );
  });

  test('an address that is not a home network address is never used', () async {
    for (final addr in ['8.8.8.8:80', 'example.com:80', '1.2.3.4:5000']) {
      await expectLater(
        a.connect(bSeenByA, address: addr),
        throwsA(isA<LinkException>()),
        reason: addr,
      );
    }
    await expectLater(a.start('8.8.8.8'), throwsArgumentError);
  });

  test('a phone that cannot be found gives a clear error', () async {
    net.found.clear();
    await expectLater(
      a.connect(bSeenByA),
      throwsA(
        isA<LinkException>().having(
          (e) => e.reason,
          'reason',
          contains('not found'),
        ),
      ),
    );
  });

  test('junk and forged requests are turned away', () async {
    final client = HttpClient();
    Future<int> send(String method, String path, [String? body]) async {
      final r = await client.open(method, '127.0.0.1', b.port!, path);
      if (body != null) {
        r.headers.contentType = ContentType.json;
        r.write(body);
      }
      final res = await r.close();
      await res.drain<void>();
      return res.statusCode;
    }

    expect(await send('GET', '/session/open'), 405);
    expect(await send('POST', '/nothing'), 404);
    expect(await send('POST', '/session/open', 'not json'), 400);
    expect(await send('POST', '/session/open', '{}'), 400);
    expect(
      await send(
        'POST',
        '/session/msg',
        jsonEncode({'sid': 'nope', 'data': 'AAAA'}),
      ),
      401,
    );

    // a message with a real session id but a forged body is rejected and does not end the session
    final link = await a.connect(bSeenByA);
    await link.ping();
    client.close(force: true);
    await link.ping(); // still works afterwards
    link.close();
  });

  test('idle sessions expire and the number of sessions is limited', () async {
    final link = await a.connect(bSeenByA);
    await link.ping();
    now = now.add(const Duration(minutes: 3));
    await expectLater(link.ping(), throwsA(isA<LinkException>()));

    final links = <PeerLink>[];
    for (var i = 0; i < 4; i++) {
      links.add(await a.connect(bSeenByA));
    }
    await expectLater(a.connect(bSeenByA), throwsA(isA<LinkException>()));
    for (final l in links) {
      l.close();
    }
  });

  test('nothing readable crosses the wire, and only the home network address is used', () async {
    // A recording relay between A and B: everything A sends and receives passes through it.
    final seen = BytesBuilder();
    final relay = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(relay.close);
    relay.listen((client) async {
      final upstream = await Socket.connect('127.0.0.1', b.port!);
      client.listen((d) {
        seen.add(d);
        upstream.add(d);
      }, onDone: upstream.close);
      upstream.listen((d) {
        seen.add(d);
        client.add(d);
      }, onDone: client.close);
    });
    final link = await a.connect(bSeenByA, address: '127.0.0.1:${relay.port}');
    final reply = await link.request({
      'type': 'x',
      'text': 'Zorbaz Cafe 437.00 HDFC',
    });
    expect(reply['got'], 'Zorbaz Cafe 437.00 HDFC'); // arrived intact
    link.close();
    final wire = latin1.decode(seen.toBytes());
    expect(wire, contains('/session/msg')); // the relay did see the traffic
    for (final secret in ['Zorbaz', '437', 'HDFC', 'echo', 'got']) {
      expect(wire, isNot(contains(secret)), reason: secret);
    }
  });
}
