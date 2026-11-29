import 'package:drift/drift.dart';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import '../../services/notifier.dart';

/// Reminders go out at this hour, local time.
const reminderHour = 9;

/// How many upcoming due dates are scheduled ahead. The app plans again each time it opens.
const dueDatesAhead = 3;

class PlannedReminder {
  const PlannedReminder({
    required this.at,
    required this.daysBefore,
    required this.due,
  });
  final DateTime at;
  final int daysBefore;
  final DateTime due;
}

/// The day of [month] a bill falls due. A due day past the month's end (31 in a short month)
/// falls on the last day.
DateTime dueDateIn(DateTime month, int dueDay) {
  final last = DateTime(month.year, month.month + 1, 0).day;
  return DateTime(month.year, month.month, dueDay > last ? last : dueDay);
}

/// Reminders still to come, oldest first. [reminderDays] is days before the due date (0 is the
/// due day itself).
List<PlannedReminder> planReminders({
  required int dueDay,
  required List<int> reminderDays,
  required DateTime now,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final out = <PlannedReminder>[];
  var dues = 0;
  for (var m = 0; dues < dueDatesAhead && m < 6; m++) {
    final due = dueDateIn(DateTime(now.year, now.month + m), dueDay);
    if (due.isBefore(today)) continue;
    dues++;
    for (final d in reminderDays.toSet()) {
      final day = due.subtract(Duration(days: d));
      final at = DateTime(day.year, day.month, day.day, reminderHour);
      if (at.isAfter(now)) {
        out.add(PlannedReminder(at: at, daysBefore: d, due: due));
      }
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// Schedules the due-date reminders of every credit card that has bill settings. The text names
/// the bank but never the card digits, so it is safe on a lock screen.
class BillReminderService {
  BillReminderService(this._db, this._clock, this._notifier);
  final AppDatabase _db;
  final Clock _clock;
  final AlertNotifier _notifier;

  static const _idsKey = 'bill_reminder_ids';
  static const _baseId = 100000;

  /// Cancels every scheduled reminder (used by Erase everything).
  Future<void> cancelAll() async {
    final old = (await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_idsKey))).getSingleOrNull())?.value;
    for (final id in (old ?? '').split(',').where((s) => s.isNotEmpty)) {
      await _notifier.cancel(int.parse(id));
    }
  }

  /// Replaces everything scheduled before with a fresh plan. Returns how many reminders are set.
  Future<int> reschedule() async {
    final old = (await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_idsKey))).getSingleOrNull())?.value;
    for (final id in (old ?? '').split(',').where((s) => s.isNotEmpty)) {
      await _notifier.cancel(int.parse(id));
    }
    final rows = await (_db.select(_db.cards).join([
      innerJoin(_db.banks, _db.banks.id.equalsExp(_db.cards.bankId)),
      innerJoin(
        _db.cardBillSettings,
        _db.cardBillSettings.cardId.equalsExp(_db.cards.id),
      ),
    ])..where(_db.cards.type.equals(CardType.credit.name))).get();
    final now = _clock.now();
    final ids = <int>[];
    for (final r in rows) {
      final card = r.readTable(_db.cards);
      final bill = r.readTable(_db.cardBillSettings);
      final bank = r.readTable(_db.banks).name;
      final days = bill.reminderDays
          .split(',')
          .map(int.tryParse)
          .whereType<int>()
          .toList();
      final plan = planReminders(
        dueDay: bill.dueDay,
        reminderDays: days,
        now: now,
      );
      for (var i = 0; i < plan.length && i < 90; i++) {
        final p = plan[i];
        final id = _baseId + card.id * 100 + i;
        await _notifier.schedule(
          id: id,
          title: 'Credit card bill due',
          body: p.daysBefore == 0
              ? 'A $bank credit card payment is due today.'
              : 'A $bank credit card payment is due in ${p.daysBefore} '
                    '${p.daysBefore == 1 ? 'day' : 'days'}. Open Paisa Vault for details.',
          at: p.at,
        );
        ids.add(id);
      }
    }
    await _db
        .into(_db.settings)
        .insert(
          SettingsCompanion.insert(key: _idsKey, value: ids.join(',')),
          onConflict: DoUpdate(
            (_) => SettingsCompanion(value: Value(ids.join(','))),
            target: [_db.settings.key],
          ),
        );
    return ids.length;
  }
}
