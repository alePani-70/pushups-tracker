#!/usr/bin/env python3
"""One-shot converter: assets/program_v1.json -> assets/plans/pushups_100.json (schema v2).

v1 -> v2: `sets` (per-column arrays) + `isPlus[]` merge into `steps[]`
(one object per set). Everything else is carried over unchanged.
Verifies the conversion is content-identical before writing.
"""
import json
import pathlib

BASE = pathlib.Path(__file__).resolve().parent.parent / "assets"
v1 = json.loads((BASE / "program_v1.json").read_text())

weeks_v2 = []
for w in v1["weeks"]:
    days = []
    for d in w["days"]:
        sets, is_plus = d["sets"], d["isPlus"]
        assert len(sets) == len(is_plus), f"week {w['week']}: sets/isPlus length mismatch"
        steps = [
            {"type": "set", "reps": s, "isPlus": is_plus[i]}
            for i, s in enumerate(sets)
        ]
        days.append({"restSeconds": d["restSeconds"], "steps": steps})
    weeks_v2.append({"week": w["week"], "columnLabels": w["columnLabels"], "days": days})

v2 = {
    "version": 2,
    "id": "pushups_100",
    "name": "One Hundred Pushups",
    "kind": "strength_sets",
    "unit": "reps",
    "exercise": {"singular": "push-up", "plural": "push-ups"},
    "initialTest": v1["initialTest"],
    "weeks": weeks_v2,
    "exhaustionTests": v1["exhaustionTests"],
    "finalTest": v1["finalTest"],
}

# verify: re-derive the v1 day views from v2 and compare
back = [
    ([s["reps"] for s in d["steps"]], [s["isPlus"] for s in d["steps"]])
    for w in v2["weeks"] for d in w["days"]
]
orig = [(d["sets"], d["isPlus"]) for w in v1["weeks"] for d in w["days"]]
assert back == orig, "conversion mismatch"
assert v2["initialTest"] == v1["initialTest"]
assert v2["exhaustionTests"] == v1["exhaustionTests"]
assert v2["finalTest"] == v1["finalTest"]

plans = BASE / "plans"
plans.mkdir(exist_ok=True)
(plans / "pushups_100.json").write_text(json.dumps(v2, indent=2) + "\n")
(plans / "manifest.json").write_text(json.dumps(
    {"plans": [{"id": "pushups_100", "file": "pushups_100.json"}]}, indent=2) + "\n")

n_days = sum(len(w["days"]) for w in weeks_v2)
print(f"OK: {len(weeks_v2)} weeks, {n_days} days, content identical to v1")
