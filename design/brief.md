# Brief — pushups-tracker redesign, round 1 (design only)

You are designing **mobile UI mockups** (not implementing code) for a real, working Flutter app
that is already on the phone. Three independent designers are each producing one direction; you
produce **one** of them. Do not touch any file outside your assigned output directory.

## The app

`~/pushups-tracker/pushups_tracker` — a Flutter (Material 3) training-plans app called
**pushups-tracker**. One active plan at a time, several plans shipped as JSON assets:
`pushups_100` (sets / reps / rest seconds), `pullups_50`, `couch_to_5k` (walk / jog intervals,
self-reported distance). UI copy is **English only** (a standing decision — do not add Spanish,
do not add localization scaffolding).

Read these before drawing, they define the real content and the real problems:
- `lib/presentation/dashboard/dashboard_screen.dart` — Home
- `lib/presentation/program/program_screen.dart` — the plan browser (the cluttered list)
- `lib/presentation/onboarding/onboarding_screen.dart` — the current 4-step onboarding
- `lib/presentation/settings/settings_screen.dart` — Settings, already has a "Your profile" row
- `lib/presentation/theme/app_theme.dart` — current palette (it is a flat, plain Material 3 seed)
- `assets/plans/couch_to_5k.json` and `assets/plans/manifest.json` — real plan content

## The three UX requests from the user (every direction must solve all three)

1. **Onboarding must stop demanding personal data up front.** Today the app opens straight into
   "Choose your plan" and then asks for age / profile data before you can use it. New flow: a
   short, genuinely skippable intro (2–3 screens max, "Skip for now" available on each) that only
   explains what the app does and lets you pick a plan *or* skip that too. **Name, age, sex,
   weight, units and workout schedule move to Settings → Profile** (an ordinary settings section,
   editable later, nothing blocks first use).
2. **The plan browser list must stop showing the run intervals.** Right now each day card prints
   the whole segment string (`5:00 walk · 1:00 jog · 2:00 walk · 1:00 jog · …`). New rule: the list
   shows **one short human description per day** (e.g. "Walk/jog intervals" + a meta line
   "18 segments · ~34 min"), and **tapping the card opens a separate workout detail screen** with
   the full segment breakdown — the pattern every good mobile fitness app uses.
3. **Dark mode with more colour.** The app is dark-first with a dull blue seed today. Every
   direction must deliver a **dark-first** palette with real personality, plus a coherent
   **light** variant, and Material 3 semantic roles that map cleanly onto Flutter's `ColorScheme`.

## Content already extracted for you (do not re-read the Dart sources)

The app sources were read in a previous run; these are the real strings and numbers to put in the
mockups. Reading the code again is optional — spend your budget on drawing and iterating instead.

- Plans shipped: **One Hundred Pushups** (strength sets, 6 weeks), **Fifty Pullups** (strength sets,
  6 weeks), **Couch to 5K** — 12 weeks × 3 days. Couch to 5K description: *"A gentle 12-week
  walk/jog progression to running 5 km nonstop."*
- Couch to 5K **Week 1–2** day = 18 segments, ~34 min: `5:00 walk`, 8 × (`1:00 jog` / `2:00 walk`),
  `5:00 walk`. **Week 3–4** = 14 segments, ~34 min, 2:00 jogs. **Week 12** = 3 segments, ~10 min,
  distance-based jogs 4000 / 4500 / 5000 m — Week 12 Day 3 is **race day**.
- Week 1 Day 1 coach note: *"Jog at a pace where you can still hold a conversation."*
- Current theme: Material 3 seed `#2F6FED`, dark surface `#0F1318`, and an `AppColors`
  ThemeExtension already carrying `accent`, `success`, `successContainer`, `warning` — so your
  `tokens.json` success / warning colours belong in that extension, everything else on `ColorScheme`.
- Current "start" reasons, reuse as the disabled-button copy on the workout detail screen:
  *"This is your next workout — start it from Home."* and
  *"Workouts are started from Home when they come up in your schedule."*
- Settings already groups: Plan, Profile, Workout session, Program (advanced), Data — put Profile
  in that same rhythm rather than inventing a new structure.
- The current plan list prints `plan.summary`, which *is* the full segment blob — that is the
  clutter request #2 is about.

**Budget discipline:** write `index.html`, `tokens.json` and `notes.md` in three `write_file` calls
without re-exploring, render, look at the PNG, fix, render again. Finish in ≲ 15 tool calls.

## Screens to draw (all five, same content, phone 390 × 844 logical px)

1. **Home** — dark. Active plan + where you are in it; a prominent "Next up" card
   (`Week 1 · Day 1`, `Wed 9 Dec at 18:00`, `~34 min`, `18 segments`); a stats row
   (`Total time 0:00`, `Sessions 0`, `Distance —`); "Upcoming" with the following sessions;
   bottom navigation Home / Progress / Schedule.
2. **Plan browser** — dark. Week selector, 4–6 day cards, each with the new short description +
   meta line + status (done / next / upcoming) + chevron. Show one card marked "next up".
3. **Workout detail** — dark. Reached by tapping a day card. Full segment breakdown rendered as
   something better than a text blob (timeline / segment list with durations), total time, a
   primary Start action (show also the "not your next workout" disabled variant with its reason),
   back navigation.
4. **Onboarding** — the new skippable intro. Draw at least the first screen plus the plan-choice
   step, and show where "Skip for now" lives. No age/name fields anywhere.
5. **Settings with the Profile section** — dark. Profile (name, age, sex, weight, units), plan,
   notifications, export, reset. This is where onboarding-free users complete their data.

Also draw **one light-mode screen** (Home or Plan browser) so the light variant is judged too.

## Layout of your deliverable

One `index.html`, self-contained, laid out as a wide board (~1500–1700 px) that a single
screenshot reads legibly:

- Row 1: the five dark screens, side by side, in phone frames with a **dark phone chrome**
  (status bar 00:40 / Dec 6 / 71 % battery, gesture bar at the bottom) and a label under each.
- Row 2: the light-mode screen next to a **design-system panel**: light palette swatches with hex
  codes, dark palette swatches with hex codes, radius + type scale + iconography notes.

Write the mockup so it *looks like a real app*, not a wireframe: real copy, real numbers, real
icons (inline SVG only), realistic states.

## Hard constraints

- **Pure HTML + CSS + inline SVG. No external requests**: no CDN, no Google Fonts, no remote
  images. System font stack (`-apple-system, "SF Pro Text", "Segoe UI", Roboto, sans-serif`) —
  design the personality with colour, spacing, weight and shape, not with a downloaded typeface.
- **Material 3 compatible tokens**, not arbitrary CSS: every colour in `tokens.json` must name the
  M3 / Flutter role it fills, for both brightnesses, because a Flutter engineer will paste these
  straight into `ColorScheme` and `ThemeExtension`.
- Phone frame interior exactly **390 × 844** logical px; render your board with
  `--force-device-scale-factor=2` so text is crisp in the screenshot.
- The board must not require scrolling to be understood: keep it one static page, ~1500–1700 px
  wide, under ~1400 px tall.
- Dark screens first: someone should be able to tell your two palettes apart at a glance.

## Files you must produce (inside your assigned directory only)

- `index.html` — the board described above.
- `tokens.json` — shape:
  ```json
  {
    "concept": "<name>",
    "dark":  { "primary": "#…", "onPrimary": "#…", "primaryContainer": "#…", "onPrimaryContainer": "#…",
               "secondary": "#…", "tertiary": "#…", "surface": "#…", "surfaceContainerLow": "#…",
               "surfaceContainer": "#…", "surfaceContainerHigh": "#…", "surfaceContainerHighest": "#…",
               "onSurface": "#…", "onSurfaceVariant": "#…", "outline": "#…", "outlineVariant": "#…",
               "success": "#…", "successContainer": "#…", "warning": "#…", "error": "#…" },
    "light": { "…same keys…": "#…" },
    "radius": { "card": "…", "chip": "…", "button": "…", "sheet": "…" },
    "type": { "display": "…", "title": "…", "body": "…", "label": "…" },
    "notes": "<one paragraph: what this direction is, in one sentence>"
  }
  ```
- `notes.md` — short: the concept in 2 sentences, how each of the three UX requests is solved with
  a pointer to the screen, what this direction deliberately does differently from the other two
  likely directions, and a list of the debatable choices (e.g. "uses a 3-accent palette, cost: more
  colour noise in the workout session screen").
- `board.png` — your own screenshot of `index.html` (see below). **Look at it, and iterate until
  it is actually well composed** — no overflowing text, no clipped cards, no 12 px body copy.

## Rendering the screenshot yourself

Headless Chrome for Testing is available at:

```
"/Users/apanizza/.hermes/tools/chromium-1254/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
```

Command (adjust paths):

```bash
CHROME="/Users/apanizza/.hermes/tools/chromium-1254/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
"$CHROME" --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
  --window-size=1700,1400 --screenshot=/path/to/board.png file:///path/to/index.html
```

Rendering prints harmless `CVDisplayLinkCreateWithCGDisplay failed` / `Teardown watchdog expired`
noise — ignore those, just check the PNG was written and open it to judge the result. Iterate on
the HTML at least twice: the first render always has something wrong.

## Report

Finish with a short report: the concept name, the dark palette in hex (5–6 key colours), the
absolute paths of the three files, and anything you deliberately left out.
