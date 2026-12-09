# Konatus para Wear OS: plan de implementación

> Estado: **borrador para revisión de Ale** · fecha: 2026-12-09 · spec: [`spec.md`](spec.md) (los IDs `US-n`, `AC-n.m` y `Dn` refieren a ese documento).
> Baseline del teléfono: Konatus 1.1.3 (`1492a80`), Drift `schemaVersion => 4`, firma con `~/.android/debug.keystore` (SHA-256 `98:77:DB:FC:…:1B:1B:7B`).
> Esfuerzo en **días-persona efectivos** (un día ≈ 5–6 h de trabajo enfocado con agente). Los rangos incluyen tests.

---

## Resumen de fases

| Fase | Nombre | Días | Depende de | Entregable principal |
|---|---|---|---|---|
| **F0** | Spikes de viabilidad | 3–5 | Respuestas a D1, D2 | Informe de spikes + decisión go/no-go |
| **F1** | Esqueleto del proyecto Wear + build/firma | 2–3 | F0 | APK del reloj instalable, firmado igual que el teléfono, con planes bundleados |
| **F2** | Dominio Kotlin puro (planes, reducer, routing, protocolo) | 5–7 | F1 | Librería de dominio con tests de paridad contra Dart |
| **F3** | Persistencia local, timers y servicio de sesión | 3–5 | F2 | Sesión que sobrevive a kill/reinicio; alarmas; FGS + Ongoing Activity |
| **F4** | UI Compose for Wear | 5–7 | F3 | Todas las pantallas de la spec §8 funcionando sin sync (snapshot de prueba) |
| **F5** | Puente del lado teléfono (Kotlin + Flutter + Drift v5) | 5–7 | F2 (esquemas), puede ir en paralelo con F3/F4 | Release del teléfono que recibe, aplica y publica snapshot |
| **F6** | Sync de punta a punta | 3–5 | F4, F5 | Outbox/acks/idempotencia/conflictos funcionando entre dos dispositivos |
| **F7** | Hardening, batería, prueba de campo, release | 3–4 | F6 | `konatus-wear-v0.1.0` + release del teléfono, instalados y verificados |
| | **Total** | **29–43** | | |

```
F0 ──► F1 ──► F2 ──┬──► F3 ──► F4 ──┐
                   │                ├──► F6 ──► F7
                   └──► F5 ─────────┘
```

---

## F0 · Spikes de viabilidad (3–5 días)

Objetivo: matar los riesgos bloqueantes **antes** de escribir producto. Todo el código de F0 es descartable y vive fuera del árbol final (`wear-spikes/` en scratch o una rama `spike/wear-*` que no se mergea).

### Tareas

1. **Respaldo del keystore (½ h, primero de todo).** Copia cifrada de `~/.android/debug.keystore` fuera de la Mac; registrar en el repo (`docs/wear-os/`) sólo el fingerprint SHA-256, nunca el archivo.
2. **Entorno Wear.** Hoy no hay system images ni AVDs (`~/Library/Android/sdk/system-images` vacío; `emulator -list-avds` sin salida). Instalar una imagen Wear OS API 34–36 (Wear OS 5/6, arm64) + crear AVD redondo y uno cuadrado; para el target real, el Galaxy Watch 6/7 de Ale con Wear OS 6.0. Emparejar emulador Wear ↔ teléfono (Wear OS app / Galaxy Wearable, `adb forward tcp:5601 tcp:5601` para emulador ↔ teléfono físico).
3. **Spike Data Layer con mismo paquete + firma (el crítico).**
   - Dos apps mínimas nativas (teléfono y reloj) con un paquete de prueba **idéntico en ambos lados**, `com.apanizza.pushups_tracker.spike` (para no pisar la app real de Ale), firmadas con el mismo debug keystore. La regla que se valida es la misma: mismo paquete + misma firma. Al final del spike, un smoke test con el paquete real (`com.apanizza.pushups_tracker`) sólo del lado reloj contra un build de debug del teléfono que incluya un listener mínimo, en el emulador de teléfono, no en el teléfono de Ale. Verifica: `putDataItem` reloj → teléfono, `MessageClient`, `CapabilityClient`, `WearableListenerService` despertando con la app del teléfono **cerrada** (force-stop no cuenta: Android bloquea listeners tras force-stop; probar con swipe desde recientes y con reinicio).
   - Control negativo: firmar el lado reloj con otra key → confirmar que **no** llega nada (para reconocer el síntoma después).
   - Medir latencia de entrega con `setUrgent()` por BT, por Wi-Fi y con el teléfono en otra red (cloud relay).
   - Probar `getDataItems(snapshot)` desde un reloj recién instalado con el teléfono **apagado** (¿el DataItem ya replicado aparece?).
4. **Spike sesión en background.** En el reloj real: FGS + Ongoing Activity con tipo `health` (y permiso `ACTIVITY_RECOGNITION`) vs `specialUse`; alarma exacta a +90 s con pantalla apagada y ambient; verificar háptica con desvío ≤ 2 s; matar el proceso y verificar que la alarma igual vibra. Probar `AmbientLifecycleObserver`.
5. **Spike sensores (D5, sólo captura, 1 día).** App que graba acelerómetro + giroscopio a 50 Hz a CSV (`timestamp, ax, ay, az, gx, gy, gz, label`), con botón de "marca de rep" para el ground truth tocado por un tercero. Grabar ≥ 5 sets de flexiones y ≥ 5 de dominadas + 3 ventanas de "descanso con movimiento". Script Python offline (pasa-banda + picos) para un primer número de precision/recall. **No** se integra nada al producto.
6. **Spike Compose for Wear.** Confirmar versión estable de `androidx.wear.compose` (Material 3 for Wear o M2.5), rotary input en el reloj de Ale (corona/bisel), `SwipeDismissableNavHost` con dismiss deshabilitable.

### Entregables

- `docs/wear-os/spikes-report.md` con: matriz de resultados, latencias, tipo de FGS elegido, versión de librerías fijadas, gráfico/tabla de la señal de sensores y recomendación go/no-go para auto-conteo v2.
- AVDs creados y documentados (nombres, API).

### Acceptance criteria

| # | Criterio | Cómo se verifica |
|---|---|---|
| F0-1 | Un DataItem urgente del reloj llega al `WearableListenerService` del teléfono con la app del teléfono no abierta, en < 10 s por BT. | Log del listener + timestamp en ambos lados. |
| F0-2 | Con firma distinta, el mensaje **no** llega y `CapabilityClient` no ve el nodo. | Log. |
| F0-3 | La alarma de fin de descanso vibra con pantalla apagada y con el proceso muerto, desvío ≤ 2 s en 10 de 10 intentos. | Cronómetro + logcat. |
| F0-4 | Ongoing Activity visible en la esfera y en recientes; tocarla vuelve a la pantalla de sesión. | Screenshot del reloj. |
| F0-5 | Hay un CSV etiquetado de ≥ 10 sets y un número preliminar de precision/recall. | Archivo + tabla en el informe. |
| F0-6 | Keystore respaldado y fingerprint registrado. | Checklist. |

### Riesgos

- El teléfono de Ale tiene Play services pero la app del teléfono es sideload: el Data Layer no depende de Play Store, pero **sí** de Play services en ambos lados; si el reloj es de un OEM sin Play services (raro en Wear OS 3+), el proyecto entero cambia.
- Galaxy Watch: el emparejamiento usa Galaxy Wearable; el emulador no reproduce sus restricciones de batería → la prueba F0-3 tiene que ser en el reloj real.
- Si F0-1 falla de manera irrecuperable, **parar**: la alternativa (sync por red local/HTTP propio o por archivo) es otro proyecto.

---

## F1 · Esqueleto del proyecto Wear + build/firma (2–3 días)

### Tareas

1. Crear proyecto Gradle (Kotlin DSL, version catalog) en **`/Users/apanizza/pushups-tracker/wear/`** (D12): módulo `:app` (UI + Android) y módulo `:core` (Kotlin/JVM puro: dominio + protocolo, testeable sin Android).
2. `applicationId = "com.apanizza.pushups_tracker"`, `android:label="Konatus"`, `minSdk = 30`, `targetSdk`/`compileSdk` según F0; `<uses-feature android:name="android.hardware.type.watch"/>`; meta-data `com.google.android.wearable.standalone = true`.
3. **Planes bundleados desde una sola fuente:** tarea Gradle `copyPlans` (antes de `mergeAssets`) que copia `../pushups_tracker/assets/plans/*.json` a `build/generated/assets/plans/` y genera `plans_index.json` (`{planId: {file, sha256}}`) leyendo `manifest.json`. **No** se commitea una copia de los JSON dentro de `wear/`.
4. Firma: `signingConfigs` que usa `android/key.properties` del teléfono si existe (mismo criterio que `pushups_tracker/android/app/build.gradle.kts`) y si no `~/.android/debug.keystore`. Así ambos APK siempre firman igual.
5. Script `wear/tool/verify_signing.sh`: corre `apksigner verify --print-certs` sobre el APK del teléfono y el del reloj y falla si los SHA-256 difieren.
6. Íconos: derivar de `icon_master_1024.png` (raíz del repo) a los tamaños Wear.
7. `README` corto en `wear/` con comandos de build e instalación.

### Entregables

- `wear/` compilando `./gradlew :app:assembleRelease`.
- APK instalado en el emulador Wear y en el reloj real mostrando una pantalla "Hello Konatus" con la lista de planes leídos del asset y sus hashes.

### Acceptance criteria

| # | Criterio |
|---|---|
| F1-1 | `verify_signing.sh` imprime el mismo SHA-256 (`98:77:DB:FC…`) para `pushups_tracker/build/app/outputs/flutter-apk/app-release.apk` y para el APK del reloj. |
| F1-2 | `apkanalyzer manifest application-id` da `com.apanizza.pushups_tracker` en ambos. |
| F1-3 | Cambiar un byte de `pushups_tracker/assets/plans/pullups_50.json` y recompilar cambia el hash de `pullups_50` en `plans_index.json` y en pantalla. |
| F1-4 | El APK del reloj se instala con `adb install -r` en el reloj real por Wi-Fi debugging. |

### Riesgos

- Instalar el APK del reloj (mismo package) en el **teléfono** por error lo reemplazaría: `verify` + `<uses-feature watch required=true>` impiden la instalación en teléfono; documentarlo igual.
- Versiones de AGP/Kotlin distintas a las del proyecto Flutter: al ser proyecto separado no colisionan.

---

## F2 · Dominio Kotlin puro (5–7 días)

Todo en `:core` (sin Android), con tests JVM rápidos.

### Tareas

1. **Modelos de plan** con `kotlinx.serialization` que reflejan **exactamente** el schema v2 de `lib/data/plan.dart`: `version`, `id`, `name`, `description?`, `source?`, `kind`, `unit`, `exercise{singular,plural}`, `notes?`, `initialTest?` (se parsea opaco; el reloj no lo usa), `weeks[{week, columnLabels?, days[{restSeconds?, notes?, steps[]}]}]`, `exhaustionTests[{id, afterWeek, …}]`, `finalTest?{goal, …}`. Steps polimórficos por `type` (`set` / `segment`). Validación igual a `Plan._validate` (mismos mensajes de error en espíritu).
2. **`planFor(week, day, column)`** idéntico a Dart: clamp de columna a `1..columnCount(week)`, `column = null` sin columnas, `restSeconds` default 60/0, `RepStep`/`RunSegmentStep`, `shortDescription`, `metaLine`, `summary` con colapso de patrón repetido (`×N`), `estimatedMinutes` con paces nominales 600/390/300 s/km.
3. **Routing**: port de `RoutingEngine.routeWorkoutCompletion` (sólo eso: `next_day`, `next_week`, `exhaustion_test`, `final_test`, `completed`). Los tests no se portan.
4. **Reducer de sesión**: `reduce(state: WorkoutState, event: Event, now: Instant): Pair<WorkoutState, List<Effect>>` espejo de `WorkoutBloc` (eventos de la tabla §5.9 de la spec). Effects: `ScheduleAlarm(at, kind)`, `CancelAlarms`, `Haptic(pattern)`, `PersistActive`, `Finish(result)`. Incluye `_catchUp`, `_segmentElapsed`, `_withSegmentDisplay`, restore con catch-up, la regla de 0 reps (como *effect* de confirmación en UI, no en reducer) y la regla de skip de descanso de D6 (como guarda configurable).
5. **Protocolo**: data classes `Snapshot`, `SessionResult`, `Ack`, `SyncRequest` (§6.4 de la spec) con `schema = 1`, `ignoreUnknownKeys`, tests de round-trip y de compatibilidad hacia adelante (campo desconocido no rompe).
6. **Fixtures de paridad Dart ↔ Kotlin.** Formato JSON: `{plan, week, day, column, clockStart, events: [{atMs, type, args}], expected: {status, currentSetIndex, sets[...]}}`.
   - Generador en Dart: test nuevo en `pushups_tracker/test/wear_parity_fixtures_test.dart` que corre cada escenario con `WorkoutBloc` y clock inyectable (ya existe `clock:` en el constructor) y escribe/valida `pushups_tracker/test/fixtures/wear_parity/*.json`.
   - Consumidor en Kotlin: test en `:core` que lee esos mismos archivos (path relativo `../pushups_tracker/test/fixtures/wear_parity/`) y compara.
   - Escenarios mínimos: fuerza completa; set con 0 reps; `+15 s`; skip de descanso; BACK durante descanso; BACK/SKIP de set con taps; restore en descanso vencido; run timed con catch-up de 10 min; pausa/reanudar; distancia con `Done`; `END EARLY`; BACK durante segmento corriendo; último paso salteado.
   - Paridad de planes: para **todos** los `(plan, week, day, column)` de los 3 planes, Dart y Kotlin producen la misma lista de `(unit, prescribed, isPlus, pace)` y el mismo `restSeconds`.

### Entregables

- `:core` con cobertura de reducer/routing/serialización.
- Fixtures de paridad commiteadas y corriendo en ambos test suites.

### Acceptance criteria

| # | Criterio |
|---|---|
| F2-1 | Los 3 planes reales parsean en Kotlin; un plan con `durationSec` y `distanceM` a la vez falla con error que nombra plan y path. |
| F2-2 | Paridad de planes: 100 % de los días × columnas coinciden (test generado). |
| F2-3 | Paridad de reducer: todos los escenarios de fixtures pasan en Dart (`flutter test`) y en Kotlin (`./gradlew :core:test`). |
| F2-4 | Routing Kotlin = Dart para cada `(plan, week, lastDay)` (incluye `exhaustion_test` tras semanas 2/4/5 en fuerza y `completed` tras la 12 del 5K). |
| F2-5 | Round-trip de `SessionResult` y `Snapshot` sin pérdida; JSON con campo extra se acepta. |
| F2-6 | `flutter analyze` sigue en 0 issues y la suite del teléfono sigue verde tras sumar el test de fixtures. |

### Riesgos

- Divergencias sutiles (redondeos `ceil` de countdown, `inSeconds` truncado, orden de effects). Mitigación: fixtures primero (TDD), port después.
- El test de fixtures es el único cambio de F2 en el árbol del teléfono; no toca `lib/`.

---

## F3 · Persistencia local, timers y servicio de sesión (3–5 días)

### Tareas

1. **Room** `konatus_wear.db`:
   - `snapshot` (1 fila: `rev`, `json`, `receivedAt`);
   - `local_position` (1 fila: `planId`, `week`, `day`, `column`, `provisional`, `basedOnRev`, `gate` nullable);
   - `active_session` (1 fila: `sessionId`, `stateJson`, `baseJson`, `updatedAt`) — equivalente a `SessionStore`;
   - `outbox` (`sessionId` PK, `seq`, `payloadJson`, `state` pending|sent|received|applied|rejected|recorded_only|duplicate, `attempts`, `lastError`, `createdAt`, `updatedAt`).
   - Migraciones con `exportSchema = true` desde el día 1.
2. **`SessionRepository`**: `start(nextUp)`, `dispatch(event)`, `finish(status)` — `finish` en **una transacción**: insert outbox + avance de `local_position` con el routing local (si hay gate, `gate = exhaustion_test|final_test|completed`) + delete `active_session`.
3. Persistencia de la sesión activa con la misma política que `_shouldSnapshot` (no escribir por ticks de display).
4. **Alarmas**: `AlarmScheduler` que traduce effects `ScheduleAlarm` a `AlarmManager` exactas (fin de descanso; cadena de fines de segmentos timed hasta el próximo segmento por distancia, como `_scheduleSegmentAlerts`); `BroadcastReceiver` que vibra y, si la app está viva, despacha `Ticked(now)`.
5. **`WorkoutSessionService`** (FGS del tipo elegido en F0) + Ongoing Activity con status dinámico.
6. Restore al arrancar: si hay `active_session`, `Restored` + catch-up y navegación directa a la sesión.

### Entregables

- Sesión real controlada desde una UI de debug mínima (botones crudos) que sobrevive a kill y reboot.

### Acceptance criteria

| # | Criterio |
|---|---|
| F3-1 | (= AC-9.1) `adb shell am kill com.apanizza.pushups_tracker` en set, descanso y segmento → al reabrir, mismo estado (o avanzado por catch-up). |
| F3-2 | (= AC-9.2) `adb reboot` con 2 resultados en outbox → siguen ahí. |
| F3-3 | (= AC-3.2) Fin de descanso vibra con pantalla apagada, desvío ≤ 2 s. |
| F3-4 | `finish()` es atómico: un fallo simulado entre insert y update deja la DB como antes (test Robolectric). |
| F3-5 | Tras completar el último día de la semana 2 de `pushups_100`, `local_position.gate = exhaustion_test`. |

### Riesgos

- Restricciones de alarmas exactas (`SCHEDULE_EXACT_ALARM` / `USE_EXACT_ALARM`) según API; el teléfono ya declara ambos permisos, replicar el criterio y validarlo en F0.
- Doze en reloj: `setExactAndAllowWhileIdle` tiene cuotas; con un FGS activo no debería afectar.

---

## F4 · UI Compose for Wear (5–7 días)

### Tareas

1. Tema Aurora para Wear: `ColorScheme` desde los tokens dark de `design/round1/aurora/tokens.json` con fondo `#000000`; `Brush` del gradiente (`#8B6CFF`, `#3CC8F5`, `#6AF0C8`; stops 0/0.55/1) sólo para acciones que avanzan y arcos de progreso; colores de pace = `PaceStyle`. Sin colores hardcodeados fuera del tema (misma regla que `app_theme.dart`).
2. Pantallas (spec §8): Router, Link/Sync, Home/Next Up, Set (modos *Confirmar objetivo* y *Contador en vivo*), Rest, Segment (ready/running/paused, timed/distance), menú de sesión (Back, Skip, End segment now, End workout), diálogos (0 reps, End workout, Discard), Summary, Gate, Sync status, Settings (modo de conteo, hápticas).
3. Rotary input (corona/bisel) para ajustar reps y scrollear listas cuando el hardware lo tenga; en Galaxy Watch 6/7 estándar (sin bisel físico) el ajuste va con `+`/`−` en pantalla y el scroll táctil; hápticas de detent cuando haya rotary.
4. Ambient: layouts alternativos (hora de fin en lugar de countdown).
5. Accesibilidad: semantics, targets, `fontScale`.
6. Snapshot de prueba inyectable (debug build) para trabajar sin teléfono.
7. Screenshots de referencia redondo/cuadrado (Compose preview + emulador) en `docs/wear-os/screens/`.

### Entregables

- App usable de punta a punta **sin sync** con un snapshot de prueba (fuerza y 5K).

### Acceptance criteria

| # | Criterio |
|---|---|
| F4-1 | AC-1.1, AC-1.2, AC-1.4, AC-2.1…2.4, AC-3.3, AC-4.1…4.3, AC-5.1…5.5, AC-6.1, AC-6.3, AC-10.1…10.3 de la spec pasan en emulador redondo. |
| F4-2 | Compose UI tests: flujo completo de fuerza (5 sets) y de un día del 5K, con clock fake. |
| F4-3 | Ningún texto se corta en AVD redondo pequeño (~192 dp) con `fontScale` 1.3. |
| F4-4 | TalkBack anuncia set, objetivo y conteo. |
| F4-5 | En ambient no hay gradientes ni áreas rellenas (inspección de screenshot). |

### Riesgos

- Espacio en pantalla para Back/Skip + Done (spec §8.4): si no entra cómodo, Back/Skip pasan al menú de sesión. Validar en el reloj real con Ale antes de cerrar F4 (regla vigente: la ubicación de acciones visibles la decide Ale; llevar 2–3 opciones con capturas).

---

## F5 · Puente del lado teléfono (5–7 días)

Puede empezar apenas F2 congela los esquemas del protocolo. Todo cambio en el teléfono sigue el flujo de siempre del repo: `flutter analyze` en 0 issues y suite completa verde antes de cualquier build.

### Tareas

1. **Refactor sin cambio de comportamiento:** extraer de `WorkoutBloc._onSaved` la persistencia + progresión a `lib/services/workout_recorder.dart` (`recordSession(...)`), y que el Bloc lo use. Gate: los tests existentes (`workout_bloc_test.dart`, `repeat_workout_test.dart`, `run_mode_test.dart`, `progression_service_test.dart`) pasan sin modificarse.
2. **Drift schema v5** (D3): `workouts.client_uuid` (`TEXT NULL`, índice único) y `workouts.source` (`TEXT NOT NULL DEFAULT 'phone'`). `onUpgrade`: `if (from < 5)` con `addColumn` + `createIndex`, respetando el pitfall de columnas creadas por `createTable` en upgrades desde < 3. `dart run build_runner build --delete-conflicting-outputs`. Test de fixture v4 → v5 en `migration_test.dart`.
3. **`applyWatchResult`** en `WorkoutRecorder` con el algoritmo de la spec §6.7 (dedupe, validación, persistencia, progresión condicionada a la base, outcomes `applied | recorded_only | duplicate | rejected`).
4. **Kotlin**: `KonatusWearListenerService`, `WearInbox`, `WearSnapshotStore`, `WearBridge` (MethodChannel `com.apanizza.konatus/wear`), registro en `MainActivity.configureFlutterEngine`, manifest (service + intent-filters), `res/values/wear.xml` (`konatus_phone_v1`), dependencia `play-services-wearable` en `android/app/build.gradle.kts`. Hash SHA-256 de los assets de planes en Kotlin.
5. **Dart**: `lib/services/wear_sync_service.dart` (drenar inbox, aplicar en orden `(startedAt, seq)`, `markApplied`, construir y publicar snapshot). Hooks: `main()`, `AppLifecycleState.resumed` (junto a `_loadData` del dashboard) y final de `RescheduleEngine.rebuildSchedule`. En iOS el servicio es no-op (`Platform.isAndroid`).
6. **UI del teléfono** mínima: banner en Home para `recorded_only` y para "N workouts from your watch applied"; en Settings → About: estado del reloj (nodo, capability, último ack). Sin otras pantallas nuevas.
7. Release del teléfono con bump de versión (`pubspec.yaml` + tag `vX.Y.Z`), siguiendo `references/release-and-ota.md` del skill (asset `…arm64-v8a.apk`, misma firma).

### Entregables

- Release del teléfono que: recibe resultados con la app cerrada, los aplica al abrir, publica snapshot tras cada cambio de posición.

### Acceptance criteria

| # | Criterio |
|---|---|
| F5-1 | Suite completa verde, `flutter analyze` 0 issues; los tests previos no se modificaron para el refactor. |
| F5-2 | Migración v4 → v5 con fixture: filas previas intactas, `source = 'phone'`, `client_uuid = null`. |
| F5-3 | Test: aplicar el mismo `SessionResult` 3 veces → 1 fila en `workouts`, outcomes `applied`, `duplicate`, `duplicate`. |
| F5-4 | Test: base que coincide → posición avanza igual que si el Bloc hubiera guardado (comparar `plan_states` y slots con un escenario espejo hecho vía Bloc). |
| F5-5 | Test: base vieja → workout en historial, posición intacta, outcome `recorded_only`. |
| F5-6 | Test: `incomplete` aplicado → slot con `resumeWorkoutId` primero en el backlog. |
| F5-7 | Test: resultado de un plan pausado → filas con su `planId`, sin tocar el plan activo. |
| F5-8 | Con la app del teléfono cerrada (no force-stopped), un DataItem de prueba (`adb` + app de debug del reloj) aparece en `filesDir/wear/inbox/` y el reloj recibe ack `received`. |
| F5-9 | Después de completar un workout en el teléfono, el DataItem `/konatus/v1/snapshot` tiene la nueva posición (`rev` mayor). |

### Riesgos

- `rebuildSchedule` se llama en tests sin binding de plataforma: el hook tiene que ser inyectable (no-op en tests) para no romper ~170 tests.
- `force-stop` desactiva el listener hasta que el usuario abre la app: documentar en la pantalla de estado.
- El refactor del Bloc toca el camino más sensible de la app; hacerlo en un commit aislado y verificarlo en el teléfono antes de seguir.

---

## F6 · Sync de punta a punta (3–5 días)

### Tareas

1. **Reloj**: `KonatusWatchListenerService` (snapshot, ack) que persiste en Room aun con la app cerrada; capability `konatus_watch_v1`.
2. **Outbox state machine**: `pending → sent` (put DataItem) → `received` (ack) → `applied|recorded_only|duplicate|rejected` (ack/snapshot.applied) → `deleteDataItems(/result/<id>)` → purga a los 7 días.
3. **Sync-on-connect**: al abrir la app, en `onCapabilityChanged` y en `onPeerConnected` equivalente: `getDataItems(snapshot)`, `/sync-request`, re-put idempotente de pendientes.
4. Aplicación del snapshot: reemplaza `local_position` (descarta provisional) salvo durante una sesión activa (se aplica al terminar).
5. Drift de planes: comparar `snapshot.plans` con `plans_index.json`; si difiere, limitar a `nextUp.steps` y mostrar aviso.
6. Pantalla de Sync status con estados reales y `/ping`.

### Entregables

- Reloj + teléfono sincronizando todos los casos de la spec §6.5 y §6.8.

### Acceptance criteria (pruebas manuales guionadas + automatizadas donde se pueda)

| # | Escenario | Resultado esperado |
|---|---|---|
| F6-1 | Online, app del teléfono abierta: terminar sesión en el reloj. | `Applied` en el reloj en < 30 s; Home del teléfono muestra la nueva posición. |
| F6-2 | App del teléfono cerrada. | Reloj `Delivered · open Konatus…`; al abrir el teléfono se aplica y el reloj pasa a `Applied`. |
| F6-3 | BT apagado en el teléfono, 3 sesiones en el reloj (W1·D1..D3 de `pushups_100`), reconectar. | (= AC-7.1/7.2) Se aplican en orden; posición final = W2·D1. |
| F6-4 | Cortar BT en medio del put y reconectar 5 veces. | (= AC-7.3) 1 fila en `workouts`. |
| F6-5 | Mismo día en teléfono y reloj. | Uno `applied`, otro `recorded_only`; banner en el teléfono. |
| F6-6 | Cambiar de plan en el teléfono con un resultado pendiente. | `recorded_only (plan_switched)`; snapshot nuevo con el otro plan en el reloj. |
| F6-7 | Gate: completar W2·D3 en el reloj offline. | Reloj muestra `Exhaustion test due — continue on your phone`; al sincronizar, el teléfono tiene `pendingTest = ET1`. |
| F6-8 | Reloj recién instalado, teléfono apagado pero ya había publicado snapshot. | [Según resultado de F0] Home muestra el snapshot replicado, o la pantalla de vinculación. |
| F6-9 | Snapshot llega durante una sesión. | La sesión no se interrumpe; aviso en el resumen si la base cambió. |
| F6-10 | APK del reloj con un plan modificado (drift). | Sólo permite `nextUp`; aviso de actualizar. |

### Riesgos

- Entrega del Data Layer no determinista en tiempos (cloud relay); los AC usan "eventualmente + tiempo máximo razonable" medido en F0.
- Bugs de ordenamiento si el reloj cambia de hora: `seq` monotónico desempata.

---

## F7 · Hardening, batería, prueba de campo y release (3–4 días)

### Tareas

1. **Batería**: `adb shell dumpsys batterystats --reset` → sesión real → `dumpsys batterystats` en el reloj. Fuerza 15 min y 5K 35 min.
2. **Prueba de campo**: Ale hace 1 sesión real de `pushups_100` (o `pullups_50`) y 1 del 5K sólo con el reloj, con el teléfono lejos; registrar fricciones.
3. Ajustes de UX surgidos de la prueba (cupo: 1 día).
4. Revisión de logs, `StrictMode` en debug, ANR/crash checks.
5. **Build y release**:
   - Teléfono: según `references/release-and-ota.md` (bump, analyze + test, `flutter build apk --release --target-platform=android-arm64`, renombrar a `konatus-vX.Y.Z-arm64-v8a.apk`, `apksigner`, tag, `gh release create`).
   - Reloj: `./gradlew :app:assembleRelease`, renombrar a `konatus-wear-v0.1.0.apk` (sin `arm64-v8a` en el nombre para que el updater del teléfono **nunca** lo elija: `update_service.dart` busca assets que contengan `arm64-v8a` y cae a "universal" y "cualquier `.apk`" — ver riesgo), `verify_signing.sh`, adjuntarlo al mismo release (D11).
   - Instalación: teléfono vía OTA o `adb install -r`; reloj vía `adb install -r` por Wi-Fi debugging.
6. Docs: actualizar `spec.md` con lo que cambió, `docs/wear-os/runbook.md` (instalar, emparejar, diagnosticar sync), y el skill `pushups-tracker-app` con los pitfalls aprendidos.

### Acceptance criteria

| # | Criterio |
|---|---|
| F7-1 | Batería dentro de los objetivos de la spec §8.12 (o desvío documentado y aceptado por Ale). |
| F7-2 | Prueba de campo completada sin pérdida de datos; ambas sesiones `Applied` y visibles en el historial del teléfono. |
| F7-3 | `apksigner` muestra el mismo cert en ambos APK publicados; el teléfono actualiza por OTA sin reinstalar. |
| F7-4 | El updater del teléfono sigue eligiendo el APK del teléfono (test de `update_service_test.dart` con un release que tenga ambos assets). |
| F7-5 | Runbook probado por segunda vez desde cero en el emulador. |

### Riesgos

- **Updater del teléfono y asset del reloj en el mismo release:** el picker cae a "cualquier `.apk`" si no encuentra `arm64-v8a`; mientras el APK del teléfono siempre se llame `…arm64-v8a.apk` no hay problema, pero conviene un test explícito (F7-4) o publicar el APK del reloj en un release separado.
- La prueba de campo puede destapar que el conteo en el reloj no es cómodo → D4 se revisa con datos.

---

## Estrategia de testing (transversal)

| Nivel | Qué | Dónde | Fase |
|---|---|---|---|
| Unit (JVM) | Parser de planes, `planFor`, routing, reducer (todas las transiciones de §5), effects de alarmas, serialización y compatibilidad del protocolo, state machine del outbox | `wear/core/src/test/` | F2, F6 |
| Paridad | Fixtures JSON generadas por `WorkoutBloc` y consumidas por el reducer Kotlin; paridad de `planFor` para todos los días×columnas | `pushups_tracker/test/fixtures/wear_parity/` + tests en ambos lados | F2 (y cada vez que cambie el Bloc) |
| Unit (Dart) | `applyWatchResult`: dedupe, base coincide/no coincide, incompleto → resume, plan pausado, plan drift, orden de aplicación; migración v4→v5 con fixture | `pushups_tracker/test/` | F5 |
| Room/Robolectric | Transacción de `finish`, migraciones Room, restore | `wear/app/src/test/` | F3 |
| UI (emulador Wear) | Flujos de fuerza y run, diálogos, ambient, a11y | `wear/app/src/androidTest/` | F4 |
| Integración 2 dispositivos | Escenarios F6-1…F6-10 (guionados, con checklist y logs) | emulador Wear + teléfono real | F6 |
| Robustez | Kill/reboot, BT on/off en loop, cambio de hora, batería baja | reloj real | F3, F6, F7 |
| Batería | `dumpsys batterystats` | reloj real | F7 |
| Regresión teléfono | Suite completa + `flutter analyze` 0 issues en cada cambio del teléfono | `pushups_tracker/` | F2, F5, F7 |

Regla: un test que maneje **el camino real** (empezar sesión → completar pasos → terminar → aplicar en el teléfono → snapshot nuevo) es obligatorio; no alcanza con que los esquemas parseen (pitfall ya vivido con el formato v2 de planes).

---

## Qué NO se implementa en v1

- Onboarding, perfil, schedule, elección/cambio/pausa de plan en el reloj.
- Test inicial, tests de agotamiento (ET1–ET3) y test final en el reloj (sólo pantalla de gate).
- Historial, gráficos, progreso, export en el reloj (sí se guardan resultados para sync).
- Skip/postergar slot, Repeat last workout, Repeat from start, "Edit last set" en el reloj.
- Notificaciones/recordatorios propios del reloj.
- Voz del coach en el reloj.
- Auto-conteo por sensores (sólo datos del spike F0).
- GPS, ritmo, frecuencia cardíaca, Health Services/Health Connect.
- Tiles, complications, watch face.
- `FlutterEngine` headless para aplicar resultados sin abrir el teléfono.
- Lock de sesión simultánea teléfono/reloj.
- Actualización in-app del reloj desde GitHub.
- Modo "Quick workout" sin snapshot.
- Localización de la UI (sigue en inglés salvo decisión D10).

---

## Checklist de arranque (antes de F0)

- [x] Ale confirma D2 (debug key actual + backup) y D5 (captura de sensores en F0, 1 día).
- [x] D1, D4, D10 y D12 resueltos (Galaxy Watch 6/7 Wear OS 6.0; tap + confirmar; UI en inglés; `wear/` en la raíz).
- [ ] D3, D6–D9, D11, D13–D15: adoptar las recomendaciones salvo objeción.
- [ ] Backup **off-machine** del debug keystore (copia local hecha el 2026-12-09 en `~/konatus-key-backup/`).
- [ ] Árbol del teléfono limpio (`git status --short` vacío) y suite verde como baseline.
