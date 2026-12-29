import '../categorise/uncategorised_alerter.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../cards/providers.dart' show rescheduleBillReminders;
import '../transfers/providers.dart' show rescheduleTransferReminder;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import 'raw_message_repository.dart';
import 'shortcut_guide_screen.dart';
import 'shortcut_health.dart';
import '../budgets/providers.dart';
import '../household/home_budget.dart';
import '../household/providers.dart';
import '../model/model_diagnostics.dart';
import '../model/model_intro_screen.dart';
import '../model/model_status.dart';
import '../transactions/providers.dart';
import 'sms_disclosure_screen.dart';

final smsIngestProvider = FutureProvider<SmsIngest>((ref) async {
  final db = await ref.watch(appDatabaseProvider.future);
  return SmsIngest(
    ref.watch(smsSourceProvider),
    RawMessageRepository(db, ref.watch(clockProvider)),
  );
});

const _disclosureSeenKey = 'pv_sms_disclosure_seen';
const _guideSeenKey = 'pv_shortcut_guide_seen';
const _modelIntroSeenKey = 'pv_model_intro_seen';

/// Shown only while unlocked. Asks for SMS access once (after the disclosure), then saves staged
/// messages when the app opens, comes back to the foreground, or a message arrives.
class SmsRunner extends ConsumerStatefulWidget {
  const SmsRunner({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SmsRunner> createState() => _SmsRunnerState();
}

class _SmsRunnerState extends ConsumerState<SmsRunner>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _sub;
  bool? _needsDisclosure;
  bool _needsGuide = false;
  bool _needsModelIntro = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = ref.read(smsSourceProvider).arrivals.listen((_) => _drain());
    _init();
  }

  Future<void> _init() async {
    if (ref.read(manualOnlyProvider)) {
      // iPad: nothing to read. Go straight to the app; transactions are typed in by hand.
      if (mounted) {
        setState(() {
          _needsDisclosure = false;
          _needsGuide = false;
        });
      }
      return;
    }
    final source = ref.read(smsSourceProvider);
    final store = ref.read(secretStoreProvider);
    final seen = await store.read(_disclosureSeenKey) == 'true';
    final guideSeen = await store.read(_guideSeenKey) == 'true';
    final granted = await source.hasPermission;
    // The model is offered once, after the other first-run screens, and only if a download is
    // set up and the file is not already on the phone.
    var needsModel = false;
    final manifest = ref.read(modelManifestProvider);
    if (manifest.canDownload &&
        await store.read(_modelIntroSeenKey) != 'true') {
      try {
        needsModel =
            await ref.read(modelLocatorProvider).find(manifest) == null;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _needsDisclosure = !granted && !seen;
      _needsGuide = ref.read(needsShortcutGuideProvider) && !guideSeen;
      _needsModelIntro = needsModel;
    });
    if (granted || ref.read(needsShortcutGuideProvider)) await _drain();
    // Plan credit card due-date reminders again (they only reach 3 due dates ahead).
    if (mounted) await rescheduleBillReminders(ref);
    if (mounted) await rescheduleTransferReminder(ref);
  }

  Future<void> _homeAlerts() async {
    try {
      await runHomeBudgetAlerts(
        ref.read(homeBudgetProvider.future),
        await ref.read(appDatabaseProvider.future),
        ref.read(clockProvider),
        ref.read(notifierProvider),
      );
    } catch (_) {}
  }

  Future<void> _drain() async {
    try {
      final ingest = await ref.read(smsIngestProvider.future);
      final r = await ingest.drain();
      // Counts only. Never print message text.
      if (r.saved + r.dropped > 0) {
        final kinds = r.byKind.entries
            .map((e) => '${e.key.name}=${e.value}')
            .join(',');
        debugPrint('PV_INGEST saved=${r.saved} dropped=${r.dropped} $kinds');
      }
      // Turn newly saved transaction messages into transactions (rules now, model when installed).
      // The screen can close while a step runs (the app locks and this widget goes away). `ref`
      // cannot be used after that, so each step first checks, and the rest waits for the next
      // drain. This was the `drain_failed StateError` in the phone log.
      if (!mounted) return;
      final made = await (await ref.read(processingServiceProvider.future))
          .processNew();
      if (!mounted) return;
      final purged = await (await ref.read(rawMessageRepositoryProvider.future))
          .purgeOlderThan(
            ref
                .read(clockProvider)
                .now()
                .subtract(RawMessageRepository.retention),
          );
      if (!mounted) return;
      ref.invalidate(lastBankMessageProvider);
      if (made.transactions > 0) {
        await rescheduleTransferReminder(ref);
      }
      if (!mounted) return;
      await runBudgetAlerts(
        ref.read(budgetRepositoryProvider.future),
        ref.read(notifierProvider),
      );
      if (!mounted) return;
      await _homeAlerts();
      if (!mounted) return;
      await runUncategorisedAlert(
        ref.read(appDatabaseProvider.future),
        ref.read(clockProvider),
        ref.read(notifierProvider),
      );
      if (purged > 0) debugPrint('PV_PURGE deleted=$purged');
      if (made.transactions + made.skipped > 0) {
        debugPrint(
          'PV_PROCESS transactions=${made.transactions} skipped=${made.skipped}',
        );
      }
    } catch (e) {
      // Left staged; the next drain retries. Only the error type is logged, never its text.
      debugPrint('PV_INGEST failed ${e.runtimeType}');
      await ModelDiagnostics().note('drain_failed error=${e.runtimeType}');
    }
  }

  Future<void> _allow() async {
    await ref.read(secretStoreProvider).write(_disclosureSeenKey, 'true');
    final granted = await ref.read(smsSourceProvider).requestPermission();
    if (!mounted) return;
    setState(() => _needsDisclosure = false);
    if (granted) {
      // So the app can say a message was saved while it is closed (Android 13 and later).
      await ref.read(notifierProvider).requestPermission();
      await _drain();
    }
  }

  Future<void> _skip() async {
    await ref.read(secretStoreProvider).write(_disclosureSeenKey, 'true');
    if (mounted) setState(() => _needsDisclosure = false);
  }

  Future<void> _guideDone() async {
    await ref.read(secretStoreProvider).write(_guideSeenKey, 'true');
    if (mounted) setState(() => _needsGuide = false);
  }

  Future<void> _modelIntroDone() async {
    await ref.read(secretStoreProvider).write(_modelIntroSeenKey, 'true');
    if (mounted) setState(() => _needsModelIntro = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _drain();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // When a download finishes, run the waiting messages again so they get shop and category.
    if (ref.watch(modelManifestProvider).canDownload) {
      ref.listen<ModelStatus>(modelStatusProvider, (prev, next) {
        final was = prev?.phase;
        if (next.phase == ModelPhase.ready &&
            (was == ModelPhase.downloading || was == ModelPhase.verifying)) {
          _drain();
        }
      });
    }
    return switch (_needsDisclosure) {
      null => const Scaffold(body: SizedBox.shrink()),
      true => SmsDisclosureScreen(onAllow: _allow, onSkip: _skip),
      false when _needsGuide => ShortcutGuideScreen(
        onDone: _guideDone,
        onSkip: _guideDone,
      ),
      false when _needsModelIntro => ModelIntroScreen(onDone: _modelIntroDone),
      false => widget.child,
    };
  }
}
