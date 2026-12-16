import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/providers.dart';
import '../transactions/providers.dart' show transactionsProvider;
import '../vault/providers.dart' show hiddenGuardProvider;
import 'discovery.dart';
import 'home_network.dart';
import 'household_identity.dart';
import 'household_node.dart';
import 'home_budget.dart';
import 'household_file.dart';
import 'household_ledger.dart';
import 'household_sync.dart';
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

final householdSyncProvider = FutureProvider<HouseholdSync>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  final clock = ref.watch(clockProvider);
  final notifier = ref.watch(notifierProvider);
  late final HouseholdSync sync;
  sync = HouseholdSync(
    db,
    clock,
    guard: await ref.watch(hiddenGuardProvider.future),
    // After a sync or file import, check whether the household budget crossed a level.
    onApplied: () => runHomeBudgetAlerts(
      Future.value(HomeBudget(db, clock, sync)),
      db,
      clock,
      notifier,
    ),
  );
  return sync;
});

final householdFileProvider = FutureProvider<HouseholdFile>((ref) async {
  return HouseholdFile(
    await ref.watch(householdSyncProvider.future),
    await ref.watch(peerRepositoryProvider.future),
    ref.watch(householdIdentityProvider),
    await ref.watch(appDatabaseProvider.future),
    ref.watch(clockProvider),
  );
});

final homeBudgetProvider = FutureProvider<HomeBudget>((ref) async {
  return HomeBudget(
    await ref.watch(appDatabaseProvider.future),
    ref.watch(clockProvider),
    await ref.watch(householdSyncProvider.future),
  );
});

/// This month's household categories. Recomputed when own or received transactions change.
final homeBudgetRowsProvider = StreamProvider.autoDispose<List<HomeBudgetRow>>((
  ref,
) async* {
  final budget = await ref.watch(homeBudgetProvider.future);
  final sync = await ref.watch(householdSyncProvider.future);
  ref.watch(transactionsProvider);
  await for (final _ in sync.watchReceived()) {
    yield await budget.rows();
  }
});

/// Transactions received from the paired phone, newest first, with the name of who paid.
class SharedEntry {
  const SharedEntry(this.transaction, this.who);
  final HouseholdTransaction transaction;
  final String who;
}

final sharedEntriesProvider = StreamProvider.autoDispose<List<SharedEntry>>((
  ref,
) async* {
  final sync = await ref.watch(householdSyncProvider.future);
  final db = await ref.watch(appDatabaseProvider.future);
  // Own transactions arriving, being hidden or deleted can change what counts as a duplicate.
  ref.watch(transactionsProvider);
  await sync.rematch();
  await for (final list in sync.watchReceived()) {
    final names = {
      for (final p in await db.select(db.householdPeers).get()) p.id: p.name,
    };
    yield [
      for (final t in list)
        if (t.duplicateOfId == null)
          SharedEntry(t, names[t.peerId] ?? 'Partner'),
    ];
  }
});

/// Syncs with [peer] over [node] and says in words what happened. Never throws.
Future<String> syncWithPeer(
  WidgetRef ref,
  HouseholdNode node,
  HouseholdPeer peer, {
  String? address,
}) async {
  final sync = await ref.read(householdSyncProvider.future);
  try {
    final link = await node.connect(peer, address: address);
    try {
      final r = await sync.syncOver(link, peer);
      await sync.log(peer.id, sent: r.sent, received: r.received);
      await (await ref.read(peerRepositoryProvider.future)).markSynced(peer.id);
      ref.invalidate(peersProvider);
      return 'Synced with ${peer.name}: sent ${r.sent}, received ${r.received}.';
    } finally {
      link.close();
    }
  } on LinkException catch (e) {
    final notFound = e.reason.contains('not found');
    await sync.log(
      peer.id,
      sent: 0,
      received: 0,
      problem: notFound ? 'not_found' : 'refused',
    );
    return notFound ? '' : 'Could not sync: ${e.reason}.';
  } catch (_) {
    await sync.log(peer.id, sent: 0, received: 0, problem: 'error');
    return 'Could not sync with ${peer.name}.';
  }
}

/// Builds this phone's household server. Its only job is to hand paired phones' requests to
/// [sync]; anything else is refused by the node itself. Separate from the provider so a test
/// can build exactly what the app builds.
HouseholdNode buildHouseholdNode({
  required HouseholdIdentity identity,
  required PeerRepository peers,
  required HouseholdSync sync,
  required PeerDiscovery discovery,
  bool allowLoopback = false,
}) => HouseholdNode(
  identity: identity,
  peers: peers,
  discovery: discovery,
  allowLoopback: allowLoopback,
  handler: sync.handle,
);

/// This phone's household server, running while a screen that watches it is open. Null when
/// the phone is not on a Wi-Fi network. It answers only paired phones.
final householdNodeProvider = FutureProvider.autoDispose<HouseholdNode?>((
  ref,
) async {
  final address = await findHomeAddress();
  if (address == null) return null;
  final node = buildHouseholdNode(
    identity: ref.watch(householdIdentityProvider),
    peers: await ref.watch(peerRepositoryProvider.future),
    sync: await ref.watch(householdSyncProvider.future),
    discovery: NsdDiscovery(),
  );
  ref.onDispose(() => node.stop());
  await node.start(address);
  return node;
});

/// Whether Dashboard and Reports show only your own transactions or the household's.
enum ViewScope { mine, household }

class ViewScopeNotifier extends Notifier<ViewScope> {
  @override
  ViewScope build() => ViewScope.mine;

  void set(ViewScope scope) => state = scope;
}

/// The choice made on the Mine / Household switch. It starts as Mine every time the app opens.
final viewScopeProvider = NotifierProvider<ViewScopeNotifier, ViewScope>(
  ViewScopeNotifier.new,
);

/// True once a partner is paired; the switch is shown only then.
final hasPartnerProvider = StreamProvider.autoDispose<bool>((ref) async* {
  final db = await ref.watch(appDatabaseProvider.future);
  await for (final peers in db.select(db.householdPeers).watch()) {
    yield peers.isNotEmpty;
  }
});

/// The household's transactions (yours that are shared, plus your partner's), recomputed when
/// yours change or something is received.
final householdViewProvider = StreamProvider.autoDispose<HouseholdView>((
  ref,
) async* {
  final db = await ref.watch(appDatabaseProvider.future);
  final sync = await ref.watch(householdSyncProvider.future);
  ref.watch(transactionsProvider);
  final ledger = HouseholdLedger(db, sync);
  await for (final _ in sync.watchReceived()) {
    yield await ledger.view();
  }
});
