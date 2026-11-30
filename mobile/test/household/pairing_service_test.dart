import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_identity.dart';
import 'package:paisa_vault/features/household/pairing.dart';
import 'package:paisa_vault/features/household/pairing_service.dart';

/// Pairing over a real local socket on this machine (127.0.0.1 stands in for the home network).
void main() {
  late HouseholdIdentity a;
  late HouseholdIdentity b;
  final hosts = <PairingHost>[];

  setUp(() {
    a = HouseholdIdentity(MemorySecretStore());
    b = HouseholdIdentity(MemorySecretStore());
  });
  tearDown(() async {
    for (final h in hosts) {
      await h.close();
    }
    hosts.clear();
  });

  PairingHost host({
    Duration expires = const Duration(seconds: 30),
    Duration decisionWait = const Duration(seconds: 5),
  }) {
    final h = PairingHost(
      identity: a,
      name: 'Asha phone',
      expiresAfter: expires,
      decisionWait: decisionWait,
      allowLoopback: true,
    );
    hosts.add(h);
    return h;
  }

  PairingJoiner joiner() =>
      PairingJoiner(identity: b, name: 'Ravi phone', allowLoopback: true);

  group('addresses', () {
    test('only home network addresses are accepted', () {
      for (final ok in [
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.1',
        '192.168.1.20',
        '169.254.3.4',
      ]) {
        expect(isPrivateAddress(ok), isTrue, reason: ok);
      }
      for (final no in [
        '8.8.8.8',
        '172.15.0.1',
        '172.32.0.1',
        '192.169.1.1',
        '11.0.0.1',
        '127.0.0.1',
        '0.0.0.0',
        '::1',
        'example.com',
        '',
        '192.168.1',
        '300.1.1.1',
      ]) {
        expect(isPrivateAddress(no), isFalse, reason: no);
      }
      expect(isPrivateAddress('127.0.0.1', allowLoopback: true), isTrue);
    });
  });

  group('happy path', () {
    test('both owners confirm: each phone ends up with the other', () async {
      final h = host();
      final offer = PairingOffer.parse(
        (await h.start('127.0.0.1')).toQrText(),
      )!;
      final j = await joiner().join(offer);

      final hostCode = await h.joined;
      expect(hostCode, j.code);
      expect(hostCode, matches(RegExp(r'^\d{6}$')));
      expect(h.joinerName, 'Ravi phone');
      expect(j.phone.name, 'Asha phone');

      h.decide(true);
      final joinerGets = await j.confirm(true);
      final hostGets = await h.result;
      expect(joinerGets!.publicKey, await a.publicKey());
      expect(hostGets!.publicKey, await b.publicKey());
      expect(hostGets.name, 'Ravi phone');
    });

    test('the owner on the host can answer after the joiner has', () async {
      final h = host();
      final offer = await h.start('127.0.0.1');
      final j = await joiner().join(offer);
      final joinerAnswer = j.confirm(true); // waits for the host's owner
      await Future<void>.delayed(const Duration(milliseconds: 200));
      h.decide(true);
      expect(await joinerAnswer, isNotNull);
      expect(await h.result, isNotNull);
    });
  });

  group('declined or silent', () {
    test('the joiner says the codes differ: nobody saves anything', () async {
      final h = host();
      final j = await joiner().join(await h.start('127.0.0.1'));
      h.decide(true);
      expect(await j.confirm(false), isNull);
      expect(await h.result, isNull);
    });

    test('the host says the codes differ: nobody saves anything', () async {
      final h = host();
      final j = await joiner().join(await h.start('127.0.0.1'));
      h.decide(false);
      expect(await j.confirm(true), isNull);
      expect(await h.result, isNull);
    });

    test('a host owner who never answers counts as no', () async {
      final h = host(decisionWait: const Duration(milliseconds: 300));
      final j = await joiner().join(await h.start('127.0.0.1'));
      expect(await j.confirm(true), isNull);
      expect(await h.result, isNull);
    });
  });

  group('refusals', () {
    test(
      'a phone without the QR secret is refused and does not use up the offer',
      () async {
        final h = host();
        final offer = await h.start('127.0.0.1');
        final wrong = PairingOffer(
          publicKey: offer.publicKey,
          secret: List<int>.filled(16, 9),
          name: offer.name,
          address: offer.address,
        );
        await expectLater(
          joiner().join(wrong),
          throwsA(isA<PairingException>()),
        );
        expect(h.code, isNull);
        // the right phone can still join afterwards
        final j = await joiner().join(offer);
        expect(j.code, await h.joined);
      },
    );

    test('an offer works once', () async {
      final h = host();
      final offer = await h.start('127.0.0.1');
      await joiner().join(offer);
      final second = HouseholdIdentity(MemorySecretStore());
      await expectLater(
        PairingJoiner(
          identity: second,
          name: 'Third',
          allowLoopback: true,
        ).join(offer),
        throwsA(isA<PairingException>()),
      );
    });

    test('an expired offer cannot be used', () async {
      final h = host(expires: const Duration(milliseconds: 200));
      final offer = await h.start('127.0.0.1');
      await expectLater(h.joined, throwsStateError);
      expect(await h.result, isNull);
      await expectLater(joiner().join(offer), throwsA(isA<PairingException>()));
    });

    test(
      'a public address is refused on both sides without connecting',
      () async {
        expect(() => host().start('8.8.8.8'), throwsArgumentError);
        final offer = PairingOffer(
          publicKey: List<int>.filled(32, 1),
          secret: List<int>.filled(16, 2),
          name: 'x',
          address: '8.8.8.8:80',
        );
        await expectLater(
          joiner().join(offer),
          throwsA(isA<PairingException>()),
        );
        // no address at all, or a broken one
        for (final addr in [
          null,
          'nonsense',
          '192.168.1.5',
          '192.168.1.5:0',
          '192.168.1.5:99999',
        ]) {
          final o = PairingOffer(
            publicKey: List<int>.filled(32, 1),
            secret: List<int>.filled(16, 2),
            name: 'x',
            address: addr,
          );
          await expectLater(
            joiner().join(o),
            throwsA(isA<PairingException>()),
            reason: '$addr',
          );
        }
      },
    );

    test('junk requests are turned away', () async {
      final h = host();
      final offer = await h.start('127.0.0.1');
      final parts = offer.address!.split(':');
      final client = HttpClient();
      Future<int> send(String method, String path, [String? body]) async {
        final r = await client.open(
          method,
          parts[0],
          int.parse(parts[1]),
          path,
        );
        if (body != null) {
          r.headers.contentType = ContentType.json;
          r.write(body);
        }
        final res = await r.close();
        await res.drain<void>();
        return res.statusCode;
      }

      expect(await send('GET', '/pair/hello'), 405);
      expect(await send('POST', '/other'), 404);
      expect(await send('POST', '/pair/hello', 'not json'), 400);
      expect(await send('POST', '/pair/hello', '{}'), 400);
      expect(
        await send(
          'POST',
          '/pair/hello',
          jsonEncode({'name': 'x', 'key': 'AAAA', 'proof': 'AAAA'}),
        ),
        400,
      );
      expect(await send('POST', '/pair/hello', 'x' * 5000), 400);
      expect(
        await send('POST', '/pair/confirm', '{"ok":true}'),
        409,
      ); // no hello yet
      client.close(force: true);
      expect(h.code, isNull);
    });
  });
}
