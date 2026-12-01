import 'dart:async';

import 'package:focus_tasks/providers/task_actions.dart';
import 'package:material_ui/material_ui.dart';

/// Shows [action] (if any) as a snackbar with an Undo button.
void showUndo(BuildContext context, UndoAction? action) {
  if (action == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(action.message),
        behavior: SnackBarBehavior.floating,
        width: 420,
        duration: const Duration(seconds: 6),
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
