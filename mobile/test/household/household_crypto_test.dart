import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_identity.dart';
import 'package:paisa_vault/features/household/pairing.dart';
import 'package:paisa_vault/features/household/secure_channel.dart';

void main() {
  late HouseholdIdentity a;
  late HouseholdIdentity b;
  late List<int> aKey;
  late List<int> bKey;

  setUp(() async {
    a = HouseholdIdentity(MemorySecretStore());
    b = HouseholdIdentity(MemorySecretStore());
    aKey = await a.publicKey();
    bKey = await b.publicKey();
  });

  /// Two paired phones open a session; returns (A's side, B's side).
  Future<(SecureSession, SecureSession)> connect() async {
    final pa = await SecureSession.start(a, bKey);
    final pb = await SecureSession.start(b, aKey);
    return (await pa.complete(pb.hello), await pb.complete(pa.hello));
  }

  group('identity', () {
    test(
      'is made once and stays the same, and differs between phones',
      () async {
        expect(await a.publicKey(), aKey);
        expect(aKey, hasLength(32));
        expect(aKey, isNot(bKey));
      },
    );

    test(
      'is the same after the app restarts (the seed is in the secret store)',
      () async {
        final store = MemorySecretStore();
        final first = await HouseholdIdentity(store).publicKey();
        expect(await HouseholdIdentity(store).publicKey(), first);
      },
    );

    test('forgetting makes a new identity next time', () async {
      final store = MemorySecretStore();
      final id = HouseholdIdentity(store);
      final first = await id.publicKey();
      await id.forget();
      expect(await id.publicKey(), isNot(first));
    });

    test('signatures verify only for the right key and message', () async {
      final sig = await a.sign(utf8.encode('hello'));
      expect(
        await HouseholdIdentity.verify(aKey, utf8.encode('hello'), sig),
        isTrue,
      );
      expect(
        await HouseholdIdentity.verify(bKey, utf8.encode('hello'), sig),
        isFalse,
      );
      expect(
        await HouseholdIdentity.verify(aKey, utf8.encode('hellO'), sig),
        isFalse,
      );
    });
  });

  group('pairing', () {
    final secret = List<int>.generate(16, (i) => i + 1);

    test('the QR text round trips and rejects anything else', () {
      final offer = PairingOffer(
        publicKey: List<int>.filled(32, 7),
        secret: secret,
        name: 'Asha',
        address: '192.168.1.5:5050',
      );
      final back = PairingOffer.parse(offer.toQrText())!;
      expect(back.publicKey, offer.publicKey);
      expect(back.secret, secret);
      expect((back.name, back.address), ('Asha', '192.168.1.5:5050'));
      for (final bad in [
        '',
        'hello',
        'pv1.',
        'pv1.!!!',
        'pv2.abcd',
        'https://example.com',
      ]) {
        expect(PairingOffer.parse(bad), isNull, reason: bad);
      }
      // wrong sizes are refused
      final short = PairingOffer(
        publicKey: [1, 2, 3],
        secret: secret,
        name: 'x',
      );
      expect(PairingOffer.parse(short.toQrText()), isNull);
    });

    test('both phones get the same 6 digits', () async {
      final fromA = await confirmationCode(
        offererKey: aKey,
        joinerKey: bKey,
        secret: secret,
      );
      final fromB = await confirmationCode(
        offererKey: aKey,
        joinerKey: bKey,
        secret: secret,
      );
      expect(fromA, matches(RegExp(r'^\d{6}$')));
      expect(codesMatch(fromA, fromB), isTrue);
    });

    test('a person in the middle gets a different code on each side', () async {
      // The middle phone M pairs with A as if it were B, and with B as if it were A.
      final m = HouseholdIdentity(MemorySecretStore());
      final mKey = await m.publicKey();
      final seenByA = await confirmationCode(
        offererKey: aKey,
        joinerKey: mKey,
        secret: secret,
      );
      final seenByB = await confirmationCode(
        offererKey: mKey,
        joinerKey: bKey,
        secret: secret,
      );
      expect(codesMatch(seenByA, seenByB), isFalse);
    });

    test(
      'a different QR secret gives a different code and a different proof',
      () async {
        final other = List<int>.generate(16, (i) => 99 - i);
        expect(
          await confirmationCode(
            offererKey: aKey,
            joinerKey: bKey,
            secret: secret,
          ),
          isNot(
            await confirmationCode(
              offererKey: aKey,
              joinerKey: bKey,
              secret: other,
            ),
          ),
        );
        expect(
          await pairingProof(secret: secret, offererKey: aKey, joinerKey: bKey),
          isNot(
            await pairingProof(
              secret: other,
              offererKey: aKey,
              joinerKey: bKey,
            ),
          ),
        );
      },
    );

    test('codes that differ, or have another length, do not match', () {
      expect(codesMatch('123456', '123457'), isFalse);
      expect(codesMatch('123456', '12345'), isFalse);
      expect(codesMatch('123456', '123456'), isTrue);
    });
  });

  group('secure channel', () {
    test('messages go both ways, many times', () async {
      final (sa, sb) = await connect();
      for (var i = 0; i < 5; i++) {
        final out = await sa.seal(utf8.encode('to B $i'));
        expect(utf8.decode(await sb.open(out)), 'to B $i');
        final back = await sb.seal(utf8.encode('to A $i'));
        expect(utf8.decode(await sa.open(back)), 'to A $i');
      }
    });

    test('the message is not readable without the session', () async {
      final (sa, _) = await connect();
      final out = await sa.seal(utf8.encode('Zorbaz Cafe 437.00'));
      expect(latin1.decode(out), isNot(contains('Zorbaz')));
      expect(latin1.decode(out), isNot(contains('437')));
    });

    test('a changed message is rejected', () async {
      final (sa, sb) = await connect();
      final out = await sa.seal(utf8.encode('hello'));
      final bad = Uint8List.fromList(out)..[10] ^= 0xFF;
      expect(() => sb.open(bad), throwsA(isA<ChannelException>()));
      // and the real one still opens afterwards
      expect(utf8.decode(await sb.open(out)), 'hello');
    });

    test('a repeated message is rejected', () async {
      final (sa, sb) = await connect();
      final out = await sa.seal(utf8.encode('hello'));
      await sb.open(out);
      expect(() => sb.open(out), throwsA(isA<ChannelException>()));
    });

    test('a skipped or reordered message is rejected', () async {
      final (sa, sb) = await connect();
      final first = await sa.seal(utf8.encode('one'));
      final second = await sa.seal(utf8.encode('two'));
      expect(() => sb.open(second), throwsA(isA<ChannelException>()));
      await sb.open(first);
      await sb.open(second);
    });

    test(
      'a message cannot be sent back to its sender as if it came from the peer',
      () async {
        final (sa, sb) = await connect();
        final out = await sa.seal(utf8.encode('hello'));
        await sb.open(out);
        expect(() => sa.open(out), throwsA(isA<ChannelException>()));
      },
    );

    test(
      'a message from an earlier session cannot be opened in a new one',
      () async {
        final (old, _) = await connect();
        final recorded = await old.seal(utf8.encode('hello'));
        final (_, fresh) = await connect();
        expect(() => fresh.open(recorded), throwsA(isA<ChannelException>()));
      },
    );

    test('a phone that is not the paired one is refused', () async {
      final stranger = HouseholdIdentity(MemorySecretStore());
      final pa = await SecureSession.start(a, bKey); // A expects B
      final ps = await SecureSession.start(stranger, aKey);
      expect(() => pa.complete(ps.hello), throwsA(isA<ChannelException>()));
    });

    test('a hello with a forged signature is refused', () async {
      final pa = await SecureSession.start(a, bKey);
      final pb = await SecureSession.start(b, aKey);
      final forged = Hello(
        pb.hello.identityKey,
        pb.hello.ephemeralKey,
        List<int>.filled(64, 1),
      );
      expect(() => pa.complete(forged), throwsA(isA<ChannelException>()));
    });

    test('a hello made for someone else cannot be replayed to A', () async {
      final c = HouseholdIdentity(MemorySecretStore());
      final cKey = await c.publicKey();
      // B opens a session meant for C; an attacker forwards that hello to A.
      final forBC = await SecureSession.start(b, cKey);
      final pa = await SecureSession.start(a, bKey);
      expect(() => pa.complete(forBC.hello), throwsA(isA<ChannelException>()));
    });

    test('a swapped ephemeral key breaks the signature', () async {
      final pa = await SecureSession.start(a, bKey);
      final pb = await SecureSession.start(b, aKey);
      final other = await SecureSession.start(b, aKey);
      final swapped = Hello(
        pb.hello.identityKey,
        other.hello.ephemeralKey,
        pb.hello.signature,
      );
      expect(() => pa.complete(swapped), throwsA(isA<ChannelException>()));
    });

    test('each session has its own keys', () async {
      final (s1, _) = await connect();
      final (s2, _) = await connect();
      expect(await s1.seal([1, 2, 3]), isNot(await s2.seal([1, 2, 3])));
    });
  });
}
