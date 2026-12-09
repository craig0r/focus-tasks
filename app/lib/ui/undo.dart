import 'dart:async';
import 'dart:math' as math;

import 'package:focus_tasks/providers/task_actions.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [action] (if any) as a snackbar with Dismiss and Undo buttons.
/// It stays until one is pressed, it's swiped away, or the next one
/// replaces it.
void showUndo(BuildContext context, UndoAction? action) {
  if (action == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final width = math.min(460, MediaQuery.sizeOf(context).width - 16);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Expanded(child: Text(action.message)),
            TextButton(
              key: const Key('undo-dismiss'),
              onPressed: messenger.hideCurrentSnackBar,
              child: Text(
                'Dismiss',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        width: width.toDouble(),
        persist: true,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(action.undo()),
        ),
      ),
    );
}

/// Runs [run] and offers its undo.
Future<void> runWithUndo(
  BuildContext context,
  Future<UndoAction?> Function() run,
) async {
  final action = await run();
  if (context.mounted) showUndo(context, action);
}
