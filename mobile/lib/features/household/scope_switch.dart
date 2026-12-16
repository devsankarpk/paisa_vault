import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'providers.dart';

/// The "Include household" toggle on Dashboard and Reports. Off by default, so the numbers are
/// your own. On adds the transactions your partner shared with you to the totals. It is always
/// shown; with no partner paired it says how to pair.
class ScopeSwitch extends ConsumerWidget {
  const ScopeSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(viewScopeProvider) == ViewScope.household;
    final paired = ref.watch(hasPartnerProvider).asData?.value == true;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text(
          'Include household',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          !paired
              ? 'No partner paired yet. Pair a phone in Settings, Household sharing.'
              : on
              ? 'Your transactions plus what your partner shared with you.'
              : 'Only your own transactions.',
          style: const TextStyle(color: PvColors.muted, fontSize: 12),
        ),
        value: on,
        onChanged: (v) => ref
            .read(viewScopeProvider.notifier)
            .set(v ? ViewScope.household : ViewScope.mine),
      ),
    );
  }
}
