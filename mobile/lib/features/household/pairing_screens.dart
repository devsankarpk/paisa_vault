import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/screen_guard.dart';
import 'home_network.dart';
import 'pairing.dart';
import 'pairing_service.dart';
import 'providers.dart';

/// Saves the paired phone and tells the owner. Returns true when it was saved.
Future<bool> _save(WidgetRef ref, PairedPhone? phone) async {
  if (phone == null) return false;
  final repo = await ref.read(peerRepositoryProvider.future);
  final saved = await repo.add(phone.name, phone.publicKey);
  ref.invalidate(peersProvider);
  return saved != null;
}

/// The 6 digits and the question. The owner must check them against the other phone's screen.
class CodeCheck extends StatelessWidget {
  const CodeCheck({
    super.key,
    required this.code,
    required this.otherName,
    required this.onAnswer,
    this.waiting = false,
  });
  final String code;
  final String otherName;
  final void Function(bool match) onAnswer;
  final bool waiting;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Check the code with $otherName',
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      const SizedBox(height: 16),
      Text(
        '${code.substring(0, 3)} ${code.substring(3)}',
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 40,
          fontWeight: FontWeight.w800,
          letterSpacing: 4,
        ),
      ),
      const SizedBox(height: 16),
      const Text(
        'The same 6 digits must show on both phones. If they differ, someone else may be '
        'connected: choose "They differ" and start again.',
        textAlign: TextAlign.center,
        style: TextStyle(color: PvColors.muted, height: 1.4),
      ),
      const SizedBox(height: 20),
      if (waiting)
        const Center(child: CircularProgressIndicator())
      else ...[
        FilledButton(
          onPressed: () => onAnswer(true),
          child: const Text('They match'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => onAnswer(false),
          child: const Text('They differ'),
        ),
      ],
    ],
  );
}

enum _Stage { starting, waiting, check, saving, done, failed }

/// Phone A: shows the QR code and waits for the other phone to scan it.
class HostPairingScreen extends ConsumerStatefulWidget {
  const HostPairingScreen({super.key});

  @override
  ConsumerState<HostPairingScreen> createState() => _HostPairingScreenState();
}

class _HostPairingScreenState extends ConsumerState<HostPairingScreen> {
  PairingHost? _host;
  _Stage _stage = _Stage.starting;
  PairingOffer? _offer;
  String? _code;
  String _other = 'the other phone';
  String _message = '';

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final address = await findHomeAddress();
    if (address == null) {
      return _fail(
        'This phone is not on a Wi-Fi network. Connect to your home Wi-Fi and try again.',
      );
    }
    final name = await ref.read(deviceNameProvider.future);
    final host = PairingHost(
      identity: ref.read(householdIdentityProvider),
      name: name,
    );
    _host = host;
    try {
      final offer = await host.start(address);
      if (!mounted) return;
      setState(() {
        _offer = offer;
        _stage = _Stage.waiting;
      });
      final code = await host.joined;
      if (!mounted) return;
      setState(() {
        _code = code;
        _other = host.joinerName ?? _other;
        _stage = _Stage.check;
      });
      final phone = await host.result;
      if (!mounted) return;
      setState(() => _stage = _Stage.saving);
      final saved = await _save(ref, phone);
      if (!mounted) return;
      if (saved) {
        setState(() {
          _stage = _Stage.done;
          _message = 'Paired with ${phone!.name}.';
        });
      } else {
        _fail('Pairing was cancelled. Nothing was saved.');
      }
    } catch (_) {
      if (mounted && _stage != _Stage.done) {
        _fail('Pairing did not finish. Nothing was saved. Try again.');
      }
    }
  }

  void _fail(String why) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.failed;
      _message = why;
    });
  }

  @override
  void dispose() {
    unawaited(_host?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SecureScreen(
    child: Scaffold(
      appBar: AppBar(
        title: const Text(
          'Show my QR code',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          switch (_stage) {
            _Stage.starting => const Center(child: CircularProgressIndicator()),
            _Stage.waiting => Column(
              children: [
                const Text(
                  'On the other phone choose "Scan their QR code" and point it here. '
                  'Keep this screen to yourself: anyone who scans it can try to pair.',
                  textAlign: TextAlign.center,
                  style: TextStyle(height: 1.4),
                ),
                const SizedBox(height: 16),
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: QrImageView(
                    data: _offer!.toQrText(),
                    size: 260,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Works once, for 3 minutes.',
                  style: TextStyle(color: PvColors.muted),
                ),
              ],
            ),
            _Stage.check => CodeCheck(
              code: _code!,
              otherName: _other,
              onAnswer: (m) {
                _host?.decide(m);
              },
            ),
            _Stage.saving => const Center(child: CircularProgressIndicator()),
            _Stage.done || _Stage.failed => Column(
              children: [
                Text(
                  _message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, height: 1.4),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ],
            ),
          },
        ],
      ),
    ),
  );
}

/// Phone B: scans the other phone's QR code.
class ScanPairingScreen extends ConsumerStatefulWidget {
  const ScanPairingScreen({super.key});

  @override
  ConsumerState<ScanPairingScreen> createState() => _ScanPairingScreenState();
}

class _ScanPairingScreenState extends ConsumerState<ScanPairingScreen> {
  final _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  JoinedPairing? _joined;
  _Stage _stage = _Stage.waiting;
  String _message = '';
  bool _busy = false;

  @override
  void dispose() {
    _joined?.cancel();
    unawaited(_camera.dispose());
    super.dispose();
  }

  Future<void> _onCode(BarcodeCapture capture) async {
    if (_busy || _stage != _Stage.waiting) return;
    final text = capture.barcodes
        .map((b) => b.rawValue)
        .whereType<String>()
        .firstOrNull;
    if (text == null) return;
    final offer = PairingOffer.parse(text);
    if (offer == null) {
      setState(() => _message = 'That is not a Paisa Vault pairing code.');
      return;
    }
    _busy = true;
    setState(() {
      _stage = _Stage.starting;
      _message = '';
    });
    try {
      final name = await ref.read(deviceNameProvider.future);
      final joined = await PairingJoiner(
        identity: ref.read(householdIdentityProvider),
        name: name,
      ).join(offer);
      if (!mounted) {
        joined.cancel();
        return;
      }
      await _camera.stop();
      setState(() {
        _joined = joined;
        _stage = _Stage.check;
      });
    } on PairingException catch (e) {
      _fail(
        'Could not pair: ${e.reason}. Both phones must be on the same Wi-Fi.',
      );
    } catch (_) {
      _fail('Could not pair. Both phones must be on the same Wi-Fi.');
    } finally {
      _busy = false;
    }
  }

  Future<void> _answer(bool match) async {
    final joined = _joined!;
    setState(() => _stage = _Stage.saving);
    final phone = await joined.confirm(match);
    final saved = await _save(ref, phone);
    if (!mounted) return;
    setState(() {
      _stage = saved ? _Stage.done : _Stage.failed;
      _message = saved
          ? 'Paired with ${phone!.name}.'
          : 'Pairing was cancelled. Nothing was saved.';
    });
  }

  void _fail(String why) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.failed;
      _message = why;
    });
  }

  @override
  Widget build(BuildContext context) => SecureScreen(
    child: Scaffold(
      appBar: AppBar(
        title: const Text(
          'Scan their QR code',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: switch (_stage) {
        _Stage.waiting => Column(
          children: [
            Expanded(
              child: MobileScanner(controller: _camera, onDetect: _onCode),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _message.isEmpty
                    ? 'Point the camera at the QR code on the other phone.'
                    : _message,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        _Stage.starting ||
        _Stage.saving => const Center(child: CircularProgressIndicator()),
        _Stage.check => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            CodeCheck(
              code: _joined!.code,
              otherName: _joined!.phone.name,
              onAnswer: _answer,
            ),
          ],
        ),
        _Stage.done || _Stage.failed => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                _message,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, height: 1.4),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      },
    ),
  );
}
