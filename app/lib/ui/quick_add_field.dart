import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:focus_tasks/providers/task_actions.dart';
import 'package:focus_tasks/providers/view_providers.dart';
import 'package:focus_tasks/ui/format.dart';
import 'package:material_ui/material_ui.dart';

/// Text controller that paints recognised phrases as highlights.
class NlTextController extends TextEditingController {
  List<NlMatch> matches = const [];
  Color highlight = const Color(0x332564CF);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    final composing = value.composing;
    if (matches.isEmpty ||
        (withComposing && composing.isValid && !composing.isCollapsed)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final spans = <TextSpan>[];
    var pos = 0;
    for (final m in matches) {
      if (m.start < pos || m.end > text.length) continue;
      spans
        ..add(TextSpan(text: text.substring(pos, m.start)))
        ..add(
          TextSpan(
            text: text.substring(m.start, m.end),
            style: TextStyle(
              backgroundColor: highlight,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      pos = m.end;
    }
    spans.add(TextSpan(text: text.substring(pos)));
    return TextSpan(style: style, children: spans);
  }
}

/// Keeps dismissed phrases attached to their text when the input changes
/// before them; drops ones whose text is gone.
Set<DismissedPhrase> relocateDismissed(
  Set<DismissedPhrase> dismissed,
  String text,
) {
  final result = <DismissedPhrase>{};
  for (final d in dismissed) {
    if (d.end <= text.length && text.substring(d.start, d.end) == d.text) {
      result.add(d);
      continue;
    }
    // Nearest occurrence of the same text.
    int? best;
    for (
      var i = text.indexOf(d.text);
      i >= 0;
      i = text.indexOf(d.text, i + 1)
    ) {
      if (best == null || (i - d.start).abs() < (best - d.start).abs()) {
        best = i;
      }
    }
    if (best != null) result.add(DismissedPhrase(best, d.text));
  }
  return result;
}

class QuickAddField extends ConsumerStatefulWidget {
  const new({
    required this.focusNode,
    this.selection,
    this.compact = false,
    super.key,
  });

  final FocusNode focusNode;

  /// Which view new tasks are added to; the main pane's when null.
  final Selection? selection;

  /// Shorter hint and no help text, for the compact window.
  final bool compact;

  @override
  ConsumerState<QuickAddField> createState() => _QuickAddFieldState();
}

class _QuickAddFieldState extends ConsumerState<QuickAddField> {
  final _controller = NlTextController();
  Set<DismissedPhrase> _dismissed = {};
  ParsedTask? _parsed;

  /// Matches that appeared with the latest edit; Backspace right after one
  /// of these dismisses it instead of deleting a character.
  Set<NlMatch> _justRecognised = {};

  TaskParser get _parser => TaskParser(
    clock: ref.read(clockProvider),
    weekStart: ref.read(weekStartProvider),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _reparse({bool fromEdit = false}) {
    final text = _controller.text;
    _dismissed = relocateDismissed(_dismissed, text);
    final previous = _parsed?.matches.toSet() ?? const <NlMatch>{};
    final parsed = text.trim().isEmpty
        ? null
        : _parser.parse(text, dismissed: _dismissed);
    setState(() {
      _parsed = parsed;
      _controller.matches = parsed?.matches ?? const [];
      _justRecognised = fromEdit
          ? (parsed?.matches.toSet() ?? const <NlMatch>{}).difference(previous)
          : const {};
    });
  }

  void _dismiss(NlMatch match) {
    _dismissed = {..._dismissed, DismissedPhrase.fromMatch(match)};
    _reparse();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }
    final sel = _controller.selection;
    if (!sel.isValid || !sel.isCollapsed) return KeyEventResult.ignored;
    for (final m in _justRecognised) {
      if (m.end == sel.baseOffset) {
        _dismiss(m);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _onTap() {
    // Let the tap move the caret first, then see if it landed in a highlight.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final sel = _controller.selection;
      if (!sel.isCollapsed) return;
      for (final m in _controller.matches) {
        if (m.start < sel.baseOffset && sel.baseOffset < m.end) {
          _dismiss(m);
          return;
        }
      }
    });
  }

  Future<void> _submit() async {
    final parsed = _parsed;
    if (parsed == null) return;
    final view = widget.selection == null
        ? ref.read(taskViewProvider)
        : ref.read(taskViewForProvider(widget.selection!));
    final created = await ref.read(taskActionsProvider).quickAdd(parsed, view);
    if (created == null || !mounted) return;
    _controller.clear();
    _dismissed = {};
    _reparse();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    _controller.highlight = scheme.primary.withValues(alpha: 0.18);
    final parsed = _parsed;
    final preview = parsed == null
        ? ''
        : describeParsed(parsed, ref.watch(clockProvider));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          onKeyEvent: _onKey,
          canRequestFocus: false,
          skipTraversal: true,
          child: TextField(
            key: const Key('quick-add'),
            controller: _controller,
            focusNode: widget.focusNode,
            onChanged: (_) => _reparse(fromEdit: true),
            onTap: _onTap,
            onSubmitted: (_) => unawaited(_submit()),
            decoration: InputDecoration(
              hintText: widget.compact
                  ? 'Add a task'
                  : 'Add a task — try "Call mom tomorrow at 3pm!"',
              isDense: widget.compact,
              prefixIcon: const Icon(Icons.add),
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (preview.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  key: const Key('quick-add-preview'),
                  avatar: const Icon(Icons.event, size: 16),
                  label: Text(preview),
                  visualDensity: VisualDensity.compact,
                ),
                if (!widget.compact)
                  Text(
                    'Click a highlight or press Backspace to keep it as text',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
