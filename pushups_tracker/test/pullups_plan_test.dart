import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/domain/routing/routing_engine.dart';

import 'helpers.dart';

/// Phase 4: the bundled Fifty Pullups plan loads, validates and routes
/// through its columns and tests to completion.
void main() {
  late Plan plan;
  late RoutingEngine engine;

  setUpAll(() async {
    plan = await loadPullupsPlan();
    engine = RoutingEngine(plan);
  });

  group('loading & validation', () {
    test('listed in the manifest and parsed as a v2 strength plan', () async {
      final repo = await loadPlanRepo();
      expect(repo.planIds, containsAll(['pushups_100', 'pullups_50']));
      expect(plan.version, 2);
      expect(plan.id, 'pullups_50');
      expect(plan.name, 'Fifty Pullups');
      expect(plan.kind, PlanKind.strengthSets);
      expect(plan.unit, 'reps');
      expect(plan.exercisePlural, 'pull-ups');
      expect(plan.description, isNotEmpty);
      expect(plan.finalGoal, 50);
    });

    test('6 weeks × 3 days, 3 columns, plus set last, columns non-decreasing', () {
      expect(plan.weekNumbers, [1, 2, 3, 4, 5, 6]);
      expect(plan.totalWorkoutDays, 18);
      for (final w in plan.weekNumbers) {
        expect(plan.daysInWeek(w), 3, reason: 'week $w');
        expect(plan.columnCount(w), 3, reason: 'week $w');
        for (var d = 0; d < 3; d++) {
          final steps = (plan.getDay(w, d)!['steps'] as List).cast<Map<String, dynamic>>();
          expect(steps.last['isPlus'], isTrue, reason: 'W$w D$d');
          expect(steps.where((s) => s['isPlus'] == true).length, 1, reason: 'W$w D$d');
          for (final s in steps) {
            final reps = (s['reps'] as List).cast<int>();
            expect(reps[0] <= reps[1] && reps[1] <= reps[2], isTrue, reason: 'W$w D$d $reps');
            expect(reps.every((r) => r > 0), isTrue);
          }
        }
      }
    });

    test('week totals grow within each column (no regressions week to week)', () {
      for (var c = 1; c <= 3; c++) {
        var prev = 0;
        for (final w in plan.weekNumbers) {
          final total = [for (var d = 0; d < 3; d++) plan.planFor(week: w, day: d, column: c)!.totalMinReps]
              .reduce((a, b) => a + b);
          expect(total, greaterThan(prev), reason: 'column $c week $w');
          prev = total;
        }
      }
    });

    test('column labels match the test ranges that lead to them', () {
      for (final t in plan.exhaustionTests) {
        final week = (t['afterWeek'] as int) + 1;
        final routing = (t['routing'] as List).cast<Map<String, dynamic>>();
        final labels = <String>[];
        var lower = 0;
        for (final rule in routing) {
          final max = rule['max'] as int;
          if (rule['action'] != 'repeat') labels.add(max >= 99999 ? '>${lower - 1}' : '$lower-$max');
          lower = max + 1;
        }
        expect(labels, [for (var c = 1; c <= 3; c++) plan.columnLabel(week, c)], reason: '${t['id']}');
      }
    });

    test('rank table covers every result for every age band', () {
      for (final age in [25, 45, 60]) {
        for (var r = 0; r <= 60; r++) {
          expect(plan.rankFor(age: age, result: r), isNotNull, reason: 'age $age result $r');
        }
      }
      expect(plan.rankFor(age: 30, result: 0), 1);
      expect(plan.rankFor(age: 30, result: 36), 7);
      expect(plan.lowRankTip, isNotNull);
    });
  });

  group('routing', () {
    final initial = <int, (int, int)>{
      0: (1, 1),
      2: (1, 1),
      3: (1, 2),
      5: (1, 2),
      6: (1, 3),
      8: (1, 3),
      9: (3, 2),
      11: (3, 2),
      12: (3, 3)
    };
    initial.forEach((result, expected) {
      test('initial $result → week ${expected.$1} column ${expected.$2}', () {
        final r = engine.routeInitialTest(result);
        expect((r.week, r.column), expected);
      });
    });

    test('exhaustion gates after weeks 2, 4, 5 with repeat thresholds', () {
      for (final (week, id, repeatMax) in [(2, 'ET1', 7), (4, 'ET2', 13), (5, 'ET3', 21)]) {
        final gate = engine.routeWorkoutCompletion(week, 2, 1);
        expect((gate.action, gate.testId, gate.week), ('exhaustion_test', id, week + 1));
        final fail = engine.routeExhaustionTest(id, repeatMax);
        expect((fail.isRepeat, fail.targetWeek), (true, week));
        final pass = engine.routeExhaustionTest(id, repeatMax + 1);
        expect((pass.action, pass.week, pass.column), ('advance', week + 1, 1));
        expect(engine.routeExhaustionTest(id, 999).column, 3);
      }
    });

    test('final test after week 6 passes at 50', () {
      expect(engine.routeWorkoutCompletion(6, 2, 3).action, 'final_test');
      expect(engine.finalTestPassed(49), isFalse);
      expect(engine.finalTestPassed(50), isTrue);
    });

    test('walks every column and test from the initial test to completion', () {
      final start = engine.routeInitialTest(4); // → W1 C2
      var (week, day, column) = (start.week!, 0, start.column!);
      var workouts = 0;
      var tests = 0;
      var done = false;
      while (!done) {
        expect(plan.planFor(week: week, day: day, column: column), isNotNull, reason: 'W$week D$day');
        workouts++;
        final r = engine.routeWorkoutCompletion(week, day, column);
        switch (r.action) {
          case 'next_day' || 'next_week':
            (week, day) = (r.week!, r.day!);
          case 'exhaustion_test':
            tests++;
            final ranges = plan.getExhaustionTestAfterWeek(week)!['routing'] as List;
            final passing = ((ranges.first as Map)['max'] as int) + 3; // just past the repeat gate
            final t = engine.routeExhaustionTest(r.testId!, passing);
            expect(t.action, 'advance');
            (week, day, column) = (t.week!, 0, t.column!);
          case 'final_test':
            expect(engine.finalTestPassed(50), isTrue);
            done = true;
          default:
            fail('unexpected action ${r.action}');
        }
        expect(workouts, lessThanOrEqualTo(18));
      }
      expect((workouts, tests), (18, 3));
    });
  });
}
