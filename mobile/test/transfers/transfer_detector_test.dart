import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/app_database.dart';
import 'package:paisa_vault/features/transfers/transfer_detector.dart';

var _id = 0;

Transaction tx(
  int rs,
  Direction d,
  DateTime at, {
  int? account,
  String? merchant,
  String? note,
  String? category,
  bool selfTransfer = false,
}) => Transaction(
  id: ++_id,
  amountPaise: rs * 100,
  currency: 'INR',
  direction: d,
  accountId: account,
  merchant: merchant,
  note: note,
  status: TransactionStatus.confirmed,
  categoryName: category,
  userCorrected: false,
  fingerprint: 'f$_id',
  occurredAt: at,
  createdAt: at,
  selfTransfer: selfTransfer,
  shared: false,
);

Account acct(int id, AccountKind kind) => Account(
  id: id,
  kind: kind,
  last4: '000$id',
  status: AccountStatus.confirmed,
  currency: 'INR',
  createdAt: DateTime(2026, 11),
);

void main() {
  final accounts = {
    1: acct(1, AccountKind.savings),
    2: acct(2, AccountKind.savings),
    3: acct(3, AccountKind.creditCard),
  };
  final noon = DateTime(2026, 11, 20, 12);

  setUp(() => _id = 0);

  group('own account pairs', () {
    test('same amount out of one account and into another, minutes apart', () {
      final d = tx(5000, Direction.debit, noon, account: 1);
      final c = tx(
        5000,
        Direction.credit,
        noon.add(const Duration(minutes: 2)),
        account: 2,
      );
      final r = detectSelfTransfers([d, c], accounts);
      expect(r, hasLength(1));
      expect((r.single.transactionId, r.single.pairedId), (d.id, c.id));
      expect(r.single.reason, TransferReason.ownAccounts);
    });

    test('the credit arriving first still pairs', () {
      final c = tx(700, Direction.credit, noon, account: 2);
      final d = tx(
        700,
        Direction.debit,
        noon.add(const Duration(minutes: 30)),
        account: 1,
      );
      expect(detectSelfTransfers([c, d], accounts).single.pairedId, c.id);
    });

    test('near misses do not match', () {
      final base = tx(5000, Direction.debit, noon, account: 1);
      for (final other in [
        // same amount, days apart
        tx(
          5000,
          Direction.credit,
          noon.add(const Duration(days: 2)),
          account: 2,
        ),
        // outside the window
        tx(
          5000,
          Direction.credit,
          noon.add(const Duration(hours: 3)),
          account: 2,
        ),
        // different amount by one paisa
        Transaction(
          id: 999,
          amountPaise: 500001,
          currency: 'INR',
          direction: Direction.credit,
          accountId: 2,
          status: TransactionStatus.confirmed,
          userCorrected: false,
          fingerprint: 'x',
          occurredAt: noon,
          createdAt: noon,
          selfTransfer: false,
          shared: false,
        ),
        // same account both ways
        tx(5000, Direction.credit, noon, account: 1),
        // credit with no account
        tx(5000, Direction.credit, noon),
        // two debits
        tx(5000, Direction.debit, noon, account: 2),
      ]) {
        expect(detectSelfTransfers([base, other], accounts), isEmpty);
      }
    });

    test('a wider window is honoured', () {
      final d = tx(5000, Direction.debit, noon, account: 1);
      final c = tx(
        5000,
        Direction.credit,
        noon.add(const Duration(hours: 5)),
        account: 2,
      );
      expect(detectSelfTransfers([d, c], accounts), isEmpty);
      expect(
        detectSelfTransfers([d, c], accounts, window: const Duration(hours: 6)),
        hasLength(1),
      );
    });

    test('with two equal debits the closer credit gets matched, once each', () {
      final d1 = tx(900, Direction.debit, noon, account: 1);
      final d2 = tx(
        900,
        Direction.debit,
        noon.add(const Duration(minutes: 40)),
        account: 1,
      );
      final c = tx(
        900,
        Direction.credit,
        noon.add(const Duration(minutes: 41)),
        account: 2,
      );
      final r = detectSelfTransfers([d1, d2, c], accounts);
      expect(r, hasLength(1));
      expect(r.single.transactionId, d2.id);
    });

    test('already confirmed or in the Transfer category are left alone', () {
      final d = tx(100, Direction.debit, noon, account: 1, selfTransfer: true);
      final c = tx(100, Direction.credit, noon, account: 2);
      expect(detectSelfTransfers([d, c], accounts), isEmpty);
      final d2 = tx(
        100,
        Direction.debit,
        noon,
        account: 1,
        category: 'Transfer',
      );
      expect(detectSelfTransfers([d2, c], accounts), isEmpty);
    });
  });

  group('credit card bills', () {
    test('a debit that names a credit card bill', () {
      final d = tx(
        12000,
        Direction.debit,
        noon,
        account: 1,
        merchant: 'HDFC CREDIT CARD',
      );
      final r = detectSelfTransfers([d], accounts);
      expect(r.single.reason, TransferReason.cardBill);
      expect(r.single.pairedId, isNull);
    });

    test('a payment received on a credit card account', () {
      final c = tx(
        12000,
        Direction.credit,
        noon,
        account: 3,
        merchant: 'PAYMENT RECEIVED THANK YOU',
      );
      expect(
        detectSelfTransfers([c], accounts).single.reason,
        TransferReason.cardBill,
      );
    });

    test('a refund or reversal on a credit card is not a bill payment', () {
      for (final text in ['AMAZON REFUND', 'REVERSAL OF PAYMENT', 'CASHBACK']) {
        final c = tx(500, Direction.credit, noon, account: 3, merchant: text);
        expect(detectSelfTransfers([c], accounts), isEmpty, reason: text);
      }
    });

    test('a named merchant credit on a credit card is left alone', () {
      final c = tx(
        500,
        Direction.credit,
        noon,
        account: 3,
        merchant: 'FLIPKART',
      );
      expect(detectSelfTransfers([c], accounts), isEmpty);
    });

    test('a bank debit and the card credit pair up as two legs', () {
      final d = tx(8000, Direction.debit, noon, account: 1);
      final c = tx(
        8000,
        Direction.credit,
        noon.add(const Duration(minutes: 1)),
        account: 3,
      );
      final r = detectSelfTransfers([d, c], accounts);
      expect(r.single.reason, TransferReason.ownAccounts);
      expect(r.single.pairedId, c.id);
    });
  });

  group('wallet top ups', () {
    test('a debit that says wallet or top up', () {
      for (final text in ['PAYTM WALLET', 'Top-up', 'ADD MONEY']) {
        final d = tx(1000, Direction.debit, noon, account: 1, merchant: text);
        expect(
          detectSelfTransfers([d], accounts).single.reason,
          TransferReason.walletTopUp,
          reason: text,
        );
      }
    });

    test('an ordinary shop is not a wallet', () {
      final d = tx(1000, Direction.debit, noon, account: 1, merchant: 'SWIGGY');
      expect(detectSelfTransfers([d], accounts), isEmpty);
    });
  });
}
