import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/providers.dart';
import '../cards/providers.dart' show billReminderServiceProvider;
import '../transfers/providers.dart' show transferReminderServiceProvider;
import '../vault/providers.dart';
import 'erase_service.dart';

/// Erases everything on this phone and closes the database. The caller then reloads the lock
/// state so the app starts like a fresh install.
Future<void> eraseEverything(WidgetRef ref) async {
  await (await ref.read(vaultSessionProvider.future)).lock();
  final db = await ref.read(appDatabaseProvider.future);
  try {
    // Scheduled due-date reminders must not outlive the cards they are for.
    await (await ref.read(billReminderServiceProvider.future)).cancelAll();
  } catch (_) {}
  try {
    await (await ref.read(transferReminderServiceProvider.future)).cancel();
  } catch (_) {}
  await EraseService(
    appSupport: await getApplicationSupportDirectory(),
    keyStore: ref.read(keyStoreProvider),
    secrets: ref.read(secretStoreProvider),
    sms: ref.read(smsSourceProvider),
    closeDatabase: db.close,
    biometricKey: ref.read(biometricKeyStoreProvider),
  ).eraseAll();
  ref.invalidate(appDatabaseProvider);
}
