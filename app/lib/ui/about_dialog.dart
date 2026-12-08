import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/app_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:material_ui/material_ui.dart' hide Step;

const _tokenHelpUrl = 'https://github.com/settings/personal-access-tokens/new';

/// Shown above the task list when a newer release is available.
class UpdateBanner extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(updateProvider);
    final release = updates.available;
    if (release == null) return const SizedBox.shrink();
    final controller = ref.read(updateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: const Key('update-banner'),
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.system_update_alt, color: scheme.onPrimaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  updates.installing
                      ? 'Downloading Focus Tasks ${release.version}…'
                      : 'Focus Tasks ${release.version} is available.',
                  style: TextStyle(color: scheme.onPrimaryContainer),
                ),
              ),
              if (updates.installing)
                SizedBox(
                  width: 120,
                  child: LinearProgressIndicator(
                    key: const Key('update-progress'),
                    value: updates.progress,
                  ),
                )
              else ...[
                TextButton(
                  onPressed: () => unawaited(controller.skip()),
                  child: const Text('Skip this version'),
                ),
                _InstallButton(controller: controller),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Install" (download and run the installer in the app) where possible,
/// otherwise "Download" (open it in the browser).
class _InstallButton extends StatelessWidget {
  const new({required this.controller});

  final UpdateController controller;

  @override
  Widget build(BuildContext context) => controller.canInstall
      ? FilledButton(
          key: const Key('update-install'),
          onPressed: () => unawaited(controller.install()),
          child: const Text('Install'),
        )
      : FilledButton(
          key: const Key('update-download'),
          onPressed: controller.download,
          child: const Text('Download'),
        );
}

Future<void> showAboutAndUpdates(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _AboutDialog());

class _AboutDialog extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_AboutDialog> createState() => _AboutDialogState();
}

class _AboutDialogState extends ConsumerState<_AboutDialog> {
  final _token = TextEditingController();
  bool _editingToken = false;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  String _status(UpdateState s, AppVersion? current, Clock clock) {
    if (s.installing) {
      final p = s.progress;
      return p == null
          ? 'Downloading the update…'
          : 'Downloading the update… ${(p * 100).round()} %';
    }
    if (s.checking) return 'Checking…';
    if (s.error case final e?) return e;
    if (s.available case final r?) {
      return ref.read(builtFromSourceProvider)
          ? 'Version ${r.version} is available. Update with '
                '$sourceUpdateCommand in your checkout.'
          : 'Version ${r.version} is available.';
    }
    if (!s.hasToken) {
      return 'Automatic checks are off (the repository is private). '
          '"Check for updates" opens the Releases page.';
    }
    final when = s.lastChecked == null
        ? 'not checked yet'
        : 'checked ${formatReminder(s.lastChecked!, clock)}';
    final latest = s.latest?.version;
    if (latest == null) return 'No releases published yet ($when).';
    return current != null && latest > current
        ? 'Version $latest was skipped ($when).'
        : "You're up to date ($when).";
  }

  @override
  Widget build(BuildContext context) {
    final updates = ref.watch(updateProvider);
    final controller = ref.read(updateProvider.notifier);
    final version = ref.watch(appVersionProvider).value;
    final startup = ref.watch(startupProvider);
    final startupSupported = ref.watch(launchAtLoginProvider).isSupported;
    final heading = Theme.of(context).textTheme.titleSmall;

    return AlertDialog(
      title: const Text('About Focus Tasks'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Version ${version ?? '…'}',
              key: const Key('about-version'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('startup-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Start Focus Tasks when I sign in'),
              subtitle: const Text('Starts quietly in the tray'),
              value: startup,
              onChanged: startupSupported
                  ? (v) => unawaited(
                      ref.read(startupProvider.notifier).setEnabled(enabled: v),
                    )
                  : null,
            ),
            const Divider(height: 24),
            Text('Updates', style: heading),
            const SizedBox(height: 6),
            Text(
              _status(updates, version, ref.watch(clockProvider)),
              key: const Key('update-status'),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('update-check'),
                  onPressed: updates.checking
                      ? null
                      : () => unawaited(controller.check(manual: true)),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Check for updates'),
                ),
                if (updates.available != null && !updates.installing) ...[
                  _InstallButton(controller: controller),
                  TextButton(
                    onPressed: () => unawaited(controller.skip()),
                    child: const Text('Skip this version'),
                  ),
                ],
                TextButton(
                  onPressed: controller.openReleasesPage,
                  child: const Text('Releases page'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_editingToken)
              TextButton.icon(
                key: const Key('token-edit'),
                onPressed: () => setState(() => _editingToken = true),
                icon: const Icon(Icons.key, size: 18),
                label: Text(
                  updates.hasToken
                      ? 'Change or remove the GitHub token'
                      : 'Turn on automatic checks with a GitHub token…',
                ),
              )
            else ...[
              Text(
                'Create a fine-grained token: Repository access → Only '
                'select repositories → focus-tasks; Permissions → Contents: '
                'Read-only. It is stored in $secretStoreName. Leave '
                'empty and save to remove it.',
              ),
              TextButton(
                onPressed: () =>
                    ref.read(urlLauncherProvider).open(_tokenHelpUrl),
                child: const Text('Open the token page on GitHub'),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('token-field'),
                      controller: _token,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'GitHub token',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('token-save'),
                    onPressed: () async {
                      await controller.setToken(_token.text);
                      if (mounted) setState(() => _editingToken = false);
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
