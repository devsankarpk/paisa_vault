import '../../core/clock.dart';
import '../../services/notifier.dart';
import 'transfer_repository.dart';

/// The month-end reminder goes out at this hour (evening), local time.
const monthEndReminderHour = 18;

/// The next month end at [monthEndReminderHour] that is still ahead of [now]: the last day of
/// this month, or of next month when this month's has already passed.
DateTime nextMonthEnd(DateTime now) {
  DateTime lastDay(int monthOffset) {
    final last = DateTime(now.year, now.month + monthOffset + 1, 0);
    return DateTime(last.year, last.month, last.day, monthEndReminderHour);
  }

  final thisMonth = lastDay(0);
  return thisMonth.isAfter(now) ? thisMonth : lastDay(1);
}

/// "You have 3 possible self transfers ... Please review." as a notification on the last day of
/// the month, only when something is waiting for an answer. The text carries a count and never
/// amounts or names, so it is safe on a lock screen. The app plans it again whenever it opens,
/// after messages are processed and after an answer, so the count follows the pending list.
class TransferReminderService {
  TransferReminderService(this._repo, this._clock, this._notifier);
  final TransferRepository _repo;
  final Clock _clock;
  final AlertNotifier _notifier;

  static const notificationId = 200000;

  /// Looks for new suggestions, then schedules (or removes) the month-end reminder. Returns the
  /// number of suggestions waiting.
  Future<int> reschedule() async {
    await _repo.scan();
    final waiting = (await _repo.pending()).length;
    if (waiting == 0) {
      await _notifier.cancel(notificationId);
      return 0;
    }
    await _notifier.schedule(
      id: notificationId,
      title: 'Self transfers to review',
      body:
          'You have $waiting possible self transfer${waiting == 1 ? '' : 's'} this month. '
          'Please review.',
      at: nextMonthEnd(_clock.now()),
    );
    return waiting;
  }

  Future<void> cancel() => _notifier.cancel(notificationId);
}
