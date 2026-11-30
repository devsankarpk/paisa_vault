import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/dashboard/month_summary.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/features/search/transaction_filter.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/pipeline/extraction_pipeline.dart';
import 'package:paisa_vault/features/vault/hide_service.dart';
import 'package:paisa_vault/features/vault/hidden_guard.dart';
import 'package:paisa_vault/features/vault/vault_key_service.dart';
import 'package:paisa_vault/features/vault/vault_session.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late VaultSession vault;
  late HideService hide;
  late TransactionRepository repo;
  late HiddenGuard guard;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pv_hide');
    db = AppDatabase(openEncrypted(File('${dir.path}/main.db'), randomKey()));
    final secrets = MemorySecretStore();
    final clock = FakeClock(DateTime(2026, 11, 28, 10));
    final pin = PinService(secrets, clock, iterations: 1000);
    await pin.setPin('2468');
    vault = VaultSession(
      file: File('${dir.path}/vault.db'),
      keys: VaultKeyService(secrets, iterations: 1000),
      pin: pin,
      biometrics: FakeBiometrics(),
      clock: clock,
    );
    guard = HiddenGuard(db, secrets, clock);
    hide = HideService(db, vault, clock, guard);
    repo = TransactionRepository(db, clock, hiddenGuard: guard);
  });
  tearDown(() async {
    await vault.lock();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<int> add(
    String merchant,
    int paise, {
    int? raw,
    String fp = '',
  }) async {
    return db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            amountPaise: paise,
            direction: Direction.debit,
            merchant: Value(merchant),
            categoryName: const Value('Shopping'),
            bankCode: const Value('HDFC'),
            last4: const Value('6464'),
            rawMessageId: Value(raw),
            fingerprint: fp.isEmpty ? 'fp-$merchant' : fp,
            occurredAt: DateTime(2026, 11, 20),
            createdAt: DateTime(2026, 11, 20),
          ),
        );
  }

  test(
    'hiding a transaction removes self transfer suggestions that name it',
    () async {
      final a = await add('Own A', 5000);
      final b = await add('Own B', 5000);
      await db
          .into(db.selfTransferReviews)
          .insert(
            SelfTransferReviewsCompanion.insert(
              transactionId: a,
              pairedTransactionId: Value(b),
              reason: TransferReason.ownAccounts,
              createdAt: DateTime(2026, 11, 20),
            ),
          );
      await vault.openWithPin('2468');
      await hide.hide(a);
      expect(await db.select(db.selfTransferReviews).get(), isEmpty);
    },
  );

  test('a locked vault refuses to hide anything', () async {
    final id = await add('Secret Shop', 50000);
    expect(() => hide.hide(id), throwsStateError);
    expect(await db.select(db.transactions).get(), hasLength(1));
  });

  test(
    'hidden transaction is in no list, search, total or message text',
    () async {
      final raw = await db
          .into(db.rawMessages)
          .insert(
            RawMessagesCompanion.insert(
              sender: 'VM-HDFCBK',
              body: 'invented text for Secret Shop 500',
              receivedAt: DateTime(2026, 11, 20),
              contentHash: 'h1',
              createdAt: DateTime(2026, 11, 20),
            ),
          );
      final keep = await add('Visible Shop', 20000);
      final secret = await add('Secret Shop', 50000, raw: raw);
      await vault.openWithPin('2468');
      expect(await hide.hide(secret), isTrue);
      await vault.lock();

      final all = await repo.watchAll().first;
      expect(all.map((t) => t.id), [keep]);
      expect(
        await repo.search(const TransactionFilter(text: 'Secret')),
        isEmpty,
      );
      expect(
        await repo.search(const TransactionFilter(amountPaise: 50000)),
        isEmpty,
      );
      final month = summariseMonth(all, DateTime(2026, 11));
      expect(month.spendPaise, 20000);
      // The saved SMS text no longer holds the merchant, but its hash is kept.
      final m = await db.select(db.rawMessages).getSingle();
      expect(m.body, isEmpty);
      expect(m.contentHash, 'h1');
    },
  );

  ExtractedTransaction extracted({String? reference}) => ExtractedTransaction(
    amountPaise: 50000,
    direction: Direction.debit,
    bank: 'HDFC',
    accountKind: AccountKind.debitCard,
    last4: '6464',
    channel: 'UPI',
    merchant: 'Secret Shop',
    category: 'Shopping',
    reference: reference,
    date: DateTime(2026, 11, 20),
    status: TransactionStatus.confirmed,
    confirmReason: null,
    modelId: 'm',
    promptVersion: 'p',
  );

  Future<int> raw(String hash) => db
      .into(db.rawMessages)
      .insert(
        RawMessagesCompanion.insert(
          sender: 'VM-HDFCBK',
          body: 'invented text',
          receivedAt: DateTime(2026, 11, 25),
          contentHash: hash,
          createdAt: DateTime(2026, 11, 25),
        ),
      );

  Future<void> hideOne({String? reference, String smsHash = 'h-orig'}) async {
    final r = await raw(smsHash);
    final id = await repo.insertExtracted(
      extracted(reference: reference),
      rawMessageId: r,
      receivedAt: DateTime(2026, 11, 20),
    );
    await vault.openWithPin('2468');
    await hide.hide(id!);
    await vault.lock();
  }

  test(
    'the same SMS arriving again stays hidden with the vault locked',
    () async {
      await hideOne();
      final r2 = await raw('h-orig'); // same text hash, a day later
      final id = await repo.insertExtracted(
        extracted(),
        rawMessageId: r2,
        receivedAt: DateTime(2026, 11, 26),
      );
      expect(id, isNull);
      expect(await db.select(db.transactions).get(), isEmpty);
      expect((await db.select(db.hiddenQueue).get()), hasLength(1));
      final saved = await (db.select(
        db.rawMessages,
      )..where((m) => m.id.equals(r2))).getSingle();
      expect(saved.body, isEmpty);
      // The queue holds ciphertext, not the merchant.
      expect(
        (await db.select(db.hiddenQueue).getSingle()).payload,
        isNot(contains('Secret')),
      );
      // Next unlock stores it in the vault and empties the queue.
      await vault.openWithPin('2468');
      final listed = await hide.list();
      expect(listed, hasLength(2));
      expect(listed.every((h) => h.merchant == 'Secret Shop'), isTrue);
      expect(await db.select(db.hiddenQueue).get(), isEmpty);
    },
  );

  test('a repeat with the same bank reference stays hidden even if the text differs', () async {
    await hideOne(reference: 'REF123');
    final r2 = await raw('different-text');
    final id = await repo.insertExtracted(
      extracted(reference: 'REF123'),
      rawMessageId: r2,
      receivedAt: DateTime(2026, 11, 20),
    );
    expect(id, isNull);
    expect(await db.select(db.hiddenQueue).get(), hasLength(1));
  });

  test(
    'a different payment with the same amount and no reference is not hidden',
    () async {
      await hideOne();
      final r2 = await raw('other-text');
      final id = await repo.insertExtracted(
        extracted(),
        rawMessageId: r2,
        receivedAt: DateTime(2026, 11, 26),
      );
      expect(id, isNotNull);
      expect(await db.select(db.hiddenQueue).get(), isEmpty);
    },
  );

  test('after unhide, the same SMS is an ordinary transaction again', () async {
    await hideOne();
    await vault.openWithPin('2468');
    final h = (await hide.list()).single;
    await hide.unhide(h.id);
    await vault.lock();
    final r2 = await raw('h-orig');
    await db.delete(db.transactions).go();
    final id = await repo.insertExtracted(
      extracted(),
      rawMessageId: r2,
      receivedAt: DateTime(2026, 11, 26),
    );
    expect(id, isNotNull);
    expect(await db.select(db.hiddenQueue).get(), isEmpty);
  });

  test('main.db keeps hashes only: no fingerprint, text or merchant', () async {
    await hideOne(reference: 'REF9');
    final hashes = await db.select(db.hiddenHash).get();
    expect(hashes, isNotEmpty);
    for (final h in hashes) {
      expect(h.hash, isNot(contains('REF9')));
      expect(h.hash, isNot('h-orig'));
    }
  });
}
