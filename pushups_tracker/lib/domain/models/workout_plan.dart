// Migration aliases (spec §4.1): the pre-multi-plan names map onto the
// generalized domain model. New code should use PlanDay / RepStep directly;
// these go away once every call site is migrated.
import 'plan_day.dart';

export 'plan_day.dart';

typedef WorkoutPlan = PlanDay;
typedef PlannedSet = RepStep;
