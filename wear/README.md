# Konatus Watch (Wear OS companion)

Companion app for Konatus. It runs **one running-interval workout** copied from the phone,
plays the Dalia voice cues, saves the result locally and syncs it back when the phone is
reachable. Product spec: [`../docs/wear-os/spec.md`](../docs/wear-os/spec.md); plan:
[`../docs/wear-os/implementation-plan.md`](../docs/wear-os/implementation-plan.md).

## Build

Requirements: JDK 21 (`/opt/homebrew/opt/openjdk@21`), Android SDK at
`~/Library/Android/sdk` (configured in `local.properties`), `ffmpeg` on PATH (optional:
used to boost the watch's voice-clip copies; without it the clips are copied unboosted).

```bash
cd ~/pushups-tracker/wear
export PATH=/opt/homebrew/opt/openjdk@21/bin:$PATH
./gradlew :core:test :app:assembleDebug
```

- APK: `app/build/outputs/apk/debug/app-debug.apk`
- Release: `./gradlew :app:assembleRelease` → `app/build/outputs/apk/release/app-release.apk`
- Voice clips are generated into `app/build/generated/voiceAssets/` from
  `../pushups_tracker/assets/voice/` (only `couch_to_5k` + `fixed|complete`; the phone pack is
  not modified). The build log prints `Voice assets: 355 keys -> 19 clips ... loudness boost`.
- No voice clips or keystores are committed.

Signing uses the phone's `pushups_tracker/android/key.properties` if present, otherwise
`~/.android/debug.keystore` (same certificate as the current Konatus release). Check both
APKs with `tool/verify_signing.sh` (needs `apksigner` and a built phone APK).

## Install on the watch (WiFi debugging)

1. Watch: Settings → About watch → Software info → tap Build number 7× → Developer options
   → ADB debugging + Wireless debugging (same WiFi as the Mac).
2. Pair if needed: `adb mdns services` lists the pairing and connect ports. `adb pair
   <ip>:<pairing-port>` with the watch code, then `adb connect <ip>:<connect-port>`.
3. Install: `adb -s <ip>:<connect-port> install -r app/build/outputs/apk/debug/app-debug.apk`

## Debug without the phone bridge (F3)

The debug APK has `DebugInjectReceiver` and hidden debug buttons on the Empty screen.

```bash
# Inject Week 1 Day 1 (5' walk, 8 x (1' jog + 2' walk), 5' walk = 18 intervals)
adb shell am broadcast -n com.apanizza.pushups_tracker/com.apanizza.pushups_tracker.wear.debug.DebugInjectReceiver \
  -a com.apanizza.pushups_tracker.wear.DEBUG_INJECT --es sample w1d1

# Week 12 Day 1 (has a 4 km distance segment closed with DONE)
adb shell am broadcast -n com.apanizza.pushups_tracker/com.apanizza.pushups_tracker.wear.debug.DebugInjectReceiver \
  -a com.apanizza.pushups_tracker.wear.DEBUG_INJECT --es sample w12d1

# ~1 minute demo: walk/jog/run, a distance segment, completion
adb shell am broadcast -n com.apanizza.pushups_tracker/com.apanizza.pushups_tracker.wear.debug.DebugInjectReceiver \
  -a com.apanizza.pushups_tracker.wear.DEBUG_INJECT --es sample quick
```

## Diagnosing voice / transitions

```bash
adb logcat -s KonatusWatch
```

Expected lines at the 5-minute walk → jog transition: `voice: request 'couch_to_5k|1|0|0|1'`,
`voice: focus ...`, `voice: preparing ...`, `voice: started ...`, `voice: completed ...`.
The player falls back to `transient_may_duck` and then plays without focus if Android denies
it; it also holds a partial wake lock until the clip ends.

## What lives here

- `core/` — pure Kotlin domain: protocol models, `SessionReducer`/`SessionEngine`, outbox and
  sync state machine, JVM tests (`./gradlew :core:test`).
- `app/` — Wear OS Compose UI (screens 01–08 of
  `../docs/wear-os/design/astra-watch-screens.html`), Room store, `AndroidVoicePlayer`,
  `WorkoutService` (foreground + ongoing activity + alarms), Data Layer listener.
- UI text is English; voice clips are Spanish (Dalia). Distance segments show the target and
  a DONE control (no GPS).
