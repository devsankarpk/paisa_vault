import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/lock_controller.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  group('pausing the idle lock for a long job', () {
    late ProviderContainer c;
    late LockController lock;

    Future<void> start(WidgetTester t) async {
      final store = MemorySecretStore();
      final clock = FakeClock(DateTime(2026, 12, 6, 10));
      final pin = PinService(store, clock, iterations: 1000);
      await t.runAsync(() => pin.setPin('2468'));
      c = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(store),
          clockProvider.overrideWithValue(clock),
          pinServiceProvider.overrideWithValue(pin),
          biometricsProvider.overrideWithValue(
            FakeBiometrics(available: false),
          ),
        ],
      );
      lock = c.read(lockControllerProvider.notifier);
      await t.runAsync(() => lock.load());
      await t.runAsync(() => lock.tryPin('2468'));
      expect(c.read(lockControllerProvider).status, LockStatus.unlocked);
      // The timer made during the unlock lives in real time; start it again on the test clock.
      lock.touch();
    }

    LockStatus status() => c.read(lockControllerProvider).status;

    testWidgets('without a pause the app locks after the idle time', (t) async {
      await start(t);
      await t.pump(const Duration(seconds: 59));
      expect(status(), LockStatus.unlocked);
      await t.pump(const Duration(seconds: 2));
      expect(status(), LockStatus.locked);
      c.dispose();
    });

    testWidgets('while paused it does not lock, and it counts again after', (
      t,
    ) async {
      await start(t);
      lock.holdIdleLock(true);
      expect(lock.idleLockHeld, true);
      await t.pump(const Duration(minutes: 5));
      expect(status(), LockStatus.unlocked);
      lock.holdIdleLock(false);
      await t.pump(const Duration(seconds: 59));
      expect(status(), LockStatus.unlocked);
      await t.pump(const Duration(seconds: 2));
      expect(status(), LockStatus.locked);
      c.dispose();
    });

    testWidgets('a pause cannot last for ever', (t) async {
      await start(t);
      lock.holdIdleLock(true);
      await t.pump(LockController.holdLimit + const Duration(seconds: 1));
      expect(lock.idleLockHeld, false);
      expect(status(), LockStatus.unlocked);
      await t.pump(const Duration(seconds: 61));
      expect(status(), LockStatus.locked);
      c.dispose();
    });

    testWidgets('leaving the app locks at once, pause or not', (t) async {
      await start(t);
      lock.holdIdleLock(true);
      lock.appBackgrounded();
      expect(status(), LockStatus.locked);
      expect(lock.idleLockHeld, false);
      c.dispose();
    });
  });
}
