# Aurora — round 1

**Concept.** Deep-ink navy surfaces (#0A0E14 → #1F2939) lit by one violet → cyan → mint gradient
that only ever marks *what moves you forward*: the Next-up card edge, the primary Start button,
progress arcs, the selected week/plan and the active nav pill. Everything else is calm, hairline-
bordered, large-radius cards with big tabular numerals — Whoop/Oura energy, not neon.

## The three UX requests

1. **Onboarding stops asking for personal data** — screens **04** (intro) and **07** (plan choice).
   Two steps only, *Skip for now* top-right on both, plus "I'll pick later" under the CTA on the
   plan step. No name/age/sex/weight fields anywhere; step 2 carries a hint that they live in
   Settings → Profile.
2. **Plan browser shows one line per day** — screen **02**. Each day card: `Day N · date`, status
   pill (Next up / Upcoming / Done), title "Walk/jog intervals", meta "18 segments · ~34 min",
   chevron. No segment strings. Tap → screen **03**, which renders the 18 segments as a
   Warm-up / Round 1–8 / Cool-down timeline with proportional jog/walk bars and "ends at" times,
   a 34:00 total, a whole-session strip and the coach note. Disabled Start variant (lock + reason
   "Workouts are started from Home when they come up in your schedule.") is in the panel's
   *States* box.
3. **Dark mode with more colour** — dark is default for all of row 1; **06** is the porcelain
   light Home. Full M3 role table (dark + light) is in the panel and in `tokens.json`; success /
   successContainer / warning + accent / gradient go in the existing `AppColors` extension.

## What Aurora does differently from the likely other directions

- Colour is **concentrated, not spread**: one gradient identity on ~5 elements per screen, no
  per-plan colour coding, no coloured surfaces. Other directions will probably go warmer/more
  saturated surfaces or a flat multi-accent palette.
- Data-first visuals: the jog/walk **segment strip** appears on Home and Detail so the shape of a
  workout is readable before reading numbers.
- Progress is expressed as a **ring/arc** (week position), echoing the onboarding hero.

## Debatable choices

- **Gradient as identity** — Flutter needs custom `DecoratedBox`/`ShaderMask` for gradient borders,
  buttons and nav pill; M3 widgets fall back to flat `primary` (#5CD6F5). Cost: extra widget work
  and two visual languages if someone forgets the custom widgets.
- **Primary is cyan, secondary violet, tertiary mint** — three accents from one ramp. Cost: mint
  tertiary sits close to `success` (#4FE0A0); "done" must always carry the check icon + label.
- **Start is enabled on the next workout's detail screen** (today the app says "This is your next
  workout — start it from Home."). That copy is kept as the fallback if Home-only starting stays;
  the other reason copy is shown on the disabled variant.
- **Jog segments tinted along the ramp** (each round slightly different hue). Pretty, but colour
  carries no meaning there; a flat cyan would be more honest.
- **Onboarding plan-choice is drawn in row 2** (a 7th phone) since the brief needs both onboarding
  steps; the "Done" day-card state is shown in the panel because the fixture user has 0 sessions.
- **Phones are rendered at 74 % zoom** to fit five 390×844 frames in a 1700 px board; the frame
  interior is still laid out at exactly 390×844 logical px.
- Settings shows Profile as "Optional · 2 of 6 set" (units and workout days have defaults) — a soft nudge
  rather than a banner; some may want no counter at all.
