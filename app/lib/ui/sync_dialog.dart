import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/sync_providers.dart';
import 'package:focus_tasks/services/platform_services.dart';
import 'package:focus_tasks/services/secret_store.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:material_ui/material_ui.dart' hide Step;

/// One-line sync status for tooltips and the dialog.
String syncStatusText(SyncStatus s, Clock clock) {
  switch (s.phase) {
    case SyncPhase.loading:
      return 'Loading sync settings…';
    case SyncPhase.off:
      return 'Local only (sync is off)';
    case SyncPhase.syncing:
      return 'Syncing…';
    case SyncPhase.error:
      return 'Sync problem: ${s.error ?? 'unknown error'}';
    case SyncPhase.idle:
      final last = s.lastSuccess;
      if (!s.hasToken) return 'Sync is on, but no token is set';
      if (last == null) return 'Not synced yet';
      final ago = clock.nowUtc().difference(last);
      if (ago < const Duration(minutes: 1)) return 'Synced just now';
      if (ago < const Duration(hours: 1)) {
        return 'Synced ${ago.inMinutes} min ago';
      }
      return 'Synced ${formatReminder(last, clock)}';
  }
}

IconData syncStatusIcon(SyncPhase phase) => switch (phase) {
  SyncPhase.loading || SyncPhase.off => Icons.cloud_off_outlined,
  SyncPhase.idle => Icons.cloud_done_outlined,
  SyncPhase.syncing => Icons.cloud_sync_outlined,
  SyncPhase.error => Icons.sync_problem,
};

/// Sidebar indicator; opens the Sync dialog.
class SyncStatusButton extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncProvider);
    return IconButton(
      key: const Key('sync-status'),
      tooltip: syncStatusText(status, ref.watch(clockProvider)),
      icon: Icon(
        syncStatusIcon(status.phase),
        color: status.phase == SyncPhase.error
            ? Theme.of(context).colorScheme.error
            : null,
      ),
      onPressed: () => unawaited(showSyncDialog(context)),
    );
  }
}

Future<void> showSyncDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _SyncDialog());

class _SyncDialog extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends ConsumerState<_SyncDialog> {
  late final SyncStatus _initial = ref.read(syncProvider);
  late bool _enabled = _initial.enabled;
  late final _url = TextEditingController(text: _initial.url);

  bool get _hasUrl => _url.text.trim().isNotEmpty;
  final _token = TextEditingController();
  bool _showToken = false;
  bool _busy = false;
  String? _testResult;
  bool _testOk = false;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  String? get _newToken =>
      _token.text.trim().isEmpty ? null : _token.text.trim();

  Future<void> _test() async {
    final token = _newToken;
    if (token == null && !_initial.hasToken) {
      setState(() {
        _testOk = false;
        _testResult = 'Enter the token first';
      });
      return;
    }
    setState(() => _busy = true);
    final controller = ref.read(syncProvider.notifier);
    final error = await controller.testConnection(
      _url.text,
      token ?? await controller.storedToken() ?? '',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _testOk = error == null;
      _testResult = error ?? 'Connected. The server accepted the token.';
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref
          .read(syncProvider.notifier)
          .configure(enabled: _enabled, url: _url.text, token: _newToken);
    } on SecretStoreUnavailable catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _testOk = false;
          _testResult = e.message;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(syncProvider);
    final scheme = Theme.of(context).colorScheme;
    final insecure =
        _hasUrl && !_url.text.trim().toLowerCase().startsWith('https://');

    return AlertDialog(
      title: const Text('Sync'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const Key('sync-enabled'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Sync with a server'),
              subtitle: Text(
                _enabled
                    ? 'Tasks sync with your server in the background.'
                    : 'Local only: everything stays on this PC.',
              ),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('sync-url'),
              controller: _url,
              enabled: _enabled,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Server URL',
                hintText: exampleSyncUrl,
                helperText: insecure && _enabled
                    ? 'Not HTTPS: the token would be sent unencrypted'
                    : null,
                helperStyle: TextStyle(color: scheme.error),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('sync-token'),
              controller: _token,
              enabled: _enabled,
              obscureText: !_showToken,
              decoration: InputDecoration(
                labelText: 'Token',
                hintText: _initial.hasToken
                    ? 'Saved (leave blank to keep)'
                    : null,
                helperText: 'Stored in $secretStoreName',
                suffixIcon: IconButton(
                  tooltip: _showToken ? 'Hide token' : 'Show token',
                  icon: Icon(
                    _showToken ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () => setState(() => _showToken = !_showToken),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('sync-test'),
                  onPressed: _enabled && !_busy && _hasUrl
                      ? () => unawaited(_test())
                      : null,
                  icon: const Icon(Icons.wifi_tethering, size: 18),
                  label: const Text('Test connection'),
                ),
                if (_initial.enabled) ...[
                  OutlinedButton.icon(
                    onPressed: status.phase == SyncPhase.syncing
                        ? null
                        : () => unawaited(
                            ref.read(syncProvider.notifier).syncNow(),
                          ),
                    icon: const Icon(Icons.sync, size: 18),
                    label: const Text('Sync now'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(
                      ref.read(syncProvider.notifier).reuploadEverything(),
                    ),
                    child: const Text('Re-upload everything'),
                  ),
                ],
              ],
            ),
            if (_testResult case final r?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  r,
                  key: const Key('sync-test-result'),
                  style: TextStyle(
                    color: _testOk ? scheme.primary : scheme.error,
                  ),
                ),
              ),
            const Divider(height: 24),
            Row(
              children: [
                Icon(syncStatusIcon(status.phase), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    syncStatusText(status, ref.watch(clockProvider)),
                    key: const Key('sync-status-text'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('sync-save'),
          onPressed: _busy || (_enabled && !_hasUrl)
              ? null
              : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
