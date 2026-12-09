import '../../data/plan.dart';

/// Outcome of a routing decision.
///
/// `action` is one of:
/// - `advance`         → go to `week` / `column` (test routing)
/// - `repeat`          → repeat `targetWeek` (test routing)
/// - `next_day`        → same week, `day` is the next 0-based day
/// - `next_week`       → `week` is the next week, day 0, same column
/// - `exhaustion_test` → week finished; `testId` must be taken before `week`
/// - `final_test`      → last week finished; final test due
/// - `completed`       → last week finished on a plan without a final test
class RoutingResult {
  final String action;
  final int? week;
  final int? day;
  final int? column;
  final int? targetWeek;
  final String? testId;
  final String? message;

  const RoutingResult({
    required this.action,
    this.week,
    this.day,
    this.column,
    this.targetWeek,
    this.testId,
    this.message,
  });

  bool get isRepeat => action == 'repeat';
}

/// Plan routing. Works off one [Plan] accessor (never the repository), so the
/// same rules drive every plan: strength plans route through columns and
/// tests from their own JSON tables; column-less plans simply advance
/// day → week → completed.
class RoutingEngine {
  final Plan _program;

  RoutingEngine(this._program);

  Plan get plan => _program;

  RoutingResult routeInitialTest(int result) {
    if (_program.initialTest == null) {
      final week = _program.firstWeek;
      return RoutingResult(
        action: 'advance',
        week: week,
        day: 0,
        message: 'Start at Week $week, Day 1',
      );
    }
    final route = _program.routeInitialTest(result);
    return RoutingResult(
      action: 'advance',
      week: route['week'],
      column: route['column'],
      message: 'Start at Week ${route['week']}, Column ${route['column']}',
    );
  }

  RoutingResult routeExhaustionTest(String testId, int result) {
    final route = _program.routeExhaustionTest(testId, result);
    if (route['action'] == 'repeat') {
      return RoutingResult(
        action: 'repeat',
        targetWeek: route['targetWeek'] as int,
        testId: testId,
        message: 'You did $result. Repeat Week ${route['targetWeek']} before moving on.',
      );
    }
    return RoutingResult(
      action: 'advance',
      week: route['week'] as int,
      column: route['column'] as int,
      testId: testId,
      message: 'You did $result → Week ${route['week']}, Column ${route['column']}',
    );
  }

  /// Whether a final-test result passes the program goal.
  bool finalTestPassed(int result) {
    final goal = _program.finalGoal ?? 100;
    return result >= goal;
  }

  /// After completing a workout day, determine what comes next.
  RoutingResult routeWorkoutCompletion(int currentWeek, int currentDay, int currentColumn) {
    final weekData = _program.getWeek(currentWeek);
    if (weekData == null) {
      return const RoutingResult(action: 'repeat', message: 'Invalid week');
    }

    final days = weekData['days'] as List;
    final nextDay = currentDay + 1;

    if (nextDay < days.length) {
      return RoutingResult(
        action: 'next_day',
        week: currentWeek,
        day: nextDay,
        column: currentColumn,
        message: 'Next: Week $currentWeek, Day ${nextDay + 1}',
      );
    }

    final exhaustionTest = _program.getExhaustionTestAfterWeek(currentWeek);
    if (exhaustionTest != null) {
      return RoutingResult(
        action: 'exhaustion_test',
        week: currentWeek + 1,
        day: 0,
        column: currentColumn,
        testId: exhaustionTest['id'] as String,
        message: 'Week $currentWeek complete! Take the exhaustion test to unlock Week ${currentWeek + 1}.',
      );
    }

    if (currentWeek >= _program.lastWeek) {
      final goal = _program.finalGoal;
      if (_program.finalTest == null || goal == null) {
        return RoutingResult(
          action: 'completed',
          message: 'Week $currentWeek complete — ${_program.name} finished!',
        );
      }
      return RoutingResult(
        action: 'final_test',
        message: 'Week $currentWeek complete! Rest 1–2 days, then take the final test: '
            '$goal ${_program.unitNoun}.',
      );
    }

    return RoutingResult(
      action: 'next_week',
      week: currentWeek + 1,
      day: 0,
      column: currentColumn,
      message: 'Week $currentWeek complete! Next: Week ${currentWeek + 1}, Day 1',
    );
  }
}
