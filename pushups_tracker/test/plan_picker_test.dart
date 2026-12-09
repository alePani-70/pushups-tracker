import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/database.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/presentation/plan_picker/plan_picker_screen.dart';

import 'helpers.dart';

void main() {
  late List<Plan> plans;

  setUpAll(() async {
    plans = (await loadPlanRepo()).plans;
  });

  testWidgets('plan cards show name, description, kind icon and status badges; tap selects', (tester) async {
    Plan? tapped;
    final states = {
      'pushups_100': const PlanState(planId: 'pushups_100', status: 'active', currentWeek: 2, currentDay: 1),
      'pullups_50': const PlanState(planId: 'pullups_50', status: 'paused', currentWeek: 3, currentDay: 0),
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PlanCardGrid(plans: plans, states: states, selectedId: 'pushups_100', onSelected: (p) => tapped = p),
        ),
      ),
    ));

    expect(find.text('One Hundred Pushups'), findsOneWidget);
    expect(find.text('Fifty Pullups'), findsOneWidget);
    expect(find.text('ACTIVE'), findsOneWidget);
    expect(find.text('PAUSED · Week 3 Day 1'), findsOneWidget);
    expect(find.byIcon(Icons.fitness_center), findsNWidgets(2));
    expect(find.textContaining('50 consecutive pull-ups'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-card-pullups_50')));
    expect(tapped?.id, 'pullups_50');
  });
}
