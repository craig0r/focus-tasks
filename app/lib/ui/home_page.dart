import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/layout.dart';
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

/// Sidebar, task list and detail, arranged by [LayoutSize]. Hosts the
/// keyboard shortcuts from CLAUDE.md §6.
class HomePage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _quickAddFocus = FocusNode(debugLabel: 'quick-add');
  final _searchFocus = FocusNode(debugLabel: 'search');
  final _scaffold = GlobalKey<ScaffoldState>();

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

  Widget _layout(LayoutSize size) {
    final list = TaskListPane(quickAddFocus: _quickAddFocus);
    final Widget body;
    switch (size) {
      case LayoutSize.expanded:
        body = Row(
          children: [
            Sidebar(searchFocus: _searchFocus),
            Expanded(child: list),
            const TaskDetailPane(),
          ],
        );
      case LayoutSize.medium:
        body = Row(
          children: [
            Expanded(child: list),
            const TaskDetailPane(),
          ],
        );
      case LayoutSize.compact:
        // The details cover the list; Back closes them.
        final selected = ref.watch(selectedTaskIdProvider) != null;
        body = PopScope(
          canPop: !selected,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              ref.read(selectedTaskIdProvider.notifier).select(null);
            }
          },
          child: Stack(
            children: [
              // Kept alive (scroll position) but hidden and unfocused, so
              // the keyboard doesn't stay up for the quick-add field.
              Positioned.fill(
                child: Offstage(
                  offstage: selected,
                  child: ExcludeFocus(excluding: selected, child: list),
                ),
              ),
              if (selected)
                const Positioned.fill(child: TaskDetailPane(fill: true)),
            ],
          ),
        );
    }
    return Scaffold(
      key: _scaffold,
      drawer: size.listsInDrawer
          ? Drawer(
              width: drawerWidth(context),
              child: SafeArea(
                child: Sidebar(searchFocus: _searchFocus, inDrawer: true),
              ),
            )
          : null,
      body: SafeArea(child: body),
    );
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
            // In the drawer layouts, slide the lists out first.
            final scaffold = _scaffold.currentState;
            if (scaffold != null && scaffold.hasDrawer) {
              scaffold.openDrawer();
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _searchFocus.requestFocus(),
              );
            } else {
              _searchFocus.requestFocus();
            }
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
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _layout(LayoutSize.of(constraints.maxWidth)),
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
