import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

enum SealedProblem { wrongPassphrase, notThisKind, tooNew }

class SealedFileException implements Exception {
  const SealedFileException(this.problem);
  final SealedProblem problem;
  @override
  String toString() => 'SealedFileException(${problem.name})';
}

/// A file locked with a passphrase, used for backups and encrypted exports. The key comes from
/// the passphrase alone (PBKDF2-HMAC-SHA256), never from this phone's keys, so the file opens on
/// any phone. AES-256-GCM, with the 4 byte [magic] bound in as associated data, so a file of one
/// kind cannot be opened as another.
///
/// Layout: magic 4 | format 1 | iterations 4 | salt 16 | nonce 12 | cipher | mac 16.
class SealedFile {
  SealedFile(this.magic, {this.iterations = defaultIterations, this.format = 1})
    : assert(magic.length == 4);

  final List<int> magic;
  final int iterations;
  final int format;

  /// Slow on purpose, so guessing a passphrase is expensive. Tests pass a small number.
  static const defaultIterations = 600000;
  static const _headerLength = 4 + 1 + 4 + 16 + 12;

  static final _aes = AesGcm.with256bits();

  static Future<SecretKey> _key(
    String passphrase,
    List<int> salt,
    int rounds,
  ) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: rounds,
    bits: 256,
  ).deriveKeyFromPassword(password: passphrase, nonce: salt);

  Future<Uint8List> seal(List<int> plain, String passphrase) async {
    final random = Random.secure();
    List<int> bytes(int n) => List.generate(n, (_) => random.nextInt(256));
    final salt = bytes(16);
    final nonce = bytes(12);
    final box = await _aes.encrypt(
      plain,
      secretKey: await _key(passphrase, salt, iterations),
      nonce: nonce,
      aad: magic,
    );
    return (BytesBuilder()
          ..add(magic)
          ..addByte(format)
          ..add((ByteData(4)..setUint32(0, iterations)).buffer.asUint8List())
          ..add(salt)
          ..add(nonce)
          ..add(box.cipherText)
          ..add(box.mac.bytes))
        .toBytes();
  }

  Future<List<int>> open(Uint8List file, String passphrase) async {
    if (file.length < _headerLength + 16) {
      throw const SealedFileException(SealedProblem.notThisKind);
    }
    for (var i = 0; i < magic.length; i++) {
      if (file[i] != magic[i]) {
        throw const SealedFileException(SealedProblem.notThisKind);
      }
    }
    if (file[4] > format) {
      throw const SealedFileException(SealedProblem.tooNew);
    }
    final rounds = ByteData.sublistView(file, 5, 9).getUint32(0);
    try {
      return await _aes.decrypt(
        SecretBox(
          file.sublist(37, file.length - 16),
          nonce: file.sublist(25, 37),
          mac: Mac(file.sublist(file.length - 16)),
        ),
        secretKey: await _key(passphrase, file.sublist(9, 25), rounds),
        aad: magic,
      );
    } on SecretBoxAuthenticationError {
      throw const SealedFileException(SealedProblem.wrongPassphrase);
    }
  }
}
