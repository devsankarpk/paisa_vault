import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show DataClass, Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/backup/backup_service.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_export.dart';
import 'package:paisa_vault/features/reports/report_repository.dart';
import 'package:paisa_vault/features/budgets/budget_repository.dart';
import 'package:paisa_vault/features/dashboard/month_summary.dart';
import 'package:paisa_vault/features/diagnostics/diagnostics_report.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/search/transaction_filter.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/vault/hidden_guard.dart';
import 'package:paisa_vault/features/vault/hide_service.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// The automated privacy test from the Phase 2 plan: over a generated dataset, a hidden
/// transaction is absent from every list, total, chart, budget, search result, backup export
/// and diagnostics report. (Household sync does not exist yet; it will read the same main.db
/// tables, so it inherits this property. Add its payload here when Phase 4 builds it.)
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late VaultSession vault;
  late HideService hide;
  late TransactionRepository repo;
  final clock = FakeClock(DateTime(2026, 11, 28, 10));
  const cats = ['Food', 'Shopping', 'Bills', 'Travel'];
  const hiddenCount = 12;
  const visibleCount = 48;

  // Unique, searchable canaries: merchant, note, reference and message text.
  String canary(int i) => 'ZQCANARY$i';

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_privacy');
    db = AppDatabase(openEncrypted(File('${dir.path}/main.db'), randomKey()));
    final secrets = MemorySecretStore();
    final pin = PinService(secrets, clock, iterations: 1000);
    await pin.setPin('2468');
    vault = VaultSession(
      file: File('${dir.path}/vault.db'),
      keys: VaultKeyService(secrets, iterations: 1000),
      pin: pin,
      biometrics: FakeBiometrics(),
      clock: clock,
    );
    final guard = HiddenGuard(db, secrets, clock);
    hide = HideService(db, vault, clock, guard);
    repo = TransactionRepository(db, clock, hiddenGuard: guard);
  });
  tearDown(() async {
    await vault.lock();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('hidden transactions appear nowhere outside the vault', () async {
    final r = Random(7);
    final hiddenIds = <int>[];
    var visibleSpend = 0;
    for (var i = 0; i < visibleCount + hiddenCount; i++) {
      final isHidden = i < hiddenCount;
      // Hidden ones get a distinctive amount (₹10,001 and up) no visible one can share.
      final paise = isHidden
          ? (10001 + i) * 100
          : (r.nextInt(9000) + 10) * 100 + 7;
      final cat = cats[r.nextInt(cats.length)];
      final raw = await db
          .into(db.rawMessages)
          .insert(
            RawMessagesCompanion.insert(
              sender: 'VM-HDFCBK',
              body: isHidden ? 'spent at ${canary(i)}' : 'spent at shop$i',
              receivedAt: DateTime(2026, 11, 10),
              contentHash: 'hash$i',
              createdAt: DateTime(2026, 11, 10),
            ),
          );
      final id = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              amountPaise: paise,
              direction: Direction.debit,
              merchant: Value(isHidden ? canary(i) : 'Shop $i'),
              note: Value(isHidden ? 'note ${canary(i)}' : null),
              reference: Value(isHidden ? 'REF${canary(i)}' : null),
              categoryName: Value(cat),
              // Everything is marked shared, hidden ones included: hiding must still keep them
              // out of anything sent to the household.
              shared: const Value(true),
              rawMessageId: Value(raw),
              fingerprint: 'fp$i',
              occurredAt: DateTime(2026, 11, 1 + r.nextInt(27)),
              createdAt: DateTime(2026, 11, 10),
            ),
          );
      if (isHidden) {
        hiddenIds.add(id);
      } else {
        visibleSpend += paise;
      }
    }
    for (final c in cats) {
      await BudgetRepository(db, clock).save(c, 100000000);
    }

    // The household phone was already told about every shared transaction.
    final sync = HouseholdSync(db, clock);
    final told = await sync.pending(1);
    expect(told.items, hasLength(visibleCount + hiddenCount));
    await sync.markSent(1, told);

    await vault.openWithPin('2468');
    for (final id in hiddenIds) {
      expect(await hide.hide(id), isTrue);
    }
    expect(await hide.list(), hasLength(hiddenCount));
    await vault.lock();

    // Household sync: nothing hidden is offered, and the phone is only told those ids are gone.
    final offer = await sync.pending(1);
    expect(offer.items, isEmpty);
    expect(offer.gone.map((g) => g.id), unorderedEquals(hiddenIds));
    // and a phone never told before gets only the visible ones, with no hidden word in them
    final fresh = await sync.pending(2);
    expect(fresh.items, hasLength(visibleCount));
    expect(
      fresh.items.map((i) => i.toJson().toString()).join().contains('ZQCANARY'),
      isFalse,
    );

    // Lists
    final all = await repo.watchAll().first;
    expect(all, hasLength(visibleCount));
    // Totals and charts
    final month = summariseMonth(all, DateTime(2026, 11));
    expect(month.spendPaise, visibleSpend);
    // Reports: totals, categories, merchants and cards carry no hidden money or name.
    final spendReport = await ReportRepository(db)
        .build(ReportRange.month(DateTime(2026, 11)));
    expect(spendReport.spendPaise, visibleSpend);
    final reportText = [
      for (final m in spendReport.topMerchants) m.name,
      for (final c in spendReport.byCategory) c.name,
      for (final c in spendReport.byCard) c.label,
    ].join('|');
    expect(reportText.contains('ZQCANARY'), isFalse);
    // The CSV and PDF exports carry no hidden money or name either.
    final csv = await ReportRepository(db)
        .csv(ReportRange.month(DateTime(2026, 11)));
    expect(csv.contains('ZQCANARY'), isFalse);
    expect(
      csv.split('\r\n').where((l) => l.isNotEmpty),
      hasLength(visibleCount + 1),
    );
    final pdf = await reportPdf(
      spendReport,
      generatedAt: DateTime(2026, 12),
      compress: false,
    );
    expect(String.fromCharCodes(pdf).contains('ZQCANARY'), isFalse);
    // Budgets
    final budgets = await BudgetRepository(db, clock).statuses();
    expect(budgets.fold<int>(0, (s, b) => s + b.spentPaise), visibleSpend);
    // Search: by text, by exact amount, by category, and everything combined
    for (var i = 0; i < hiddenCount; i++) {
      expect(await repo.search(TransactionFilter(text: canary(i))), isEmpty);
      expect(
        await repo.search(TransactionFilter(amountPaise: (10001 + i) * 100)),
        isEmpty,
      );
    }
    for (final c in cats) {
      final found = await repo.search(TransactionFilter(category: c));
      expect(
        found.every((t) => !(t.merchant ?? '').contains('ZQCANARY')),
        isTrue,
      );
    }

    // Every table of main.db, as text: no canary anywhere (including saved SMS text).
    Future<String> dump(AppDatabase d) async {
      final b = StringBuffer();
      for (final t in d.allTables) {
        for (final row in await d.select(t).get()) {
          b.writeln(jsonEncode((row as DataClass).toJson()));
        }
      }
      return b.toString();
    }

    final mainDump = await dump(db);
    expect(mainDump.contains('ZQCANARY'), isFalse);
    for (var i = 0; i < hiddenCount; i++) {
      expect(mainDump.contains('${(10001 + i) * 100}'), isFalse);
    }

    // Backup export: restore it into a fresh database and dump that too.
    final service = BackupService(db, iterations: 1000);
    final file = await service.create('long enough passphrase');
    final copy = AppDatabase(
      openEncrypted(File('${dir.path}/copy.db'), randomKey()),
    );
    await BackupService(
      copy,
      iterations: 1000,
    ).restore(file, 'long enough passphrase');
    final restored = await dump(copy);
    expect(restored.contains('ZQCANARY'), isFalse);
    expect(
      utf8.decode(file, allowMalformed: true).contains('ZQCANARY'),
      isFalse,
    );
    await copy.close();

    // Diagnostics report (the file a user may share).
    final report = await buildDiagnostics(db, dir, clock.now());
    expect(report.toText().contains('ZQCANARY'), isFalse);

    // And the vault does hold them all.
    await vault.openWithPin('2468');
    final inVault = await hide.list();
    expect(inVault.map((h) => h.merchant).toSet(), {
      for (var i = 0; i < hiddenCount; i++) canary(i),
    });
  });
}
