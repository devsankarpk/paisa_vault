import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/features/cards/bill_reminders.dart';
import 'package:paisa_vault/features/cards/card_repository.dart';
import 'package:paisa_vault/services/notifier.dart';
import 'package:paisa_vault/testing/fakes.dart';

class _Sched {
  _Sched(this.id, this.title, this.body, this.at);
  final int id;
  final String title;
  final String body;
  final DateTime at;
}

class _Rec implements AlertNotifier {
  final scheduled = <int, _Sched>{};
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
  }) async => scheduled[id] = _Sched(id, title, body, at);
  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    scheduled.remove(id);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('planReminders', () {
    test('5 and 1 days before the next due date, at 9 in the morning', () {
      final plan = planReminders(
        dueDay: 25,
        reminderDays: [5, 1],
        now: DateTime(2026, 11, 29, 10),
      );
      // Nov 25 has passed; the next dues are Dec 25, Jan 25 and Feb 25.
      expect(plan.first.at, DateTime(2026, 12, 20, 9));
      expect(plan[1].at, DateTime(2026, 12, 24, 9));
      expect(plan.map((p) => p.due).toSet(), {
        DateTime(2026, 12, 25),
        DateTime(2027, 1, 25),
        DateTime(2027, 2, 25),
      });
      expect(plan, hasLength(6));
    });

    test(
      'a reminder time that has passed is skipped, the due date still counts',
      () {
        final plan = planReminders(
          dueDay: 30,
          reminderDays: [5, 1],
          now: DateTime(2026, 11, 27, 10),
        );
        // Nov 25 (5 days before) is past; Nov 29 (1 day before) is still ahead.
        expect(plan.first.at, DateTime(2026, 11, 29, 9));
        expect(plan.first.due, DateTime(2026, 11, 30));
      },
    );

    test(
      'due today: the 0-day reminder fires at 9 only if 9 has not passed',
      () {
        expect(
          planReminders(
            dueDay: 29,
            reminderDays: [0],
            now: DateTime(2026, 11, 29, 8),
          ).first.at,
          DateTime(2026, 11, 29, 9),
        );
        expect(
          planReminders(
            dueDay: 29,
            reminderDays: [0],
            now: DateTime(2026, 11, 29, 10),
          ).first.due,
          DateTime(2026, 12, 29),
        );
      },
    );

    test('day 31 falls on the last day of a short month', () {
      expect(dueDateIn(DateTime(2027, 2), 31), DateTime(2027, 2, 28));
      expect(dueDateIn(DateTime(2028, 2), 31), DateTime(2028, 2, 29));
      expect(dueDateIn(DateTime(2026, 11), 31), DateTime(2026, 11, 30));
    });

    test('no reminder days means nothing is planned', () {
      expect(
        planReminders(dueDay: 10, reminderDays: [], now: DateTime(2026, 11, 1)),
        isEmpty,
      );
    });
  });

  group('BillReminderService', () {
    late Directory dir;
    late AppDatabase db;
    late CardRepository cards;
    late _Rec notifier;
    late BillReminderService service;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('pv_billrem');
      db = AppDatabase(openEncrypted(File('${dir.path}/m.db'), randomKey()));
      final clock = FakeClock(DateTime(2026, 11, 29, 10));
      cards = CardRepository(db, clock);
      notifier = _Rec();
      service = BillReminderService(db, clock, notifier);
    });
    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });

    Future<int> credit(String last4, {int due = 25, List<int>? days}) async {
      final added = await cards.add(
        bankCode: 'HDFC',
        type: CardType.credit,
        network: CardNetwork.visa,
        last4: last4,
      );
      await cards.saveBill(
        added.id!,
        statementDay: 5,
        dueDay: due,
        reminderDays: days ?? [5, 1],
      );
      return added.id!;
    }

    test(
      'schedules reminders for credit cards with bill settings only',
      () async {
        await credit('6464');
        await cards.add(
          bankCode: 'HDFC',
          type: CardType.debit,
          network: CardNetwork.visa,
          last4: '1111',
        );
        final withoutBill = await cards.add(
          bankCode: 'SBI',
          type: CardType.credit,
          network: CardNetwork.visa,
          last4: '2222',
        );
        expect(withoutBill.result, CardResult.ok);
        expect(await service.reschedule(), 6);
        expect(notifier.scheduled, hasLength(6));
      },
    );

    test(
      'text names the bank, never the card digits, and says how many days',
      () async {
        await credit('6464');
        await service.reschedule();
        final bodies = notifier.scheduled.values.map((s) => s.body).toList();
        expect(bodies.any((b) => b.contains('in 5 days')), isTrue);
        expect(bodies.any((b) => b.contains('in 1 day.')), isTrue);
        for (final s in notifier.scheduled.values) {
          expect(s.body, contains('HDFC Bank'));
          expect(s.body.contains('6464'), isFalse);
          expect(s.title, 'Credit card bill due');
        }
      },
    );

    test(
      'planning again replaces the old plan, and a removed card is cancelled',
      () async {
        final id = await credit('6464');
        await service.reschedule();
        expect(notifier.scheduled, hasLength(6));
        await service.reschedule();
        expect(notifier.scheduled, hasLength(6)); // replaced, not doubled
        await cards.remove(id);
        expect(await service.reschedule(), 0);
        expect(notifier.scheduled, isEmpty);
      },
    );

    test(
      'cancelAll removes every scheduled reminder (Erase everything)',
      () async {
        await credit('6464');
        await service.reschedule();
        expect(notifier.scheduled, isNotEmpty);
        await service.cancelAll();
        expect(notifier.scheduled, isEmpty);
      },
    );

    test('changing the reminder days changes what is scheduled', () async {
      final id = await credit('6464');
      await service.reschedule();
      await cards.saveBill(id, statementDay: 5, dueDay: 25, reminderDays: [0]);
      expect(await service.reschedule(), 3);
      expect(
        notifier.scheduled.values.every((s) => s.body.contains('due today')),
        isTrue,
      );
    });
  });
}
