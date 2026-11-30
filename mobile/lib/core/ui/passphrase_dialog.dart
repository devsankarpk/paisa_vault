import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Asks for a passphrase. With [confirm] it asks twice and checks the length (for making a
/// file); without it, it asks once (for opening one). Nothing is stored.
class PassphraseDialog extends StatefulWidget {
  const PassphraseDialog({
    super.key,
    required this.confirm,
    required this.minLength,
  });
  final bool confirm;
  final int minLength;

  @override
  State<PassphraseDialog> createState() => PassphraseDialogState();
}

class PassphraseDialogState extends State<PassphraseDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _ok() {
    if (widget.confirm) {
      if (_a.text.length < widget.minLength) {
        setState(() => _error = 'Use at least ${widget.minLength} characters');
        return;
      }
      if (_a.text != _b.text) {
        setState(() => _error = 'The two passphrases do not match');
        return;
      }
    } else if (_a.text.isEmpty) {
      setState(() => _error = 'Enter the passphrase');
      return;
    }
    Navigator.pop(context, _a.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.confirm ? 'Choose a passphrase' : 'Enter the passphrase',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.confirm)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Write it down somewhere safe. It cannot be recovered.',
              style: TextStyle(color: PvColors.muted),
            ),
          ),
        TextField(
          controller: _a,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Passphrase'),
        ),
        if (widget.confirm)
          TextField(
            controller: _b,
            obscureText: true,
            decoration: InputDecoration(
              labelText: 'Repeat passphrase',
              errorText: _error,
            ),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: const TextStyle(color: PvColors.error)),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _ok, child: const Text('OK')),
    ],
  );
}
