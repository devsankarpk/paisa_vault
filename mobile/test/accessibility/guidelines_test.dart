import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/core/db/encrypted_executor.dart';
import 'package:paisa_vault/core/db/key_store.dart';
import 'package:paisa_vault/core/providers.dart';
import 'package:paisa_vault/core/secret_store.dart';
import 'package:paisa_vault/features/budgets/budgets_screen.dart';
import 'package:paisa_vault/features/cards/add_card_screen.dart';
import 'package:paisa_vault/features/categorise/ask_screen.dart';
import 'package:paisa_vault/features/diagnostics/diagnostics_screen.dart';
import 'package:paisa_vault/features/household/household_screen.dart';
import 'package:paisa_vault/features/household/providers.dart';
import 'package:paisa_vault/features/household/shared_screen.dart';
import 'package:paisa_vault/features/model/model_intro_screen.dart';
import 'package:paisa_vault/features/sms/shortcut_guide_screen.dart';
import 'package:paisa_vault/features/sms/sms_disclosure_screen.dart';
import 'package:paisa_vault/features/transactions/add_cash_screen.dart';
import 'package:paisa_vault/features/transactions/add_message_screen.dart';
import 'package:paisa_vault/features/transactions/transaction_detail_screen.dart';
import 'package:paisa_vault/features/backup/backup_screen.dart';
import 'package:paisa_vault/features/cards/cards_screen.dart';
import 'package:paisa_vault/features/categories/categories_screen.dart';
import 'package:paisa_vault/features/categorise/rules_screen.dart';
import 'package:paisa_vault/features/dashboard/dashboard_screen.dart';
import 'package:paisa_vault/features/reports/providers.dart';
import 'package:paisa_vault/features/reports/report.dart';
import 'package:paisa_vault/features/reports/report_detail_screen.dart';
import 'package:paisa_vault/features/reports/reports_screen.dart';
import 'package:paisa_vault/features/transfers/self_transfers_screen.dart';
import 'package:paisa_vault/features/lock/biometrics.dart';
import 'package:paisa_vault/features/lock/lock_controller.dart';
import 'package:paisa_vault/features/lock/pin_service.dart';
import 'package:paisa_vault/main.dart';
import 'package:paisa_vault/features/household/home_budget_screen.dart';
import 'package:paisa_vault/features/search/search_screen.dart';
import 'package:paisa_vault/features/settings/settings_screen.dart';
import 'package:paisa_vault/features/transactions/transactions_screen.dart';
import 'package:paisa_vault/testing/fakes.dart';

/// Accessibility checks on the main screens: tap targets big enough, every tappable thing has a
/// label a screen reader can say, text readable against its background, and nothing breaks
/// when the user sets the phone's text to the largest size.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final screens = <String, Widget>{
    'Transactions': const TransactionsScreen(),
    'Budgets': const BudgetsScreen(),
    'Search': const SearchScreen(),
    'Settings': const SettingsScreen(),
    'Dashboard': const DashboardScreen(),
    'Home budget': const HomeBudgetScreen(),
    'Backup': const BackupScreen(),
    'Cards': const CardsScreen(),
    'Categories': const CategoriesScreen(),
    'Rules': const RulesScreen(),
    'Reports': const ReportsScreen(),
    'Report detail': ReportDetailScreen(
      title: 'Food',
      period: '1 Nov 2026 to 30 Nov 2026',
      query: ReportSliceKey(
        DateTime(2026, 11),
        DateTime(2026, 11, 30),
        ReportSlice.category,
        key: 'Food',
      ),
    ),
    'Self transfers': const SelfTransfersScreen(),
    'What was this': const AskScreen(),
    'Add a bank SMS': const AddMessageScreen(),
    'Add transaction': const AddCashScreen(),
    'Add card': const AddCardScreen(),
    'Diagnostics': const DiagnosticsScreen(),
    'Household': const HouseholdScreen(),
    'Shared transactions': const SharedScreen(),
    'Transaction detail': const TransactionDetailScreen(id: 1),
    'SMS disclosure': SmsDisclosureScreen(onAllow: () {}, onSkip: () {}),
    'Shortcut guide': ShortcutGuideScreen(onDone: () {}, onSkip: () {}),
    'Model intro': ModelIntroScreen(onDone: () {}),
    'On-device model': const ModelScreen(),
  };

  for (final entry in screens.entries) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('${entry.key} at text size ${scale}x', (t) async {
        final dir = Directory.systemTemp.createTempSync('pv_a11y');
        final db = AppDatabase(
          openEncrypted(File('${dir.path}/m.db'), randomKey()),
        );
        final clock = FakeClock(DateTime(2026, 11, 21, 12));
        await t.runAsync(() async {
          await db
              .into(db.transactions)
              .insert(
                TransactionsCompanion.insert(
                  amountPaise: 43700,
                  direction: Direction.debit,
                  merchant: const Value('Zorbaz Cafe'),
                  categoryName: const Value('Food'),
                  bankCode: const Value('HDFC'),
                  last4: const Value('1234'),
                  fingerprint: 'a11y',
                  occurredAt: DateTime(2026, 11, 20, 10),
                  createdAt: DateTime(2026, 11, 20, 10),
                ),
              );
          await db
              .into(db.transactions)
              .insert(
                TransactionsCompanion.insert(
                  amountPaise: 48000,
                  direction: Direction.debit,
                  merchant: const Value('RAJU STORES'),
                  status: const Value(TransactionStatus.pleaseConfirm),
                  fingerprint: 'a11y2',
                  occurredAt: DateTime(2026, 11, 21, 9),
                  createdAt: DateTime(2026, 11, 21, 9),
                ),
              );
        });
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => db),
            clockProvider.overrideWithValue(clock),
            secretStoreProvider.overrideWithValue(MemorySecretStore()),
            // No Wi-Fi in a test: the household server is not started.
            householdNodeProvider.overrideWith((ref) async => null),
          ],
        );
        final handle = t.ensureSemantics();
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: entry.value,
            ),
          ),
        );
        for (var i = 0; i < 5; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        // Nothing overflowed or threw at this text size.
        expect(t.takeException(), isNull);
        if (scale == 1.0) {
          await expectLater(t, meetsGuideline(androidTapTargetGuideline));
          await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(t, meetsGuideline(textContrastGuideline));
        }
        handle.dispose();
        await t.pumpWidget(const SizedBox());
        container.dispose();
        for (var i = 0; i < 3; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await t.pump(const Duration(seconds: 1));
        }
        await t.runAsync(
          () =>
              db.close().timeout(const Duration(seconds: 5), onTimeout: () {}),
        );
        dir.deleteSync(recursive: true);
      });
    }
  }

  // The first screens anyone sees: the note, then creating a PIN.
  for (final scale in [1.0, 2.0]) {
    testWidgets('first run and PIN setup at text size ${scale}x', (t) async {
      final store = MemorySecretStore();
      final clock = FakeClock(DateTime(2026, 11, 20, 10));
      final container = ProviderContainer(
        overrides: [
          secretStoreProvider.overrideWithValue(store),
          biometricsProvider.overrideWithValue(
            FakeBiometrics(available: false),
          ),
          clockProvider.overrideWithValue(clock),
          smsSourceProvider.overrideWithValue(FakeSmsSource()),
          pinServiceProvider.overrideWith(
            (ref) => PinService(store, clock, iterations: 1000),
          ),
        ],
      );
      final handle = t.ensureSemantics();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: const PaisaVaultApp(
              home: Scaffold(body: Center(child: Text('Paisa Vault'))),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Before you start'), findsOneWidget);
      expect(t.takeException(), isNull);
      if (scale == 1.0) {
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
      }
      // At a big text size the button may be below the screen: a user scrolls to it.
      await t.ensureVisible(find.text('I understand'));
      await t.pumpAndSettle();
      await t.tap(find.text('I understand'));
      await t.pumpAndSettle();
      expect(find.text('Create your PIN'), findsOneWidget);
      expect(t.takeException(), isNull);
      if (scale == 1.0) {
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
      }
      handle.dispose();
      await t.pumpWidget(const SizedBox());
      container.dispose();
    });
  }
}
