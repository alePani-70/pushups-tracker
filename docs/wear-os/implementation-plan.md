# Konatus Watch — plan de implementación v2 (companion de un solo workout)

> Estado: **vigente** · reescrito 2026-12-17. Reemplaza el plan standalone del 2026-12-09.
> Spec: [`spec.md`](spec.md). Diseño: [`design/astra-watch-screens.html`](design/astra-watch-screens.html).
> Baseline del teléfono: Konatus 1.1.5 (`028764d`), Drift `schemaVersion => 4`, release firmado con `~/.android/debug.keystore` (SHA-256 `98:77:DB:FC:…:1B:1B:7B`).
> Alcance v1: workouts de intervalos de running (`couch_to_5k`), un workout a la vez en el reloj, voz de Dalia por Bluetooth, Repeat = tramo anterior, Cancel en Pause con Start over / Not today.

> **Estado 2026-12-26 — F1, F2 y F3 commiteadas; F4 en curso (necesita reloj y teléfono).** F1+F2 en `6f4b022` (reloj: `:core` 97 tests JVM, APKs debug+release). **F3 (puente del teléfono + sync) commiteada y pusheada en `2cbb581`**, sobre el teléfono v1.1.7 (`21478c1`) y Drift `schemaVersion => 5`: `flutter analyze` 0 issues, **211/211 tests** (eran 191), `flutter build apk --debug` OK, `wear :core:test` sigue verde, los 4 tests protegidos del refactor (`workout_bloc_test`, `run_mode_test`, `repeat_workout_test`, `progression_service_test`) sin tocar. Archivos nuevos del teléfono: `lib/services/{workout_recorder,wear_protocol,wear_sync_service}.dart`, `android/app/src/main/kotlin/com/apanizza/pushups_tracker/wear/*.kt`, `res/values/wear.xml`, `test/{wear_sync,migration_v5}_test.dart`. F4 en curso: guion de instalación/prueba/diagnóstico en [`runbook.md`](runbook.md); las pruebas en dispositivo (F4-1..F4-5) y el release esperan teléfono por USB y el Galaxy Watch por ADB inalámbrico.

---

## Resumen de fases

| Fase | Nombre | Días | Entregable |
|---|---|---|---|
| **F0** | Spikes de viabilidad | 1–2 | Data Layer con mismo package/firma, audio BT desde el reloj, timers/FGS/alarmas; go/no-go |
| **F1** | Proyecto `wear/` + build/firma + assets de voz | 1–2 | APK Wear instalable, firmado igual que Konatus, con clips `couch_to_5k` bundleados |
| **F2** | Dominio, sesión, persistencia y UI del reloj | 4–6 | Reloj ejecutando un workout completo sin teléfono, con voz y controles |
| **F3** | Puente del teléfono + sync | 4–6 | Teléfono publica workout, recibe/aplica resultado, publica siguiente; Drift v5 |
| **F4** | Prueba de punta a punta, campo y release | 2–3 | `konatus-wear-v0.1.0` + release del teléfono, sync real verificada |
| | **Total** | **12–19** | |

```
F0 ──► F1 ──► F2 ──┐
                    ├──► F4
       F3 ──────────┘   (F3 puede arrancar apenas F0 y el protocolo están congelados)
```

---

## F0 · Spikes de viabilidad (1–2 días)

Código descartable fuera del árbol final (`wear-spikes/` en scratch o rama `spike/wear-*`; no mergear).

1. **Keystore**: verificar `~/konatus-key-backup/` y obtener fingerprint del cert de la debug key; idealmente copia off-machine. No commitear el archivo.
2. **Data Layer mismo package + firma** (crítico):
   - Dos apps mínimas con `applicationId = com.apanizza.pushups_tracker` (o un paquete de prueba idéntico en ambos lados) firmadas con la debug key; validar `putDataItem` watch→phone, `WearableListenerService` despertando con la app Flutter cerrada (swipe desde recientes, no force-stop), `MessageClient`, `CapabilityClient`, latencia BT vs Wi-Fi, `getDataItems` con teléfono apagado.
   - Control negativo: firma distinta → no llega nada.
   - Reutilizar el scaffold y las recetas de `~/hermes-watch` + skill `android-wear-build` (AGP 8.13, Gradle 8.14.3, Kotlin 2.2.20, Compose BOM 2025.08, compile/target 36, min 30).
3. **Audio Bluetooth**: en el Galaxy Watch real, reproducir un MP3 de Dalia desde una app Wear (MediaPlayer/SoundPool) con auriculares BT conectados y pantalla apagada; verificar ruteo, audio focus (ducking vs pausa de música), latencia y fallback sin BT. Probar `AudioAttributes` `USAGE_MEDIA`/`CONTENT_TYPE_SPEECH`.
4. **Timers/background**: FGS + Ongoing Activity con tipo `health`/`specialUse`, alarma exacta a +90 s con pantalla apagada/ambient, kill del proceso y reboot; catch-up por reloj de pared. Confirmar desvío ≤ 2 s.
5. **Diseño**: revisar `design/astra-watch-screens.html`; validar en reloj real que caben los controles y el botón Cancel/Keep paused (targets ≥ 48 dp).

Entregables: `docs/wear-os/spikes-report.md` con resultados, tipo de FGS, versión de librerías, ruteo de audio y go/no-go. Si Data Layer con mismo package/firma no funciona, **parar** y replantear el transporte (no empezar F1/F2).

Acceptance:

- F0-1: DataItem urgente watch→phone llega al listener nativo con la app cerrada en < 10 s por BT.
- F0-2: firma distinta → no llega nada; `CapabilityClient` no ve el nodo.
- F0-3: clip de Dalia suena por BT con pantalla apagada; audio focus se libera al terminar.
- F0-4: alarma de fin de tramo vibra/anuncia con pantalla apagada y proceso muerto, desvío ≤ 2 s (10/10).
- F0-5: UI de las 8 pantallas del diseño se ve sin cortes en el reloj real.

---

## F1 · Proyecto `wear/` + build/firma + assets (1–2 días)

1. Proyecto Gradle separado en `~/pushups-tracker/wear/` (Kotlin DSL, version catalog):
   - `:core` Kotlin/JVM puro (dominio, reducer, protocolo, tests JVM);
   - `:app` Wear OS (Compose UI, Room, servicios, voz).
2. `namespace = "com.apanizza.pushups_tracker.wear"`, `applicationId = "com.apanizza.pushups_tracker"`, `android:label="Konatus"`, `minSdk=30`, `compileSdk/targetSdk=36`, `<uses-feature android:name="android.hardware.type.watch" />`, meta-data `com.google.android.wearable.standalone = true`.
3. Firma: mismo criterio que el teléfono (`android/key.properties` si existe; si no `~/.android/debug.keystore`). Script `wear/tool/verify_signing.sh` que compara SHA-256 del APK del reloj con `pushups_tracker/build/app/outputs/flutter-apk/app-release.apk`.
4. **Voz v1**: tarea Gradle que lee `pushups_tracker/assets/voice/manifest.json`, copia solo los clips usados por `couch_to_5k` + `fixed|complete` (18 archivos, ~290 KB) a `build/generated/assets/voice/` y genera `voice_index.json` (`key -> file`). No copiar todo el pack (375 clips, 11 MB) ni commitear clips a `wear/`.
5. Tema Aurora para Wear (colores del spec §6.2) y componentes base; sin colores hardcodeados fuera del tema.
6. README corto en `wear/` con build/install.

Acceptance:

- F1-1: `./gradlew :app:assembleDebug` y `:app:assembleRelease` compilan; APK instalable por `adb install -r` (reloj real o emulador Wear).
- F1-2: `verify_signing.sh` coincide con el cert del teléfono; `apkanalyzer` da `com.apanizza.pushups_tracker` en ambos.
- F1-3: `voice_index.json` contiene las claves de los días de `couch_to_5k` y los archivos referenciados existen en el APK.
- F1-4: pantalla "Hello Konatus" con el diseño base instalada en el reloj.

---

## F2 · Dominio, sesión, persistencia y UI del reloj (4–6 días)

### `:core` (Kotlin puro, tests JVM)

1. Modelos `WorkoutPayload` / `WorkoutStep` / `SessionResult` con `kotlinx.serialization`, `ignoreUnknownKeys = true`, `schema = 1`; round-trip y compatibilidad con campos extra.
2. `SessionReducer` puro con `now: Long` inyectable:
   - estados `Ready/Running/Paused/Completed`;
   - eventos `Start`, `Tick`, `Pause`, `Resume`, `Skip`, `RepeatPrevious`, `CancelConfirmed(StartOver|NotToday)`, `Restore`.
   - tiempos por reloj de pared: `segmentStartedAt/EndsAt`, pausa congela restante; catch-up de tramos vencidos; auto-advance encadenado de tramos timed; tramos distance esperan `Done` (ver D16).
   - Repeat previous: ir a `i-1`, reiniciar timer, acumular `elapsedSec`/`repeatCount` del paso repetido; al terminar seguir a `i`.
   - Skip: `performed=null`, `elapsedSec=null`, `skipped=true`; en el último paso completa la sesión.
   - Cancel: StartOver resetea todo y arranca en Running; NotToday resetea y vuelve a Ready; ambos borran progreso.
   - Resultado `completed` con pasos `{unit, prescribed, performed, elapsedSec, skipped, repeatCount}`.
3. Effects: `PersistActive`, `ScheduleAlarm(at, kind)`, `CancelAlarms`, `PlayVoice(key)`, `Haptic` (opcional), `Finish(result)`.
4. Tests de reducer: inicio, transición timed, catch-up de 10 min, pausa/reanudar, skip a mitad/último, repeat previous (acumulación y vuelta a `i`), cancel StartOver/NotToday, restore tras kill, distancia con Done.

### `:app`

5. Persistencia local (Room o JSON atómico; recomendado Room):
   - `workout` (1 fila: rev, payloadJson, receivedAt);
   - `active_session` (1 fila: stateJson, updatedAt);
   - `result_outbox` (1 fila: sessionId PK, payloadJson, state pending|sent|received|applied|rejected, attempts, timestamps);
   - transacción de `finish`: guardar result + limpiar sesión activa.
6. `KonatusWatchListenerService` (WearableListenerService) para `/konatus/v1/workout` y `/konatus/v1/ack`: persiste aun con UI cerrada; ignora `rev` viejo; si hay sesión activa, no la interrumpe (aplica al terminar).
7. UI Compose for Wear OS siguiendo `design/astra-watch-screens.html`:
   - Ready/Home, Running (walk/jog/run + timed/distance), Paused, Cancel confirmation, Complete/Saved+syncing, Empty/Waiting;
   - controles Start/Pause/Resume, Skip/Done, Repeat previous (disabled en 0), Cancel en Pause;
   - `ScalingLazyColumn`/layout redondo, arco de progreso, colores por pace + chevrons, números tabulares;
   - distancia: mostrar objetivo + tiempo transcurrido, **no** la barra `320m of 400m` del mockup; control derecho `Done` (D16 default).
8. Voz: `VoicePlayer` con MediaPlayer/SoundPool, clips de `assets/voice/`, play al iniciar tramo/repetir/completar, audio focus transitorio, ruteo BT (según F0). No reproducir en pausa/cancel.
9. FGS + Ongoing Activity + alarmas exactas + ambient según F0; restore al abrir si hay `active_session` (catch-up).
10. Sync entrante/saliente del reloj:
    - al abrir, `onCapabilityChanged`/reconexión: `getDataItems(/workout)`, `send /sync-request`, re-put de resultado pendiente;
    - al terminar: guardar outbox y `putDataItem /result/<sessionId>` urgente; estado `Saved · syncing…`;
    - al recibir ack `applied/duplicate/rejected/recorded_only`: borrar DataItem del resultado y el workout viejo **solo si** llegó un `/workout` nuevo o el ack trae `workoutRev` mayor; si no hay siguiente, mostrar Empty/gate;
    - pantalla de estado de sync simple (Waiting for phone / Delivered / Applied).
11. UI en inglés; strings centralizados; accesibilidad (contentDescription, targets ≥ 48 dp).

Acceptance:

- F2-1: tests JVM del reducer verdes (incluye repeat/skip/cancel/restore/distance).
- F2-2: en reloj/emulador, un workout inyectado por debug corre completo con timestamps reales y guarda resultado.
- F2-3: kill (`adb shell am kill`) durante Running/Paused y reabrir restaura el estado con catch-up; reboot preserva resultado en outbox.
- F2-4: voz de Dalia suena por BT en cada transición; pausa/cancel no anuncian; Complete anuncia `fixed|complete`.
- F2-5: Cancel → Start over reinicia desde el tramo 0; Not today vuelve a Ready sin resultado; Keep paused no cambia nada.
- F2-6: Repeat en tramo i repite i-1 y luego continúa por i; en tramo 0 está deshabilitado.
- F2-7: pantallas sin clipping en reloj redondo, `fontScale` 1.3 y targets ≥ 48 dp.

---

## F3 · Puente del teléfono + sync (4–6 días)

1. **Refactor Dart**: extraer la persistencia/progresión de `WorkoutBloc._onSaved` a `lib/services/workout_recorder.dart` (`recordSession(...)` / `applyWatchResult(...)`) y hacer que el Bloc lo use. Los tests existentes (`workout_bloc_test.dart`, `run_mode_test.dart`, `repeat_workout_test.dart`, `progression_service_test.dart`) deben pasar **sin modificarse**.
2. **Drift schema v5**: `workouts.client_uuid TEXT NULL UNIQUE` + `workouts.source TEXT NOT NULL DEFAULT 'phone'`; migración `if (from < 5)` con `addColumn` + `createIndex` (cuidar pitfall de columnas creadas por `createTable` en upgrades < 3); `dart run build_runner build --delete-conflicting-outputs`; test fixture v4→v5.
3. **`applyWatchResult`** en `WorkoutRecorder`:
   - dedupe por `client_uuid` → `duplicate`;
   - validar plan/estapas/base; persistir `workouts` + `workout_steps` con `source='wear'`; `startedAt/finishedAt` del reloj; `elapsedSec` real; `performed` según spec §5.2 (null si skipped);
   - si base coincide con `plan_states` activo y `pendingTest == null` → `updateSlotStatus(done)` + `onWorkoutCompleted(week, day, column)` → `applied`;
   - si no coincide → guardar en historial sin mover posición → `recorded_only`;
   - invalid → `rejected` (guardar JSON en `filesDir/wear/rejected/`).
4. **Kotlin del teléfono** (`pushups_tracker/android/app/src/main/kotlin/com/apanizza/pushups_tracker/wear/`):
   - `KonatusWearListenerService` (`WearableListenerService`) para `/result/*`, `/sync-request`, `/ping`; escribe inbox atómico + ack `received`; no toca Drift ni inicia Flutter;
   - `WearInbox`, `WearStore` (último workout publicado + ack), `WearBridge` (`MethodChannel com.apanizza.konatus/wear`: `getPendingResults`, `markApplied`, `publishWorkout`, `getStatus`);
   - registro en `MainActivity.configureFlutterEngine`; manifest service/intent-filters; `res/values/wear.xml` (`konatus_phone_v1`); dependencia `play-services-wearable`.
5. **Dart** `lib/services/wear_sync_service.dart`:
   - `publishCurrentWorkout()`: obtiene `nextUp` y plan activo; si es `run_intervals` arma `WorkoutPayload` con `Plan.planFor(week, day, column)` (resolver column; run plans column 1) y `voiceKey` por paso; si no, publica `kind: gate|none`. Se llama al arrancar, en `AppLifecycleState.resumed` y al final de `RescheduleEngine.rebuildSchedule()` (hook inyectable/no-op en tests);
   - `drainInbox()`: ordena por `(startedAt, sessionId)`, aplica `applyWatchResult`, `markApplied`, `rebuildSchedule`, publica siguiente workout;
   - en iOS no-op (`Platform.isAndroid`).
6. **UI mínima del teléfono**: estado del reloj en Settings → About o banner `recorded_only`; no agregar pantallas nuevas.
7. **Tests Dart**: dedupe 3× → 1 fila; base coincide avanza igual que Bloc; base vieja → `recorded_only`; resultado de plan pausado; payload builder para `couch_to_5k` (pasos/voiceKeys correctos) y para gate/ninguno; `flutter analyze` 0 issues y suite completa verde.

Acceptance:

- F3-1: `flutter analyze` 0 issues; suite del teléfono verde sin tocar tests existentes del refactor.
- F3-2: publicar workout genera DataItem con pasos correctos de `couch_to_5k` W1D1 (18 pasos) y `voiceKey` existentes en `voice_index.json`.
- F3-3: recibir resultado con app cerrada → inbox file; abrir Konatus lo aplica, avanza la posición y publica el workout siguiente en < 30 s.
- F3-4: mismo resultado 3 veces → 1 fila, outcomes `applied`/`duplicate`/`duplicate`.
- F3-5: base vieja → workout en historial, posición intacta, `recorded_only`.
- F3-6: liberar release del teléfono con el bridge (bump + APK + tag) y verificar firma.

---

## F4 · Prueba de punta a punta, campo y release (2–3 días)

1. Instalar teléfono y reloj firmados igual; emparejar; verificar Data Layer real y capability.
2. Guion de pruebas manuales:
   - teléfono publica W1D1 → aparece en Ready → START → completa → resultado aplicado → teléfono avanza y publica W1D2 → reloj reemplaza y borra W1D1;
   - app del teléfono cerrada al terminar → reloj `Saved · syncing…`; al abrir Konatus se aplica y llega el siguiente;
   - BT/Wi-Fi apagado durante el workout → termina offline, sincroniza al reconectar;
   - Cancel → Start over / Not today; matar proceso a mitad; reboot con resultado pendiente;
   - semana 12 / tramo por distancia con Done; gate (test) → reloj muestra continuar en el teléfono.
3. Prueba de campo: Ale hace un día real de `couch_to_5k` solo con el reloj y auriculares BT; registrar fricciones (voz, controles, pantalla apagada, batería).
4. Batería: `dumpsys batterystats` en una sesión de 35 min; objetivo ≤ 8% (ajustar si hace falta).
5. Release:
   - teléfono según `references/release-and-ota.md` (bump, analyze+test, build APK `konatus-vX.Y.Z-arm64-v8a.apk`, tag, release);
   - reloj `./gradlew :app:assembleRelease`, renombrar `konatus-wear-v0.1.0.apk` (sin `arm64-v8a` para que el updater del teléfono no lo elija), `verify_signing.sh`, adjuntar al mismo release;
   - `docs/wear-os/runbook.md` (instalar, emparejar, diagnosticar) y actualizar skill `pushups-tracker-app` + `android-wear-build` con pitfalls.

Acceptance:

- F4-1: ciclo completo teléfono→reloj→teléfono→siguiente workout funciona en ambos dispositivos.
- F4-2: escenarios offline/cerrado/cancel/kill/reboot/distancia pasan sin pérdida de datos.
- F4-3: prueba de campo completada con voz por BT y sin fricciones bloqueantes.
- F4-4: APKs publicados con la misma firma; updater del teléfono sigue eligiendo el APK del teléfono.
- F4-5: runbook probado desde cero.

---

## Archivos y límites para la implementación

- **No tocar** el flujo de fuerza, planes (`assets/plans/*`), ni la UI existente del teléfono más allá de lo mínimo (estado de sync). El refactor de `WorkoutRecorder` debe ser sin cambio de comportamiento y aislado en un commit.
- Todo cambio Dart: `flutter analyze` 0 issues y suite completa verde antes de build.
- `wear/` es proyecto Gradle separado; no mezclar con `pushups_tracker/android/`.
- El diseño de pantallas es referencia visual; el mockup de distancia (`320 m of 400 m`) **no** se implementa (sin GPS): mostrar objetivo y `Done` (D16).
- UI del reloj en inglés; clips de voz en español (Dalia, `assets/voice/clips`).
- No implementar parser de planes, routing, progresión, tests, fuerza, reps ni cola de varios workouts en el reloj.
- No commitear keystores, tokens ni clips de voz copiados (se generan en build desde `pushups_tracker/assets/voice`).
