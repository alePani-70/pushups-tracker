# Volt — round 1

**Concept.** A flat colour-block sports poster: near-black charcoal surfaces, no gradients, glows or
hairlines, and a strict three-accent grammar — **lime = go** (next up, start, success), **coral =
effort** (jog segments, warnings), **blue = info** (walk segments, upcoming, coach notes). Heavy
uppercase titles and oversized tabular numerals (34 min, 8 jogs, day numbers) carry the hierarchy.

## The three UX requests

1. **Skippable onboarding, no personal data** — screens *4* and *4b*. Two steps only: (1) what the
   app does, as a 100 / 50 / 5K poster; (2) pick a plan. "Skip for now" is a filled chip in the
   top-right of **both** steps; skipping step 2 lands on Home with an empty "Pick a plan" state.
   No name/age/sex/weight anywhere. Those fields live in **Settings → Profile** (screen *5*),
   marked OPTIONAL, all defaulting to "Not set", with units and workout schedule alongside, between
   Plan and Workout session in the existing section rhythm.
2. **Plan browser without the segment blob** — screen *2*. Each day card = day-number block +
   one-line description ("Walk/jog intervals") + meta ("18 segments · ~34 min") + status line with
   colour dot (Next up / Upcoming / Done check) + chevron. Tapping opens screen *3*: a proportional
   walk/jog bar for the whole session (blue/coral, 0:00 → 34:00), walk/jog totals, the coach note,
   and a numbered segment list with start offsets and durations. Start lives in a bottom dock;
   the disabled variants (lock icon + the two existing reason strings) are drawn in the design
   panel under "Start states".
3. **Dark mode with colour** — all row-1 screens; light Home in row 2. Dark = charcoal ramp
   #0C0C0D → #2A2B30 with true-black lowest. Light = bone #F7F6F2 with ink-black primary and lime
   used only as a fill (Next-up card, nav pill). Full role mapping in `tokens.json`; success /
   successContainer / warning go into the existing `AppColors` extension.

## What Volt does differently from the other likely directions

- Colour is **semantic, not decorative**: the same coral means "jog/effort" on Home, the plan
  browser bar, the workout detail and Settings → Reset. Others will likely use a single accent
  plus tints.
- **Numbers are the hero** (76 px display numerals) rather than illustrations or rings.
- Light mode is **not an inverted dark theme**: primary flips from lime to ink black, because lime
  text on bone is unreadable; the lime survives as big blocks.
- No borders anywhere — depth comes from the charcoal ramp and true-black insets.

## Debatable choices

- **Three accents** — strong identity, cost: more colour noise in a live workout screen; may need
  coral/blue toned down while a timer runs.
- **`primary` differs in hue between themes** (lime in dark, black in light). Correct for contrast
  but means `ColorScheme.primary` widgets (Switch, TextButton) change character across modes.
- **Coral is both `tertiary` (jog) and `warning`**; `error` (#FF4769) sits close to it in dark — a
  destructive action and a jog segment look related.
- **Next-up card is structurally different per theme** (dark: charcoal + lime bar; light: solid
  lime block) — needs one extra conditional in Flutter.
- **Start from workout detail is enabled for the next-up day** — a behaviour change from today's
  Home-only rule; the old copy is kept as the fallback variant if the rule stays.
- **Onboarding is 2 steps, not 3**; reminders/permissions are deferred to Settings → Workout session.
- Settings omits the "Program (advanced)" section in the mock to fit the frame; it stays where it is.
- Row 2 adds an extra dark frame (onboarding step 2) besides the light screen and the panel, so the
  plan-choice step is actually drawn.
