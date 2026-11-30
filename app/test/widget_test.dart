import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focus_tasks/app.dart';
import 'package:focus_tasks/providers/core_providers.dart';

void main() {
  testWidgets('app boots into My Day with the injected clock', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clockProvider.overrideWithValue(
            FixedClock(DateTime(2026, 11, 30, 12)),
          ),
        ],
        child: const FocusTasksApp(),
      ),
    );

    expect(find.text('My Day'), findsWidgets);
    expect(find.text('Important'), findsOneWidget);
    expect(find.text('2026-11-30'), findsOneWidget);
  });
}
