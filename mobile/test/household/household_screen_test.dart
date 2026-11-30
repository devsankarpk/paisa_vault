import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/features/household/household_screen.dart';
import 'package:paisa_vault/features/household/pairing_screens.dart';
import 'package:paisa_vault/features/household/peer_repository.dart';
import 'package:paisa_vault/features/household/providers.dart';
import 'package:paisa_vault/testing/fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets(
    'lists paired phones, and removing one asks first and removes it',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('pv_household_ui');
      final db = AppDatabase(
        openEncrypted(File('${dir.path}/m.db'), randomKey()),
      );
      final clock = FakeClock(DateTime(2026, 12, 1, 10));
      final repo = PeerRepository(db, clock);
      await t.runAsync(
        () => repo.add('Ravi phone', List<int>.generate(32, (i) => i)),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          clockProvider.overrideWithValue(clock),
          // No real server or network in a screen test.
          householdNodeProvider.overrideWith((ref) async => null),
        ],
      );
      t.view.physicalSize = const Size(800, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HouseholdScreen()),
        ),
      );
      Future<void> work() async {
        for (var i = 0; i < 4; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await work();
      expect(find.textContaining('hidden transactions never'), findsOneWidget);
      expect(find.textContaining('local network'), findsOneWidget);
      expect(find.text('This phone is called "My phone"'), findsOneWidget);
      expect(find.textContaining('Not on a Wi-Fi network'), findsOneWidget);
      expect(find.text('Ravi phone'), findsOneWidget);
      expect(find.text('Test'), findsOneWidget);
      expect(find.textContaining('not synced yet'), findsOneWidget);
      expect(find.text('Show my QR code'), findsOneWidget);
      expect(find.text('Scan their QR code'), findsOneWidget);

      await t.tap(find.text('Remove'));
      await work();
      expect(
        find.textContaining('Remove this phone on the other one too'),
        findsOneWidget,
      );
      await t.tap(find.text('Cancel'));
      await work();
      expect(find.text('Ravi phone'), findsOneWidget); // still there

      await t.tap(find.text('Remove'));
      await work();
      await t.tap(find.widgetWithText(TextButton, 'Remove').last);
      await work();
      expect(find.text('Ravi phone'), findsNothing);
      expect(find.text('No phone paired yet.'), findsOneWidget);
      expect(await t.runAsync(() => repo.active()), isEmpty);

      await t.pumpWidget(const SizedBox());
      container.dispose();
      await work();
      await t.runAsync(
        () => db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
      );
      dir.deleteSync(recursive: true);
    },
  );

  testWidgets('the code check shows 6 digits and passes the answer on', (
    t,
  ) async {
    bool? answer;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CodeCheck(
            code: '482913',
            otherName: 'Ravi phone',
            onAnswer: (m) => answer = m,
          ),
        ),
      ),
    );
    expect(find.text('482 913'), findsOneWidget);
    expect(find.text('Check the code with Ravi phone'), findsOneWidget);
    await t.tap(find.text('They differ'));
    expect(answer, isFalse);
    await t.tap(find.text('They match'));
    expect(answer, isTrue);
  });
}
