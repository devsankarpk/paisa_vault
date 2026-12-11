import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/core/db/tables.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/voice/voice_parser.dart';

// Wednesday 9 December 2026. All sentences below are invented.
final now = DateTime(2026, 12, 9, 15, 30);
VoiceDraft p(String s, {List<String>? cats}) =>
    parseSpoken(s, now: now, categories: cats ?? defaultCategories);

void main() {
  group('amount', () {
    final cases = <String, int>{
      'spent 450 on food': 45000,
      'spent 499.50 on food': 49950,
      'spent rupees 1,250 on food': 125000,
      'spent four fifty on food': 45000,
      'spent four hundred fifty on food': 45000,
      'spent four hundred and fifty rupees': 45000,
      'spent twelve hundred on food': 120000,
      'spent two fifty on tea': 25000,
      'spent five thousand two hundred on rent': 520000,
      'spent 5 thousand on rent': 500000,
      'spent 1.5 lakh on shopping': 15000000,
      'spent two lakh fifty thousand': 25000000,
      'spent 2k on shopping': 200000,
      'spent a hundred on tea': 10000,
      'spent fifty rupees on tea': 5000,
      'spent twenty five on tea': 2500,
      'paid rs 75 for tea': 7500,
      'paid ₹300 for tea': 30000,
    };
    cases.forEach((sentence, paise) {
      test(sentence, () => expect(p(sentence).amountPaise, paise));
    });

    test(
      'no amount heard',
      () => expect(p('bought some tea').amountPaise, isNull),
    );
    test('a date number is not the amount', () {
      expect(p('paid 300 for tea on 5th december').amountPaise, 30000);
      expect(p('paid 3 days ago 300').amountPaise, 30000);
    });
    test('last four digits are not the amount', () {
      final d = p('paid 300 from HDFC card ending 4321');
      expect(d.amountPaise, 30000);
      expect(d.last4, '4321');
    });
  });

  group('direction', () {
    test(
      'debit by default',
      () => expect(p('spent 100').direction, Direction.debit),
    );
    test('credit words', () {
      expect(p('received 5000 from Ravi').direction, Direction.credit);
      expect(p('salary 50000 credited').direction, Direction.credit);
      expect(p('got paid 900').direction, Direction.credit);
      expect(p('refund 200 from Amazon').direction, Direction.credit);
    });
  });

  group('date', () {
    test('none spoken', () => expect(p('spent 100 on food').date, isNull));
    test(
      'today',
      () => expect(p('spent 100 today').date, DateTime(2026, 12, 9)),
    );
    test(
      'yesterday',
      () => expect(p('spent 100 yesterday').date, DateTime(2026, 12, 8)),
    );
    test(
      'day before yesterday',
      () => expect(
        p('spent 100 day before yesterday').date,
        DateTime(2026, 12, 7),
      ),
    );
    test('days ago', () => expect(p('spent 100 three days ago').date, isNull));
    test(
      'digits days ago',
      () => expect(p('spent 100 3 days ago').date, DateTime(2026, 12, 6)),
    );
    test('weekday', () {
      expect(p('spent 100 on Monday').date, DateTime(2026, 12, 7));
      expect(p('spent 100 last Friday').date, DateTime(2026, 12, 4));
    });
    test('same weekday: bare is today, last is a week ago', () {
      expect(p('spent 100 on Wednesday').date, DateTime(2026, 12, 9));
      expect(p('spent 100 last Wednesday').date, DateTime(2026, 12, 2));
    });
    test('day of month', () {
      expect(p('spent 100 on 5th').date, DateTime(2026, 12, 5));
      expect(p('spent 100 on the 5th of November').date, DateTime(2026, 11, 5));
      expect(p('spent 100 on 12 november').date, DateTime(2026, 11, 12));
      expect(p('spent 100 on december 3').date, DateTime(2026, 12, 3));
    });
    test('a day later this month means last month, never the future', () {
      expect(p('spent 100 on 20th').date, DateTime(2026, 11, 20));
      expect(p('spent 100 on 25 december').date, DateTime(2025, 12, 25));
    });
    test(
      'impossible date ignored',
      () => expect(p('spent 100 on 31st february').date, isNull),
    );
  });

  group('category', () {
    test('keyword', () {
      expect(p('spent 450 on groceries').categoryName, 'Groceries');
      expect(p('petrol 500').categoryName, 'Travel');
      expect(p('paid 900 for medicine').categoryName, 'Health');
      expect(p('lunch 150').categoryName, 'Food');
    });
    test("user's own category names win", () {
      expect(
        p('spent 100 on pets', cats: ['Pets', 'Food']).categoryName,
        'Pets',
      );
    });
    test('keyword ignored when the category is not in the list', () {
      expect(p('petrol 500', cats: ['Food']).categoryName, isNull);
    });
    test('credit words map to Income', () {
      expect(p('received salary 50000').categoryName, 'Income');
    });
  });

  group('merchant', () {
    test(
      'at',
      () => expect(
        p('spent 450 on groceries at Reliance yesterday').merchant,
        'Reliance',
      ),
    );
    test(
      'to',
      () => expect(
        p('paid 500 to raju stores yesterday').merchant,
        'Raju Stores',
      ),
    );
    test('from', () => expect(p('received 5000 from Ravi').merchant, 'Ravi'));
    test(
      'keeps mixed case',
      () => expect(p("spent 200 at McDonald's").merchant, "McDonald's"),
    );
    test('a bank after from is not a merchant', () {
      expect(p('paid 200 to Ramesh from HDFC').merchant, 'Ramesh');
      expect(p('paid 200 from HDFC').merchant, isNull);
    });
    test(
      'none spoken',
      () => expect(p('spent 450 on groceries').merchant, isNull),
    );
    test('stops at date and amount words', () {
      expect(p('spent 100 at big bazaar on monday').merchant, 'Big Bazaar');
    });
  });

  group('bank', () {
    test('plain', () {
      final d = p('paid 300 from HDFC');
      expect(d.bankCode, 'HDFC');
      expect(d.kind, AccountKind.savings);
    });
    test('credit and debit card', () {
      expect(p('paid 300 using SBI credit card').kind, AccountKind.creditCard);
      expect(p('paid 300 using SBI credit card').bankCode, 'SBI');
      expect(p('paid 300 from ICICI debit card').kind, AccountKind.debitCard);
    });
    test('a card without credit or debit leaves the choice to the form', () {
      final d = p('paid 300 on HDFC card');
      expect(d.bankCode, 'HDFC');
      expect(d.kind, isNull);
    });
    test('words that need "bank" after them', () {
      expect(p('paid 300 from yes bank').bankCode, 'YES');
      expect(p('paid 300 yes please').bankCode, isNull);
      expect(p('paid 300 from state bank').bankCode, 'SBI');
    });
    test('cash and upi', () {
      expect(p('paid 100 in cash').bankCode, isNull);
      expect(p('paid 100 by UPI').kind, AccountKind.upi);
    });
    test('last 4 only with a bank', () {
      expect(p('paid 100 ending 1234').last4, isNull);
    });
  });

  test('the full example sentence', () {
    final d = p('Spent four fifty on groceries at Reliance yesterday');
    expect(d.amountPaise, 45000);
    expect(d.direction, Direction.debit);
    expect(d.categoryName, 'Groceries');
    expect(d.merchant, 'Reliance');
    expect(d.date, DateTime(2026, 12, 8));
    expect(d.bankCode, isNull);
  });

  test('a bare scale word means one of it', () {
    expect(
      p('Received thousand rupees from friend HDFC Bank').amountPaise,
      100000,
    );
    expect(p('paid lakh rupees to Raju').amountPaise, 10000000);
    expect(p('received a thousand rupees').amountPaise, 100000);
  });

  test('UPI said or spelled out is understood, with or without a bank', () {
    expect(p('paid 500 to Raju by UPI').kind, AccountKind.upi);
    expect(p('paid U P I 300 to Raju').kind, AccountKind.upi);
    expect(p('paid 500 via UPI from HDFC').kind, AccountKind.upi);
    expect(p('paid 500 via UPI from HDFC').bankCode, 'HDFC');
  });

  test('empty and nonsense input do not throw', () {
    expect(p('').amountPaise, isNull);
    expect(p('   ').merchant, isNull);
    expect(p('hello there how are you').amountPaise, isNull);
  });
}
