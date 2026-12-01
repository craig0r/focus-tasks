import 'package:core/core.dart';
import 'package:material_ui/material_ui.dart';

/// Theme colours offered for lists (stored as `#RRGGBB`).
const listColors = <String>[
  '#2564CF', // blue
  '#8764B8', // purple
  '#C239B3', // pink
  '#D13438', // red
  '#CA5010', // orange
  '#498205', // green
  '#038387', // teal
  '#69797E', // grey
];

Color? parseHexColor(String? hex) {
  if (hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  return Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));
}

/// The list's theme colour, or the app's primary colour.
Color listAccent(TaskList? list, ColorScheme scheme) =>
    parseHexColor(list?.themeColor) ?? scheme.primary;
