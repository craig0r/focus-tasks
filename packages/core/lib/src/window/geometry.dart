import 'dart:math' as math;

import 'package:meta/meta.dart';

/// A screen rectangle in logical pixels (pure Dart, so placement rules for
/// the compact window can be tested in `core`).
@immutable
final class Box {
  const new(this.left, this.top, this.width, this.height);

  /// Parses `left,top,width,height` as written by [toString].
  static Box? tryParse(String? value) {
    final parts = value?.split(',').map(double.tryParse).toList();
    if (parts == null || parts.length != 4 || parts.contains(null)) {
      return null;
    }
    return Box(parts[0]!, parts[1]!, parts[2]!, parts[3]!);
  }

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool containsPoint(double x, double y) =>
      x >= left && x < right && y >= top && y < bottom;

  double overlapArea(Box other) {
    final w = math.min(right, other.right) - math.max(left, other.left);
    final h = math.min(bottom, other.bottom) - math.max(top, other.top);
    return w <= 0 || h <= 0 ? 0 : w * h;
  }

  Box moveTo(double newLeft, double newTop) =>
      Box(newLeft, newTop, width, height);

  @override
  bool operator ==(Object other) =>
      other is Box &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => '${_n(left)},${_n(top)},${_n(width)},${_n(height)}';

  static String _n(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

/// Identifies a monitor arrangement, so the compact window's position is
/// remembered separately for, say, "laptop alone" and "laptop + dock".
String displayConfigKey(Iterable<Box> workAreas) {
  final sorted = workAreas.toList()
    ..sort((a, b) {
      final byLeft = a.left.compareTo(b.left);
      return byLeft != 0 ? byLeft : a.top.compareTo(b.top);
    });
  return sorted
      .map(
        (b) =>
            '${b.width.round()}x${b.height.round()}'
            '@${b.left.round()},${b.top.round()}',
      )
      .join('|');
}

/// Default compact placement: bottom-right corner of [workArea].
Box defaultCompactBox(
  Box workArea, {
  double width = 320,
  double height = 480,
  double margin = 16,
}) => Box(
  workArea.right - width - margin,
  workArea.bottom - height - margin,
  width,
  height,
);

/// The work area [box] belongs to: the one containing its centre, else the
/// one it overlaps most, else the first (primary) one.
Box workAreaFor(Box box, List<Box> workAreas) {
  assert(workAreas.isNotEmpty, 'need at least one display');
  for (final a in workAreas) {
    if (a.containsPoint(box.centerX, box.centerY)) return a;
  }
  var best = workAreas.first;
  var bestOverlap = 0.0;
  for (final a in workAreas) {
    final o = box.overlapArea(a);
    if (o > bestOverlap) {
      best = a;
      bestOverlap = o;
    }
  }
  return best;
}

/// Keeps [box] fully on a display: shrinks it to fit, then moves it inside
/// its work area. A window left on a disconnected monitor lands on the
/// primary one.
Box clampToDisplays(Box box, List<Box> workAreas) {
  final area = workAreaFor(box, workAreas);
  final w = math.min(box.width, area.width);
  final h = math.min(box.height, area.height);
  final left = box.left.clamp(area.left, area.right - w);
  final top = box.top.clamp(area.top, area.bottom - h);
  return Box(left, top, w, h);
}

/// Snaps [box] to the edges (and so the corners) of [workArea] when within
/// [threshold] pixels of them.
Box snapToEdges(Box box, Box workArea, {double threshold = 24}) {
  var left = box.left;
  var top = box.top;
  if ((box.left - workArea.left).abs() <= threshold) {
    left = workArea.left;
  } else if ((workArea.right - box.right).abs() <= threshold) {
    left = workArea.right - box.width;
  }
  if ((box.top - workArea.top).abs() <= threshold) {
    top = workArea.top;
  } else if ((workArea.bottom - box.bottom).abs() <= threshold) {
    top = workArea.bottom - box.height;
  }
  return box.moveTo(left, top);
}

/// Where the compact window should go: the saved box for this monitor
/// arrangement if any (kept on-screen), otherwise the default corner of the
/// primary display.
Box placeCompactWindow({required List<Box> workAreas, Box? saved}) {
  if (saved != null) return clampToDisplays(saved, workAreas);
  return defaultCompactBox(workAreas.first);
}
