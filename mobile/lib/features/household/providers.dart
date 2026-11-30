import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import 'discovery.dart';
import 'home_network.dart';
import 'household_identity.dart';
import 'household_node.dart';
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

/// This phone's household server, running while a screen that watches it is open. Null when
/// the phone is not on a Wi-Fi network. It answers only paired phones.
final householdNodeProvider = FutureProvider.autoDispose<HouseholdNode?>((
  ref,
) async {
  final address = await findHomeAddress();
  if (address == null) return null;
  final node = HouseholdNode(
    identity: ref.watch(householdIdentityProvider),
    peers: await ref.watch(peerRepositoryProvider.future),
    discovery: NsdDiscovery(),
    // Sync requests arrive here in a later step. Anything else is refused.
    handler: (peer, request) async => {
      'type': 'error',
      'reason': 'unknown request',
    },
  );
  ref.onDispose(() => node.stop());
  await node.start(address);
  return node;
});
