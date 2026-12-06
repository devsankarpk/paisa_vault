import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/features/model/model_downloader.dart';
import 'package:paisa_vault/features/model/model_manifest.dart';

// Invented bytes standing in for the model file.
Uint8List makeData(int n) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 7 + 3) % 251));

class _Server {
  _Server(this.server);
  final HttpServer server;
  final ranges = <String?>[];
  int requests = 0;
  Uint8List data = Uint8List(0);

  /// Behaviour switches.
  bool honourRange = true;
  int status = 200;
  String? redirectTo;
  bool slow = false;

  static Future<_Server> start() async {
    final s = _Server(await HttpServer.bind('127.0.0.1', 0));
    s.server.listen(s._handle);
    return s;
  }

  Uri get url => Uri.parse('http://127.0.0.1:${server.port}/model.gguf');

  Future<void> _handle(HttpRequest req) async {
    requests++;
    ranges.add(req.headers.value(HttpHeaders.rangeHeader));
    final res = req.response;
    try {
      if (redirectTo != null) {
        res.statusCode = HttpStatus.found;
        res.headers.set(HttpHeaders.locationHeader, redirectTo!);
        await res.close();
        return;
      }
      if (status != 200) {
        res.statusCode = status;
        await res.close();
        return;
      }
      var start = 0;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (honourRange && range != null) {
        start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        res.statusCode = HttpStatus.partialContent;
      }
      final body = data.sublist(start);
      if (slow) {
        for (var i = 0; i < body.length; i += 100) {
          res.add(body.sublist(i, (i + 100).clamp(0, body.length)));
          await res.flush();
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      } else {
        res.add(body);
      }
      await res.close();
    } catch (_) {}
  }

  Future<void> stop() => server.close(force: true);
}

void main() {
  late Directory dir;
  late _Server srv;
  late Uint8List data;

  ModelManifest manifest({String? sha, int? size, Uri? url}) => ModelManifest(
    id: 'test',
    fileName: 'test.gguf',
    licence: 'x',
    source: 'x',
    sha256: sha ?? sha256.convert(data).toString(),
    sizeBytes: size ?? data.length,
    downloadUrl: (url ?? srv.url).toString(),
  );

  ModelDownloader downloader({FreeSpace? free, bool loopback = true}) =>
      ModelDownloader(
        base: () async => dir,
        freeSpace: free,
        allowLoopback: loopback,
      );

  File finalFile() => File('${dir.path}/models/test.gguf');
  File partFile() => File('${dir.path}/models/test.gguf.part');

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_dl');
    data = makeData(5000);
    srv = await _Server.start();
    srv.data = data;
  });
  tearDown(() async {
    await srv.stop();
    dir.deleteSync(recursive: true);
  });

  test('downloads the file, checks it and leaves no part file', () async {
    final progress = <int>[];
    final f = await downloader().download(
      manifest(),
      onProgress: (d, t) => progress.add(d),
    );
    expect(f.path, finalFile().path);
    expect(await f.readAsBytes(), data);
    expect(partFile().existsSync(), false);
    expect(progress.last, data.length);
  });

  test('resumes from a part file with a Range request', () async {
    Directory('${dir.path}/models').createSync(recursive: true);
    partFile().writeAsBytesSync(data.sublist(0, 2000));
    expect(await downloader().partialBytes(manifest()), 2000);
    await downloader().download(manifest());
    expect(srv.ranges.first, 'bytes=2000-');
    expect(await finalFile().readAsBytes(), data);
  });

  test('a server that ignores Range still gives a correct file', () async {
    srv.honourRange = false;
    Directory('${dir.path}/models').createSync(recursive: true);
    partFile().writeAsBytesSync(data.sublist(0, 2000));
    await downloader().download(manifest());
    expect(await finalFile().readAsBytes(), data);
  });

  test('a finished part file is checked without another request', () async {
    Directory('${dir.path}/models').createSync(recursive: true);
    partFile().writeAsBytesSync(data);
    await downloader().download(manifest());
    expect(srv.requests, 0);
    expect(await finalFile().readAsBytes(), data);
  });

  test('a wrong fingerprint is deleted and reported as corrupt', () async {
    final bad = sha256.convert(utf8.encode('other')).toString();
    await expectLater(
      downloader().download(manifest(sha: bad)),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.corrupt,
        ),
      ),
    );
    expect(partFile().existsSync(), false);
    expect(finalFile().existsSync(), false);
  });

  test('a wrong size is deleted and reported as corrupt', () async {
    srv.data = data.sublist(0, 4000);
    await expectLater(
      downloader().download(manifest()),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.corrupt,
        ),
      ),
    );
    expect(finalFile().existsSync(), false);
  });

  test('a server error is reported and nothing is installed', () async {
    srv.status = 404;
    await expectLater(
      downloader().download(manifest()),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.server,
        ),
      ),
    );
    expect(finalFile().existsSync(), false);
  });

  test('cancel stops the transfer and keeps the part file', () async {
    srv.data = makeData(200000);
    final m = manifest(
      sha: sha256.convert(srv.data).toString(),
      size: srv.data.length,
    );
    srv.slow = true;
    final d = downloader();
    await expectLater(
      d.download(
        m,
        onProgress: (done, total) {
          if (done > 1000) d.cancel();
        },
      ),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.cancelled,
        ),
      ),
    );
    expect(partFile().existsSync(), true);
    expect(finalFile().existsSync(), false);
  });

  test('not enough space stops before any request', () async {
    await expectLater(
      downloader(free: () async => 1000).download(manifest()),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.noSpace,
        ),
      ),
    );
    expect(srv.requests, 0);
  });

  test('space the phone cannot report does not block the download', () async {
    await downloader(free: () async => null).download(manifest());
    expect(finalFile().existsSync(), true);
  });

  test('a manifest with no address or fingerprint is not offered', () async {
    const m = ModelManifest(
      id: 'a',
      fileName: 'a.gguf',
      licence: 'x',
      source: 'x',
    );
    expect(m.canDownload, false);
    expect(qwen3Manifest.sha256, isNotNull);
    expect(qwen3Manifest.sizeBytes, 1359279776);
    await expectLater(
      downloader().download(m),
      throwsA(
        isA<DownloadException>().having(
          (e) => e.reason,
          'reason',
          DownloadFailure.notAvailable,
        ),
      ),
    );
  });

  group('addresses', () {
    Matcher bad() => throwsA(
      isA<DownloadException>().having(
        (e) => e.reason,
        'reason',
        DownloadFailure.badAddress,
      ),
    );

    test('plain http and other hosts are refused', () async {
      for (final u in [
        'http://github.com/o/r/releases/download/t/m.gguf',
        'https://example.com/m.gguf',
        'https://github.com.evil.com/m.gguf',
        'https://evilgithub.com/m.gguf',
        'https://githubusercontent.com.evil.com/m.gguf',
        'ftp://github.com/m.gguf',
        'https://huggingface.co/m.gguf',
      ]) {
        await expectLater(
          downloader().download(manifest(url: Uri.parse(u))),
          bad(),
          reason: u,
        );
      }
      expect(srv.requests, 0);
    });

    test('loopback is refused unless a test allows it', () async {
      await expectLater(
        downloader(loopback: false).download(manifest()),
        bad(),
      );
      expect(srv.requests, 0);
    });

    test('a redirect to another host is refused', () async {
      srv.redirectTo = 'https://example.com/m.gguf';
      await expectLater(downloader().download(manifest()), bad());
      expect(finalFile().existsSync(), false);
    });

    test('trusted hosts', () {
      expect(isTrustedModelHost('github.com'), true);
      expect(isTrustedModelHost('objects.githubusercontent.com'), true);
      expect(isTrustedModelHost('release-assets.githubusercontent.com'), true);
      expect(isTrustedModelHost('githubusercontent.com.attacker.net'), false);
      expect(isTrustedModelHost('notgithub.com'), false);
      expect(isTrustedModelHost('example.com'), false);
    });
  });
}
