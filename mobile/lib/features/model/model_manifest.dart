/// Describes the on-device model the app expects. Kept in code (not a downloaded file) so a
/// build always knows exactly which model, licence and prompt it was tested with.
class ModelManifest {
  const ModelManifest({
    required this.id,
    required this.fileName,
    required this.licence,
    required this.source,
    this.sha256,
    this.downloadUrl,
    this.sizeBytes,
  });

  /// Stored on each transaction (model_id).
  final String id;

  /// File name inside the app's model folder.
  final String fileName;
  final String licence;
  final String source;

  /// Expected SHA-256 of the file, once the exact release is pinned (ADR 0001 open check).
  final String? sha256;

  /// Where the app downloads the file from (HTTPS only), or null until the file is hosted.
  final String? downloadUrl;

  /// Exact size of the file in bytes.
  final int? sizeBytes;

  /// True when the app knows where to get the file and how to check it. Without all three the
  /// download is not offered, so an unchecked file is never accepted.
  bool get canDownload =>
      downloadUrl != null && sha256 != null && sizeBytes != null;
}

/// Working model from ADR 0001 (status: proposed).
const qwen3Manifest = ModelManifest(
  id: 'qwen3-1.7b-q4',
  fileName: 'qwen3-1.7b-q4.gguf',
  licence: 'Apache-2.0',
  source: 'Qwen3 1.7B, GGUF int4',
  // The tested file (models/qwen3-1.7b-q4.gguf), hosted as a GitHub release asset (ADR 0005).
  // Never replace the file under this tag: publish a new tag and change these three values.
  sha256: '3d0b790534fe4b79525fc3692950408dca41171676ed7e21db57af5c65ef6ab6',
  sizeBytes: 1359279776,
  downloadUrl: 'https://github.com/devsankarpk/paisa_vault/releases/download/model-qwen3-1.7b-q4-v1/qwen3-1.7b-q4.gguf',
);
