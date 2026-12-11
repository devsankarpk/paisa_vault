import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Shown once, before the system microphone prompt (ADR 0006). Plain words about what the
/// microphone is used for and what is not kept.
class VoiceIntroScreen extends StatelessWidget {
  const VoiceIntroScreen({
    super.key,
    required this.onAllow,
    required this.onSkip,
  });

  final VoidCallback onAllow;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: onSkip,
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 48),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: PvColors.primary,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(Icons.mic_none, color: Colors.white),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'Add by voice',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Say a transaction, like "spent 450 on groceries at Reliance yesterday". '
                      'Paisa Vault fills in the form and you check it before saving.\n\n'
                      '• Your voice is turned into text on this phone only.\n'
                      '• Nothing is recorded, saved or sent anywhere.\n'
                      '• If this phone cannot do that, voice stays off and you can still type.',
                      style: TextStyle(fontSize: 16, height: 1.45),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: onAllow,
                        child: const Text('Continue'),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: onSkip,
                        child: const Text('Not now'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
