import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'model_downloader.dart';
import 'model_status.dart';

/// Plain-words text for each way a download can stop.
String downloadFailureText(DownloadFailure? f) => switch (f) {
  DownloadFailure.noSpace =>
    'Not enough free space. Free up about 1.5 GB and try again.',
  DownloadFailure.network => 'The connection stopped. Check your internet and try again. The download continues where it stopped.',
  DownloadFailure.server =>
    'The download server did not answer. Please try again later.',
  DownloadFailure.corrupt =>
    'The file did not pass the safety check and was removed. Please try again.',
  DownloadFailure.badAddress ||
  DownloadFailure.notAvailable => 'The download is not available right now.',
  _ => 'The download stopped. Please try again.',
};

String megabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);

class _Page {
  const _Page(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;
}

const _pages = [
  _Page(
    Icons.auto_awesome_outlined,
    'Why a small AI model?',
    'Bank messages are written in many different styles. A small AI model reads each one and '
        'works out the shop and the category, so you do not have to type them.',
  ),
  _Page(
    Icons.lock_outline,
    'It stays on your phone',
    'The model runs on this phone. Your messages are never sent anywhere. There is no account '
        'and no server.\n\nDownloading the model is the only time Paisa Vault uses the internet.',
  ),
  _Page(
    Icons.download_outlined,
    'What to expect',
    'It is about 1.4 GB, a one-time download. On Wi-Fi it takes a few minutes. You need about '
        '1.5 GB of free space.\n\nKeep the app open while it downloads. If it stops, it continues '
        'where it left off.',
  ),
  _Page(
    Icons.schedule_outlined,
    'You can also do this later',
    'Without the model the app still works. Amount, bank, card, date and direction are read '
        'without it. Shop names and categories are less accurate until you download it.\n\n'
        'You can download it any time from Settings.',
  ),
];

/// First run: explains the model in a few short pages, then lets the user download it or not.
/// [video] is a slot for a short explainer video later; nothing is shown there until one is given.
class ModelIntroScreen extends ConsumerStatefulWidget {
  const ModelIntroScreen({super.key, required this.onDone, this.video});

  /// Called when the user is finished: after Not now, or once the model is installed.
  final VoidCallback onDone;
  final Widget? video;

  @override
  ConsumerState<ModelIntroScreen> createState() => _ModelIntroScreenState();
}

class _ModelIntroScreenState extends ConsumerState<ModelIntroScreen> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() => _controller.nextPage(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
  );

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(modelStatusProvider);
    final working =
        status.phase == ModelPhase.downloading ||
        status.phase == ModelPhase.verifying ||
        status.phase == ModelPhase.failed ||
        status.phase == ModelPhase.ready;
    final last = _index == _pages.length - 1;
    return Scaffold(
      body: SafeArea(
        child: working
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: ModelProgressView(onDone: widget.onDone),
              )
            : Column(
                children: [
                  Expanded(
                    child: PageView.builder(
                      controller: _controller,
                      itemCount: _pages.length,
                      onPageChanged: (i) => setState(() => _index = i),
                      itemBuilder: (_, i) => SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 8),
                        child: _PageBody(
                          _pages[i],
                          video: i == 0 ? widget.video : null,
                        ),
                      ),
                    ),
                  ),
                  Semantics(
                    label: 'Page ${_index + 1} of ${_pages.length}',
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < _pages.length; i++)
                          Container(
                            margin: const EdgeInsets.all(4),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i == _index
                                  ? PvColors.primary
                                  : PvColors.dotBorder,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                    child: Column(
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: last
                                ? () => ref
                                      .read(modelStatusProvider.notifier)
                                      .download()
                                : _next,
                            child: Text(
                              last ? 'Download now (about 1.4 GB)' : 'Next',
                            ),
                          ),
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton(
                            onPressed: widget.onDone,
                            child: const Text('Not now'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PageBody extends StatelessWidget {
  const _PageBody(this.page, {this.video});
  final _Page page;
  final Widget? video;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: PvColors.primary,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Icon(page.icon, color: Colors.white),
        ),
        const SizedBox(height: 24),
        Text(
          page.title,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        if (video != null) ...[video!, const SizedBox(height: 16)],
        Text(page.body, style: const TextStyle(fontSize: 16, height: 1.45)),
      ],
    );
  }
}

/// Progress, success and failure of the download, with the buttons that fit each.
class ModelProgressView extends ConsumerWidget {
  const ModelProgressView({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(modelStatusProvider);
    final notifier = ref.read(modelStatusProvider.notifier);
    final (String title, String body) = switch (status.phase) {
      ModelPhase.downloading => (
        'Downloading the model',
        '${megabytes(status.done)} of ${megabytes(status.total)} MB. '
            'Keep the app open. If it stops, it continues where it left off.',
      ),
      ModelPhase.verifying => (
        'Checking the file',
        'Making sure the file is complete and unchanged.',
      ),
      ModelPhase.ready => (
        'Model installed',
        'Shop names and categories will now be filled in automatically. '
            'Messages already waiting will be updated.',
      ),
      ModelPhase.failed => (
        'Download stopped',
        downloadFailureText(status.failure),
      ),
      _ => ('On-device model', 'Not installed.'),
    };
    final busy =
        status.phase == ModelPhase.downloading ||
        status.phase == ModelPhase.verifying;
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),
            if (busy)
              Semantics(
                label: 'Download progress',
                value: '${(status.fraction * 100).round()} percent',
                child: LinearProgressIndicator(
                  value: status.phase == ModelPhase.verifying
                      ? null
                      : status.fraction,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            if (busy) const SizedBox(height: 8),
            if (status.phase == ModelPhase.downloading)
              Text(
                '${(status.fraction * 100).round()}%',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: 8),
            Text(body, style: const TextStyle(fontSize: 16, height: 1.45)),
            const SizedBox(height: 24),
            if (status.phase == ModelPhase.ready)
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: onDone,
                  child: const Text('Continue'),
                ),
              ),
            if (status.phase == ModelPhase.failed) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: notifier.download,
                  child: const Text('Try again'),
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: onDone,
                  child: const Text('Not now'),
                ),
              ),
            ],
            if (busy)
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: notifier.cancel,
                  child: const Text('Cancel'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Reached from the list banner and Settings: the model's status, and download or delete.
class ModelScreen extends ConsumerWidget {
  const ModelScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(modelStatusProvider);
    final manifest = ref.watch(modelManifestProvider);
    final notifier = ref.read(modelStatusProvider.notifier);
    final installed = status.phase == ModelPhase.ready;
    final working =
        status.phase == ModelPhase.downloading ||
        status.phase == ModelPhase.verifying ||
        status.phase == ModelPhase.failed;
    return Scaffold(
      appBar: AppBar(
        title: const Text('On-device model'),
        backgroundColor: PvColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: working
              ? ModelProgressView(onDone: () => Navigator.of(context).pop())
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        installed ? 'Installed' : 'Not installed',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        installed
                            ? 'The model runs on this phone and fills in shop names and '
                                  'categories. Deleting it frees about 1.4 GB. The app keeps '
                                  'working; shop names and categories get less accurate.'
                            : 'Without the model the app still works, but shop names and '
                                  'categories are less accurate. The model is about 1.4 GB. '
                                  'Downloading it is the only time the app uses the internet, '
                                  'and your messages are never sent anywhere.',
                        style: const TextStyle(fontSize: 16, height: 1.45),
                      ),
                      const SizedBox(height: 24),
                      if (!installed && manifest.canDownload)
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: notifier.download,
                            child: const Text('Download (about 1.4 GB)'),
                          ),
                        ),
                      if (!installed && !manifest.canDownload)
                        const Text('The download is not available yet.'),
                      if (installed)
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: notifier.delete,
                            child: const Text('Delete the model'),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
