import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../transactions/format.dart';
import 'providers.dart';

/// Transactions your partner chose to share, with the name of who paid.
class SharedScreen extends ConsumerWidget {
  const SharedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(sharedEntriesProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Shared transactions',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: entries.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Center(child: Text('Could not load (${e.runtimeType})')),
        data: (list) => list.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Nothing shared with you yet. After your partner shares transactions '
                    'and you sync, they appear here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: PvColors.muted, height: 1.4),
                  ),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final e = list[i];
                  final t = e.transaction;
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.merchant ?? 'Unknown',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '${e.who} · ${t.categoryName ?? 'Uncategorised'} · ${formatDate(t.occurredAt.toLocal())}',
                                style: const TextStyle(color: PvColors.muted),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          signedAmount(t.amountPaise, t.direction),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
