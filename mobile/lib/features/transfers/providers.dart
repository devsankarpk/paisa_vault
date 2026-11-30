import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import 'transfer_reminder.dart';
import 'transfer_repository.dart';

final transferRepositoryProvider = FutureProvider<TransferRepository>((
  ref,
) async {
  return TransferRepository(
    await ref.watch(appDatabaseProvider.future),
    ref.watch(clockProvider),
  );
});

final transferReminderServiceProvider = FutureProvider<TransferReminderService>(
  (ref) async {
    return TransferReminderService(
      await ref.watch(transferRepositoryProvider.future),
      ref.watch(clockProvider),
      ref.watch(notifierProvider),
    );
  },
);

/// Plans the month-end self transfer reminder again. Never throws: a notification problem must
/// not break anything else. [askPermission] asks for notification permission first.
Future<void> rescheduleTransferReminder(
  WidgetRef ref, {
  bool askPermission = false,
}) async {
  try {
    if (askPermission) await ref.read(notifierProvider).requestPermission();
    await (await ref.read(transferReminderServiceProvider.future)).reschedule();
  } catch (_) {}
}

/// One leg of a suggestion, with the words the review screen shows.
class TransferLeg {
  const TransferLeg(this.transaction, this.accountLabel);
  final Transaction transaction;

  /// "HDFC Bank ••1111", or empty when the account is unknown.
  final String accountLabel;
}

/// A suggestion with its transactions, ready to show.
class TransferItem {
  const TransferItem(this.review, this.main, this.paired);
  final SelfTransferReview review;
  final TransferLeg main;
  final TransferLeg? paired;
}

class TransferItems {
  const TransferItems(this.pending, this.answered);
  final List<TransferItem> pending;
  final List<TransferItem> answered;
}

/// Looks for new suggestions, then lists pending and answered ones. Invalidate it after an
/// answer or when transactions change.
final transferItemsProvider = FutureProvider.autoDispose<TransferItems>((
  ref,
) async {
  final repo = await ref.watch(transferRepositoryProvider.future);
  final db = await ref.watch(appDatabaseProvider.future);
  await repo.scan();

  final accounts = {
    for (final a in await db.select(db.accounts).get()) a.id: a,
  };
  final banks = {for (final b in await db.select(db.banks).get()) b.id: b};

  String label(int? accountId) {
    final a = accounts[accountId];
    if (a == null) return '';
    final bank = a.bankId == null ? null : banks[a.bankId];
    return '${bank?.name ?? 'Account'} ••${a.last4}';
  }

  Future<TransferLeg?> leg(int? id) async {
    if (id == null) return null;
    final t = await (db.select(
      db.transactions,
    )..where((x) => x.id.equals(id))).getSingleOrNull();
    return t == null ? null : TransferLeg(t, label(t.accountId));
  }

  Future<List<TransferItem>> build(List<SelfTransferReview> list) async {
    final out = <TransferItem>[];
    for (final r in list) {
      final main = await leg(r.transactionId);
      // A missing transaction is gone for good (for example moved to the vault).
      if (main == null) continue;
      out.add(TransferItem(r, main, await leg(r.pairedTransactionId)));
    }
    return out;
  }

  return TransferItems(
    await build(await repo.pending()),
    await build(await repo.answered()),
  );
});
