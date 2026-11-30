import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:focus_tasks/providers/core_providers.dart';
import 'package:material_ui/material_ui.dart';

class FocusTasksApp extends StatelessWidget {
  const new({super.key});

  static const _seed = Color(0xFF2564CF);

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Focus Tasks',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: _seed),
    darkTheme: ThemeData(colorSchemeSeed: _seed, brightness: Brightness.dark),
    home: const HomeShell(),
  );
}

/// Placeholder shell; real navigation and lists arrive in Milestone 3.
class HomeShell extends ConsumerWidget {
  const new({super.key});

  static const List<(IconData, String)> _smartLists = [
    (Icons.wb_sunny_outlined, 'My Day'),
    (Icons.star_border, 'Important'),
    (Icons.calendar_month_outlined, 'Planned'),
    (Icons.all_inclusive, 'All'),
    (Icons.check_circle_outline, 'Completed'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider).nowUtc().toLocal();
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: true,
            selectedIndex: 0,
            destinations: [
              for (final (icon, label) in _smartLists)
                NavigationRailDestination(icon: Icon(icon), label: Text(label)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'My Day',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    '${now.year}-${now.month.toString().padLeft(2, '0')}-'
                    '${now.day.toString().padLeft(2, '0')}',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
