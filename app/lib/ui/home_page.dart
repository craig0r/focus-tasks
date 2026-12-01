import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/sidebar.dart';
import 'package:focus_tasks/ui/task_detail_pane.dart';
import 'package:focus_tasks/ui/task_list_pane.dart';
import 'package:focus_tasks/ui/undo.dart';
import 'package:material_ui/material_ui.dart';

class NewTaskIntent extends Intent {
  const new();
}

class SearchIntent extends Intent {
  const new();
}

class ToggleMyDayIntent extends Intent {
  const new();
}

class ToggleImportantIntent extends Intent {
  const new();
}

class CompleteIntent extends Intent {
  const new();
}

class DeleteTaskIntent extends Intent {
  const new();
}

/// Three panes: sidebar, task list, detail. Hosts the keyboard shortcuts
/// from CLAUDE.md §6.
class HomePage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _quickAddFocus = FocusNode(debugLabel: 'quick-add');
  final _searchFocus = FocusNode(debugLabel: 'search');

  @override
  void dispose() {
    _quickAddFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool get _typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorStateOfType<EditableTextState>() != null);
  }

  void _onSelectedTask(void Function(TaskActions actions, Task task) run) {
    final task = ref.read(selectedTaskProvider);
    if (task != null) run(ref.read(taskActionsProvider), task);
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.keyN, control: true): NewTaskIntent(),
      SingleActivator(LogicalKeyboardKey.keyF, control: true): SearchIntent(),
      SingleActivator(LogicalKeyboardKey.keyD, control: true):
          ToggleMyDayIntent(),
      SingleActivator(LogicalKeyboardKey.keyT, control: true):
          ToggleImportantIntent(),
      SingleActivator(LogicalKeyboardKey.enter, control: true):
          CompleteIntent(),
      SingleActivator(LogicalKeyboardKey.delete): DeleteTaskIntent(),
    },
    child: Actions(
      actions: {
        NewTaskIntent: CallbackAction<NewTaskIntent>(
          onInvoke: (_) {
            final view = ref.read(taskViewProvider);
            if (!view.quickAdd) {
              ref
                  .read(selectionProvider.notifier)
                  .select(const SmartSelection(SmartList.myDay));
            }
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _quickAddFocus.requestFocus(),
            );
            return null;
          },
        ),
        SearchIntent: CallbackAction<SearchIntent>(
          onInvoke: (_) {
            _searchFocus.requestFocus();
            return null;
          },
        ),
        ToggleMyDayIntent: CallbackAction<ToggleMyDayIntent>(
          onInvoke: (_) {
            _onSelectedTask((a, t) => unawaited(a.toggleMyDay(t)));
            return null;
          },
        ),
        ToggleImportantIntent: CallbackAction<ToggleImportantIntent>(
          onInvoke: (_) {
            _onSelectedTask((a, t) => unawaited(a.toggleImportant(t)));
            return null;
          },
        ),
        CompleteIntent: CallbackAction<CompleteIntent>(
          onInvoke: (_) {
            _onSelectedTask(
              (a, t) => unawaited(
                runWithUndo(
                  context,
                  () => a.setCompleted(t, completed: !t.isCompleted),
                ),
              ),
            );
            return null;
          },
        ),
        DeleteTaskIntent: _DeleteAction(
          isEnabledFn: () => !_typing && ref.read(selectedTaskProvider) != null,
          run: () => _onSelectedTask(
            (a, t) => unawaited(runWithUndo(context, () => a.delete(t))),
          ),
        ),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              Sidebar(searchFocus: _searchFocus),
              Expanded(child: TaskListPane(quickAddFocus: _quickAddFocus)),
              const TaskDetailPane(),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Delete is only consumed when not typing, so text fields keep their own
/// Delete key.
class _DeleteAction extends Action<DeleteTaskIntent> {
  new({required this.isEnabledFn, required this.run});

  final bool Function() isEnabledFn;
  final VoidCallback run;

  @override
  bool isEnabled(DeleteTaskIntent intent) => isEnabledFn();

  @override
  bool consumesKey(DeleteTaskIntent intent) => isEnabledFn();

  @override
  Object? invoke(DeleteTaskIntent intent) {
    run();
    return null;
  }
}
