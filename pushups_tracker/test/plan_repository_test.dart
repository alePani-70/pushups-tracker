import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pushups_tracker/data/plan.dart';
import 'package:pushups_tracker/data/plan_repository.dart';

import 'helpers.dart';

void main() {
  late Plan plan;

  setUpAll(() async {
    plan = await loadPushupsPlan();
  });

  group('planFor', () {
    test('Week 1 Day 1 Column 3 matches the program table', () {
      final day = plan.planFor(week: 1, day: 0, column: 3)!;
      expect(day.summary, '10 · 12 · 7 · 7 · 9+');
      expect(day.restSeconds, 60);
      expect(day.totalMinReps, 45);
      expect(day.columnLabel, '11-20');
      expect(day.sets.last.isPlus, isTrue);
      // 45 reps × 2 s + 4 rests × 60 s = 330 s → 6 min
      expect(day.estimatedMinutes, 6);
    });

    test('Week 5 Day 2 has 8 sets with 45 s rest', () {
      final day = plan.planFor(week: 5, day: 1, column: 1)!;
      expect(day.setCount, 8);
      expect(day.restSeconds, 45);
      expect(day.sets.where((s) => s.isPlus).length, 1);
    });

    test('out-of-range column is clamped and invalid day is null', () {
      expect(plan.planFor(week: 1, day: 0, column: 9)!.column, 3);
      expect(plan.planFor(week: 1, day: 0, column: 0)!.column, 1);
      expect(plan.planFor(week: 1, day: 3, column: 1), isNull);
      expect(plan.planFor(week: 7, day: 0, column: 1), isNull);
    });
  });

  group('rank table', () {
    test('age bands', () {
      expect(Plan.ageBandKey(25), 'age_lt40');
      expect(Plan.ageBandKey(39), 'age_lt40');
      expect(Plan.ageBandKey(40), 'age_40_55');
      expect(Plan.ageBandKey(55), 'age_40_55');
      expect(Plan.ageBandKey(56), 'age_gt55');
    });

    test('ranks per band from the program table', () {
      expect(plan.rankFor(age: 30, result: 4), 1);
      expect(plan.rankFor(age: 30, result: 14), 2);
      expect(plan.rankFor(age: 30, result: 15), 3);
      expect(plan.rankFor(age: 45, result: 13), 3);
      expect(plan.rankFor(age: 60, result: 11), 3);
      expect(plan.rankFor(age: 60, result: 101), 7);
      expect(plan.rankFor(age: 30, result: 151), 7);
    });

    test('inRange parses both range styles', () {
      expect(Plan.inRange('6-14', 6), isTrue);
      expect(Plan.inRange('6-14', 14), isTrue);
      expect(Plan.inRange('6-14', 15), isFalse);
      expect(Plan.inRange('>150', 150), isFalse);
      expect(Plan.inRange('>150', 151), isTrue);
      expect(Plan.inRange('garbage', 1), isFalse);
    });
  });

  group('describeRouting', () {
    test('initial routing reads naturally', () {
      final routing = (plan.initialTest!['startRouting'] as List).cast<Map<String, dynamic>>();
      expect(
        plan.describeRouting(routing),
        '≤5 → Week 1 Col 1 · 6–10 → Week 1 Col 2 · 11–20 → Week 1 Col 3 · 21–30 → Week 3 Col 2 · >30 → Week 3 Col 3',
      );
    });

    test('exhaustion test routing includes the repeat rule', () {
      final et1 = plan.getExhaustionTestAfterWeek(2)!;
      final text = plan.describeRouting((et1['routing'] as List).cast<Map<String, dynamic>>());
      expect(text, startsWith('≤15 repeat Week 2 · 16–20 → Week 3 Col 1'));
      expect(text, endsWith('>25 → Week 3 Col 3'));
    });
  });

  group('plan metadata (schema v2)', () {
    test('identity and kind', () {
      expect(plan.id, 'pushups_100');
      expect(plan.name, 'One Hundred Pushups');
      expect(plan.kind, PlanKind.strengthSets);
      expect(plan.unit, 'reps');
      expect(plan.exercisePlural, 'push-ups');
      expect(plan.totalWorkoutDays, 18);
    });
  });

  group('PlanRepository loading & validation', () {
    test('manifest loads and default plan exists', () async {
      final repo = await loadPlanRepo();
      expect(repo.planIds, contains('pushups_100'));
      expect(repo.activePlan.id, 'pushups_100');
      expect(() => repo.plan('nope'), throwsArgumentError);
    });

    test('empty manifest fails', () async {
      final repo = PlanRepository();
      Future<String> loader(String path) async => json.encode({'plans': []});
      expect(() => repo.loadAll(loader: loader), throwsFormatException);
    });

    test('missing default plan fails', () async {
      final repo = PlanRepository();
      final files = <String, String>{
        PlanRepository.manifestPath: json.encode({
          'plans': [
            {'id': 'other', 'file': 'other.json'}
          ]
        }),
        'assets/plans/other.json': json.encode(_minimalRunPlan()),
      };
      Future<String> loader(String path) async => files[path]!;
      expect(() => repo.loadAll(loader: loader), throwsFormatException);
    });

    test('run plan with both duration and distance in a segment is rejected', () {
      final doc = _minimalRunPlan();
      final step = ((doc['weeks'] as List)[0]['days'] as List)[0]['steps'][0] as Map<String, dynamic>;
      step['durationSec'] = 60; // distanceM already present → invalid
      expect(() => Plan.fromJson(doc, source: 'bad.json'), throwsFormatException);
    });

    test('run plan with unknown pace is rejected', () {
      final doc = _minimalRunPlan();
      final step = ((doc['weeks'] as List)[0]['days'] as List)[0]['steps'][0] as Map<String, dynamic>;
      step['pace'] = 'sprint';
      expect(() => Plan.fromJson(doc, source: 'bad.json'), throwsFormatException);
    });

    test('minimal run_intervals plan parses', () {
      final p = Plan.fromJson(_minimalRunPlan(), source: 'run.json');
      expect(p.kind, PlanKind.runIntervals);
      expect(p.initialTest, isNull);
      expect(p.daysInWeek(1), 1);
    });

    test('strength plan without initialTest is rejected', () {
      final doc = _minimalRunPlan()
        ..['kind'] = 'strength_sets';
      ((doc['weeks'] as List)[0]['days'] as List)[0]['steps'] = [
        {'type': 'set', 'reps': [1], 'isPlus': false}
      ];
      expect(() => Plan.fromJson(doc, source: 'bad.json'), throwsFormatException);
    });
  });
}

Map<String, dynamic> _minimalRunPlan() => {
      'version': 2,
      'id': 'run_test',
      'name': 'Run Test',
      'kind': 'run_intervals',
      'weeks': [
        {
          'week': 1,
          'days': [
            {
              'steps': [
                {'type': 'segment', 'distanceM': 400, 'pace': 'run'}
              ]
            }
          ]
        }
      ]
    };
