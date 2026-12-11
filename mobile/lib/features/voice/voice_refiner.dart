import 'dart:async';

import '../../services/llm_engine.dart';
import '../pipeline/model_reply.dart';
import '../pipeline/rule_extractor.dart' show looksLikeBankName;
import 'voice_parser.dart';
import 'voice_prompt.dart';

/// Lets the downloaded model fill in what the rules could not read: a merchant or a category.
/// It never changes the amount, date, direction or bank, and it never replaces something the
/// rules already found. Without a model, or on any failure, the rules result is returned as is.
class VoiceRefiner {
  VoiceRefiner(
    this._engineFactory, {
    this.timeout = const Duration(seconds: 20),
    this.log,
  });

  final Future<LlmEngine?> Function()? _engineFactory;
  final Duration timeout;

  /// Short event codes only. Never the spoken words.
  final Future<void> Function(String event)? log;

  /// True when a model could add something: the rules left the merchant or category empty.
  bool wouldHelp(VoiceDraft draft) =>
      draft.merchant == null || draft.categoryName == null;

  Future<VoiceDraft> refine(
    String spoken,
    VoiceDraft draft,
    List<String> categories,
  ) async {
    final factory = _engineFactory;
    if (factory == null || !wouldHelp(draft) || spoken.trim().isEmpty) {
      return draft;
    }
    LlmEngine? engine;
    try {
      return await _run(
        factory,
        spoken,
        draft,
        categories,
        (e) => engine = e,
      ).timeout(timeout);
    } on Object catch (e) {
      await log?.call('voice_refine_failed error=${e.runtimeType}');
      return draft;
    } finally {
      try {
        await engine?.dispose();
      } on Object {
        // Nothing useful to do if the engine will not close.
      }
    }
  }

  Future<VoiceDraft> _run(
    Future<LlmEngine?> Function() factory,
    String spoken,
    VoiceDraft draft,
    List<String> categories,
    void Function(LlmEngine) hold,
  ) async {
    final engine = await factory();
    if (engine == null) return draft;
    hold(engine);
    final watch = Stopwatch()..start();
    final reply = parseModelReply(
      await engine.generate(buildVoicePrompt(spoken, categories)),
      categories: categories,
    );
    if (reply == null) {
      await log?.call('voice_refine_invalid');
      return draft;
    }
    final merchant =
        draft.merchant == null && _usableMerchant(reply.merchant, spoken)
        ? reply.merchant
        : null;
    final category = draft.categoryName == null ? reply.category : null;
    await log?.call(
      'voice_refined merchant=${merchant != null} category=${category != null} '
      'ms=${watch.elapsedMilliseconds} prompt=$voicePromptVersion',
    );
    return draft.copyWith(merchant: merchant, categoryName: category);
  }

  /// The merchant must really have been said (as the amount must appear in an SMS), must not be
  /// a bank, and must not be a category word.
  static bool _usableMerchant(String? name, String spoken) {
    if (name == null || name.trim().isEmpty) return false;
    if (looksLikeBankName(name)) return false;
    return spoken.toLowerCase().contains(name.trim().toLowerCase());
  }
}
