import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'model_manifest.dart';

/// Why a download did not finish. Short codes only; nothing here can hold message text.
enum DownloadFailure {
  /// The manifest has no URL or fingerprint yet.
  notAvailable,

  /// The link is not HTTPS, or points to a host the app does not trust.
  badAddress,

  /// Not enough free space for the file.
  noSpace,

  /// No connection, or the connection dropped.
  network,

  /// The server answered with an error.
  server,

  /// The file arrived but its size or SHA-256 did not match. It was deleted.
  corrupt,

  /// The user stopped it.
  cancelled,
}

class DownloadException implements Exception {
  DownloadException(this.reason);
  final DownloadFailure reason;
  @override
  String toString() => 'DownloadException(${reason.name})';
}

/// Free bytes on the phone's storage, or null when it cannot be read.
typedef FreeSpace = Future<int?> Function();

/// Hosts the model may be fetched from. A GitHub release link redirects to GitHub's file host
/// (`*.githubusercontent.com`), so that is listed too. Anything else is refused, also after a
/// redirect.
bool isTrustedModelHost(String host) {
  final h = host.toLowerCase();
  return h == 'github.com' ||
      h == 'githubusercontent.com' ||
      h.endsWith('.githubusercontent.com');
}

/// Downloads the model once, when the user asks. It is the only code that talks to a public
/// address (see ADR 0005). It sends no identifiers, no cookies and no message data.
///
/// The file is written to `<name>.part`, resumed if a part file exists, checked for size and
/// SHA-256, and only then renamed to its final name, so the model loader never sees a half file.
class ModelDownloader {
  ModelDownloader({
    Future<Directory> Function()? base,
    this.freeSpace,
    this.allowLoopback = false,
    HttpClient Function()? clientFactory,
  }) : _base = base ?? getApplicationSupportDirectory,
       _clientFactory = clientFactory ?? HttpClient.new;

  final Future<Directory> Function() _base;
  final FreeSpace? freeSpace;

  /// Tests only: allows http://127.0.0.1 so a local server can stand in for the host.
  final bool allowLoopback;
  final HttpClient Function() _clientFactory;

  HttpClient? _client;
  bool _cancelled = false;

  /// Room needed on top of the file for the phone to keep working.
  static const spareBytes = 150 * 1024 * 1024;

  bool _allowed(Uri u) {
    if (allowLoopback && u.host == '127.0.0.1') return true;
    return u.scheme == 'https' && isTrustedModelHost(u.host);
  }

  /// Stops the transfer. The part file is kept so the next attempt can resume.
  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  Future<File> _file(ModelManifest m, {bool part = false}) async {
    final dir = Directory(p.join((await _base()).path, 'models'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, part ? '${m.fileName}.part' : m.fileName));
  }

  /// Bytes already downloaded in a part file (0 when none).
  Future<int> partialBytes(ModelManifest m) async {
    final f = await _file(m, part: true);
    return await f.exists() ? await f.length() : 0;
  }

  /// Deletes the installed model and any part file.
  Future<void> deleteInstalled(ModelManifest m) async {
    final f = await _file(m);
    if (await f.exists()) await f.delete();
    await discardPartial(m);
  }

  /// Deletes a part file the user does not want any more.
  Future<void> discardPartial(ModelManifest m) async {
    final f = await _file(m, part: true);
    if (await f.exists()) await f.delete();
  }

  /// Downloads and checks the model, reporting (bytesDone, bytesTotal). Returns the final file.
  /// Throws [DownloadException].
  Future<File> download(
    ModelManifest m, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (!m.canDownload) throw DownloadException(DownloadFailure.notAvailable);
    final url = Uri.parse(m.downloadUrl!);
    if (!_allowed(url)) throw DownloadException(DownloadFailure.badAddress);
    final total = m.sizeBytes!;
    _cancelled = false;

    final part = await _file(m, part: true);
    var have = await part.exists() ? await part.length() : 0;
    // A part file larger than the real file can never be right: start again.
    if (have > total) {
      await part.delete();
      have = 0;
    }
    final free = await freeSpace?.call();
    if (free != null && free < (total - have) + spareBytes) {
      throw DownloadException(DownloadFailure.noSpace);
    }

    final client = _clientFactory()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'PaisaVault'
      ..autoUncompress = false;
    _client = client;
    IOSink? sink;
    try {
      if (have < total) {
        sink = await _fetch(client, url, part, have, total, onProgress);
        await sink?.flush();
        await sink?.close();
        sink = null;
      }
      onProgress?.call(total, total);
      return await _finish(m, part);
    } on DownloadException {
      await sink?.close();
      rethrow;
    } on SocketException {
      await sink?.close();
      throw DownloadException(
        _cancelled ? DownloadFailure.cancelled : DownloadFailure.network,
      );
    } on HttpException {
      await sink?.close();
      throw DownloadException(
        _cancelled ? DownloadFailure.cancelled : DownloadFailure.network,
      );
    } on TimeoutException {
      await sink?.close();
      throw DownloadException(DownloadFailure.network);
    } finally {
      client.close(force: true);
      _client = null;
    }
  }

  /// Follows up to 5 redirects by hand, so every hop is checked against the host list.
  Future<IOSink?> _fetch(
    HttpClient client,
    Uri first,
    File part,
    int have,
    int total,
    void Function(int, int)? onProgress,
  ) async {
    var url = first;
    for (var hop = 0; hop < 6; hop++) {
      final req = await client.getUrl(url);
      req.followRedirects = false;
      if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final res = await req.close();
      if (res.isRedirect) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (loc == null) throw DownloadException(DownloadFailure.server);
        url = url.resolve(loc);
        if (!_allowed(url)) throw DownloadException(DownloadFailure.badAddress);
        continue;
      }
      if (res.statusCode != 200 && res.statusCode != 206) {
        await res.drain<void>();
        throw DownloadException(DownloadFailure.server);
      }
      // A server that ignores Range sends the whole file with 200: start the part file again.
      var mode = FileMode.append;
      var done = have;
      if (res.statusCode == 200) {
        mode = FileMode.write;
        done = 0;
      }
      final sink = part.openWrite(mode: mode);
      try {
        await for (final chunk in res) {
          if (_cancelled) throw DownloadException(DownloadFailure.cancelled);
          sink.add(chunk);
          done += chunk.length;
          onProgress?.call(done > total ? total : done, total);
        }
      } catch (_) {
        await sink.close();
        rethrow;
      }
      return sink;
    }
    throw DownloadException(DownloadFailure.server);
  }

  Future<File> _finish(ModelManifest m, File part) async {
    final size = await part.length();
    if (size != m.sizeBytes) {
      await part.delete();
      throw DownloadException(DownloadFailure.corrupt);
    }
    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != m.sha256!.toLowerCase()) {
      await part.delete();
      throw DownloadException(DownloadFailure.corrupt);
    }
    final target = await _file(m);
    if (await target.exists()) await target.delete();
    return part.rename(target.path);
  }
}
