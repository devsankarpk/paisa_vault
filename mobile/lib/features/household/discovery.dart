import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:nsd/nsd.dart' as nsd;

import 'pairing_service.dart';

/// A short, non-secret label for a phone, made from its identity key, so a phone can be told
/// apart on the network without revealing a name. 11 characters.
Future<String> peerTag(List<int> identityKey) async {
  final h = await Sha256().hash(identityKey);
  return base64UrlEncode(h.bytes.sublist(0, 8)).replaceAll('=', '');
}

/// Finding the paired phone on the home network. Behind an interface so tests can fake it.
abstract class PeerDiscovery {
  /// Announces this phone's server so the paired phone can find it.
  Future<void> advertise({required int port, required String tag});
  Future<void> stopAdvertising();

  /// "ip:port" of the phone with [tag], or null when it is not found in [timeout].
  Future<String?> find(
    String tag, {
    Duration timeout = const Duration(seconds: 8),
  });
}

/// mDNS (Bonjour) through the phone's own service. Only home-network addresses are returned.
class NsdDiscovery implements PeerDiscovery {
  static const serviceType = '_paisavault._tcp';
  nsd.Registration? _registration;

  @override
  Future<void> advertise({required int port, required String tag}) async {
    await stopAdvertising();
    _registration = await nsd.register(
      nsd.Service(
        name: 'pv-$tag',
        type: serviceType,
        port: port,
        txt: {'tag': Uint8List.fromList(utf8.encode(tag))},
      ),
    );
  }

  @override
  Future<void> stopAdvertising() async {
    final r = _registration;
    _registration = null;
    if (r != null) {
      try {
        await nsd.unregister(r);
      } catch (_) {}
    }
  }

  @override
  Future<String?> find(
    String tag, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final done = Completer<String?>();
    nsd.Discovery? discovery;
    try {
      discovery = await nsd.startDiscovery(serviceType, autoResolve: true);
      discovery.addServiceListener((service, status) {
        if (status != nsd.ServiceStatus.found || done.isCompleted) return;
        final raw = service.txt?['tag'];
        if (raw == null || utf8.decode(raw, allowMalformed: true) != tag) {
          return;
        }
        final port = service.port;
        if (port == null) return;
        for (final a in service.addresses ?? const <InternetAddress>[]) {
          if (isPrivateAddress(a.address)) {
            done.complete('${a.address}:$port');
            return;
          }
        }
      });
      return await done.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      if (discovery != null) {
        try {
          await nsd.stopDiscovery(discovery);
        } catch (_) {}
      }
    }
  }
}
