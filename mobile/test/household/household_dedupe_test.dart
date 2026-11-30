import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/household/household_sync.dart';
import 'package:paisa_vault/features/vault/hidden_guard.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// A joint account: the same bank SMS reaches both phones. The partner's copy must show once.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory dir;
  late AppDatabase db;
  late FakeClock clock;
  late HiddenGuard guard;
  late HouseholdSync sync;
  final day = DateTime(2026, 11, 20, 10);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pv_dedupe');
    db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
    clock = FakeClock(DateTime(2026, 12, 1, 10));
    guard = HiddenGuard(db, MemorySecretStore(), clock);
    sync = HouseholdSync(db, clock, guard: guard);
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<int> own({
    int paise = 43700,
    String? bank = 'HDFC',
    String? last4 = '1234',
    String? reference = 'UPI123456',
    Direction dir = Direction.debit,
    DateTime? at,
    String fp = 'own-fp',
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          amountPaise: paise,
          direction: dir,
          bankCode: Value(bank),
          last4: Value(last4),
          reference: Value(reference),
          fingerprint: fp,
          occurredAt: at ?? day,
          createdAt: day,
        ),
      );

  Map<String, Object?> theirs(
    int id, {
    int paise = 43700,
    String? bank = 'HDFC',
    String? last4 = '1234',
    String? reference = 'UPI123456',
    String dir = 'debit',
    DateTime? at,
    String fp = 'their-fp',
  }) => {
    'id': id,
    'v': 'v$id',
    'f': {
      'amount': paise,
      'dir': dir,
      'at': (at ?? day).toUtc().millisecondsSinceEpoch,
      'fp': fp,
      'bank': ?bank,
      'last4': ?last4,
      'ref': ?reference,
      'merchant': 'Shop',
    },
  };

  Future<int?> dupOf(int remoteId) async => (await (db.select(
    db.householdTransactions,
  )..where((t) => t.remoteId.equals(remoteId))).getSingle()).duplicateOfId;

  Future<void> receive(Map<String, Object?> item) =>
      sync.apply(1, items: [item], gone: []).then((_) {});

  test(
    'the same payment on both phones is marked as the owner\'s own',
    () async {
      final mine = await own();
      await receive(theirs(7));
      expect(await dupOf(7), mine);
    },
  );

  test('near misses are not merged', () async {
    await own();
    var n = 100;
    for (final item in [
      theirs(n++, paise: 43701), // amount differs by one paisa
      theirs(n++, reference: 'UPI123457'),
      theirs(n++, bank: 'SBI'),
      theirs(n++, last4: '9999'),
      theirs(n++, dir: 'credit'),
      theirs(n++, at: day.add(const Duration(hours: 37))),
      theirs(n++, reference: null), // no reference: never merged
      theirs(n++, bank: null),
      theirs(n++, last4: null),
    ]) {
      await receive(item);
    }
    final rows = await db.select(db.householdTransactions).get();
    expect(rows, hasLength(9));
    expect(rows.every((r) => r.duplicateOfId == null), isTrue);
  });

  test(
    'without a reference on this phone\'s side nothing is merged either',
    () async {
      await own(reference: null);
      await receive(theirs(7));
      expect(await dupOf(7), isNull);
    },
  );

  test(
    'two payments of the same amount with different references stay two',
    () async {
      await own(reference: 'AAA111');
      await own(reference: 'BBB222', fp: 'own-fp-2');
      await receive(theirs(1, reference: 'AAA111'));
      await receive(theirs(2, reference: 'CCC333'));
      expect(await dupOf(1), isNotNull);
      expect(await dupOf(2), isNull);
    },
  );

  test('a copy a day apart in the same payment still matches', () async {
    final mine = await own(at: day);
    await receive(theirs(7, at: day.add(const Duration(hours: 20))));
    expect(await dupOf(7), mine);
  });

  test('when this phone\'s own copy arrives later, the received one becomes a duplicate', () async {
    await receive(theirs(7));
    expect(await dupOf(7), isNull);
    final mine = await own();
    await sync.rematch();
    expect(await dupOf(7), mine);
  });

  test(
    'when the own copy goes away, the partner\'s copy shows again',
    () async {
      final mine = await own();
      await receive(theirs(7));
      expect(await dupOf(7), mine);
      await (db.delete(db.transactions)..where((t) => t.id.equals(mine))).go();
      await sync.rematch();
      expect(await dupOf(7), isNull);
    },
  );

  test('the earliest own copy is the one it points to', () async {
    final a = await own(fp: 'a');
    await own(fp: 'b');
    await receive(theirs(7));
    expect(await dupOf(7), a);
  });

  group('hidden payments', () {
    test('the partner\'s copy of a payment the owner hid is not shown, and shows again after unhide', () async {
      // The owner hid their copy: its fingerprint is remembered, the transaction is gone.
      await guard.remember(fingerprint: 'their-fp');
      await receive(theirs(7, fp: 'their-fp'));
      expect(await dupOf(7), HouseholdSync.hiddenMatch);

      await guard.forget(fingerprint: 'their-fp');
      await sync.rematch();
      expect(await dupOf(7), isNull);
    });

    test('a payment with no reference is not matched to a hidden one by fingerprint', () async {
      await guard.remember(fingerprint: 'their-fp');
      await receive(theirs(7, fp: 'their-fp', reference: null));
      expect(await dupOf(7), isNull);
    });

    test('an unrelated payment is shown', () async {
      await guard.remember(fingerprint: 'someone-else');
      await receive(theirs(7, fp: 'their-fp'));
      expect(await dupOf(7), isNull);
    });
  });
}
