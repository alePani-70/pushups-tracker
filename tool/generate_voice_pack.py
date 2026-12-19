#!/usr/bin/env python3
"""Generate the pre-rendered voice-announcement pack for Konatus.

Every announcement the workout session can make is rendered offline with
edge-tts (neural, calm female Spanish voices) and bundled as an asset, keyed by
the workout step it belongs to. At runtime the app looks up the clip for the
current step instead of synthesizing speech, so the voice Ale picked is the
voice the app actually plays, online or offline.

Voice profiles: valentina (es-UY-ValentinaNeural), dalia (es-MX-DaliaNeural),
elvira (es-ES-ElviraNeural). All are slowed down slightly and pitched down a
touch for a calm delivery.

Usage:
  python3 tool/generate_voice_pack.py --voice valentina
  python3 tool/generate_voice_pack.py --voice valentina --dry-run   # list only

Output: pushups_tracker/assets/voice/{manifest.json,clips/*.mp3}

Manifest keys:
  "<planId>|<week>|<day>|<column>|<stepIndex>"  one clip per workout step
  "rest|<seconds>"                             rest-between-sets announcement
  "fixed|<name>"                               session-level lines
"""

from __future__ import annotations

import argparse
import asyncio
import hashlib
import json
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "pushups_tracker"
PLANS_DIR = APP / "assets" / "plans"
OUT_DIR = APP / "assets" / "voice"

VOICES = {
    "valentina": {"edge": "es-UY-ValentinaNeural", "label": "Valentina", "locale": "es-UY"},
    "dalia": {"edge": "es-MX-DaliaNeural", "label": "Dalia", "locale": "es-MX"},
    "elvira": {"edge": "es-ES-ElviraNeural", "label": "Elvira", "locale": "es-ES"},
}
RATE = "-10%"
PITCH = "-2Hz"

# Spanish nouns the announcements use, plan id -> plural noun.
NOUNS = {
    "pushups_100": "flexiones",
    "pullups_50": "dominadas",
}
PACE_WORDS = {"walk": "Caminata", "jog": "Trote", "run": "Corré"}

PREVIEW_TEXT = (
    "Serie dos de cinco. Doce flexiones. Respirá, tomate tu tiempo. "
    "Descanso: sesenta segundos."
)
FIXED = {
    "complete": "Entrenamiento completo. ¡Muy bien!",
}


# ---------------------------------------------------------------- phrases


def minutes_text(seconds: int) -> str:
    minutes, secs = divmod(seconds, 60)
    if minutes and secs:
        return f"{minutes} minuto{'s' if minutes != 1 else ''} y {secs} segundos"
    if minutes:
        return f"{minutes} minuto{'s' if minutes != 1 else ''}"
    return f"{secs} segundos"


def km_text(meters: int) -> str:
    km = meters / 1000
    if km == int(km):
        return f"{int(km)} kilómetros"
    return f"{km:.1f} kilómetros"


def set_phrase(index: int, total: int, reps: int, is_plus: bool, noun: str) -> str:
    if is_plus:
        return (
            f"Serie {index} de {total}: al menos {reps} {noun}, "
            f"y después todas las que puedas."
        )
    return f"Serie {index} de {total}: {reps} {noun}."


def run_phrase(step: dict) -> str:
    pace = PACE_WORDS[step["pace"]]
    if step.get("durationSec") is not None:
        return f"{pace} {minutes_text(step['durationSec'])}."
    return f"{pace} {km_text(step['distanceM'])}."


def plan_phrases(plan: dict) -> dict[str, str]:
    """key -> Spanish announcement for one plan."""
    out: dict[str, str] = {}
    plan_id = plan["id"]
    kind = plan["kind"]
    if kind == "strength_sets":
        noun = NOUNS.get(plan_id, (plan.get("exercise") or {}).get("plural") or "repeticiones")
        for week in plan["weeks"]:
            w = week["week"]
            n_cols = len(week.get("columnLabels") or [])
            columns = range(1, n_cols + 1) if n_cols else [0]
            for di, day in enumerate(week["days"]):
                steps = day["steps"]
                total = len(steps)
                for col in columns:
                    for i, step in enumerate(steps):
                        reps_list = step["reps"]
                        reps = reps_list[0] if col == 0 else reps_list[col - 1]
                        phrase = set_phrase(i + 1, total, reps, bool(step.get("isPlus")), noun)
                        out[f"{plan_id}|{w}|{di}|{col}|{i}"] = phrase
    elif kind == "run_intervals":
        for week in plan["weeks"]:
            w = week["week"]
            for di, day in enumerate(week["days"]):
                for i, step in enumerate(day["steps"]):
                    out[f"{plan_id}|{w}|{di}|0|{i}"] = run_phrase(step)
    else:
        raise SystemExit(f"unknown plan kind {kind!r}")
    return out


def rest_phrases(plans: list[dict]) -> dict[str, str]:
    seconds = {
        int(day.get("restSeconds"))
        for plan in plans
        if plan["kind"] == "strength_sets"
        for week in plan["weeks"]
        for day in week["days"]
        if day.get("restSeconds") is not None
    }
    return {f"rest|{s}": f"Descanso: {s} segundos." for s in sorted(seconds)}


# ---------------------------------------------------------------- rendering


DEFAULT_GAIN_DB = 4.0
BOOST_FILTER = "volume={gain}dB,alimiter=limit=0.89:attack=5:release=50"


def boost(src: Path, dest: Path, gain_db: float) -> bool:
    """Re-encode an edge-tts clip louder with a peak limiter (24 kHz mono MP3)."""
    out = dest.with_suffix(".boost.mp3")
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(src),
        "-af", BOOST_FILTER.format(gain=gain_db),
        "-ar", "24000", "-ac", "1",
        "-codec:a", "libmp3lame", "-b:a", "56k",
        str(out),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode == 0 and out.exists() and out.stat().st_size > 0:
        out.replace(dest)
        return True
    out.unlink(missing_ok=True)
    return False


def synth(edge_tts: str, voice: str, text: str, dest: Path, gain_db: float = 0.0) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".tmp.mp3")
    cmd = [
        edge_tts,
        "--voice",
        voice,
        f"--rate={RATE}",
        f"--pitch={PITCH}",
        "--text",
        text,
        "--write-media",
        str(tmp),
    ]
    for attempt in range(3):
        proc = subprocess.run(cmd, capture_output=True, text=True)
        if proc.returncode == 0 and tmp.exists() and tmp.stat().st_size > 0:
            if gain_db > 0 and boost(tmp, dest, gain_db):
                tmp.unlink(missing_ok=True)
            else:
                tmp.replace(dest)
            return
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"edge-tts failed for {text!r}: {proc.stderr.strip()[:300]}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--voice", choices=sorted(VOICES), required=True)
    ap.add_argument("--edge-tts", default="edge-tts")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--workers", type=int, default=3)
    ap.add_argument(
        "--gain-db",
        type=float,
        default=DEFAULT_GAIN_DB,
        help="boost each clip by this many dB with a -1 dBFS limiter (0 disables)",
    )
    args = ap.parse_args()

    manifest = json.loads((PLANS_DIR / "manifest.json").read_text())
    plans = [json.loads((PLANS_DIR / p["file"]).read_text()) for p in manifest["plans"]]

    entries: dict[str, str] = {}
    for plan in plans:
        entries.update(plan_phrases(plan))
    entries.update(rest_phrases(plans))
    for name, text in FIXED.items():
        entries[f"fixed|{name}"] = text
    entries["fixed|preview"] = PREVIEW_TEXT

    unique_texts = sorted(set(entries.values()))
    print(
        f"{len(entries)} announcement keys, {len(unique_texts)} unique phrases "
        f"for voice {args.voice} ({VOICES[args.voice]['edge']})"
    )
    if args.dry_run:
        for text in unique_texts:
            print(" ", text)
        return 0

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    clips_dir = OUT_DIR / "clips"
    clips_dir.mkdir(exist_ok=True)
    for old in clips_dir.glob("*.mp3"):
        old.unlink()

    def filename_for(text: str) -> str:
        return f"c_{hashlib.sha1(text.encode('utf-8')).hexdigest()[:16]}.mp3"

    profile = VOICES[args.voice]
    started = time.time()
    done = 0
    failures: list[str] = []

    def work(text: str) -> str:
        dest = clips_dir / filename_for(text)
        synth(args.edge_tts, profile["edge"], text, dest, args.gain_db)
        return text

    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = {pool.submit(work, t): t for t in unique_texts}
        for fut in as_completed(futures):
            done += 1
            try:
                fut.result()
            except Exception as exc:  # noqa: BLE001 - collect and report at the end
                failures.append(str(exc))
            if done % 25 == 0 or done == len(unique_texts):
                print(f"  rendered {done}/{len(unique_texts)}")

    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1

    doc = {
        "voice": args.voice,
        "label": profile["label"],
        "edgeVoice": profile["edge"],
        "locale": profile["locale"],
        "rate": RATE,
        "pitch": PITCH,
        "generatedAt": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "clips": {key: f"clips/{filename_for(text)}" for key, text in sorted(entries.items())},
    }
    if args.gain_db > 0:
        doc["loudnessBoostDb"] = args.gain_db
        doc["loudnessFilter"] = BOOST_FILTER.format(gain=args.gain_db)
    (OUT_DIR / "manifest.json").write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n")

    missing = [p for p in doc["clips"].values() if not (OUT_DIR / p).exists()]
    if missing:
        print(f"missing rendered clips: {missing[:5]}", file=sys.stderr)
        return 1
    total_bytes = sum((OUT_DIR / p).stat().st_size for p in doc["clips"].values())
    unique_bytes = sum(f.stat().st_size for f in clips_dir.glob("*.mp3"))
    print(
        f"wrote {OUT_DIR}/manifest.json in {time.time() - started:.0f}s; "
        f"{len(doc['clips'])} keys, {len(list(clips_dir.glob('*.mp3')))} files, "
        f"{unique_bytes / 1e6:.1f} MB unique ({total_bytes / 1e6:.1f} MB referenced)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
