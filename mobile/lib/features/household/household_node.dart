import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;

import '../../core/db/app_database.dart';
import 'discovery.dart';
import 'household_identity.dart';
import 'pairing_service.dart' show isPrivateAddress;
import 'peer_repository.dart';
import 'secure_channel.dart';

/// Answers a request from a paired phone. [peer] is the paired phone that is asking.
typedef PeerHandler = Future<Map<String, Object?>> Function(
  HouseholdPeer peer,
  Map<String, Object?> request,
);

class LinkException implements Exception {
  const LinkException(this.reason);
  final String reason;
  @override
  String toString() => 'LinkException($reason)';
}

class _ServerSession {
  _ServerSession(this.peer, this.session, this.lastUsed);
  final HouseholdPeer peer;
  final SecureSession session;
  DateTime lastUsed;
  Future<void> queue = Future.value();
}

/// This phone's household server and client.
///
/// The server listens only on the home-network address, answers only paired phones that prove
/// who they are with a signed, fresh key exchange, and refuses connections that do not come from
/// a home network address. Messages after the opening are sealed with the session keys, so
/// nothing readable crosses the Wi-Fi.
class HouseholdNode {
  HouseholdNode({
    required this.identity,
    required this.peers,
    required this.discovery,
    required this.handler,
    this.allowLoopback = false,
    this.maxSessions = 4,
    this.idleLimit = const Duration(minutes: 2),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final HouseholdIdentity identity;
  final PeerRepository peers;
  final PeerDiscovery discovery;
  final PeerHandler handler;
  final bool allowLoopback;
  final int maxSessions;
  final Duration idleLimit;
  final DateTime Function() _now;

  /// Largest request or reply accepted.
  static const maxMessage = 8 * 1024 * 1024;

  /// Largest body accepted when opening a session (a hello is about 250 bytes).
  static const maxOpenBody = 4096;

  HttpServer? _server;
  final _sessions = <String, _ServerSession>{};
  int _nextId = 0;

  int? get port => _server?.port;
  String? address;

  /// Starts listening on [homeAddress] and announces this phone. Throws when the address is
  /// not a home network address.
  Future<void> start(String homeAddress) async {
    if (!isPrivateAddress(homeAddress, allowLoopback: allowLoopback)) {
      throw ArgumentError('not a home network address');
    }
    await stop();
    final server = await HttpServer.bind(InternetAddress(homeAddress), 0);
    _server = server;
    address = homeAddress;
    server.listen(_handle, onError: (_) {});
    try {
      await discovery.advertise(
        port: server.port,
        tag: await peerTag(await identity.publicKey()),
      );
    } catch (_) {
      // Discovery can fail on some networks; the address can still be typed in.
    }
  }

  Future<void> stop() async {
    _sessions.clear();
    await discovery.stopAdvertising();
    await _server?.close(force: true);
    _server = null;
  }

  // ------------------------------------------------------------------ server

  Future<void> _handle(HttpRequest r) async {
    try {
      final remote = r.connectionInfo?.remoteAddress.address ?? '';
      if (!isPrivateAddress(remote, allowLoopback: allowLoopback)) {
        return await _reply(r.response, 403);
      }
      if (r.method != 'POST') return await _reply(r.response, 405);
      if (r.uri.path != '/session/open' && r.uri.path != '/session/msg') {
        return await _reply(r.response, 404);
      }
      // Opening a session comes before any check of who is calling, so it stays tiny.
      final body = await _readBody(
        r,
        r.uri.path == '/session/open' ? maxOpenBody : maxMessage * 2,
      );
      if (body == null) return await _reply(r.response, 400);
      switch (r.uri.path) {
        case '/session/open':
          return await _open(r, body);
        case '/session/msg':
          return await _message(r, body);
        default:
          return await _reply(r.response, 404);
      }
    } catch (e) {
      try {
        // Only the kind of error goes back, never its text, so no data can leak.
        // A system error's short code and the first words of its text (crypto errors only).
        final code = e is PlatformException
            ? ' ${e.code} ${(e.message ?? '').split('\n').first}'
            : '';
        await _reply(r.response, 500, {'why': '${e.runtimeType}$code'});
      } catch (_) {}
    }
  }

  Future<Map<String, Object?>?> _readBody(HttpRequest r, int limit) async {
    if (r.contentLength > limit) return null;
    final bytes = BytesBuilder();
    await for (final chunk in r) {
      bytes.add(chunk);
      if (bytes.length > limit) return null;
    }
    try {
      final j = jsonDecode(utf8.decode(bytes.takeBytes()));
      return j is Map<String, Object?> ? j : null;
    } catch (_) {
      return null;
    }
  }

  void _prune() {
    final cutoff = _now().subtract(idleLimit);
    _sessions.removeWhere((_, s) => s.lastUsed.isBefore(cutoff));
  }

  Future<void> _open(HttpRequest r, Map<String, Object?> body) async {
    _prune();
    if (_sessions.length >= maxSessions) return _reply(r.response, 429);
    final Hello theirs;
    try {
      theirs = Hello.fromJson((body['hello']! as Map).cast<String, Object?>());
    } catch (_) {
      return _reply(r.response, 400);
    }
    // Only a phone that was paired and not removed.
    final peer = await peers.activeByKey(theirs.identityKey);
    if (peer == null) return _reply(r.response, 403);
    try {
      final pending = await SecureSession.start(identity, theirs.identityKey);
      final session = await pending.complete(theirs);
      final id = '${_nextId++}-${_now().microsecondsSinceEpoch}';
      _sessions[id] = _ServerSession(peer, session, _now());
      await _reply(r.response, 200, {
        'sid': id,
        'hello': pending.hello.toJson(),
      });
    } on ChannelException {
      await _reply(r.response, 403);
    }
  }

  Future<void> _message(HttpRequest r, Map<String, Object?> body) async {
    _prune();
    final s = _sessions[body['sid']];
    if (s == null) return _reply(r.response, 401);
    // A phone removed after the session opened is cut off at once.
    if (await peers.activeByKey(base64Decode(s.peer.publicKey)) == null) {
      _sessions.remove(body['sid']);
      return _reply(r.response, 403);
    }
    final Uint8List sealed;
    try {
      sealed = base64Decode(body['data']! as String);
    } catch (_) {
      return _reply(r.response, 400);
    }
    // One message at a time per session, so the counters stay in order.
    final turn = Completer<void>();
    final before = s.queue;
    s.queue = turn.future;
    try {
      await before;
      final List<int> plain;
      try {
        plain = await s.session.open(sealed);
      } on ChannelException {
        return await _reply(r.response, 400);
      }
      s.lastUsed = _now();
      Map<String, Object?> request;
      try {
        request = (jsonDecode(utf8.decode(plain)) as Map)
            .cast<String, Object?>();
      } catch (_) {
        return await _reply(r.response, 400);
      }
      final answer = request['type'] == 'ping'
          ? <String, Object?>{'type': 'pong'}
          : await handler(s.peer, request);
      final out = await s.session.seal(utf8.encode(jsonEncode(answer)));
      await _reply(r.response, 200, {'data': base64Encode(out)});
    } finally {
      turn.complete();
    }
  }

  // ------------------------------------------------------------------ client

  /// Opens a session with a paired phone. The phone is found by name on the network, or at
  /// [address] when given. Throws [LinkException] when it cannot be found, is not the paired
  /// phone, or refuses.
  Future<PeerLink> connect(
    HouseholdPeer peer, {
    String? address,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final key = base64Decode(peer.publicKey);
    final where = address ?? await discovery.find(await peerTag(key));
    if (where == null) {
      throw const LinkException('phone not found on this Wi-Fi');
    }
    final i = where.lastIndexOf(':');
    final host = i < 0 ? '' : where.substring(0, i);
    final port = i < 0 ? null : int.tryParse(where.substring(i + 1));
    if (port == null || port < 1 || port > 65535) {
      throw const LinkException('bad address');
    }
    if (!isPrivateAddress(host, allowLoopback: allowLoopback)) {
      // Never connect anywhere but a home network.
      throw const LinkException('not a home network address');
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final pending = await SecureSession.start(identity, key);
      final reply = await _post(client, host, port, '/session/open', {
        'hello': pending.hello.toJson(),
      }, timeout);
      if (reply.$1 != 200) {
        throw LinkException(
          reply.$1 == 403
              ? 'the other phone does not know this phone (pair again)'
              : 'the other phone refused (${reply.$1}${_why(reply.$2)})',
        );
      }
      final session = await pending.complete(
        Hello.fromJson((reply.$2['hello']! as Map).cast<String, Object?>()),
      );
      return PeerLink._(
        client,
        host,
        port,
        reply.$2['sid']! as String,
        session,
        timeout,
      );
    } on ChannelException {
      client.close(force: true);
      throw const LinkException('the phone found is not the paired phone');
    } on LinkException {
      client.close(force: true);
      rethrow;
    } catch (e) {
      client.close(force: true);
      // The kind of failure and the system error number only: never an address or any text.
      final os = e is SocketException ? e.osError?.errorCode : null;
      throw LinkException(
        'could not reach the other phone (${e.runtimeType}${os == null ? '' : ' $os'})',
      );
    }
  }
}

/// An open, sealed connection to the paired phone.
class PeerLink {
  PeerLink._(
    this._client,
    this._host,
    this._port,
    this._sid,
    this._session,
    this._timeout,
  );
  final HttpClient _client;
  final String _host;
  final int _port;
  final String _sid;
  final SecureSession _session;
  final Duration _timeout;
  Future<void> _queue = Future.value();

  /// Sends one request and returns the answer. Requests go one at a time.
  Future<Map<String, Object?>> request(Map<String, Object?> message) {
    final turn = Completer<void>();
    final before = _queue;
    _queue = turn.future;
    return () async {
      try {
        await before;
        final sealed = await _session.seal(utf8.encode(jsonEncode(message)));
        final reply = await _post(_client, _host, _port, '/session/msg', {
          'sid': _sid,
          'data': base64Encode(sealed),
        }, _timeout);
        if (reply.$1 != 200) {
          throw LinkException('refused (${reply.$1}${_why(reply.$2)})');
        }
        final plain = await _session.open(
          base64Decode(reply.$2['data']! as String),
        );
        return (jsonDecode(utf8.decode(plain)) as Map).cast<String, Object?>();
      } on ChannelException {
        throw const LinkException('reply was not authentic');
      } on LinkException {
        rethrow;
      } catch (_) {
        // The other phone went away, the Wi-Fi dropped or it stopped answering.
        throw const LinkException('lost contact with the other phone');
      } finally {
        turn.complete();
      }
    }();
  }

  /// Round trip to the other phone, to show the link works.
  Future<Duration> ping() async {
    final watch = Stopwatch()..start();
    final r = await request({'type': 'ping'});
    if (r['type'] != 'pong') throw const LinkException('unexpected answer');
    return watch.elapsed;
  }

  void close() => _client.close(force: true);
}

String _why(Map<String, Object?> body) {
  final w = body['why'];
  return w is String ? ' ${w.length <= 160 ? w : w.substring(0, 160)}' : '';
}

Future<(int, Map<String, Object?>)> _post(
  HttpClient client,
  String host,
  int port,
  String path,
  Map<String, Object?> body,
  Duration timeout,
) async {
  final req = await client.post(host, port, path);
  req.headers.contentType = ContentType.json;
  req.write(jsonEncode(body));
  final res = await req.close().timeout(timeout);
  final text = await utf8.decodeStream(res).timeout(timeout);
  var json = <String, Object?>{};
  try {
    final j = jsonDecode(text);
    if (j is Map<String, Object?>) json = j;
  } catch (_) {}
  return (res.statusCode, json);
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
