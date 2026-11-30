import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'household_identity.dart';
import 'pairing.dart';

/// A phone the owner agreed to pair with.
class PairedPhone {
  const PairedPhone(this.name, this.publicKey);
  final String name;
  final List<int> publicKey;
}

/// True for an address on a home network: 10.x, 172.16 to 31.x, 192.168.x, or link-local
/// 169.254.x. Public addresses are never accepted, so pairing cannot reach the internet.
/// [allowLoopback] is for tests on one machine.
bool isPrivateAddress(String host, {bool allowLoopback = false}) {
  final a = InternetAddress.tryParse(host);
  if (a == null || a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  if (b[0] == 10) return true;
  if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
  if (b[0] == 192 && b[1] == 168) return true;
  if (b[0] == 169 && b[1] == 254) return true;
  if (allowLoopback && b[0] == 127) return true;
  return false;
}

String _cleanName(Object? raw) {
  final s = (raw is String ? raw : '')
      .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '')
      .trim();
  return s.length > 40 ? s.substring(0, 40) : s;
}

const _maxBody = 2048;

Future<Map<String, Object?>?> _readJson(HttpRequest r) async {
  if (r.contentLength > _maxBody) return null;
  final bytes = <int>[];
  await for (final chunk in r) {
    bytes.addAll(chunk);
    if (bytes.length > _maxBody) return null;
  }
  try {
    final j = jsonDecode(utf8.decode(bytes));
    return j is Map<String, Object?> ? j : null;
  } catch (_) {
    return null;
  }
}

Future<void> _reply(
  HttpResponse r,
  int status, [
  Map<String, Object?>? body,
]) async {
  r.statusCode = status;
  r.headers.contentType = ContentType.json;
  if (body != null) r.write(jsonEncode(body));
  await r.close();
}

/// Phone A's side of pairing: listens on the home network for one phone that scanned its QR.
///
///  1. [start] opens a listener and returns the offer to show as a QR code.
///  2. [joined] completes when a phone that knows the QR secret says hello; both phones now
///     show [code].
///  3. The owner compares the codes and calls [decide].
///  4. [result] gives the paired phone only if both owners said the codes match, else null.
///
/// The offer works once and expires. Nothing is saved here; the caller saves [result].
class PairingHost {
  PairingHost({
    required this.identity,
    required this.name,
    this.expiresAfter = const Duration(minutes: 3),
    this.decisionWait = const Duration(minutes: 2),
    this.allowLoopback = false,
  }) {
    // If nobody is listening when the offer runs out, that is not an error to crash on.
    _joined.future.ignore();
  }

  final HouseholdIdentity identity;
  final String name;
  final Duration expiresAfter;
  final Duration decisionWait;
  final bool allowLoopback;

  HttpServer? _server;
  Timer? _expiry;
  List<int> _secret = const [];
  List<int> _myKey = const [];
  PairedPhone? _joiner;
  String? _code;
  bool _helloSeen = false;
  final _joined = Completer<String>();
  final _myDecision = Completer<bool>();
  final _result = Completer<PairedPhone?>();

  /// The 6 digits, once a phone has joined.
  String? get code => _code;

  /// The name the joining phone gave, once known.
  String? get joinerName => _joiner?.name;

  /// Completes with the code when a phone joins; with an error when the offer ran out first.
  Future<String> get joined => _joined.future;

  Future<PairedPhone?> get result => _result.future;

  /// Starts listening on [address] (this phone's home-network address) and returns the offer.
  Future<PairingOffer> start(String address) async {
    if (!isPrivateAddress(address, allowLoopback: allowLoopback)) {
      throw ArgumentError('not a home network address');
    }
    final r = _randomBytes(16);
    _secret = r;
    _myKey = await identity.publicKey();
    final server = await HttpServer.bind(InternetAddress(address), 0);
    _server = server;
    server.listen(_handle, onError: (_) {});
    _expiry = Timer(expiresAfter, () => _finish(null, 'expired'));
    return PairingOffer(
      publicKey: _myKey,
      secret: _secret,
      name: name,
      address: '$address:${server.port}',
    );
  }

  /// The owner's answer: do the two codes match?
  void decide(bool match) {
    if (!_myDecision.isCompleted) _myDecision.complete(match);
  }

  Future<void> _handle(HttpRequest r) async {
    try {
      if (r.method != 'POST') return await _reply(r.response, 405);
      switch (r.uri.path) {
        case '/pair/hello':
          return await _hello(r);
        case '/pair/confirm':
          return await _confirm(r);
        default:
          return await _reply(r.response, 404);
      }
    } catch (_) {
      try {
        await _reply(r.response, 500);
      } catch (_) {}
    }
  }

  Future<void> _hello(HttpRequest r) async {
    if (_helloSeen) return _reply(r.response, 409); // the offer works once
    final j = await _readJson(r);
    if (j == null) return _reply(r.response, 400);
    final List<int> key, proof;
    try {
      key = base64Decode(j['key']! as String);
      proof = base64Decode(j['proof']! as String);
    } catch (_) {
      return _reply(r.response, 400);
    }
    final joinerName = _cleanName(j['name']);
    if (key.length != 32 || joinerName.isEmpty) return _reply(r.response, 400);
    final expected = await pairingProof(
      secret: _secret,
      offererKey: _myKey,
      joinerKey: key,
    );
    if (!_sameBytes(expected, proof)) return _reply(r.response, 403);
    _helloSeen = true;
    _joiner = PairedPhone(joinerName, key);
    _code = await confirmationCode(
      offererKey: _myKey,
      joinerKey: key,
      secret: _secret,
    );
    await _reply(r.response, 200, {'name': name});
    if (!_joined.isCompleted) _joined.complete(_code);
  }

  Future<void> _confirm(HttpRequest r) async {
    if (_joiner == null) return _reply(r.response, 409);
    final j = await _readJson(r);
    if (j == null || j['ok'] is! bool) return _reply(r.response, 400);
    final theirs = j['ok']! as bool;
    final mine = await _myDecision.future.timeout(
      decisionWait,
      onTimeout: () => false,
    );
    await _reply(r.response, 200, {'ok': mine});
    _finish(mine && theirs ? _joiner : null, null);
  }

  void _finish(PairedPhone? phone, String? why) {
    _expiry?.cancel();
    if (!_result.isCompleted) _result.complete(phone);
    if (!_joined.isCompleted && why != null) {
      _joined.completeError(StateError(why));
    }
    unawaited(_server?.close(force: false));
  }

  Future<void> close() async {
    _expiry?.cancel();
    if (!_result.isCompleted) _result.complete(null);
    if (!_joined.isCompleted) _joined.completeError(StateError('closed'));
    await _server?.close(force: true);
  }
}

/// Phone B's side: joins an offer from a scanned QR code.
class PairingJoiner {
  PairingJoiner({
    required this.identity,
    required this.name,
    this.allowLoopback = false,
    this.timeout = const Duration(seconds: 10),
  });

  final HouseholdIdentity identity;
  final String name;
  final bool allowLoopback;
  final Duration timeout;

  /// Says hello to the phone in [offer]. Throws [PairingException] when the offer is not a home
  /// network address, the phone cannot be reached, or it refuses.
  Future<JoinedPairing> join(PairingOffer offer) async {
    final address = offer.address;
    if (address == null) {
      throw const PairingException('no address in the QR code');
    }
    final i = address.lastIndexOf(':');
    final host = i < 0 ? '' : address.substring(0, i);
    final port = i < 0 ? null : int.tryParse(address.substring(i + 1));
    if (port == null || port < 1 || port > 65535) {
      throw const PairingException('bad address');
    }
    if (!isPrivateAddress(host, allowLoopback: allowLoopback)) {
      // Never connect anywhere but a home network.
      throw const PairingException('not a home network address');
    }
    final myKey = await identity.publicKey();
    final proof = await pairingProof(
      secret: offer.secret,
      offererKey: offer.publicKey,
      joinerKey: myKey,
    );
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final reply = await _post(client, host, port, '/pair/hello', {
        'name': name,
        'key': base64Encode(myKey),
        'proof': base64Encode(proof),
      });
      if (reply.$1 != 200) {
        throw PairingException(
          reply.$1 == 409 || reply.$1 == 403
              ? 'the other phone refused (the code may have been used or expired)'
              : 'the other phone did not accept',
        );
      }
      final code = await confirmationCode(
        offererKey: offer.publicKey,
        joinerKey: myKey,
        secret: offer.secret,
      );
      return JoinedPairing._(
        client,
        host,
        port,
        code,
        PairedPhone(offer.name, offer.publicKey),
      );
    } catch (e) {
      client.close(force: true);
      if (e is PairingException) rethrow;
      throw const PairingException('could not reach the other phone');
    }
  }
}

class PairingException implements Exception {
  const PairingException(this.reason);
  final String reason;
  @override
  String toString() => 'PairingException($reason)';
}

/// A joined offer waiting for the owner to compare the codes.
class JoinedPairing {
  JoinedPairing._(this._client, this._host, this._port, this.code, this.phone);
  final HttpClient _client;
  final String _host;
  final int _port;

  /// The 6 digits to compare with the other phone's screen.
  final String code;

  /// The other phone (name and key from its QR code).
  final PairedPhone phone;

  /// Sends this owner's answer. Returns the other phone only when both owners said the codes
  /// match; otherwise null and nothing should be saved.
  Future<PairedPhone?> confirm(bool match) async {
    try {
      final reply = await _post(_client, _host, _port, '/pair/confirm', {
        'ok': match,
      }, wait: const Duration(minutes: 3));
      if (reply.$1 != 200) return null;
      return match && reply.$2['ok'] == true ? phone : null;
    } catch (_) {
      return null;
    } finally {
      _client.close(force: true);
    }
  }

  void cancel() => _client.close(force: true);
}

Future<(int, Map<String, Object?>)> _post(
  HttpClient client,
  String host,
  int port,
  String path,
  Map<String, Object?> body, {
  Duration wait = const Duration(seconds: 15),
}) async {
  final req = await client.post(host, port, path);
  req.headers.contentType = ContentType.json;
  req.write(jsonEncode(body));
  final res = await req.close().timeout(wait);
  final text = await utf8.decodeStream(res).timeout(wait);
  Map<String, Object?> json = {};
  try {
    final j = jsonDecode(text);
    if (j is Map<String, Object?>) json = j;
  } catch (_) {}
  return (res.statusCode, json);
}

List<int> _randomBytes(int n) {
  final r = Random.secure();
  return List<int>.generate(n, (_) => r.nextInt(256));
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}
