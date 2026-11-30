import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/backup/backup_service.dart';
import 'package:paisa_vault/features/reports/encrypted_export.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  final nov = ReportRange.month(DateTime(2026, 11, 14));
  // Few rounds: the real number is deliberately slow.
  EncryptedExport exporter() => EncryptedExport(iterations: 1000);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_export');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    var n = 0;
    Future<void> add(
      int rs,
      Direction d,
      DateTime at,
      String merchant,
      String category, {
      bool own = false,
    }) => db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            amountPaise: rs * 100,
            direction: d,
            merchant: Value(merchant),
            categoryName: Value(category),
            selfTransfer: Value(own),
            fingerprint: 'f${n++}',
            occurredAt: at,
            createdAt: at,
          ),
        );
    await add(
      1000,
      Direction.credit,
      DateTime(2026, 11, 1),
      'Employer Pvt',
      'Income',
    );
    await add(
      437,
      Direction.debit,
      DateTime(2026, 11, 5),
      'Zorbaz Cafe',
      'Food',
    );
    await add(
      900,
      Direction.debit,
      DateTime(2026, 11, 6),
      'Own move',
      'Other',
      own: true,
    );
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<(Report, String)> parts() async {
    final repo = ReportRepository(db);
    return (await repo.build(nov), await repo.csv(nov));
  }

  test(
    'round trip: the report, the CSV and the notes come back exactly',
    () async {
      final (report, csv) = await parts();
      final file = await exporter().create(
        report: report,
        csv: csv,
        generatedAt: DateTime(2026, 12, 1, 9),
        passphrase: 'correct horse',
        unconfirmed: 2,
      );
      final back = await exporter().open(file, 'correct horse');
      expect(jsonEncode(back.report.toJson()), jsonEncode(report.toJson()));
      expect(back.csv, csv);
      expect(back.generatedAt, DateTime(2026, 12, 1, 9));
      expect(back.unconfirmed, 2);
      expect(back.report.spendPaise, 43700);
      expect(back.report.excludedTransfers, 1);
      expect(back.report.topMerchants.single.name, 'Zorbaz Cafe');
    },
  );

  test('the file is not readable without the passphrase', () async {
    final (report, csv) = await parts();
    final file = await exporter().create(
      report: report,
      csv: csv,
      generatedAt: DateTime(2026, 12, 1),
      passphrase: 'correct horse',
    );
    final text = latin1.decode(file);
    for (final secret in ['Zorbaz', 'Employer', '437.00', 'Income', 'Food']) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
  });

  test('wrong passphrase, damaged file and other files are refused', () async {
    final (report, csv) = await parts();
    final file = await exporter().create(
      report: report,
      csv: csv,
      generatedAt: DateTime(2026, 12, 1),
      passphrase: 'correct horse',
    );
    Future<ExportProblem> problem(List<int> bytes, String pass) async {
      try {
        await exporter().open(Uint8List.fromList(bytes), pass);
      } on ExportException catch (e) {
        return e.problem;
      }
      fail('should have been refused');
    }

    expect(
      await problem(file, 'wrong passphrase'),
      ExportProblem.wrongPassphrase,
    );
    final damaged = file.toList()..[file.length ~/ 2] ^= 0xFF;
    expect(
      await problem(damaged, 'correct horse'),
      ExportProblem.wrongPassphrase,
    );
    expect(await problem([1, 2, 3], 'x'), ExportProblem.notAnExport);
    expect(
      await problem(
        utf8.encode('hello, not an export file at all, long enough'),
        'x',
      ),
      ExportProblem.notAnExport,
    );
  });

  test('a backup is not an export and an export is not a backup', () async {
    final backup = await BackupService(
      db,
      iterations: 1000,
    ).create('correct horse');
    expect(
      () => exporter().open(backup, 'correct horse'),
      throwsA(
        isA<ExportException>().having(
          (e) => e.problem,
          'problem',
          ExportProblem.notAnExport,
        ),
      ),
    );
    final (report, csv) = await parts();
    final export = await exporter().create(
      report: report,
      csv: csv,
      generatedAt: DateTime(2026, 12, 1),
      passphrase: 'correct horse',
    );
    expect(
      () =>
          BackupService(db, iterations: 1000).restore(export, 'correct horse'),
      throwsA(
        isA<BackupException>().having(
          (e) => e.problem,
          'problem',
          BackupProblem.notABackup,
        ),
      ),
    );
  });

  test(
    'two exports of the same data differ, and a short passphrase is refused',
    () async {
      final (report, csv) = await parts();
      Future<Uint8List> make(String p) => exporter().create(
        report: report,
        csv: csv,
        generatedAt: DateTime(2026, 12, 1),
        passphrase: p,
      );
      expect(await make('correct horse'), isNot(await make('correct horse')));
      expect(() => make('short'), throwsArgumentError);
    },
  );
}
