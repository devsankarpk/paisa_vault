import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/transfers/transfer_reminder.dart';
import 'package:paisa_vault/features/transfers/transfer_repository.dart';
import 'package:paisa_vault/services/notifier.dart';
import 'package:paisa_vault/testing/fakes.dart';

class _Rec implements AlertNotifier {
  final scheduled = <int, ({String title, String body, DateTime at})>{};
  final cancelled = <int>[];
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {}
  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async => scheduled[id] = (title: title, body: body, at: at);
  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    scheduled.remove(id);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('nextMonthEnd', () {
    test('is the last day of this month at 18:00', () {
      expect(
        nextMonthEnd(DateTime(2026, 11, 3, 9)),
        DateTime(2026, 11, 30, 18),
      );
      expect(
        nextMonthEnd(DateTime(2026, 12, 31, 17, 59)),
        DateTime(2026, 12, 31, 18),
      );
    });
    test('moves to next month once this one has passed', () {
      expect(
        nextMonthEnd(DateTime(2026, 11, 30, 18)),
        DateTime(2026, 12, 31, 18),
      );
      expect(
        nextMonthEnd(DateTime(2026, 12, 31, 20)),
        DateTime(2027, 1, 31, 18),
      );
    });
    test('handles February, including a leap year', () {
      expect(nextMonthEnd(DateTime(2027, 2, 10)), DateTime(2027, 2, 28, 18));
      expect(nextMonthEnd(DateTime(2028, 2, 10)), DateTime(2028, 2, 29, 18));
    });
  });

  group('service', () {
    late Directory dir;
    late AppDatabase db;
    late FakeClock clock;
    late _Rec notifier;
    late TransferReminderService service;
    late int a1;
    late int a2;
    var n = 0;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('pv_tr_rem');
      db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
      clock = FakeClock(DateTime(2026, 11, 21, 12));
      notifier = _Rec();
      service = TransferReminderService(
        TransferRepository(db, clock),
        clock,
        notifier,
      );
      final tx = TransactionRepository(db, clock);
      a1 = (await tx.accountFor('HDFC', '1111', AccountKind.savings))!;
      a2 = (await tx.accountFor('SBI', '2222', AccountKind.savings))!;
      n = 0;
    });
    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });

    Future<void> pair(int rs, DateTime at) async {
      for (final (d, acc) in [(Direction.debit, a1), (Direction.credit, a2)]) {
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: Value(acc),
                amountPaise: rs * 100,
                direction: d,
                fingerprint: 'f${n++}',
                occurredAt: at,
                createdAt: at,
              ),
            );
      }
    }

    test('nothing waiting means nothing is scheduled', () async {
      expect(await service.reschedule(), 0);
      expect(notifier.scheduled, isEmpty);
    });

    test(
      'schedules one reminder with the count, no amounts, at month end',
      () async {
        final at = DateTime(2026, 11, 20, 10);
        await pair(5000, at);
        await pair(1234, at.add(const Duration(days: 1)));
        expect(await service.reschedule(), 2);
        final s = notifier.scheduled[TransferReminderService.notificationId]!;
        expect(
          s.body,
          'You have 2 possible self transfers this month. Please review.',
        );
        expect(s.at, DateTime(2026, 11, 30, 18));
        expect(s.body, isNot(contains('5,000')));
        expect(s.body, isNot(contains('1234')));
      },
    );

    test('one transfer reads in the singular', () async {
      await pair(5000, DateTime(2026, 11, 20, 10));
      await service.reschedule();
      expect(
        notifier.scheduled.values.single.body,
        'You have 1 possible self transfer this month. Please review.',
      );
    });

    test(
      'planning again replaces it, and answering everything removes it',
      () async {
        await pair(5000, DateTime(2026, 11, 20, 10));
        await service.reschedule();
        await service.reschedule();
        expect(notifier.scheduled, hasLength(1));
        final repo = TransferRepository(db, clock);
        await repo.answer((await repo.pending()).single.id, yes: true);
        expect(await service.reschedule(), 0);
        expect(notifier.scheduled, isEmpty);
      },
    );

    test('cancel removes it (Erase everything)', () async {
      await pair(5000, DateTime(2026, 11, 20, 10));
      await service.reschedule();
      await service.cancel();
      expect(notifier.scheduled, isEmpty);
    });
  });
}
