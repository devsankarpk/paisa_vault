import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/db/app_database.dart';
import '../../core/ui/passphrase_dialog.dart';
import '../categories/providers.dart';
import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import 'home_budget_screen.dart';
import 'household_file.dart';
import 'household_node.dart';
import 'pairing_screens.dart';
import 'shared_screen.dart';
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

  /// Runs [action] against [p]. If the phone is not found by name, the owner can type the
  /// address the other phone shows and it is tried once more. [action] returns an empty text
  /// when the phone was not found, otherwise the message to show.
  Future<void> _reach(
    BuildContext context,
    WidgetRef ref,
    HouseholdPeer p,
    Future<String> Function(HouseholdNode node, String? address) action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final node = await ref.read(householdNodeProvider.future);
    if (node == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Connect to your home Wi-Fi first.')),
      );
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('Looking for ${p.name}…')));
    var result = await action(node, null);
    if (result.isEmpty && context.mounted) {
      final ctl = TextEditingController();
      final typed = await showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('${p.name} was not found'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Some Wi-Fi networks block phones from finding each other. On the other '
                'phone open this screen and type the address it shows, like 192.168.1.7:5050.',
              ),
              TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Address'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, ctl.text.trim()),
              child: const Text('Connect'),
            ),
          ],
        ),
      );
      ctl.dispose();
      result = typed == null || typed.isEmpty
          ? 'Not found on this Wi-Fi.'
          : await action(node, typed);
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _test(BuildContext context, WidgetRef ref, HouseholdPeer p) =>
      _reach(context, ref, p, (node, address) async {
        try {
          final link = await node.connect(p, address: address);
          final took = await link.ping();
          link.close();
          return 'Connected to ${p.name} (${took.inMilliseconds} ms).';
        } on LinkException catch (e) {
          return e.reason.contains('not found')
              ? ''
              : 'Could not connect: ${e.reason}.';
        }
      });

  Future<void> _sync(BuildContext context, WidgetRef ref, HouseholdPeer p) =>
      _reach(
        context,
        ref,
        p,
        (node, address) => syncWithPeer(ref, node, p, address: address),
      );

  /// Which categories are shared automatically.
  Future<void> _sendFile(BuildContext context, WidgetRef ref) async {
    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const PassphraseDialog(
        confirm: true,
        minLength: HouseholdFile.minPassphraseLength,
      ),
    );
    if (pass == null || !context.mounted) return;
    File? file;
    try {
      final bytes = await (await ref.read(householdFileProvider.future))
          .create(pass);
      file = File(
        '${(await getTemporaryDirectory()).path}/PaisaVault-household.${HouseholdFile.fileExtension}',
      );
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not make the file (${e.runtimeType}).'),
          ),
        );
      }
    } finally {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  Future<void> _importFile(BuildContext context, WidgetRef ref) async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !context.mounted) return;
    final path = picked.first.path;
    if (path == null) return;
    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const PassphraseDialog(
        confirm: false,
        minLength: HouseholdFile.minPassphraseLength,
      ),
    );
    if (pass == null || !context.mounted) return;
    String message;
    try {
      final r = await (await ref.read(householdFileProvider.future))
          .import(await File(path).readAsBytes(), pass);
      message =
          'Imported from ${r.peerName}: ${r.applied} added or changed, ${r.removed} removed.';
    } on HouseholdFileException catch (e) {
      message = switch (e.problem) {
        HouseholdFileProblem.wrongPassphrase =>
          'Wrong passphrase, or the file is damaged. Nothing was changed.',
        HouseholdFileProblem.notAHouseholdFile =>
          'That is not a Paisa Vault household file.',
        HouseholdFileProblem.tooNew =>
          'This file is from a newer version of the app. Update the app first.',
        HouseholdFileProblem.unknownSender => 'This file is not from a phone you are paired with. Nothing was changed.',
        HouseholdFileProblem.older => 'You already imported a newer file from this phone. Nothing was changed.',
        HouseholdFileProblem.tooLarge => 'That file is too large.',
      };
    } catch (e) {
      message = 'Could not import (${e.runtimeType}). Nothing was changed.';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _pickCategories(BuildContext context, WidgetRef ref) async {
    final sync = await ref.read(householdSyncProvider.future);
    final chosen = await sync.shareCategories();
    final names = namesOrDefault(ref.read(categoryNamesProvider))
        .where((n) => n != 'Transfer')
        .toList();
    if (!context.mounted) return;
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _CategoryPicker(names: names, chosen: chosen),
    );
    if (result != null) await sync.setShareCategories(result);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final node = ref.watch(householdNodeProvider);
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
          box(
            Text(
              node.when(
                loading: () => 'Starting…',
                error: (_, _) => 'Could not start on this network.',
                data: (n) => n == null
                    ? 'Not on a Wi-Fi network. Connect to your home Wi-Fi to share.'
                    : 'Ready on your home Wi-Fi at ${n.address}:${n.port}',
              ),
              style: const TextStyle(color: PvColors.muted),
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
                                onPressed: () => _sync(context, ref, p),
                                child: const Text('Sync'),
                              ),
                              TextButton(
                                onPressed: () => _test(context, ref, p),
                                child: const Text('Test'),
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
          box(
            const Text(
              'You choose what is shared. Turn on "Share with household" on a transaction, or '
              'pick categories to share automatically. Only confirmed transactions are sent: '
              'never hidden ones, your notes, or the original messages.',
              style: TextStyle(height: 1.4),
            ),
          ),
          OutlinedButton(
            onPressed: () => _pickCategories(context, ref),
            child: const Text('Categories to share'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SharedScreen()),
            ),
            child: const Text('Shared transactions'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _sendFile(context, ref),
            child: const Text('Send a file instead of syncing'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _importFile(context, ref),
            child: const Text('Import a file from your partner'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const HomeBudgetScreen()),
            ),
            child: const Text('Home budget'),
          ),
          const SizedBox(height: 16),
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

class _CategoryPicker extends StatefulWidget {
  const _CategoryPicker({required this.names, required this.chosen});
  final List<String> names;
  final Set<String> chosen;

  @override
  State<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends State<_CategoryPicker> {
  late final Set<String> _on = {...widget.chosen};

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Categories to share'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final n in widget.names)
            CheckboxListTile(
              title: Text(n),
              value: _on.contains(n),
              onChanged: (v) =>
                  setState(() => v == true ? _on.add(n) : _on.remove(n)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _on),
        child: const Text('Save'),
      ),
    ],
  );
}
