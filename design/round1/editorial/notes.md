# Editorial — pushups-tracker, round 1

**Concept.** A calm, typographic direction that reads like a well-set running logbook: warm graphite
(dark) and paper (light) surfaces separated by 1 px hairlines and whitespace instead of elevation.
Personality comes from a strong display scale and exactly two accents — **teal** `#2FBFA6` for
go / progress / active, **amber** `#E6A85C` for rest, attention and the numbers that are the point.

## The three UX requests

1. **Onboarding without personal data** → screens **04** and **04b**. Two steps only, "Skip for
   now" top-right on both. Step 1 explains the app as a three-entry contents list; step 2 picks
   a plan (or skips). The only mention of profile data is a footnote pointing to
   Settings → Profile. Name / age / sex / weight / units / schedule live in **05 Settings → Profile**
   as ordinary rows labelled *Optional*, with "Add" affordances instead of blocking fields.
2. **No run intervals in the plan list** → **02 Plan browser** is a table of contents: week
   selector (1–12), section rule per week, one row per day with numeral + "Walk/jog intervals" +
   "18 segments · ~34 min" + status (NEXT UP chip / date / Done — states shown in the panel) +
   chevron. Tapping opens **03 Workout detail**: totals (34:00 / 18 / 8:00 jogging), a proportional
   walk/jog strip, the coach note, and the segment list collapsed as *Warm-up → 8× (Jog 1:00 +
   Walk 2:00) → Cool-down* with start times, "Show all 18" to expand. Primary "Start workout"
   for the next workout; the disabled variant with *"Workouts are started from Home when they
   come up in your schedule."* is shown in the panel.
3. **Dark-first with more colour** → dark graphite palette with a teal/amber pair, plus a paper
   light variant (**06 Home · light**). Every colour is mapped to a `ColorScheme` role in
   `tokens.json`; success/warning/accent go to the existing `AppColors` extension.

## What this direction does differently

- Colour is spent on **meaning, not surfaces**: no tinted backgrounds, no gradients, no third hue.
  Other directions will likely push saturated surfaces or a multi-accent palette.
- Lists are **indexes** (numerals, thick section rule, hairline dividers), not card stacks; only
  the Next-up card on Home is a bordered container.
- Numbers are the hero: large tabular amber figures (`~34`, `18`, `34:00`) carry the hierarchy.

## Debatable choices

- **Only two accents.** Calm and legible, but "more colour" is delivered as discipline — a user
  hoping for a vivid app may find it too restrained.
- **`tertiary` is a warm neutral** (`#CEC8BB` / `#5F5A50`), not a hue, to keep the two-accent
  rule; any M3 widget that defaults to tertiary will look grey.
- **success = primary, warning = secondary.** No separate green/orange; "done" and "go" share teal,
  so a completed row and the next row differ by shape (check vs. chip + left rule), not colour.
- **Start is enabled on the next workout's detail screen.** That makes *"This is your next
  workout — start it from Home."* unnecessary; keep it only if the team wants Start to stay
  Home-only (then the 03 footer becomes the disabled variant with that string).
- **Amber numerals** for durations/counts may read as "warning" to some users; it is the cost of
  using amber for both rest and numeric emphasis.
- **Segment list collapsed into a repeat block** (8× Jog/Walk) — clearer, but hides the absolute
  start time of each individual rep until "Show all 18" is tapped.
- Onboarding step 2 (**04b**) sits in row 2 next to the light screen, because row 1 is reserved
  for the five required dark screens.
- 12.5 px is used for the NEXT UP chip and stat micro-labels (still uppercase labels, never body).
