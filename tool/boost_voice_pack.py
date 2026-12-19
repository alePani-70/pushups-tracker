#!/usr/bin/env python3
"""Raise the loudness of the bundled coach clips, safely and idempotently.

The edge-tts Dalia clips are quiet (mean about -19..-21 dBFS), so on a phone
speaker or Bluetooth earbuds they can vanish into ambient noise. This boosts
every clip in `pushups_tracker/assets/voice/clips/` by a fixed gain with a
peak limiter at -1 dBFS, keeping the original 24 kHz mono MP3 format. File
names and manifest keys are unchanged.

Run it after regenerating the pack (the generator also does this by default):

    python3 tool/boost_voice_pack.py            # skip if already boosted
    python3 tool/boost_voice_pack.py --force    # boost again
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VOICE_DIR = ROOT / "pushups_tracker" / "assets" / "voice"
CLIPS_DIR = VOICE_DIR / "clips"
MANIFEST = VOICE_DIR / "manifest.json"

DEFAULT_GAIN_DB = 4.0
FILTER = "volume={gain}dB,alimiter=limit=0.89:attack=5:release=50"
BITRATE = "56k"
SAMPLE_RATE = "24000"


def boost(src: Path, dst: Path, gain_db: float) -> None:
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(src),
        "-af", FILTER.format(gain=gain_db),
        "-ar", SAMPLE_RATE, "-ac", "1",
        "-codec:a", "libmp3lame", "-b:a", BITRATE,
        str(dst),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0 or not dst.is_file() or dst.stat().st_size == 0:
        raise RuntimeError(f"ffmpeg failed for {src.name}: {proc.stderr.strip()[:300]}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--gain-db", type=float, default=DEFAULT_GAIN_DB)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--workers", type=int, default=4)
    args = ap.parse_args()

    if shutil.which("ffmpeg") is None:
        print("ffmpeg not found on PATH", file=sys.stderr)
        return 1
    if not CLIPS_DIR.is_dir() or not MANIFEST.is_file():
        print(f"missing voice pack under {VOICE_DIR}", file=sys.stderr)
        return 1

    doc = json.loads(MANIFEST.read_text())
    if doc.get("loudnessBoostDb") == args.gain_db and not args.force:
        print(f"voice pack already boosted by {args.gain_db:+.1f} dB (use --force to redo)")
        return 0

    sources = sorted(CLIPS_DIR.glob("*.mp3"))
    if not sources:
        print("no clips to boost", file=sys.stderr)
        return 1
    staging = VOICE_DIR / ".clips-boost-tmp"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir()

    started = __import__("time").time()
    done = 0
    failures: list[str] = []
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = {pool.submit(boost, src, staging / src.name, args.gain_db): src for src in sources}
        for fut in as_completed(futures):
            done += 1
            try:
                fut.result()
            except Exception as exc:  # noqa: BLE001
                failures.append(str(exc))
            if done % 50 == 0 or done == len(sources):
                print(f"  boosted {done}/{len(sources)}")

    if failures:
        shutil.rmtree(staging, ignore_errors=True)
        print("\n".join(failures[:10]), file=sys.stderr)
        return 1

    # All clips rendered: swap them in only now, so a failure leaves the old
    # pack intact.
    for f in staging.iterdir():
        f.replace(CLIPS_DIR / f.name)
    staging.rmdir()

    doc["loudnessBoostDb"] = args.gain_db
    doc["loudnessFilter"] = FILTER.format(gain=args.gain_db)
    MANIFEST.write_text(json.dumps(doc, ensure_ascii=False, indent=1) + "\n")
    total = sum((CLIPS_DIR / f.name).stat().st_size for f in sources)
    print(f"boosted {len(sources)} clips by {args.gain_db:+.1f} dB in {__import__('time').time() - started:.0f}s "
          f"({total / 1e6:.1f} MB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
