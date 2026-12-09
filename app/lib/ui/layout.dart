import 'package:focus_tasks/services/mobile_services.dart';
import 'package:material_ui/material_ui.dart';

/// How much room the home page has, by width in logical pixels.
///
/// - [compact] (phones, the razr fold's cover screen): one pane at a time.
///   Lists slide out as a drawer; a task's details cover the list.
/// - [medium] (unfolded foldables, small tablets, narrow desktop windows):
///   lists in a drawer; tasks and details side by side.
/// - [expanded] (desktop): sidebar, tasks and details side by side.
enum LayoutSize {
  compact,
  medium,
  expanded;

  static LayoutSize of(double width) => width < 600
      ? compact
      : width < 1000
      ? medium
      : expanded;

  /// The sidebar slides out instead of taking a column.
  bool get listsInDrawer => this != expanded;

  /// Panels (details, suggestions) cover the task list.
  bool get panelsCover => this == compact;
}

/// Touch-first platforms: long-press opens a task's menu, and tasks are
/// not dragged onto lists (the lists are hidden in the drawer there).
bool get touchFirst => !isDesktop;

/// Width of the slide-out lists drawer.
double drawerWidth(BuildContext context) =>
    (MediaQuery.sizeOf(context).width * 0.85).clamp(0, 320);
