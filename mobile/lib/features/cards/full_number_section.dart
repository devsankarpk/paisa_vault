import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../vault/card_secret_store.dart';
import '../vault/providers.dart';
import '../vault/unlock_dialog.dart';
import '../vault/vault_session.dart';

/// How long a revealed number stays on screen.
const revealSeconds = 45;

/// "Show full number" for one card. Needs PIN or biometrics, shows the number for
/// [revealSeconds], then hides it and closes the vault again.
class FullNumberSection extends ConsumerStatefulWidget {
  const FullNumberSection({super.key, required this.cardId});
  final int cardId;

  @override
  ConsumerState<FullNumberSection> createState() => _FullNumberSectionState();
}

class _FullNumberSectionState extends ConsumerState<FullNumberSection>
    with WidgetsBindingObserver {
  String? _number;
  final _codes = <CardCode, String?>{};
  bool _none = false;
  int _left = 0;
  Timer? _timer;
  Future<VaultSession>? _session; // set once the vault has been asked for

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _hide();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _lock();
    super.dispose();
  }

  Future<void> _lock() async => (await _session)?.lock();

  void _hide() {
    _timer?.cancel();
    _lock();
    if (mounted) {
      setState(() {
        _number = null;
        _codes.clear();
        _none = false;
      });
    }
  }

  void _countdown() {
    _timer?.cancel();
    _left = revealSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (--_left <= 0) {
        _hide();
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _show() async {
    _session ??= ref.read(vaultSessionProvider.future);
    if (!await unlockVault(context, ref)) return;
    final store = await ref.read(cardSecretStoreProvider.future);
    final n = await store.readNumber(widget.cardId);
    final codes = {
      for (final c in CardCode.values)
        c: await store.readCode(widget.cardId, c),
    };
    if (!mounted) return;
    setState(() {
      _number = n;
      _codes
        ..clear()
        ..addAll(codes);
      _none = n == null;
    });
    _countdown();
  }

  Future<void> _add() async {
    _timer?.cancel(); // the vault must stay open while the number is typed
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _NumberDialog(cardId: widget.cardId),
    );
    if (saved == true) await _show();
  }

  Future<void> _saveCode(CardCode code) async {
    _timer?.cancel(); // keep the vault open while the owner reads and types
    final info = _info[code]!;
    final go = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Save the ${info.name}?'),
        content: Text(info.warning),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Do not save'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('I understand, continue'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return _countdown();
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _CodeDialog(cardId: widget.cardId, code: code),
    );
    if (saved == true) {
      final store = await ref.read(cardSecretStoreProvider.future);
      final v = await store.readCode(widget.cardId, code);
      if (mounted) setState(() => _codes[code] = v);
    }
    _countdown();
  }

  Future<void> _removeCode(CardCode code) async {
    final store = await ref.read(cardSecretStoreProvider.future);
    await store.deleteCode(widget.cardId, code);
    if (mounted) setState(() => _codes[code] = null);
  }

  static const _info = {
    CardCode.cardPin: _CodeInfo(
      'card PIN',
      'Card PIN',
      'Most banks hold the cardholder responsible if a stored PIN is misused. '
          'It is kept encrypted in your private vault and shown only after your PIN, '
          'Face ID or fingerprint. Only save it if you accept that risk.',
    ),
    CardCode.mpin: _CodeInfo(
      'MPIN',
      'MPIN',
      'The MPIN opens your bank\'s mobile banking app. Anyone who learns it and has your '
          'phone or SIM may move money. It is kept encrypted in your private vault and shown '
          'only after your PIN, Face ID or fingerprint. Only save it if you accept that risk.',
    ),
    CardCode.upiPin: _CodeInfo(
      'UPI PIN',
      'UPI PIN',
      'The UPI PIN approves payments from your account. Anyone who learns it can pay out of '
          'your account. It is kept encrypted in your private vault and shown only after your '
          'PIN, Face ID or fingerprint. Only save it if you accept that risk.',
    ),
  };

  Widget _codeBlock(CardCode code) {
    final info = _info[code]!;
    final value = _codes[code];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Text(info.title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (value != null) ...[
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
          ),
          TextButton(
            onPressed: () => _removeCode(code),
            child: Text('Delete saved ${info.name}'),
          ),
        ] else ...[
          const Text(
            'Not saved. Saving it is optional.',
            style: TextStyle(color: PvColors.muted),
          ),
          TextButton(
            onPressed: () => _saveCode(code),
            child: Text('Save ${info.name}'),
          ),
        ],
      ],
    );
  }

  Widget _codeBlocks() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (final c in CardCode.values) _codeBlock(c)],
  );

  String _spaced(String n) =>
      RegExp(r'.{1,4}').allMatches(n).map((m) => m[0]).join(' ');

  @override
  Widget build(BuildContext context) {
    final n = _number;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Full card number',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (n != null) ...[
            Text(
              _spaced(n),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Hides in $_left seconds',
              style: const TextStyle(color: PvColors.muted),
            ),
            _codeBlocks(),
            TextButton(onPressed: _hide, child: const Text('Hide now')),
          ] else if (_none) ...[
            const Text(
              'No full number saved for this card.',
              style: TextStyle(color: PvColors.muted),
            ),
            TextButton(onPressed: _add, child: const Text('Add card number')),
            _codeBlocks(),
            TextButton(onPressed: _hide, child: const Text('Hide now')),
          ] else ...[
            const Text(
              'Needs your PIN, Face ID or fingerprint to show. The CVV is never stored.',
              style: TextStyle(color: PvColors.muted, height: 1.4),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _show,
              child: const Text('Show full number'),
            ),
          ],
        ],
      ),
    );
  }
}

class _NumberDialog extends ConsumerStatefulWidget {
  const _NumberDialog({required this.cardId});
  final int cardId;
  @override
  ConsumerState<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends ConsumerState<_NumberDialog> {
  final _ctl = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final store = await ref.read(cardSecretStoreProvider.future);
    final p = await store.saveNumber(widget.cardId, _ctl.text);
    if (!mounted) return;
    if (p == null) {
      Navigator.pop(context, true);
    } else {
      setState(
        () => _problem = switch (p) {
          NumberProblem.notDigits => 'Use digits only',
          NumberProblem.badLength => 'A card number has 12 to 19 digits',
          NumberProblem.failsCheck => 'This number does not look right',
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Full card number'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctl,
            keyboardType: TextInputType.number,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: InputDecoration(
              labelText: 'Card number',
              errorText: _problem,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Do not enter the CVV. This app never stores it.',
            style: TextStyle(color: PvColors.muted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class _CodeInfo {
  const _CodeInfo(this.name, this.title, this.warning);
  final String name;
  final String title;
  final String warning;
}

/// Asks for one numeric code: 4 to 6 digits, nothing else can be typed or pasted in.
class _CodeDialog extends ConsumerStatefulWidget {
  const _CodeDialog({required this.cardId, required this.code});
  final int cardId;
  final CardCode code;
  @override
  ConsumerState<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends ConsumerState<_CodeDialog> {
  final _ctl = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  String get _label => switch (widget.code) {
    CardCode.cardPin => 'Card PIN',
    CardCode.mpin => 'MPIN',
    CardCode.upiPin => 'UPI PIN',
  };

  String get _name => switch (widget.code) {
    CardCode.cardPin => 'card PIN',
    CardCode.mpin => 'MPIN',
    CardCode.upiPin => 'UPI PIN',
  };

  Future<void> _save() async {
    final store = await ref.read(cardSecretStoreProvider.future);
    final ok = await store.saveCode(widget.cardId, widget.code, _ctl.text);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _problem = 'A $_name has 4 to 6 digits');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_label),
      content: TextField(
        controller: _ctl,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        autofocus: true,
        decoration: InputDecoration(labelText: _label, errorText: _problem),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
