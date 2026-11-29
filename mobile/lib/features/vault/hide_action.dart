import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';
import 'unlock_dialog.dart';

/// Asks for the PIN (or biometrics), moves the transaction to the private vault and closes the
/// vault again. True when it was hidden.
Future<bool> hideTransaction(
  BuildContext context,
  WidgetRef ref,
  int transactionId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await unlockVault(context, ref)) return false;
  final service = await ref.read(hideServiceProvider.future);
  final session = await ref.read(vaultSessionProvider.future);
  bool done;
  try {
    done = await service.hide(transactionId);
  } finally {
    await session.lock();
  }
  if (done) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Moved to your private vault')),
    );
  }
  return done;
}
