import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import 'household_identity.dart';
import 'peer_repository.dart';

final householdIdentityProvider = Provider<HouseholdIdentity>(
  (ref) => HouseholdIdentity(ref.watch(secretStoreProvider)),
);

final peerRepositoryProvider = FutureProvider<PeerRepository>((ref) async {
  return PeerRepository(
    await ref.watch(appDatabaseProvider.future),
    ref.watch(clockProvider),
  );
});

/// Paired phones. Invalidate after pairing or removing one.
final peersProvider = FutureProvider.autoDispose<List<HouseholdPeer>>((
  ref,
) async {
  return (await ref.watch(peerRepositoryProvider.future)).active();
});

const _nameKey = 'household_device_name';
const defaultDeviceName = 'My phone';

/// The name this phone shows to the phone it pairs with.
final deviceNameProvider = FutureProvider.autoDispose<String>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final row = await (db.select(
    db.settings,
  )..where((s) => s.key.equals(_nameKey))).getSingleOrNull();
  return row?.value ?? defaultDeviceName;
});

Future<void> saveDeviceName(WidgetRef ref, String name) async {
  final db = await ref.read(appDatabaseProvider.future);
  await db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: _nameKey, value: name.trim()),
      );
  ref.invalidate(deviceNameProvider);
}
