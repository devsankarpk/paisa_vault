import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

import 'household_identity.dart';

class ChannelException implements Exception {
  const ChannelException(this.reason);
  final String reason;
  @override
  String toString() => 'ChannelException($reason)';
}

/// One side's opening message of a session: a fresh ephemeral key, signed with the long-term
/// identity so the other phone knows it comes from the paired phone and not from someone else.
class Hello {
  const Hello(this.identityKey, this.ephemeralKey, this.signature);
  final List<int> identityKey;
  final List<int> ephemeralKey;
  final List<int> signature;

  Map<String, Object?> toJson() => {
    'id': base64Encode(identityKey),
    'eph': base64Encode(ephemeralKey),
    'sig': base64Encode(signature),
  };

  static Hello fromJson(Map<String, Object?> j) => Hello(
    base64Decode(j['id']! as String),
    base64Decode(j['eph']! as String),
    base64Decode(j['sig']! as String),
  );
}

/// A session between two paired phones.
///
/// Each session uses new ephemeral X25519 keys, signed by each phone's long-term Ed25519
/// identity and checked against the public key stored when the phones were paired. The session
/// keys come from the shared secret (HKDF-SHA256), one key per direction, so an old recording
/// cannot be decrypted later even if an identity key leaks (forward secrecy).
///
/// Every message is AES-256-GCM with a counter that must rise by one: a copied, replayed,
/// dropped or reordered message is rejected.
class SecureSession {
  SecureSession._(
    this._sendKey,
    this._receiveKey,
    this._sendLabel,
    this._receiveLabel,
  );

  final SecretKey _sendKey;
  final SecretKey _receiveKey;
  final String _sendLabel;
  final String _receiveLabel;
  int _sent = 0;
  int _received = 0;

  // The pure Dart versions, on purpose: the phone's own crypto (used by cryptography_flutter)
  // threw "CAUGHT_ERROR" while sealing a reply on the vivo (13 Dec 2026). These are the same
  // standard algorithms, so the two phones still understand each other.
  static final _x = DartX25519();
  static final _aes = DartAesGcm.with256bits();
  static final _hkdf = DartHkdf(hmac: DartHmac.sha256(), outputLength: 32);

  static List<int> _helloBytes(
    List<int> ephemeral,
    List<int> self,
    List<int> peer,
  ) => [...utf8.encode('pv-hello-1'), ...ephemeral, ...self, ...peer];

  /// Starts a session with the paired phone whose identity key is [peerIdentity].
  static Future<PendingSession> start(
    HouseholdIdentity identity,
    List<int> peerIdentity,
  ) async {
    final eph = await _x.newKeyPair();
    final ephPub = (await eph.extractPublicKey()).bytes;
    final self = await identity.publicKey();
    final sig = await identity.sign(_helloBytes(ephPub, self, peerIdentity));
    return PendingSession._(eph, Hello(self, ephPub, sig), peerIdentity);
  }

  /// Seals [plain] for the other phone.
  Future<Uint8List> seal(List<int> plain) async {
    final n = ++_sent;
    final box = await _aes.encrypt(
      plain,
      secretKey: _sendKey,
      nonce: _nonce(n),
      aad: _aad(_sendLabel, n),
    );
    return Uint8List.fromList([
      ..._counterBytes(n),
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  /// Opens a message from the other phone. Throws [ChannelException] when it was changed,
  /// is not from this session, or is a repeat or out of order.
  Future<List<int>> open(Uint8List message) async {
    if (message.length < 8 + 16) throw const ChannelException('too short');
    final n = ByteData.sublistView(message, 0, 8).getUint64(0);
    if (n != _received + 1) {
      throw const ChannelException('out of order or repeated');
    }
    try {
      final plain = await _aes.decrypt(
        SecretBox(
          message.sublist(8, message.length - 16),
          nonce: _nonce(n),
          mac: Mac(message.sublist(message.length - 16)),
        ),
        secretKey: _receiveKey,
        aad: _aad(_receiveLabel, n),
      );
      _received = n;
      return plain;
    } on SecretBoxAuthenticationError {
      throw const ChannelException('not authentic');
    }
  }

  static List<int> _counterBytes(int n) =>
      (ByteData(8)..setUint64(0, n)).buffer.asUint8List();
  static List<int> _nonce(int n) => [0, 0, 0, 0, ..._counterBytes(n)];
  static List<int> _aad(String label, int n) => [
    ...utf8.encode(label),
    ..._counterBytes(n),
  ];
}

/// A session waiting for the other phone's [Hello].
class PendingSession {
  PendingSession._(this._ephemeral, this.hello, this._peerIdentity);
  final SimpleKeyPair _ephemeral;
  final Hello hello;
  final List<int> _peerIdentity;

  /// Checks the other phone's hello and gives the session. Throws [ChannelException] when it is
  /// not from the paired phone, not signed correctly, or meant for someone else.
  Future<SecureSession> complete(Hello theirs) async {
    if (!_same(theirs.identityKey, _peerIdentity)) {
      throw const ChannelException('not the paired phone');
    }
    final ok = await HouseholdIdentity.verify(
      _peerIdentity,
      SecureSession._helloBytes(
        theirs.ephemeralKey,
        theirs.identityKey,
        hello.identityKey,
      ),
      theirs.signature,
    );
    if (!ok) throw const ChannelException('bad signature');
    final shared = await SecureSession._x.sharedSecretKey(
      keyPair: _ephemeral,
      remotePublicKey: SimplePublicKey(
        theirs.ephemeralKey,
        type: KeyPairType.x25519,
      ),
    );
    // Both phones agree who is "low" and "high" from the identity keys alone.
    final iAmLow = _compare(hello.identityKey, theirs.identityKey) < 0;
    Future<SecretKey> key(String direction) => SecureSession._hkdf.deriveKey(
      secretKey: shared,
      nonce: utf8.encode('pv-session-1'),
      info: [
        ...utf8.encode(direction),
        ..._sorted(hello.ephemeralKey, theirs.ephemeralKey),
      ],
    );
    final lowToHigh = await key('low->high');
    final highToLow = await key('high->low');
    return iAmLow
        ? SecureSession._(lowToHigh, highToLow, 'low->high', 'high->low')
        : SecureSession._(highToLow, lowToHigh, 'high->low', 'low->high');
  }

  static bool _same(List<int> a, List<int> b) => _compare(a, b) == 0;

  static int _compare(List<int> a, List<int> b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (a[i] != b[i]) return a[i].compareTo(b[i]);
    }
    return a.length.compareTo(b.length);
  }

  static List<int> _sorted(List<int> a, List<int> b) =>
      _compare(a, b) < 0 ? [...a, ...b] : [...b, ...a];
}
