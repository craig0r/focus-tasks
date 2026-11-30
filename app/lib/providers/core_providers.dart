import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The one clock the app reads. Override in tests with a [FixedClock].
final clockProvider = Provider<Clock>((ref) => const SystemClock());
