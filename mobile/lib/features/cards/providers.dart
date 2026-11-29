import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import 'bill_reminders.dart';
import 'card_repository.dart';

final cardRepositoryProvider = FutureProvider<CardRepository>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  return CardRepository(db, ref.watch(clockProvider));
});

final cardsProvider = StreamProvider<List<CardEntry>>((ref) async* {
  yield* (await ref.watch(cardRepositoryProvider.future)).watchAll();
});

/// Bill settings for one card, read again whenever the cards change.
final billProvider = FutureProvider.family<CardBillSetting?, int>((
  ref,
  cardId,
) async {
  ref.watch(cardsProvider);
  return (await ref.watch(cardRepositoryProvider.future)).billFor(cardId);
});

final billReminderServiceProvider = FutureProvider<BillReminderService>((
  ref,
) async {
  return BillReminderService(
    await ref.watch(appDatabaseProvider.future),
    ref.watch(clockProvider),
    ref.watch(notifierProvider),
  );
});

/// Plans the credit card due-date reminders again. Never throws: a notification problem must not
/// break saving a card. [askPermission] asks for notification permission if it is not given yet.
Future<void> rescheduleBillReminders(
  WidgetRef ref, {
  bool askPermission = false,
}) async {
  try {
    if (askPermission) await ref.read(notifierProvider).requestPermission();
    await (await ref.read(billReminderServiceProvider.future)).reschedule();
  } catch (_) {}
}
