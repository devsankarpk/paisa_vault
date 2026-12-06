import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../transactions/providers.dart' show modelLocatorProvider;
import 'free_space.dart';
import 'model_diagnostics.dart';
import 'model_downloader.dart';
import 'model_manifest.dart';

enum ModelPhase {
  checking,
  notInstalled,
  downloading,
  verifying,
  ready,
  failed,
}

class ModelStatus {
  const ModelStatus(this.phase, {this.done = 0, this.total = 0, this.failure});
  final ModelPhase phase;
  final int done;
  final int total;
  final DownloadFailure? failure;

  double get fraction => total == 0 ? 0 : (done / total).clamp(0, 1).toDouble();
}

final modelDownloaderProvider = Provider<ModelDownloader>(
  (_) => ModelDownloader(freeSpace: platformFreeSpace),
);

/// The model the app wants. A provider so tests can give it a download address.
final modelManifestProvider = Provider<ModelManifest>((_) => qwen3Manifest);

/// What the app knows about the on-device model: missing, downloading, or installed.
class ModelStatusNotifier extends Notifier<ModelStatus> {
  ModelManifest get manifest => ref.read(modelManifestProvider);
  bool _running = false;

  @override
  ModelStatus build() {
    unawaited(refresh());
    return const ModelStatus(ModelPhase.checking);
  }

  /// Looks for the file again (also after the user deletes it).
  Future<void> refresh() async {
    if (_running) return;
    String? path;
    try {
      path = await ref.read(modelLocatorProvider).find(manifest);
    } catch (_) {
      path = null;
    }
    if (_running) return;
    state = ModelStatus(
      path == null ? ModelPhase.notInstalled : ModelPhase.ready,
    );
  }

  /// Removes the installed model (the user chose to free the space).
  Future<void> delete() async {
    if (_running) return;
    await ref.read(modelDownloaderProvider).deleteInstalled(manifest);
    await refresh();
  }

  /// Starts or resumes the download. Safe to call twice.
  Future<void> download() async {
    if (_running) return;
    _running = true;
    final diag = ModelDiagnostics();
    final downloader = ref.read(modelDownloaderProvider);
    final total = manifest.sizeBytes ?? 0;
    state = ModelStatus(
      ModelPhase.downloading,
      done: await downloader.partialBytes(manifest),
      total: total,
    );
    try {
      unawaited(diag.note('download_start'));
      await downloader.download(
        manifest,
        onProgress: (done, t) {
          state = ModelStatus(
            done >= t ? ModelPhase.verifying : ModelPhase.downloading,
            done: done,
            total: t,
          );
        },
      );
      unawaited(diag.note('download_ok'));
      _running = false;
      state = const ModelStatus(ModelPhase.ready);
    } on DownloadException catch (e) {
      _running = false;
      unawaited(diag.note('download_failed reason=${e.reason.name}'));
      state = e.reason == DownloadFailure.cancelled
          ? const ModelStatus(ModelPhase.notInstalled)
          : ModelStatus(ModelPhase.failed, failure: e.reason);
    } catch (e) {
      _running = false;
      unawaited(diag.note('download_failed error=${e.runtimeType}'));
      state = const ModelStatus(
        ModelPhase.failed,
        failure: DownloadFailure.network,
      );
    }
  }

  void cancel() => ref.read(modelDownloaderProvider).cancel();
}

final modelStatusProvider = NotifierProvider<ModelStatusNotifier, ModelStatus>(
  ModelStatusNotifier.new,
);
