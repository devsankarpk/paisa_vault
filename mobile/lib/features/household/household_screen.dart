import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import 'pairing_screens.dart';
import 'providers.dart';

/// Phones paired for household sharing, and the way to pair or remove one.
class HouseholdScreen extends ConsumerWidget {
  const HouseholdScreen({super.key});

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final ctl = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('This phone\'s name'),
        content: TextField(
          controller: ctl,
          maxLength: 40,
          autofocus: true,
          decoration: const InputDecoration(
            helperText: 'The other phone sees this name.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, ctl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (name != null && name.isNotEmpty) await saveDeviceName(ref, name);
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    HouseholdPeer p,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Remove ${p.name}?'),
        content: const Text(
          'This phone will no longer share with it, and will not accept it again until you '
          'pair afresh. Remove this phone on the other one too. Data already shared stays '
          'on both phones.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Remove',
              style: TextStyle(color: PvColors.error),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await (await ref.read(peerRepositoryProvider.future)).revoke(p.id);
    ref.invalidate(peersProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peers = ref.watch(peersProvider);
    final name =
        ref.watch(deviceNameProvider).asData?.value ?? defaultDeviceName;
    Widget box(Widget child) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Household',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          box(
            const Text(
              'Share chosen transactions with your partner\'s phone over your home Wi-Fi. '
              'Nothing goes through the internet or a server, and hidden transactions never '
              'leave this phone.\n\n'
              'Both phones must be on the same Wi-Fi. When you pair, your phone may ask to '
              'find devices on your local network. Allow it: the app only talks to the phone '
              'you pair, on your home network.',
              style: TextStyle(height: 1.4),
            ),
          ),
          box(
            Row(
              children: [
                Expanded(child: Text('This phone is called "$name"')),
                TextButton(
                  onPressed: () => _rename(context, ref, name),
                  child: const Text('Change'),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Text(
              'Paired phones',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          peers.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('Could not load (${e.runtimeType})'),
            data: (list) => list.isEmpty
                ? box(
                    const Text(
                      'No phone paired yet.',
                      style: TextStyle(color: PvColors.muted),
                    ),
                  )
                : Column(
                    children: [
                      for (final p in list)
                        box(
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      'Paired ${formatDate(p.pairedAt.toLocal())} · '
                                      '${p.lastSyncAt == null ? 'not synced yet' : 'synced ${formatDate(p.lastSyncAt!.toLocal())}'}',
                                      style: const TextStyle(
                                        color: PvColors.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () => _remove(context, ref, p),
                                child: const Text(
                                  'Remove',
                                  style: TextStyle(color: PvColors.error),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => const HostPairingScreen(),
                  ),
                )
                .then((_) => ref.invalidate(peersProvider)),
            child: const Text('Show my QR code'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ScanPairingScreen(),
                  ),
                )
                .then((_) => ref.invalidate(peersProvider)),
            child: const Text('Scan their QR code'),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'On one phone choose "Show my QR code", on the other "Scan their QR code".',
              style: TextStyle(color: PvColors.muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
