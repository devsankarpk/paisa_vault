import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/sealed_file.dart';
import 'report.dart';

enum ExportProblem { wrongPassphrase, notAnExport, tooNew }

class ExportException implements Exception {
  const ExportException(this.problem);
  final ExportProblem problem;
  @override
  String toString() => 'ExportException(${problem.name})';
}

/// What an opened encrypted export holds.
class OpenedExport {
  const OpenedExport({
    required this.report,
    required this.csv,
    required this.generatedAt,
    required this.unconfirmed,
  });
  final Report report;

  /// Every transaction in the range, as the CSV export writes them.
  final String csv;
  final DateTime generatedAt;
  final int unconfirmed;
}

/// An encrypted copy of a report and its transactions, locked with a passphrase, for sending to
/// someone or keeping safe. It uses the same locking as the backup file (key from the passphrase
/// only, AES-256-GCM, PBKDF2), but its own file type, so a backup cannot be opened as an export.
/// It holds only what a report holds: nothing from the private vault, no message text.
///
/// Layout: "PVEX" | format 1 byte | iterations 4 bytes | salt 16 | nonce 12 | cipher | mac 16.
class EncryptedExport {
  EncryptedExport({this.iterations = SealedFile.defaultIterations});
  final int iterations;

  static const minPassphraseLength = 8;
  static const _magic = [0x50, 0x56, 0x45, 0x58]; // PVEX
  static const fileExtension = 'pvexport';

  SealedFile get _sealed => SealedFile(_magic, iterations: iterations);

  Future<Uint8List> create({
    required Report report,
    required String csv,
    required DateTime generatedAt,
    required String passphrase,
    int unconfirmed = 0,
  }) {
    if (passphrase.length < minPassphraseLength) {
      throw ArgumentError('passphrase too short');
    }
    final json = jsonEncode({
      'kind': 'paisa-vault-export',
      'generatedAt': generatedAt.toIso8601String(),
      'unconfirmed': unconfirmed,
      'report': report.toJson(),
      'csv': csv,
    });
    return _sealed.seal(GZipCodec().encode(utf8.encode(json)), passphrase);
  }

  Future<OpenedExport> open(Uint8List file, String passphrase) async {
    final List<int> plain;
    try {
      plain = await _sealed.open(file, passphrase);
    } on SealedFileException catch (e) {
      throw ExportException(switch (e.problem) {
        SealedProblem.wrongPassphrase => ExportProblem.wrongPassphrase,
        SealedProblem.notThisKind => ExportProblem.notAnExport,
        SealedProblem.tooNew => ExportProblem.tooNew,
      });
    }
    try {
      final j = jsonDecode(
        utf8.decode(GZipCodec().decode(plain)),
      ) as Map<String, Object?>;
      if (j['kind'] != 'paisa-vault-export') {
        throw const FormatException();
      }
      return OpenedExport(
        report: Report.fromJson((j['report']! as Map).cast<String, Object?>()),
        csv: j['csv']! as String,
        generatedAt: DateTime.parse(j['generatedAt']! as String),
        unconfirmed: j['unconfirmed']! as int,
      );
    } catch (_) {
      throw const ExportException(ExportProblem.notAnExport);
    }
  }
}
