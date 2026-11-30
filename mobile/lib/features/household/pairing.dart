import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// What phone A puts in its QR code: its public key, a one-time secret and where to connect.
/// Phone B scans it. Anyone who can see the QR can pair, so it is shown only on screen, for a
/// short time, and the owner of both phones confirms a 6-digit code on both screens.
class PairingOffer {
  const PairingOffer({
    required this.publicKey,
    required this.secret,
    required this.name,
    this.address,
  });

  /// Phone A's identity public key.
  final List<int> publicKey;

  /// 16 random bytes, only in this QR. Without it a nearby phone cannot join.
  final List<int> secret;
  final String name;

  /// "192.168.1.5:5050", so a phone can connect without discovery. Optional.
  final String? address;

  static const _prefix = 'pv1.';

  /// The text carried in the QR code.
  String toQrText() =>
      '$_prefix${base64UrlEncode(utf8.encode(jsonEncode({'k': base64Encode(publicKey), 's': base64Encode(secret), 'n': name, if (address != null) 'a': address})))}';

  /// Null when [text] is not a pairing code from this app.
  static PairingOffer? parse(String text) {
    if (!text.startsWith(_prefix)) return null;
    try {
      final j = jsonDecode(
        utf8.decode(base64Url.decode(text.substring(_prefix.length))),
      ) as Map<String, Object?>;
      final key = base64Decode(j['k']! as String);
      final secret = base64Decode(j['s']! as String);
      if (key.length != 32 || secret.length != 16) return null;
      final name = j['n']! as String;
      if (name.isEmpty || name.length > 40) return null;
      return PairingOffer(
        publicKey: key,
        secret: secret,
        name: name,
        address: j['a'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

final _hmac = Hmac.sha256();

/// What phone B sends to prove it scanned the QR: a keyed hash of both public keys under the
/// QR's secret. A phone that only guessed the address cannot make it.
Future<List<int>> pairingProof({
  required List<int> secret,
  required List<int> offererKey,
  required List<int> joinerKey,
}) async => (await _hmac.calculateMac([
  ...utf8.encode('pv-pair-proof'),
  ...offererKey,
  ...joinerKey,
], secretKey: SecretKey(secret))).bytes;

/// The 6 digits both screens show. Made from both public keys and the QR secret, in a fixed
/// order, so both phones get the same number and a person in the middle (who would have to use
/// different keys) gets a different one on each side.
Future<String> confirmationCode({
  required List<int> offererKey,
  required List<int> joinerKey,
  required List<int> secret,
}) async {
  final mac = await _hmac.calculateMac([
    ...utf8.encode('pv-pair-code'),
    ...offererKey,
    ...joinerKey,
  ], secretKey: SecretKey(secret));
  final b = Uint8List.fromList(mac.bytes);
  final n = (b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]) & 0x7fffffff;
  return (n % 1000000).toString().padLeft(6, '0');
}

/// True when both phones show the same code. Compares in constant time.
bool codesMatch(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
