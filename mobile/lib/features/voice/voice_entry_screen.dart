import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../categories/providers.dart';
import '../transactions/add_cash_screen.dart';
import 'providers.dart';
import 'speech_service.dart';
import 'voice_intro_screen.dart';
import 'voice_parser.dart';

const _introSeenKey = 'pv_voice_intro_seen';

enum _Stage { checking, intro, preparing, listening, problem }

/// Say a transaction; the Add form opens filled in. Nothing is saved here and nothing is
/// stored: the words stay in memory until this screen closes (ADR 0006).
class VoiceEntryScreen extends ConsumerStatefulWidget {
  const VoiceEntryScreen({
    super.key,
    this.sentenceGap = const Duration(milliseconds: 2000),
  });

  /// Silence, after the recogniser has paused, before the sentence counts as finished.
  /// The phone's recogniser often ends a turn at a short breath, so we keep listening.
  final Duration sentenceGap;

  @override
  ConsumerState<VoiceEntryScreen> createState() => _VoiceEntryScreenState();
}

class _VoiceEntryScreenState extends ConsumerState<VoiceEntryScreen> {
  _Stage _stage = _Stage.checking;
  SpeechStatus? _status;
  String _words = '';
  String? _error;
  StreamSubscription<SpeechEvent>? _sub;
  bool _finishing = false;
  String _committed = ''; // words from earlier turns of the same sentence
  Timer? _gap;
  Timer?
  _quiet; // backstop: words heard, then nothing at all from the recogniser
  // Read once at the start: `ref` cannot be used inside dispose.
  late final SpeechService _speech;

  @override
  void initState() {
    super.initState();
    _speech = ref.read(speechServiceProvider);
    _begin();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _gap?.cancel();
    _quiet?.cancel();
    // The recogniser is released, so the microphone is not left open.
    unawaited(_speech.cancel());
    super.dispose();
  }

  Future<void> _begin() async {
    final seen =
        await ref.read(secretStoreProvider).read(_introSeenKey) == 'true';
    if (!mounted) return;
    if (seen) {
      await _prepare();
    } else {
      setState(() => _stage = _Stage.intro);
    }
  }

  Future<void> _allow() async {
    await ref.read(secretStoreProvider).write(_introSeenKey, 'true');
    if (!mounted) return;
    await _prepare();
  }

  Future<void> _prepare() async {
    setState(() => _stage = _Stage.preparing);
    final status = await _speech.prepare();
    if (!mounted) return;
    if (status != SpeechStatus.ready) {
      setState(() {
        _status = status;
        _stage = _Stage.problem;
      });
      return;
    }
    _listen();
  }

  void _listen() {
    _committed = '';
    setState(() {
      _stage = _Stage.listening;
      _words = '';
      _error = null;
      _finishing = false;
    });
    _startTurn();
  }

  String _join(String heard) =>
      [_committed, heard.trim()].where((x) => x.isNotEmpty).join(' ');

  /// One recogniser turn. When the phone ends a turn at a pause, the words are kept and
  /// listening restarts; the sentence is only finished after [VoiceEntryScreen.sentenceGap]
  /// of real silence, or when the user taps the mic.
  void _startTurn() {
    _sub?.cancel();
    _quiet?.cancel();
    var last = '';
    void turnEnded() {
      _quiet?.cancel();
      if (!mounted || _stage != _Stage.listening || _finishing) return;
      if (last.trim().isNotEmpty) _committed = _join(last);
      last = '';
      _gap?.cancel();
      if (_committed.isEmpty) return;
      _gap = Timer(widget.sentenceGap, () {
        if (mounted && _stage == _Stage.listening && !_finishing) {
          unawaited(_finish());
        }
      });
      _startTurn(); // keep the microphone open for the rest of the sentence
    }

    _sub = _speech.listen().listen(
      (e) {
        if (!mounted || _stage != _Stage.listening) return;
        if (e.error != null) {
          if (_committed.isNotEmpty && _gap != null) {
            return; // silence after a complete sentence is not a problem
          }
          if (last.trim().isNotEmpty) {
            // Words were heard and then the recogniser gave up (timeout, no match). Use them
            // instead of throwing the sentence away.
            turnEnded();
            return;
          }
          _gap?.cancel();
          setState(() {
            _error = e.error;
            _finishing = false;
          });
          return;
        }
        if (e.words.trim().isNotEmpty) _gap?.cancel(); // still talking
        last = e.words;
        _quiet?.cancel();
        if (e.words.trim().isNotEmpty && !e.isFinal) {
          // Some phones never send the final result. Silence this long means the sentence is done.
          _quiet = Timer(
            widget.sentenceGap + const Duration(seconds: 3),
            turnEnded,
          );
        }
        setState(() => _words = _join(e.words));
        if (e.isFinal) turnEnded();
      },
      onDone: () {
        if (last.trim().isNotEmpty) turnEnded();
      },
    );
  }

  Future<void> _stopTapped() async {
    _gap?.cancel();
    setState(() => _finishing = true);
    await _speech.stop();
    // The recogniser sends a final result after stop. If it does not, use what was heard.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted || _stage != _Stage.listening) return;
    if (_words.trim().isNotEmpty) {
      unawaited(_finish());
    } else {
      setState(() {
        _error = 'no_speech';
        _finishing = false;
      });
    }
  }

  Future<void> _finish() async {
    if (_stage != _Stage.listening || _words.trim().isEmpty) return;
    _gap?.cancel();
    _stage = _Stage.preparing; // guards against a second final result
    final words = _words.trim();
    final categories = namesOrDefault(ref.read(categoryNamesProvider));
    var draft = parseSpoken(
      words,
      now: ref.read(clockProvider).now(),
      categories: categories,
    );
    final refiner = ref.read(voiceRefinerProvider);
    // The form opens at once with what the rules read. If a downloaded model could add the
    // merchant or category, it works in the background and fills them in when ready.
    final Future<VoiceDraft>? refining = refiner.wouldHelp(draft)
        ? refiner.refine(words, draft, categories)
        : null;
    if (!mounted) return;
    _openForm(
      (_) => AddCashScreen(voice: draft, heard: words, refining: refining),
    );
  }

  /// Swaps this screen for the form. It replaces this screen's own route, never whatever happens
  /// to be on top, so the Transactions list always stays underneath and Back always works.
  void _openForm(WidgetBuilder builder) {
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    final next = MaterialPageRoute<void>(builder: builder);
    if (route != null && route.isActive) {
      nav.replace(oldRoute: route, newRoute: next);
    } else {
      unawaited(nav.push(next));
    }
  }

  String _problemText(SpeechStatus s) => switch (s) {
    SpeechStatus.micDenied =>
      'The microphone is turned off for Paisa Vault. Turn it on in the phone settings, '
          'or add the transaction by hand.',
    SpeechStatus.noOfflineSupport =>
      'This phone cannot turn speech into text without the internet, and Paisa Vault '
          'never sends your voice anywhere. On Android 12 or newer, install the offline '
          'English speech pack in the phone settings. Until then, add transactions by hand.',
    _ => 'Voice is not available on this phone right now. You can add the transaction by hand.',
  };

  String _errorText(String code) => switch (code) {
    'no_speech' => 'I did not hear anything. Tap the microphone and try again.',
    'permission' => 'The microphone is turned off for Paisa Vault.',
    'needs_network' => 'This phone needs the internet for speech. Paisa Vault does not use it, so voice stopped.',
    _ => 'Something went wrong. Tap the microphone and try again.',
  };

  void _byHand() => _openForm((_) => const AddCashScreen());

  @override
  Widget build(BuildContext context) {
    if (_stage == _Stage.intro) {
      return VoiceIntroScreen(
        onAllow: _allow,
        onSkip: () => Navigator.of(context).pop(),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add by voice'),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        // Scrolls when the text is large, so nothing is cut off at the biggest text size.
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 48),
              child: IntrinsicHeight(child: _body()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() => switch (_stage) {
    _Stage.checking ||
    _Stage.preparing => const Center(child: CircularProgressIndicator()),
    _Stage.problem => _problem(),
    _ => _listening(),
  };

  Widget _problem() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      const Icon(Icons.mic_off_outlined, size: 48),
      const SizedBox(height: 16),
      Text(
        _problemText(_status!),
        style: const TextStyle(fontSize: 16, height: 1.45),
      ),
      const SizedBox(height: 24),
      FilledButton(onPressed: _byHand, child: const Text('Add by hand')),
    ],
  );

  Widget _listening() {
    final live = _error == null;
    return Column(
      children: [
        const Spacer(),
        Semantics(
          button: true,
          label: live ? 'Stop listening' : 'Start listening',
          child: InkResponse(
            onTap: live ? (_finishing ? null : _stopTapped) : _listen,
            radius: 64,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: live ? PvColors.primary : PvColors.muted,
                shape: BoxShape.circle,
              ),
              child: Icon(
                live ? Icons.stop_rounded : Icons.mic,
                color: Colors.white,
                size: 44,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          live
              ? (_finishing ? 'Finishing...' : 'Listening... tap to finish')
              : _errorText(_error!),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        Text(
          _words.isEmpty
              ? 'Try: "spent 450 on groceries at Reliance yesterday"'
              : '"$_words"',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            height: 1.4,
            color: _words.isEmpty ? PvColors.muted : PvColors.ink,
          ),
        ),
        const Spacer(),
        TextButton(
          onPressed: _byHand,
          child: const Text('Add by hand instead'),
        ),
      ],
    );
  }
}
