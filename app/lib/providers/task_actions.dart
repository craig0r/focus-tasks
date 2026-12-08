import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/data/repositories/settings_repository.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/view_providers.dart';

/// Something the user can undo from a snackbar.
final class UndoAction {
  const new(this.message, this.undo);
  final String message;
  final Future<void> Function() undo;
}

/// User-level task operations. Widgets call these; they call repositories.
/// Operations that To Do lets you undo (complete, delete, move) return an
/// [UndoAction] for the UI to offer.
class TaskActions {
  new(this._ref);

  final Ref _ref;

  Future<Task?> quickAdd(ParsedTask parsed, TaskViewData view) async {
    final title = parsed.title.trim();
    if (title.isEmpty) return null;
    final listId =
        view.quickAddListId ??
        _ref.read(defaultListIdProvider) ??
        await _ref.read(servicesProvider).ensureDefaultList();
    return await _ref
        .read(tasksRepoProvider)
        .create(
          listId: listId,
          title: title,
          dueDate: parsed.dueDate ?? view.quickAddDue,
          reminderAt: parsed.reminderAt,
          recurrence: parsed.recurrence,
          important: parsed.important || view.quickAddImportant,
          myDayDate: view.quickAddMyDay,
        );
  }

  Future<UndoAction> setCompleted(Task task, {required bool completed}) async {
    final repo = _ref.read(tasksRepoProvider);
    final result = await repo.setCompleted(task, completed: completed);
    final next = result.next;
    return UndoAction(
      completed
          ? 'Completed "${task.title}"'
          : 'Marked "${task.title}" not done',
      () async {
        // Remove the instance completing created, then restore the original.
        if (next != null) {
          final current = await repo.byId(next.id);
          if (current != null) await repo.delete(current);
        }
        await repo.save(task);
      },
    );
  }

  Future<UndoAction> delete(Task task) async {
    final repo = _ref.read(tasksRepoProvider);
    final deleted = await repo.delete(task);
    if (_ref.read(selectedTaskIdProvider) == task.id) {
      _ref.read(selectedTaskIdProvider.notifier).select(null);
    }
    return UndoAction('Deleted "${task.title}"', () => repo.restore(deleted));
  }

  Future<UndoAction?> move(Task task, String listId) async {
    if (task.listId == listId) return null;
    await _ref.read(tasksRepoProvider).move(task, listId);
    final name = _ref.read(listsByIdProvider)[listId]?.name ?? 'list';
    return UndoAction(
      'Moved "${task.title}" to $name',
      () => _ref.read(tasksRepoProvider).save(task),
    );
  }

  Future<void> toggleImportant(Task task) => _ref
      .read(tasksRepoProvider)
      .save(task.copyWith(important: !task.important));

  /// Adds to or removes from today's My Day. A task due today or overdue
  /// stays in My Day until it's done or rescheduled, so the toggle leaves it
  /// alone.
  Future<void> toggleMyDay(Task task) {
    final today = _ref.read(todayValueProvider);
    if (task.isDueOn(today) || task.isOverdue(today)) return Future.value();
    return _ref
        .read(tasksRepoProvider)
        .save(task.copyWith(myDayDate: task.isInMyDay(today) ? null : today));
  }

  Future<void> addToMyDay(Task task) {
    final today = _ref.read(todayValueProvider);
    if (task.isInMyDay(today)) return Future.value();
    return _ref.read(tasksRepoProvider).save(task.copyWith(myDayDate: today));
  }

  Future<void> save(Task task) => _ref.read(tasksRepoProvider).save(task);

  /// Moves `visible[oldIndex]` so it ends up at [targetIndex] (indices after
  /// removal, as `onReorderItem` reports them).
  Future<void> reorder(
    List<Task> visible,
    int oldIndex,
    int targetIndex,
  ) async {
    final items = [...visible];
    final moved = items.removeAt(oldIndex);
    final target = targetIndex.clamp(0, items.length);
    items.insert(target, moved);
    await _ref
        .read(tasksRepoProvider)
        .reorder(
          moved,
          before: target > 0 ? items[target - 1] : null,
          after: target < items.length - 1 ? items[target + 1] : null,
        );
  }

  // --- View options ---------------------------------------------------------

  Future<void> setSortMode(TaskViewData view, SortMode mode) async {
    if (view.list case final list?) {
      await _ref
          .read(listsRepoProvider)
          .saveList(list.copyWith(sortMode: mode));
    } else if (view.smart case final smart?) {
      await _ref
          .read(settingsRepoProvider)
          .set('sort_mode.${smart.name}', mode.name);
    }
  }

  Future<void> setShowCompleted(TaskViewData view, {required bool show}) async {
    if (view.list case final list?) {
      await _ref
          .read(listsRepoProvider)
          .saveList(list.copyWith(showCompleted: show));
    } else if (view.smart case final smart?) {
      await _ref
          .read(settingsRepoProvider)
          .set('show_completed.${smart.name}', '$show');
    }
  }

  Future<void> setTheme(String mode) =>
      _ref.read(settingsRepoProvider).set(SettingKeys.theme, mode);

  Future<void> setWeekStart(int weekday) =>
      _ref.read(settingsRepoProvider).set(SettingKeys.weekStart, '$weekday');
}

final taskActionsProvider = Provider<TaskActions>(TaskActions.new);
