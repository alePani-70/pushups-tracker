Read `~/pushups-tracker/design/brief.md` first — it is the full brief (the app, the three UX
requests, the five screens, the deliverable format, the hard constraints, the render command).
Follow it exactly.

YOUR DIRECTION: **"Aurora"** — premium, luminous, sporty-tech.

- Base: deep ink navy/near-black (think #0A0E14 → #101724), never pure black, never blue-grey mush.
- Accent system: a *gradient* identity — electric violet → cyan → mint — used on the hero "Next up"
  card edge, primary buttons, progress arcs and the active nav item. A single flat fallback colour
  from that ramp must exist for places where a gradient is wrong (M3 `primary`).
- Surfaces: soft elevation via large-radius (22–26 px) cards at slightly raised lightness, 1 px
  hairline borders in a low-alpha white, and subtle radial glows behind the hero card only.
- Type: tight, confident; big tabular numerals for stats and timers; small uppercase labels with
  generous letter-spacing for section headers.
- Light variant: porcelain (#F6F8FB-ish) with the same gradient used sparingly, accents darkened
  enough to pass contrast on white.
- Mood reference: Whoop / Oura / high-end running apps — calm, glowing, expensive. Not neon, not a
  dusty "material purple" clone.

Write only inside `~/pushups-tracker/design/round1/aurora/` (`index.html`, `tokens.json`,
`notes.md`, `board.png`). Do not modify the app source.
