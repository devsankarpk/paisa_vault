import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/cards/add_card_screen.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> show(WidgetTester t, {required bool scan}) async {
    final dir = Directory.systemTemp.createTempSync('pv_card');
    final db = AppDatabase(
      openEncrypted(File('${dir.path}/m.db'), randomKey()),
    );
    addTearDown(db.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => db),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          cardScanAvailableProvider.overrideWithValue(scan),
        ],
        child: const MaterialApp(home: AddCardScreen()),
      ),
    );
    await t.pump();
  }

  testWidgets('the camera scan button shows where Apple Vision exists', (
    t,
  ) async {
    await show(t, scan: true);
    expect(find.text('Scan card with camera'), findsOneWidget);
  });

  testWidgets('Android has no camera scan: the screen says to type', (t) async {
    await show(t, scan: false);
    expect(find.text('Scan card with camera'), findsNothing);
    expect(find.textContaining('Type the details'), findsOneWidget);
  });
}
