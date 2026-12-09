import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/models/workout_plan.dart';
import 'package:pushups_tracker/domain/routing/routing_engine.dart';

import 'helpers.dart';

/// Phase 3: PlanStep / PlanDay domain model and routing over plans with and
/// without columns.
void main() {
  late Plan pushups;
  late Plan columnless;

  setUpAll(() async {
    pushups = await loadPushupsPlan();
    columnless = columnlessTestPlan();
  });

  group('PlanDay on a plan with columns (pushups)', () {
    test('steps are RepSteps with the column resolved', () {
      final day = pushups.planFor(week: 1, day: 0, column: 2)!;
      expect(day.steps, everyElement(isA<RepStep>()));
      expect(day.column, 2);
      expect(day.columnTitle, 'Column 2 · 6-10');
      expect(day.isRunDay, isFalse);
      expect(day.steps.map((s) => s.unit).toSet(), {'reps'});
      expect(day.steps.map((s) => s.target), [6, 6, 4, 4, 5]);
      expect(day.steps.last.label, '5+');
    });

    test('migration aliases still type-check against the new model', () {
      final WorkoutPlan alias = pushups.planFor(week: 2, day: 1, column: 1)!;
      final PlannedSet set = alias.sets.first;
      expect(alias, isA<PlanDay>());
      expect(set, isA<RepStep>());
      expect(alias.setCount, alias.stepCount);
    });
  });

  group('PlanDay on a column-less plan', () {
    test('timed segments: null column, collapsed summary, exact estimate', () {
      final day = columnless.planFor(week: 1, day: 0, column: 3)!;
      expect(day.column, isNull);
      expect(day.columnTitle, '');
      expect(day.isRunDay, isTrue);
      expect(day.sets, isEmpty);
      expect(day.segments.length, 4);
      expect(day.notes, 'Warm up first.');
      expect(day.summary, '1:00 jog · 1:30 walk ×2');
      expect(day.estimatedDuration, const Duration(seconds: 300));
      expect(day.estimatedMinutes, 5);
      final first = day.steps.first as RunSegmentStep;
      expect((first.isTimed, first.unit, first.target, first.pace), (true, 'seconds', 60, 'jog'));
    });

    test('distance segments estimate at nominal pace and keep step notes', () {
      final day = columnless.planFor(week: 1, day: 1)!;
      final run = day.steps[0] as RunSegmentStep;
      final walk = day.steps[1] as RunSegmentStep;
      expect((run.isDistance, run.unit, run.target), (true, 'meters', 400));
      expect(walk.notes, 'Easy.');
      expect(day.summary, '400 m run · 200 m walk');
      // 400 m at run 5:00/km = 120 s; 200 m at walk 10:00/km = 120 s.
      expect(day.estimatedDuration, const Duration(seconds: 240));
    });

    test('plan helpers', () {
      expect(columnless.hasColumns, isFalse);
      expect(columnless.columnCount(1), 0);
      expect((columnless.firstWeek, columnless.lastWeek), (1, 2));
      expect(columnless.finalTest, isNull);
      expect(columnless.totalWorkoutDays, 3);
      expect(pushups.hasColumns, isTrue);
      expect(pushups.lastWeek, 6);
      expect(pushups.columnCount(3), 3);
    });
  });

  group('routing on a column-less plan', () {
    late RoutingEngine engine;
    setUpAll(() => engine = RoutingEngine(columnless));

    test('initial routing starts at week 1 day 0 without a column', () {
      final r = engine.routeInitialTest(0);
      expect((r.action, r.week, r.day, r.column), ('advance', 1, 0, null));
    });

    test('next day, then next week, then completed (no tests)', () {
      final a = engine.routeWorkoutCompletion(1, 0, 1);
      expect((a.action, a.week, a.day), ('next_day', 1, 1));
      final b = engine.routeWorkoutCompletion(1, 1, 1);
      expect((b.action, b.week, b.day), ('next_week', 2, 0));
      final c = engine.routeWorkoutCompletion(2, 0, 1);
      expect(c.action, 'completed');
      expect(c.testId, isNull);
    });
  });

  group('routing on a plan with columns uses the plan, not constants', () {
    test('final test message names the plan goal', () {
      final r = RoutingEngine(pushups).routeWorkoutCompletion(6, 2, 2);
      expect(r.action, 'final_test');
      expect(r.message, contains('100 push-ups'));
    });
  });
}
