# Multi-Plan Support — Modification Plan

Status: proposal · Date: 2026-11-25 · Codebase: `pushups_tracker/` (Flutter + BLoC + Drift)

## 1. Goal

Turn the single-program app (100 Pushups, hard-wired to `assets/program_v1.json`)
into a multi-plan app that ships several training plans, each stored as an
individual local JSON file:

- **Pushups** (current program, unchanged behavior)
- **Pullups** (same "test → columned weeks → exhaustion tests" structure)
- **5K running** (interval plan: per-day segments by time *or* distance, with
  pace labels — walk / jog / run — and optional notes)

Non-goals (for now): user-authored plans, cloud sync of plans, GPS tracking,
pace measurement. The running plan is *prescriptive* (tells you what to do and
counts down segments); it does not record GPS or actual pace.

## 2. Current state (what we build on)

| Piece | Today | Multi-plan impact |
|---|---|---|
| `assets/program_v1.json` | Single program, `rootBundle` string load | Becomes one file among several in `assets/plans/` |
| `ProgramRepository` | Parses that one JSON; exposes weeks/days/tests/routing | Generalize into a plan loader + per-plan repository |
| `WorkoutPlan` / `PlannedSet` (domain) | Reps-only sets | Generalize to typed steps (reps, run segments) |
| Drift DB (`Users`, `ScheduledSlots`, `Workouts`, `WorkoutSets`, `Tests`) | No plan identity anywhere | Add `planId`; generalize `WorkoutSets` → step results |
| Routing engine | week/column + test routing (pushups rules) | Same mechanics; column-less plans route on week/day only |
| Workout session screen + bloc | rep counter + rest timer | New execution mode for timed/distance segments |
| Reschedule / notifications / schedule | date-based, plan-agnostic | Carry `planId` through, minor changes |

## 3. Plan file format (schema v2)

One JSON per plan under `assets/plans/`, plus a manifest. Example sketches:

### 3.1 Manifest (asset listing is not discoverable at runtime)

```json
// assets/plans/manifest.json
{
  "plans": [
    {"id": "pushups_100", "file": "pushups_100.json"},
    {"id": "pullups_50", "file": "pullups_50.json"},
    {"id": "c25k", "file": "couch_to_5k.json"}
  ]
}
```

All three files are also declared in `pubspec.yaml` (`assets/plans/` directory entry).

### 3.2 Strength plan (pushups/pullups) — evolution of current format

```json
{
  "version": 2,
  "id": "pullups_50",
  "name": "Fifty Pullups",
  "kind": "strength_sets",
  "unit": "reps",
  "exercise": { "singular": "pull-up", "plural": "pull-ups" },
  "initialTest": { "...": "same shape as today (ranks by age band, startRouting)" },
  "weeks": [
    {
      "week": 1,
      "columnLabels": ["< 3", "3-6", "7-10"],
      "days": [
        {
          "restSeconds": 90,
          "notes": "optional day-level note",
          "steps": [
            { "type": "set", "reps": [1, 2, 3] },
            { "type": "set", "reps": [2, 3, 4], "isPlus": true }
          ]
        }
      ]
    }
  ],
  "exhaustionTests": [ "same shape as today" ],
  "finalTest": { "same shape as today" }
}
```

Changes vs v1: `sets`+`isPlus[]` merged into a single `steps[]` list (one object
per set, reps still per-column arrays); adds `kind`, `exercise` naming,
optional `notes` on days and steps. A v1→v2 converter for `program_v1.json`
keeps the pushups content bit-identical (and the existing repository tests
validate the conversion).

### 3.3 Running plan (5K) — new shape

```json
{
  "version": 2,
  "id": "c25k",
  "name": "Couch to 5K",
  "kind": "run_intervals",
  "weeks": [
    {
      "week": 1,
      "days": [
        {
          "notes": "Brisk 5-minute warm-up walk before the intervals.",
          "steps": [
            { "type": "segment", "durationSec": 60,  "pace": "jog" },
            { "type": "segment", "durationSec": 90,  "pace": "walk" },
            { "type": "segment", "durationSec": 60,  "pace": "jog" },
            { "type": "segment", "durationSec": 90,  "pace": "walk", "notes": "optional per-step note" }
          ]
        },
        {
          "steps": [
            { "type": "segment", "distanceM": 400, "pace": "run" },
            { "type": "segment", "distanceM": 200, "pace": "walk" }
          ]
        }
      ]
    }
  ]
}
```

Rules:
- A segment is measured by **either** `durationSec` **or** `distanceM` (exactly
  one required; schema-validated at load).
- `pace` ∈ `walk | jog | run` (extensible string; UI maps it to label+color+icon).
- `notes` optional at plan, week, day and step level.
- No columns, no tests → `initialTest`/`exhaustionTests`/`finalTest` are simply
  absent; the plan starts at week 1 day 0 and advances linearly.

## 4. Code changes by layer

### 4.1 Domain (`lib/domain/models/`)

- New `plan.dart`:
  - `PlanMeta { id, name, kind (enum: strengthSets | runIntervals), unit, exerciseNaming }`
  - `sealed class PlanStep` with:
    - `RepStep { reps, isPlus }` (column resolved at read time, as today)
    - `RunSegmentStep { durationSec? | distanceM?, pace, notes? }`
  - `PlanDay { week, day, column?, columnLabel?, restSeconds?, notes?, List<PlanStep> steps }`
    — keeps `summary`, `estimatedDuration`, `title` helpers, extended:
    run days estimate from segment durations (distance-based segments need a
    nominal pace per `pace` level for the estimate — constant table, e.g.
    walk 10:00/km, jog 6:30/km, run 5:00/km, only used for display).
- `WorkoutPlan`/`PlannedSet` are replaced by `PlanDay`/`RepStep`; keep type
  aliases during the migration to limit the blast radius, then remove.

### 4.2 Data (`lib/data/`)

- `PlanRepository` (replaces `ProgramRepository`):
  - `loadAll()`: reads manifest → loads each file → **validates** (schema
    checks: required fields, exactly one of durationSec/distanceM, pace in
    enum, column arrays all same length) → `FormatException` with plan id +
    path on failure.
  - `Plan planFor(String planId)` — per-plan accessor object exposing the
    current query API (`getWeek`, `getDay`, `planFor(week, day, column)`,
    tests, routing) so call sites change mechanically.
  - Keeps the v1 loader for `program_v1.json` content only as a conversion
    path in tests; the bundled pushups plan ships as v2.
- Drift schema v1 → v2 migration:
  - **New table `PlanStates`**: `planId TEXT PRIMARY KEY`,
    `status TEXT ('not_started' | 'active' | 'paused' | 'completed')`,
    `currentWeek`, `currentDay`, `currentColumn` (nullable), `pendingTest`,
    `startedAt`, `pausedAt`, `completedAt`. One row per plan the user has
    touched; exactly one row may be `active` at a time.
  - `Users`: keeps global profile + schedule prefs; `currentWeek/Day/Column`,
    `pendingTest`, `programCompletedAt` migrate into `PlanStates` rows
    (pushups → its current values; new plans start `not_started`).
  - `ScheduledSlots`, `Workouts`, `Tests`: + `planId TEXT NOT NULL DEFAULT 'pushups_100'`
  - `WorkoutSets` → rename/generalize to `WorkoutSteps`:
    `setIndex → stepIndex`, `prescribed` stays (reps OR seconds OR meters —
    the step's `unit` column, new), `performed` same idea, + `pace TEXT` (null
    for strength), keep `isPlus`, `restExtendedSec`.
  - Migration: `ALTER TABLE` adds with defaults; `WorkoutSets` data is copied
    into the new shape (`unit='reps'`). All existing history stays valid.

### Pause / resume semantics (one active plan at a time)

- **Pause** the active plan → its `PlanStates.status` becomes `paused`
  (position preserved) and its *pending* `ScheduledSlots` are marked
  `skipped` (reason: paused). Notifications for it stop.
- **Switch/activate** another plan → if `not_started`, run its start flow
  (initial test for strength plans, week 1 day 0 for 5K); if `paused`,
  offer "resume where you left off (Week X Day Y)" — default — or restart.
- **Resume** regenerates `ScheduledSlots` from the stored position using the
  current global schedule prefs (`daysOfWeek`, `timeOfDay` stay global in v1).
- Home/program/session screens always read the single `active` row.

### 4.3 Routing / progression (`lib/domain/routing/`, `lib/services/`)

- `RoutingEngine` works off the `Plan` accessor, not the singleton repository.
- Column-less plans: routing reduces to "next day; after last day of week →
  next week; after last week → programCompleted". No test routing.
- Pullups reuses today's full test/routing machinery with its own JSON tables.
- `ProgressionService`, `RescheduleEngine`, `NotificationService`: accept
  `planId` when computing slots; per-plan schedules live under one user
  (v1 keeps *one active plan at a time* — switching plans suspends the other's
  pending slots; parallel plans are a later decision, see §7).

### 4.4 Presentation (`lib/presentation/`)

- **Plan picker**: new screen (grid of plan cards: name, kind icon, short
  description, "active" badge). Entry points: onboarding step 0 and Settings →
  "Switch plan".
- **Program screen**: renders the active plan's weeks/days; run days show
  segment summaries (`1:00 jog · 1:30 walk ×4`) instead of rep columns.
- **Workout preview**: shared card renders `PlanDay.summary` for both kinds.
- **Workout session** (biggest change):
  - Strength mode = today's flow (rep counter, plus-set, rest timer).
  - Run mode: current segment card (pace label + big countdown for timed
    segments; distance segments show target distance + elapsed timer and a
    "Done" tap), auto-advance between segments with haptic/sound cue, segment
    progress bar (3 of 8), optional per-segment notes shown up front.
  - Bloc: `WorkoutBloc` gets a step-type-driven event path; the wall-clock
    rest-timer pattern is reused for segment countdowns (`segmentEndsAt`,
    tick-derived display) — same app-resume safety as today's rest timer.
- **Progress/dashboard**: per-plan metrics. Strength: total reps, plus-set
  history (today's charts work unchanged). Run: total time, total distance
  (planned), sessions per week. Charts filter by plan.

### 4.5 Onboarding / settings

- Onboarding: pick plan first; strength plans keep the initial max-reps test
  flow (with the plan's own rank table); 5K skips it (optional: "can you jog
  10 min?" self-check, informational only).
- Settings: active plan name, switch plan (with confirm dialog noting pending
  slots are rescheduled), per-plan reset.

## 5. Plan content to author

- `pushups_100.json` — mechanical v1→v2 conversion of `program_v1.json`
  (verify identical against existing repository tests).
- `pullups_50.json` — needs the actual program tables (weeks/columns/tests).
  Candidate source: the classic "Fifty Pullups" program (same structure as
  100-pushups). **Content decision for Ale** before implementation.
  → 2026-11-26: shipped with tables generated to the 100-pushups shape (6 weeks
  × 3 days × 3 columns, 5–9 sets/day, 90/120 s rests, ET1/ET2/ET3, goal 50).
  Ale must review the numbers; the week-5→6 jump (22→50) is the debatable part.
- `couch_to_5k.json` — 9-week C25K-style interval progression (3 days/week,
  walk/jog intervals by time; later weeks add distance-based days).
  **Content decision for Ale** (or I draft it and he adjusts).
  → 2026-11-26: shipped as `couch_to_5k.json` (id `couch_to_5k`, not `c25k`):
  the slow kimi-k3 progression mapped 1:1 — 12 weeks × 3 days, every day framed
  by a 5-min warm-up walk and 5-min cool-down walk; weeks 1–11 time-based;
  week 12 is by distance (4 km / 4.5 km / 5 km, self-reported with "Done").

## 6. Phases

Status as of 2026-12-07: six phases, **schema v4**, metric/imperial units and the
initial-test start flow are implemented and green in the working tree
(`flutter analyze` clean, `flutter test` **146/146**, `flutter build apk --debug`
OK); the Aurora redesign (2026-12-07) sits on top of the same tree. Nothing is
committed — the working tree is cumulative, so per-phase history is no longer
recoverable. Remaining work is Ale's: review the pullups/5K content tables and
do a manual on-device pass (paused run with screen off, "Timer alerts"
migration, export share sheet, Progress charts with real data).

1. ~~**Schema + repository**~~ — done: v2 format, validator, manifest,
   `PlanRepository`, pushups converted; existing tests green against it.
2. ~~**DB migration**~~ — done: Drift v3, `planId` columns, `WorkoutSteps`;
   fixture-based migration test.
3. ~~**Domain generalization**~~ — done: `PlanStep`/`RepStep`/`RunSegmentStep`
   + `PlanDay`, `typedef` aliases kept, routing/progression/reschedule take a
   `PlanLookup`, `WorkoutBloc` builds sessions from plan steps (`StepCompleted`,
   `StepSelected(index)`).
4. ~~**Pullups plan**~~ — done: `pullups_50.json` (engineered tables, Ale to
   review), plan picker + `plan_start_screen` (onboarding step 0 and Settings →
   Switch plan), `PlanActivationService` with pause/resume.
5. ~~**Run execution mode**~~ — done: run-mode session UI (`run_session_view.dart`:
   overview with notes → Start, pace card + wall-clock countdown / distance +
   elapsed + Done, segment progress bar, one advance cue per auto-advance),
   `SegmentStarted`/`SegmentTicked` + `segmentStartedAt`/`segmentEndsAt` in the
   bloc (catch-up after background / restore), screen-off segment-end alerts,
   `couch_to_5k.json`.
6. ~~**Progress per plan + polish**~~ — done: Progress tab filtered by plan
   (plan chips + plan name header; strength: reps / plus-set charts; run: total
   timed time, distance done/planned, sessions and sessions-per-week chart),
   Home stats filtered by the active plan, exports append `planId`/`planName`
   (legacy columns keep their order; JSON adds `activePlanId` + `plans`),
   "segments" wording on run plans (resume, preview, history), `restEndAlert`
   → "Timer alerts" (`settings.timerAlerts`, legacy value migrated), run-mode
   pause/resume (`SegmentPaused`/`SegmentResumed`, `segmentPausedAt`).
7. ~~**Schema v4 + units + test-first start**~~ — done (2026-12-07):
   `WorkoutSteps.elapsed_sec` (nullable) with a v3→v4 fixture migration test;
   run segments record their real duration (frozen value when paused) and every
   "total time" surface (run summary, Progress card, history line, CSV/JSON
   exports) now counts timed **and** distance segments; `units` app setting
   (`settings.units`, `UnitSystem`, default metric) drives distance and body
   weight display/entry while storage stays meters/kg; a plan with an
   `initialTest` runs it on first launch too (`PlanStartScreen.finishRoute`),
   with an explicit "Skip test — start at Week 1, Column 1" action.

8. ~~**JSON backup export / import**~~ — done (2026-12-26): Settings → Data →
   **Export backup (JSON)** shares one `konatus_backup_<stamp>.json`
   (`ExportService.shareJsonBackup`) and **Import backup (JSON)** restores it
   (`ImportService`, `file_selector` picker, confirm dialog with a summary,
   then a fresh home). The JSON now also carries a `settings` section
   (`AppSettings.toBackupJson`); import replaces every table in one transaction,
   validates the whole file first (JSON/app id/schema ≤ current/unique ids/FKs),
   accepts pre-v3 backups (rows default to `pushups_100`, position rebuilt from
   the legacy `users` columns), then clears the session snapshot, re-syncs
   `ActivePlan`, refreshes reminders and applies the settings section if present.
   Tests: `test/import_service_test.dart`, `test/import_ui_test.dart` (191 total).

Each phase ships green (`flutter analyze`, `flutter test`, debug APK builds).
Phases 1–3 are invisible to the user; 4 delivers multi-plan value; 5 delivers
the 5K capability.

## 7. Open decisions (need Ale's call)

1. ~~**Parallel plans**~~ → **resolved**: one active plan at a time, WITH
   pause/resume (Ale's call, 2026-11-25). `PlanStates` keeps each plan's
   position independently, so switching plans never loses progress (see
   §4.2 "Pause / resume semantics"). Full parallel activation stays possible
   later and remains additive, not a migration.
2. ~~**Pullups program source**~~ → **resolved**: the classic *Fifty Pullups*
   program (same structure as 100-pushups: initial test, columns, exhaustion
   tests).
3. ~~**5K program source**~~ → **resolved**: the slow C25K progression already
   generated (kimi-k3, 2026-11-22), at
   `~/benchmarks/couch5k-2026-11-22/respuesta-kimi-k3.md` — 10-12 weeks,
   2-3 sessions/week, time-based walk/jog intervals. Maps 1:1 onto
   `durationSec` + `pace` segments.
4. ~~**Distance segments UX**~~ → **resolved**: no GPS; user self-reports
   completion ("Done" tap). GPS tracking stays out of scope.
5. ~~**Plan language**~~ → **resolved**: English only for now (Ale's call,
   2026-11-25). No `es`/`en` fields in plan JSON; plan content and UI strings
   stay English. Adding locales later is additive.
6. ~~**Schema v4 for distance-segment durations?**~~ → **resolved** (Ale's call,
   2026-12-07): v4 adds `elapsed_sec` to `WorkoutSteps`; distance segments
   record their duration and "total time" includes them.
7. **Content review** (open, 2026-11-26; numbers measured 2026-12-07): the
   `pullups_50` tables were generated to the 100-pushups shape — the outlier is
   **week 5 → 6**, where the max single set goes 18 → 30 (+67%) and weekly
   volume 529 → 789 reps (+49%) after +29%/+35% in the preceding weeks. The
   `couch_to_5k` week-12 distance conversion (4.0 / 4.5 / 5.0 km) is a judgment
   call and now *regresses* against week 11, whose 30-min jog implies ~4.6 km.
   Both still need Ale's eyes before they are treated as canon.
8. ~~**Units**~~ → **resolved**: an app setting (`settings.units`), not a schema
   change. Metric is the default; the database keeps meters and kg, conversion
   happens only at display/entry.
9. ~~**Initial test on a clean install**~~ → **resolved** (Ale's call,
   2026-12-07): the first-run onboarding opens the plan's own initial test for
   strength plans ("the one that always does the test"), with a visible skip.
   The two escape hatches — "Skip for now" and "I'll pick later" — still start
   the default plan at Week 1, Column 1 without a test.
10. ~~**App name**~~ → **resolved** (2026-12-07): **Konatus** (display name in
    `main.dart`, AndroidManifest and Info.plist; package/applicationId unchanged).
    "Daymark" was already in use by another app.
