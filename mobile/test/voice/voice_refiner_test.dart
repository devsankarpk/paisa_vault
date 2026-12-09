import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paisa_vault/features/transactions/transaction_repository.dart';
import 'package:paisa_vault/features/voice/voice_parser.dart';
import 'package:paisa_vault/features/voice/voice_prompt.dart';
import 'package:paisa_vault/features/voice/voice_refiner.dart';
import 'package:paisa_vault/services/llm_engine.dart';

class FakeEngine implements LlmEngine {
  FakeEngine(this.reply, {this.fail = false, this.hang = false});
  final String reply;
  final bool fail;
  final bool hang;
  String? prompt;
  bool disposed = false;

  @override
  String get modelId => 'fake';
  @override
  Future<void> load() async {}
  @override
  Future<String> generate(String p) async {
    prompt = p;
    if (fail) throw StateError('boom');
    if (hang) await Completer<void>().future;
    return reply;
  }

  @override
  Future<void> dispose() async => disposed = true;
}

final now = DateTime(2026, 12, 9, 15);
VoiceDraft rules(String s) =>
    parseSpoken(s, now: now, categories: defaultCategories);

void main() {
  final events = <String>[];
  setUp(events.clear);

  VoiceRefiner refinerWith(FakeEngine? e, {Duration? timeout}) => VoiceRefiner(
    e == null ? null : () async => e,
    timeout: timeout ?? const Duration(seconds: 5),
    log: (x) async => events.add(x),
  );

  test('fills a merchant and category the rules could not read', () async {
    final e = FakeEngine('{"merchant": "Raju", "category": "Food"}');
    final said = 'paid Raju 500 for lunch';
    final d = await refinerWith(e)
        .refine(said, rules('paid Raju 500'), defaultCategories);
    expect(d.merchant, 'Raju');
    expect(d.categoryName, 'Food');
    expect(d.amountPaise, 50000, reason: 'the model never touches the amount');
    expect(e.disposed, isTrue);
    expect(e.prompt, contains('Said: $said'));
    expect(
      events.single,
      startsWith('voice_refined merchant=true category=true'),
    );
    expect(
      events.join(),
      isNot(contains('Raju')),
      reason: 'the log never holds words',
    );
  });

  test('never replaces what the rules already found', () async {
    final e = FakeEngine('{"merchant": "Other Shop", "category": "Shopping"}');
    final d = rules('spent 100 on groceries at Reliance');
    final out = await refinerWith(e)
        .refine('spent 100 on groceries at Reliance', d, defaultCategories);
    // Nothing missing: the model is not even asked.
    expect(e.prompt, isNull);
    expect(out.merchant, 'Reliance');
    expect(out.categoryName, 'Groceries');
  });

  test('fills only what is missing', () async {
    final e = FakeEngine('{"merchant": "Big Bazaar", "category": "Shopping"}');
    final d = rules(
      'spent 100 at big bazaar',
    ); // merchant found, category missing
    final out = await refinerWith(e)
        .refine('spent 100 at big bazaar', d, defaultCategories);
    expect(out.merchant, 'Big Bazaar');
    expect(out.categoryName, 'Shopping');
  });

  test(
    'a merchant that was not said is refused (like the SMS amount check)',
    () async {
      final e = FakeEngine('{"merchant": "Amazon", "category": "Shopping"}');
      final out = await refinerWith(e).refine(
        'paid 500 for lunch',
        rules('paid 500 for lunch'),
        defaultCategories,
      );
      expect(out.merchant, isNull);
      expect(
        out.categoryName,
        'Food',
        reason: 'rules had lunch -> Food, model not trusted over it',
      );
    },
  );

  test('a bank is never taken as the merchant', () async {
    final e = FakeEngine('{"merchant": "HDFC Bank", "category": null}');
    final said = 'paid 500 HDFC Bank';
    final out = await refinerWith(e)
        .refine(said, rules(said), defaultCategories);
    expect(out.merchant, isNull);
  });

  test(
    'an invalid reply or a category outside the list keeps the rules result',
    () async {
      for (final reply in [
        'sorry',
        '{"merchant": "X", "category": "Pets"}',
        '{"amount": 5}',
      ]) {
        final e = FakeEngine(reply);
        final d = rules('paid 500');
        final out = await refinerWith(e)
            .refine('paid 500', d, defaultCategories);
        expect(out.merchant, isNull, reason: reply);
        expect(out.categoryName, isNull, reason: reply);
        expect(e.disposed, isTrue);
      }
    },
  );

  test('no model installed: unchanged, and nothing is asked', () async {
    final d = rules('paid 500');
    expect(
      await refinerWith(null).refine('paid 500', d, defaultCategories),
      same(d),
    );
    final none = VoiceRefiner(() async => null);
    expect(await none.refine('paid 500', d, defaultCategories), same(d));
  });

  test(
    'an engine that fails or hangs falls back to the rules result',
    () async {
      final d = rules('paid 500');
      final bad = FakeEngine('', fail: true);
      expect(
        await refinerWith(bad).refine('paid 500', d, defaultCategories),
        same(d),
      );
      expect(bad.disposed, isTrue);
      expect(events.single, startsWith('voice_refine_failed'));

      final slow = FakeEngine('', hang: true);
      final out = await refinerWith(
        slow,
        timeout: const Duration(milliseconds: 50),
      ).refine('paid 500', d, defaultCategories);
      expect(out, same(d));
      expect(slow.disposed, isTrue);
    },
  );

  test('the prompt lists only the user categories', () {
    final p = buildVoicePrompt('x', ['Food', 'Pets']);
    expect(p, contains('one of: Food, Pets.'));
    expect(p, endsWith('Said: x\n'));
  });
}
