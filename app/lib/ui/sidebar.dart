import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/compact_providers.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/services/mobile_services.dart';
import 'package:focus_tasks/ui/about_dialog.dart';
import 'package:focus_tasks/ui/dialogs.dart';
import 'package:focus_tasks/ui/list_style.dart';
import 'package:focus_tasks/ui/pomodoro_dialogs.dart';
import 'package:focus_tasks/ui/sync_dialog.dart';
import 'package:focus_tasks/ui/undo.dart';
import 'package:material_ui/material_ui.dart';

const Map<SmartList, IconData> _smartIcons = {
  SmartList.myDay: Icons.wb_sunny_outlined,
  SmartList.important: Icons.star_border,
  SmartList.planned: Icons.calendar_month_outlined,
  SmartList.all: Icons.all_inclusive,
  SmartList.completed: Icons.check_circle_outline,
};

class Sidebar extends ConsumerStatefulWidget {
  const new({required this.searchFocus, this.inDrawer = false, super.key});

  final FocusNode searchFocus;

  /// Shown in the slide-out drawer (narrow layouts): fill its width and
  /// close it once a list is picked.
  final bool inDrawer;

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(Selection s) {
    _search.clear();
    ref.read(selectionProvider.notifier).select(s);
    _closeDrawer();
  }

  void _closeDrawer() {
    if (widget.inDrawer) Scaffold.maybeOf(context)?.closeDrawer();
  }

  Future<void> _newList({String? groupId}) async {
    final details = await showListDialog(context);
    if (details == null) return;
    final list = await ref
        .read(listsRepoProvider)
        .createList(
          details.name,
          groupId: groupId,
          emoji: details.emoji,
          themeColor: details.color,
        );
    _select(ListSelection(list.id));
  }

  Future<void> _newGroup() async {
    final name = await showNameDialog(context, title: 'New group');
    if (name != null) await ref.read(listsRepoProvider).createGroup(name);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selection = ref.watch(selectionProvider);
    final groups = ref.watch(groupsProvider).value ?? const <ListGroup>[];
    final lists = ref.watch(listsProvider).value ?? const <TaskList>[];
    final smartCounts = ref.watch(smartCountsProvider);
    final listCounts = ref.watch(listCountsProvider);
    final actions = ref.read(taskActionsProvider);

    Widget listTile(TaskList l, {double indent = 0}) => _DropTarget(
      onDrop: (t) => runWithUndo(context, () => actions.move(t, l.id)),
      child: _NavTile(
        key: ValueKey('list-${l.id}'),
        indent: indent,
        leading: l.emoji?.isNotEmpty ?? false
            ? Text(l.emoji!, style: const TextStyle(fontSize: 18))
            : Icon(Icons.list, color: listAccent(l, scheme)),
        label: l.name,
        count: listCounts[l.id] ?? 0,
        selected: selection == ListSelection(l.id),
        onTap: () => _select(ListSelection(l.id)),
        onMenu: (pos) => unawaited(_listMenu(l, groups, pos)),
      ),
    );

    return Material(
      color: scheme.surfaceContainerLow,
      child: SizedBox(
        width: widget.inDrawer ? null : 280,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                key: const Key('search'),
                controller: _search,
                focusNode: widget.searchFocus,
                onChanged: (q) =>
                    ref.read(selectionProvider.notifier).search(q),
                // In the drawer, Enter shows the results.
                onSubmitted: (_) => _closeDrawer(),
                decoration: InputDecoration(
                  hintText: 'Search',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _search.clear();
                            ref.read(selectionProvider.notifier).search('');
                          },
                        ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final s in SmartList.values)
                    _DropTarget(
                      enabled: s == SmartList.myDay || s == SmartList.important,
                      onDrop: (t) async {
                        if (s == SmartList.myDay) await actions.addToMyDay(t);
                        if (s == SmartList.important && !t.important) {
                          await actions.toggleImportant(t);
                        }
                      },
                      child: _NavTile(
                        key: ValueKey('smart-${s.name}'),
                        leading: Icon(_smartIcons[s]),
                        label: smartListTitles[s]!,
                        count: smartCounts[s] ?? 0,
                        selected: selection == SmartSelection(s),
                        onTap: () => _select(SmartSelection(s)),
                      ),
                    ),
                  const Divider(indent: 12, endIndent: 12),
                  for (final l in lists.where(
                    (l) =>
                        l.groupId == null ||
                        !groups.any((g) => g.id == l.groupId),
                  ))
                    listTile(l),
                  for (final g in groups)
                    ExpansionTile(
                      key: ValueKey('group-${g.id}'),
                      initiallyExpanded: true,
                      shape: const Border(),
                      leading: const Icon(Icons.folder_outlined),
                      title: GestureDetector(
                        onSecondaryTapUp: (d) =>
                            unawaited(_groupMenu(g, d.globalPosition)),
                        child: Text(g.name),
                      ),
                      trailing: PopupMenuButton<String>(
                        icon: const Icon(Icons.more_horiz, size: 18),
                        onSelected: (v) => unawaited(_groupAction(g, v)),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'new',
                            child: Text('New list in group'),
                          ),
                          PopupMenuItem(
                            value: 'rename',
                            child: Text('Rename group'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Ungroup lists'),
                          ),
                        ],
                      ),
                      children: [
                        for (final l in lists.where((l) => l.groupId == g.id))
                          listTile(l, indent: 16),
                      ],
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    key: const Key('new-list'),
                    onPressed: () => unawaited(_newList()),
                    icon: const Icon(Icons.add),
                    label: const Text('New list'),
                  ),
                ),
                if (isDesktop)
                  IconButton(
                    key: const Key('enter-compact'),
                    tooltip:
                        'Compact mode (${ref.watch(compactProvider).hotkey})',
                    icon: const Icon(Icons.picture_in_picture_alt_outlined),
                    onPressed: () =>
                        unawaited(ref.read(compactProvider.notifier).enter()),
                  ),
                IconButton(
                  tooltip: 'New group',
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: () => unawaited(_newGroup()),
                ),
                const SyncStatusButton(),
                const _SettingsButton(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _groupMenu(ListGroup g, Offset pos) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        pos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(value: 'new', child: Text('New list in group')),
        PopupMenuItem(value: 'rename', child: Text('Rename group')),
        PopupMenuItem(value: 'delete', child: Text('Ungroup lists')),
      ],
    );
    if (v != null) await _groupAction(g, v);
  }

  Future<void> _groupAction(ListGroup g, String action) async {
    final repo = ref.read(listsRepoProvider);
    switch (action) {
      case 'new':
        await _newList(groupId: g.id);
      case 'rename':
        final name = await showNameDialog(
          context,
          title: 'Rename group',
          initial: g.name,
        );
        if (name != null) await repo.saveGroup(g.copyWith(name: name));
      case 'delete':
        await repo.deleteGroup(g);
    }
  }

  Future<void> _listMenu(TaskList l, List<ListGroup> groups, Offset pos) async {
    final repo = ref.read(listsRepoProvider);
    final isDefault = ref.read(defaultListIdProvider) == l.id;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        pos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        const PopupMenuItem(value: 'edit', child: Text('Edit list')),
        if (l.groupId != null)
          const PopupMenuItem(
            value: 'ungroup',
            child: Text('Remove from group'),
          ),
        for (final g in groups)
          if (g.id != l.groupId)
            PopupMenuItem(
              value: 'group:${g.id}',
              child: Text('Move to ${g.name}'),
            ),
        if (!isDefault) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(value: 'delete', child: Text('Delete list')),
        ],
      ],
    );
    if (v == null || !mounted) return;
    switch (v) {
      case 'edit':
        final d = await showListDialog(context, list: l);
        if (d != null) {
          await repo.saveList(
            l.copyWith(name: d.name, emoji: d.emoji, themeColor: d.color),
          );
        }
      case 'ungroup':
        await repo.saveList(l.copyWith(groupId: null));
      case 'delete':
        final ok = await confirm(
          context,
          title: 'Delete "${l.name}"?',
          message: 'The list and all of its tasks will be deleted.',
        );
        if (ok) {
          if (ref.read(selectionProvider) == ListSelection(l.id)) {
            _select(const SmartSelection(SmartList.myDay));
          }
          await repo.deleteList(l);
        }
      default:
        if (v.startsWith('group:')) {
          await repo.saveList(l.copyWith(groupId: v.substring(6)));
        }
    }
  }
}

class _NavTile extends StatelessWidget {
  const new({
    required this.leading,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.onMenu,
    this.indent = 0,
    super.key,
  });

  final Widget leading;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset position)? onMenu;
  final double indent;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
    child: ListTile(
      dense: true,
      contentPadding: EdgeInsets.only(left: 16 + indent, right: 16),
      selected: selected,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      leading: SizedBox(width: 24, child: Center(child: leading)),
      title: Text(label, overflow: TextOverflow.ellipsis),
      trailing: count == 0 ? null : Text('$count'),
      onTap: onTap,
    ),
  );
}

/// Accepts tasks dragged from the task list.
class _DropTarget extends StatelessWidget {
  const new({required this.onDrop, required this.child, this.enabled = true});

  final Future<void> Function(Task task) onDrop;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return DragTarget<Task>(
      onAcceptWithDetails: (d) => unawaited(onDrop(d.data)),
      builder: (context, candidates, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? null
              : Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        ),
        child: child,
      ),
    );
  }
}

class _SettingsButton extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(themeModeProvider);
    final weekStart = ref.watch(weekStartProvider);
    final actions = ref.read(taskActionsProvider);
    return PopupMenuButton<String>(
      tooltip: 'Settings',
      icon: const Icon(Icons.settings_outlined),
      onSelected: (v) {
        if (v.startsWith('theme:')) unawaited(actions.setTheme(v.substring(6)));
        if (v.startsWith('week:')) {
          unawaited(actions.setWeekStart(int.parse(v.substring(5))));
        }
        if (v == 'hotkey') unawaited(showHotkeyDialog(context, ref));
        if (v == 'pomodoro') unawaited(showPomodoroSettings(context, ref));
        if (v == 'stats') unawaited(showPomodoroStats(context));
        if (v == 'sync') unawaited(showSyncDialog(context));
        if (v == 'about') unawaited(showAboutAndUpdates(context));
      },
      itemBuilder: (_) => [
        const PopupMenuItem(enabled: false, child: Text('Theme')),
        CheckedPopupMenuItem(
          value: 'theme:system',
          checked: theme == ThemeMode.system,
          child: const Text('Use system setting'),
        ),
        CheckedPopupMenuItem(
          value: 'theme:light',
          checked: theme == ThemeMode.light,
          child: const Text('Light'),
        ),
        CheckedPopupMenuItem(
          value: 'theme:dark',
          checked: theme == ThemeMode.dark,
          child: const Text('Dark'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Week starts on')),
        CheckedPopupMenuItem(
          value: 'week:7',
          checked: weekStart == DateTime.sunday,
          child: const Text('Sunday'),
        ),
        CheckedPopupMenuItem(
          value: 'week:1',
          checked: weekStart == DateTime.monday,
          child: const Text('Monday'),
        ),
        const PopupMenuDivider(),
        if (isDesktop)
          PopupMenuItem(
            value: 'hotkey',
            child: Text(
              'Compact mode shortcut: ${ref.watch(compactProvider).hotkey}…',
            ),
          ),
        const PopupMenuItem(value: 'pomodoro', child: Text('Pomodoro…')),
        const PopupMenuItem(value: 'stats', child: Text('Pomodoro stats…')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'sync', child: Text('Sync…')),
        const PopupMenuItem(value: 'about', child: Text('About & updates…')),
      ],
    );
  }
}

/// Lets the user change the global compact-mode shortcut.
Future<void> showHotkeyDialog(BuildContext context, WidgetRef ref) async {
  final controller = TextEditingController(
    text: ref.read(compactProvider).hotkey,
  );
  String? error;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Compact mode shortcut'),
        content: TextField(
          key: const Key('hotkey-field'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Shortcut',
            helperText: 'For example Ctrl+Alt+T or Ctrl+Shift+Space',
            errorText: error,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final ok = await ref
                  .read(compactProvider.notifier)
                  .setHotkey(controller.text);
              if (!context.mounted) return;
              if (ok) {
                Navigator.of(context).pop();
              } else {
                setState(
                  () => error =
                      'Not a valid shortcut, or another app already uses it',
                );
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
}
